import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:customer/screens/main_nav_screen.dart';
import 'package:customer/screens/map_picker_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:customer/widgets/service_checking_view.dart';
import 'package:customer/widgets/service_unreachable_view.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGeolocator extends GeolocatorPlatform {
  bool serviceEnabled;
  LocationPermission checkPerm;
  LocationPermission requestPerm;
  Future<Position> Function()? onGetCurrentPosition;
  Position? lastKnown;
  int requestPermissionCalls = 0;

  _FakeGeolocator({
    this.serviceEnabled = true,
    this.checkPerm = LocationPermission.whileInUse,
    this.requestPerm = LocationPermission.whileInUse,
    this.onGetCurrentPosition,
    this.lastKnown,
  });

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async => checkPerm;

  @override
  Future<LocationPermission> requestPermission() async {
    requestPermissionCalls += 1;
    checkPerm = requestPerm;
    return requestPerm;
  }

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async =>
      lastKnown;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    if (onGetCurrentPosition != null) return onGetCurrentPosition!();
    return Position(
      latitude: 26.2230,
      longitude: 85.3520,
      timestamp: DateTime.now(),
      accuracy: 10,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}

Position _makePos(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.now(),
      accuracy: 12,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

Widget _wrapApp(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        return MaterialApp(
          theme: GBTheme.lightTheme,
          locale: Locale(state.currentLocale),
          supportedLocales: const [Locale('hi'), Locale('en')],
          localizationsDelegates: const [
            GBLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: child,
        );
      },
    ),
  );
}

CustomerAppState _buildState(http.Client client, {String locale = 'en'}) {
  final api = GBApiClient(
    customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
    httpClient: client,
  );
  return CustomerAppState(apiClient: api, skipHostProbe: true)
    ..isInitialized = true
    ..currentLocale = locale
    ..authToken = 'tok_test'
    ..currentUser = GBUser(
      id: 'cust_01',
      phone: '9800000001',
      name: 'Test Customer',
      role: 'customer',
      preferredLanguage: locale,
    );
}

void _stubAuxiliaryChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('com.gaonbazaar.customer/notifications'),
    (_) async => true,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('com.gaonbazaar.customer/maps_config'),
    (_) async => false,
  );
}

