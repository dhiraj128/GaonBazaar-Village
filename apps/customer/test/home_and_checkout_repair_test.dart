import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/home_tab.dart';
import 'package:customer/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockApiResponse {
  final int statusCode;
  final Object body;

  const _MockApiResponse(this.statusCode, this.body);
}

typedef _RequestHandler = _MockApiResponse Function(Uri uri, String method);

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = [value.toString()];
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _map.forEach(action);
  }

  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  ContentType? contentType = ContentType.json;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  @override
  final HttpHeaders headers = _FakeHttpHeaders()
    ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');

  _FakeHttpClientResponse(this.statusCode, this._bytes);

  @override
  int get contentLength => _bytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Error';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  final Uri uri;
  @override
  final String method;
  @override
  final HttpHeaders headers = _FakeHttpHeaders();
  @override
  Encoding encoding = utf8;
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;

  final _RequestHandler _handler;
  late final Future<HttpClientResponse> _doneFuture = _buildResponse();

  _FakeHttpClientRequest(this.uri, this.method, this._handler);

  Future<HttpClientResponse> _buildResponse() async {
    final res = _handler(uri, method);
    final payload = res.body is String ? res.body as String : jsonEncode(res.body);
    return _FakeHttpClientResponse(res.statusCode, utf8.encode(payload));
  }

  @override
  void add(List<int> data) {}

  @override
  void write(Object? object) {}

  @override
  Future addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() => _doneFuture;

  @override
  Future<HttpClientResponse> get done => _doneFuture;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClient implements HttpClient {
  final _RequestHandler _handler;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  bool autoUncompress = true;

  _FakeHttpClient(this._handler);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    return _FakeHttpClientRequest(url, method, _handler);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _wrapScreen(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('hi')],
      localizationsDelegates: const [
        GBLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'HomeTab renders Nearby Stores strip with View Store, Daily Essentials, category filter, and 2-column category grids',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(
      id: 'cust_test_1',
      phone: '9905361711',
      name: 'User 1711',
      role: 'customer',
      preferredLanguage: 'en',
    );
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'cust_test_1',
      recipientName: 'User 1711',
      phone: '9905361711',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );

    _MockApiResponse handler(Uri uri, String method) {
      final path = uri.path;
      if (path.endsWith('/categories')) {
        return const _MockApiResponse(200, [
          {
            'id': 'Grocery',
            'name_en': 'Grocery',
            'name_hi': 'किराना',
            'icon_key': 'shopping_basket',
          },
          {
            'id': 'Dairy',
            'name_en': 'Dairy & Milk',
            'name_hi': 'डेयरी और दूध',
            'icon_key': 'water_drop',
          },
        ]);
      }
      if (path.endsWith('/stores/nearby')) {
        return const _MockApiResponse(200, [
          {
            'id': 'str_01',
            'owner_id': 'ven_01',
            'shop_name': 'Kisan Kirana Store',
            'owner_name': 'Ramesh',
            'category': 'Grocery',
            'latitude': 26.2230,
            'longitude': 85.3520,
            'village': 'Minapur',
            'is_online': true,
            'is_approved': true,
          },
          {
            'id': 'str_02',
            'owner_id': 'ven_02',
            'shop_name': 'Gaon Dairy Hub',
            'owner_name': 'Suresh',
            'category': 'Dairy',
            'latitude': 26.2240,
            'longitude': 85.3530,
            'village': 'Chaturshi',
            'is_online': true,
            'is_approved': true,
          },
        ]);
      }
      if (path.endsWith('/stores/str_01/products')) {
        return const _MockApiResponse(200, [
          {
            'id': 'prod_1',
            'store_id': 'str_01',
            'name_en': 'Chakki Fresh Atta',
            'name_hi': 'चक्की ताज़ा आटा',
            'category': 'Grocery',
            'unit': '5 kg',
            'price': 210.0,
            'image_url': '',
            'in_stock': true,
          },
          {
            'id': 'prod_2',
            'store_id': 'str_01',
            'name_en': 'Toor Dal Premium',
            'name_hi': 'अरहर दाल',
            'category': 'Grocery',
            'unit': '1 kg',
            'price': 145.0,
            'image_url': '',
            'in_stock': true,
          },
        ]);
      }
      if (path.endsWith('/stores/str_02/products')) {
        return const _MockApiResponse(200, [
          {
            'id': 'prod_3',
            'store_id': 'str_02',
            'name_en': 'Fresh Cow Milk',
            'name_hi': 'ताज़ा गाय का दूध',
            'category': 'Dairy',
            'unit': '500 ml',
            'price': 30.0,
            'image_url': '',
            'in_stock': true,
          },
        ]);
      }
      return const _MockApiResponse(404, {'detail': 'Not found'});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapScreen(state, HomeTab(onTabChange: (_) {})));
      await tester.pumpAndSettle();

      expect(find.text('Apna GaonBazaar'), findsOneWidget);
      expect(find.text('Daily Essentials'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Nearby Stores (2)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Nearby Stores (2)'), findsOneWidget);
      expect(find.text('Kisan Kirana Store'), findsOneWidget);
      expect(find.text('Gaon Dairy Hub'), findsOneWidget);
      expect(find.text('View Store'), findsWidgets);
      await tester.scrollUntilVisible(
        find.descendant(
          of: find.byKey(const ValueKey('home_section_grid_grocery')),
          matching: find.text('Chakki Fresh Atta'),
        ),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Chakki Fresh Atta'), findsWidgets);

      await tester.scrollUntilVisible(
        find.descendant(
          of: find.byKey(const ValueKey('home_section_grid_dairy')),
          matching: find.text('Fresh Cow Milk'),
        ),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Fresh Cow Milk'), findsWidgets);
      expect(tester.takeException(), isNull);

      // Scroll back up to quick category strip and filter by Dairy & Milk
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('home_category_strip')),
        -260,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('home_category_strip')));
      await tester.pumpAndSettle();
      final categoryScrollable = find.descendant(
        of: find.byKey(const ValueKey('home_category_strip')),
        matching: find.byType(Scrollable),
      );
      final dairyChip = find.descendant(
        of: find.byKey(const ValueKey('home_category_strip')),
        matching: find.text('Dairy & Milk'),
      );
      await tester.scrollUntilVisible(
        dairyChip,
        150,
        scrollable: categoryScrollable,
      );
      await tester.ensureVisible(dairyChip);
      await tester.pumpAndSettle();
      await tester.tap(dairyChip);
      await tester.pumpAndSettle();

      expect(find.text('Gaon Dairy Hub'), findsOneWidget);
      expect(find.text('Kisan Kirana Store'), findsNothing);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets(
      'CheckoutScreen shows only installed UPI apps without QR icon and normalizes geofence errors',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const customUiChannel = MethodChannel('razorpay_flutter_customui');
    const upiHelperChannel = MethodChannel('com.gaonbazaar.customer/upi_apps');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(customUiChannel, (call) async {
      if (call.method == 'getAppsWhichSupportUpi') {
        return <String, String>{
          'com.google.android.apps.nbu.paisa.user': 'Google Pay',
          'com.phonepe.app': 'PhonePe',
        };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(upiHelperChannel, (call) async {
      if (call.method == 'isAppInstalled') {
        final pkg = (call.arguments as Map?)?['packageName'] as String? ?? '';
        return pkg == 'com.google.android.apps.nbu.paisa.user' || pkg == 'com.phonepe.app';
      }
      if (call.method == 'hasAnyUpiApp') return true;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(customUiChannel, null);
      messenger.setMockMethodCallHandler(upiHelperChannel, null);
    });

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(
      id: 'cust_test_1',
      phone: '9905361711',
      name: 'User 1711',
      role: 'customer',
      preferredLanguage: 'en',
      preferredPaymentMethod: 'UPI_GPAY',
    );
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'cust_test_1',
      recipientName: 'User 1711',
      phone: '9905361711',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );
    state.addToCart(
      GBProduct(
        id: 'prod_1',
        storeId: 'str_01',
        nameEn: 'Chakki Fresh Atta',
        nameHi: 'चक्की आटा',
        category: 'Grocery',
        unit: '5 kg',
        price: 210.0,
        imageUrl: '',
      ),
      'Kisan Kirana Store',
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/stores/str_01') && method == 'GET') {
        return const _MockApiResponse(200, {
          'id': 'str_01',
          'owner_id': 'ven_01',
          'shop_name': 'Kisan Kirana Store',
          'owner_name': 'Ramesh',
          'category': 'Grocery',
          'latitude': 26.2230,
          'longitude': 85.3520,
          'village': 'Minapur',
          'is_online': true,
          'is_approved': true,
        });
      }
      if (uri.path.endsWith('/orders') && method == 'POST') {
        return const _MockApiResponse(
            400, {'detail': 'Delivery unavailable: store outside 8.0 km radius'});
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapScreen(state, const CheckoutScreen()));
      await tester.pumpAndSettle();

      // Installed UPI apps shown; Paytm (not installed) & Other not shown; NO QR icon; UPI, Cards, Net Banking, COD shown
      expect(find.text('Google Pay'), findsOneWidget);
      expect(find.text('PhonePe'), findsOneWidget);
      expect(find.text('Paytm UPI'), findsNothing);
      expect(find.text('Other Installed UPI App'), findsNothing);
      expect(find.byIcon(Icons.qr_code_2), findsNothing);
      expect(find.byIcon(Icons.qr_code), findsNothing);
      expect(find.byIcon(Icons.qr_code_2_outlined), findsNothing);
      expect(find.text('1. UPI'), findsOneWidget);
      expect(find.text('2. Credit / Debit Card'), findsOneWidget);
      expect(find.text('3. Net Banking'), findsOneWidget);
      expect(find.text('4. Cash on Delivery (COD)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Expand COD accordion (shows ₹10 handling fee) and confirm COD order to verify normalized delivery unavailability message
      await tester.ensureVisible(find.text('4. Cash on Delivery (COD)'));
      await tester.tap(find.text('4. Cash on Delivery (COD)'));
      await tester.pumpAndSettle();

      expect(find.text('+₹10'), findsWidgets);
      await tester.ensureVisible(find.byKey(const Key('btn_checkout_cod_confirm')));
      await tester.tap(find.byKey(const Key('btn_checkout_cod_confirm')));
      await tester.pumpAndSettle();

      expect(
        find.text(
            'Delivery unavailable at this address. Please choose another store or delivery location.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });
}