void main() {
  late GeolocatorPlatform originalGeolocator;

  setUp(() {
    originalGeolocator = GeolocatorPlatform.instance;
    SharedPreferences.setMockInitialValues({});
    _stubAuxiliaryChannels();
  });

  tearDown(() {
    GeolocatorPlatform.instance = originalGeolocator;
  });

  testWidgets(
      'Post-login shows full-screen branded checking state with zero Home chrome until GPS and stores resolve, then renders Home',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final gpsCompleter = Completer<Position>();
    final storesCompleter = Completer<http.Response>();

    GeolocatorPlatform.instance = _FakeGeolocator(
      serviceEnabled: true,
      checkPerm: LocationPermission.whileInUse,
      onGetCurrentPosition: () => gpsCompleter.future,
    );

    final mockClient = MockClient((req) async {
      final p = req.url.path;
      if (p.endsWith('/addresses')) {
        return http.Response('[]', 200);
      }
      if (p.endsWith('/stores/nearby')) {
        return storesCompleter.future;
      }
      if (p.endsWith('/stores/str_1/products')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'p1',
              'store_id': 'str_1',
              'name_en': 'Chakki Fresh Atta',
              'name_hi': 'चक्की ताज़ा आटा',
              'category': 'Grocery',
              'unit': '5 kg',
              'price': 210.0,
              'image_url': '',
              'in_stock': true,
              'stock_quantity': 10,
            }
          ]),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (p.endsWith('/categories') || p.endsWith('/notifications')) {
        return http.Response('[]', 200);
      }
      return http.Response('{}', 200);
    });

    final state = _buildState(mockClient, locale: 'en');
    await tester.pumpWidget(
      _wrapApp(state, const MainNavScreen(startWithServiceCheck: true)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Phase 1: Checking GPS location — zero Home chrome, zero bottom nav
    expect(find.byType(ServiceCheckingView), findsOneWidget);
    expect(find.byKey(const ValueKey('service_checking_screen')), findsOneWidget);
    expect(find.text('Checking service in your area...'), findsOneWidget);
    expect(find.text('आपके क्षेत्र में सेवा की जाँच हो रही है...'), findsOneWidget);
    expect(find.byType(BottomNavigationBar), findsNothing);
    expect(find.byKey(const ValueKey('home_category_strip')), findsNothing);
    expect(find.byKey(const ValueKey('home_location_selector')), findsNothing);
    expect(find.byKey(const ValueKey('home_launch_offer_banner')), findsNothing);
    expect(find.byKey(const ValueKey('home_seasonal_banner')), findsNothing);
    expect(find.byType(ServiceUnreachableView), findsNothing);
    expect(find.byType(TextField), findsNothing);

    // Complete GPS -> must advance to checkingStores phase while STILL hiding Home chrome
    gpsCompleter.complete(_makePos(26.2230, 85.3520));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(ServiceCheckingView), findsOneWidget);
    final checkingWidget =
        tester.widget<ServiceCheckingView>(find.byType(ServiceCheckingView));
    expect(checkingWidget.phase, ServiceCheckPhase.checkingStores);
    expect(find.byType(BottomNavigationBar), findsNothing);
    expect(find.byKey(const ValueKey('home_category_strip')), findsNothing);
    expect(find.byType(ServiceUnreachableView), findsNothing);

    // Complete nearby stores with an active store -> full Home screen renders
    storesCompleter.complete(
      http.Response(
        jsonEncode([
          {
            'id': 'str_1',
            'owner_id': 'ven_1',
            'shop_name': 'Local Kirana Store',
            'owner_name': 'Owner',
            'category': 'Grocery',
            'latitude': 26.2230,
            'longitude': 85.3520,
            'village': 'Sample Village',
            'is_online': true,
            'is_approved': true,
          }
        ]),
        200,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ServiceCheckingView), findsNothing);
    expect(find.byType(ServiceUnreachableView), findsNothing);
    expect(find.byType(BottomNavigationBar), findsOneWidget);
    expect(find.byKey(const ValueKey('home_category_strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_location_selector')), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(find.text('Daily Essentials'), findsOneWidget);
  });

  testWidgets(
      'GPS denied routes cleanly to MapPickerScreen and backing out shows prompt without empty Home flicker',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeGeo = _FakeGeolocator(
      serviceEnabled: true,
      checkPerm: LocationPermission.denied,
      requestPerm: LocationPermission.denied,
    );
    GeolocatorPlatform.instance = fakeGeo;

    final mockClient = MockClient((req) async {
      final p = req.url.path;
      if (p.endsWith('/addresses')) return http.Response('[]', 200);
      if (p.endsWith('/notifications') || p.endsWith('/categories')) {
        return http.Response('[]', 200);
      }
      return http.Response('{}', 200);
    });

    final state = _buildState(mockClient, locale: 'en');
    await tester.pumpWidget(
      _wrapApp(state, const MainNavScreen(startWithServiceCheck: true)),
    );
    await tester.pumpAndSettle();

    expect(fakeGeo.requestPermissionCalls, 1);
    expect(find.byType(MapPickerScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('home_category_strip')), findsNothing);
    expect(find.byType(BottomNavigationBar), findsNothing);

    // Back out of MapPickerScreen without picking -> clean prompt, NO infinite loop
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pop();
    await tester.pumpAndSettle();

    expect(find.byType(MapPickerScreen), findsNothing);
    expect(
      find.byKey(const ValueKey('service_location_prompt_screen')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('btn_service_select_location')), findsOneWidget);
    expect(find.byKey(const ValueKey('btn_service_retry_gps')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_category_strip')), findsNothing);
  });

  testWidgets('Location services OFF and GPS error both route to MapPickerScreen',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final mockClient = MockClient((req) async {
      if (req.url.path.endsWith('/addresses')) return http.Response('[]', 200);
      return http.Response('[]', 200);
    });

    // Case 1: GPS services disabled
    GeolocatorPlatform.instance = _FakeGeolocator(serviceEnabled: false);
    await tester.pumpWidget(
      _wrapApp(_buildState(mockClient), const MainNavScreen(startWithServiceCheck: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MapPickerScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // Case 2: GPS fetch throws an exception and no lastKnown position
    GeolocatorPlatform.instance = _FakeGeolocator(
      serviceEnabled: true,
      checkPerm: LocationPermission.whileInUse,
      onGetCurrentPosition: () async => throw Exception('GPS timeout'),
      lastKnown: null,
    );
    await tester.pumpWidget(
      _wrapApp(_buildState(mockClient), const MainNavScreen(startWithServiceCheck: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MapPickerScreen), findsOneWidget);
  });

  testWidgets(
      'Out-of-area GPS location branches directly to ServiceUnreachableView with working Notify Me and Change Address',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storesCompleter = Completer<http.Response>();
    GeolocatorPlatform.instance = _FakeGeolocator(
      serviceEnabled: true,
      checkPerm: LocationPermission.whileInUse,
      onGetCurrentPosition: () async => _makePos(28.6139, 77.2090),
    );

    final mockClient = MockClient((req) async {
      final p = req.url.path;
      if (p.endsWith('/addresses')) return http.Response('[]', 200);
      if (p.endsWith('/stores/nearby')) return storesCompleter.future;
      if (p.endsWith('/categories') || p.endsWith('/notifications')) {
        return http.Response('[]', 200);
      }
      return http.Response('{}', 200);
    });

    final state = _buildState(mockClient, locale: 'en');
    await tester.pumpWidget(
      _wrapApp(state, const MainNavScreen(startWithServiceCheck: true)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Checking screen first, zero empty Home chrome
    expect(find.byType(ServiceCheckingView), findsOneWidget);
    expect(find.byKey(const ValueKey('home_category_strip')), findsNothing);
    expect(find.byType(ServiceUnreachableView), findsNothing);

    // Return empty stores (200 [])
    storesCompleter.complete(http.Response('[]', 200));
    await tester.pumpAndSettle();

    // Direct jump to ServiceUnreachableView, still zero search/chips/banners/bell
    expect(find.byType(ServiceCheckingView), findsNothing);
    expect(find.byType(ServiceUnreachableView), findsOneWidget);
    expect(find.byKey(const ValueKey('home_category_strip')), findsNothing);
    expect(find.byKey(const ValueKey('home_location_selector')), findsNothing);
    expect(find.byKey(const ValueKey('home_launch_offer_banner')), findsNothing);
    expect(find.byKey(const ValueKey('home_seasonal_banner')), findsNothing);
    expect(find.byType(TextField), findsNothing);

    // Tap Notify Me -> persists pin and shows confirmation
    final notifyBtn = find.byKey(const ValueKey('btn_service_unreachable_notify'));
    await tester.scrollUntilVisible(
      notifyBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(notifyBtn);
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final savedPins = prefs.getStringList('gb_service_unreachable_notify_pins_v1');
    expect(savedPins, contains('28.6139,77.2090'));
    expect(find.textContaining('Request Saved'), findsOneWidget);

    // Tap Change Address -> opens MapPickerScreen
    final changeBtn =
        find.byKey(const ValueKey('btn_service_unreachable_change_address'));
    await tester.ensureVisible(changeBtn);
    await tester.tap(changeBtn);
    await tester.pumpAndSettle();
    expect(find.byType(MapPickerScreen), findsOneWidget);
  });

  testWidgets('Nearby stores network 500 shows retry screen instead of false ServiceUnreachableView',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    GeolocatorPlatform.instance = _FakeGeolocator(
      serviceEnabled: true,
      checkPerm: LocationPermission.whileInUse,
      onGetCurrentPosition: () async => _makePos(26.2230, 85.3520),
    );

    final mockClient = MockClient((req) async {
      final p = req.url.path;
      if (p.endsWith('/addresses')) return http.Response('[]', 200);
      if (p.endsWith('/stores/nearby')) {
        return http.Response('{"detail":"Service unavailable"}', 503);
      }
      if (p.endsWith('/categories') || p.endsWith('/notifications')) {
        return http.Response('[]', 200);
      }
      return http.Response('{}', 200);
    });

    await tester.pumpWidget(
      _wrapApp(_buildState(mockClient), const MainNavScreen(startWithServiceCheck: true)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ServiceUnreachableView), findsNothing);
    expect(
      find.byKey(const ValueKey('service_network_error_screen')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('btn_service_network_retry')), findsOneWidget);
  });
}
