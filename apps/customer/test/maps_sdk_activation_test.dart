import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_map/flutter_map.dart' as fmap;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:customer/screens/map_picker_screen.dart';
import 'package:customer/state/app_state.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpRequest(url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _FakeHttpRequest(url);
}

class _FakeHttpRequest implements HttpClientRequest {
  final Uri url;
  _FakeHttpRequest(this.url);

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<HttpClientResponse> close() async => _FakeHttpResponse(url);
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  final Uri url;
  _FakeHttpResponse(this.url);

  @override
  int get statusCode => 200;

  @override
  int get contentLength => _bodyBytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  List<int> get _bodyBytes {
    final p = url.path;
    if (p.contains('/reverse-geocode')) {
      return utf8.encode(jsonEncode({
        'display_name': 'Chaturshi, Minapur, Muzaffarpur, Bihar 843129',
        'village': 'Chaturshi',
        'block': 'Minapur',
        'district': 'Muzaffarpur',
        'state': 'Bihar',
        'pin_code': '843129',
        'source': 'google',
      }));
    }
    if (p.contains('/serviceability/check')) {
      return utf8.encode(jsonEncode({'is_serviceable': true, 'distance_km': 0.8, 'nearby_store_count': 1}));
    }
    return _kTransparentPng;
  }

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_bodyBytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapCustomer(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: MaterialApp(
      theme: GBTheme.lightTheme,
      locale: Locale(state.currentLocale),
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
  testWidgets('MapPickerScreen activates native GoogleMap without clutter controls when Android manifest key is present',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('com.gaonbazaar.customer/maps_config');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'hasManifestApiKey' ? true : null,
    );

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(id: 'c1', phone: '9800000000', name: 'Asha', role: 'customer');

    try {
      await HttpOverrides.runZoned(() async {
        await tester.pumpWidget(
          _wrapCustomer(
            state,
            MapPickerScreen(
              existingAddress: GBAddress(
                id: 'addr_1',
                userId: 'c1',
                title: 'Home',
                recipientName: 'Asha',
                phone: '9800000000',
                latitude: 26.32455,
                longitude: 85.26390,
                village: 'Chaturshi',
                block: 'Minapur',
                district: 'Muzaffarpur',
                state: 'Bihar',
                pinCode: '843128',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('customer_geoapify_map')), findsOneWidget);
        expect(find.byKey(const Key('google_maps_unavailable_panel')), findsNothing);
        expect(find.byKey(const Key('btn_recenter_gps')), findsOneWidget);
        expect(find.text('Satellite'), findsNothing);
        expect(find.text('Standard'), findsNothing);
        expect(find.text('Chaturshi'), findsOneWidget);
        expect(find.text('PIN: 843128'), findsOneWidget);
        expect(find.byKey(const Key('btn_edit_address_manually')), findsOneWidget);
        expect(find.byKey(const Key('btn_confirm_save_address')), findsOneWidget);
      }, createHttpClient: (_) => _FakeHttpClient());
    } finally {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('MapPickerScreen renders interactive Geoapify map even without Google Maps manifest key',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('com.gaonbazaar.customer/maps_config');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => false,
    );

    final state = CustomerAppState();
    state.setLocale('hi');
    state.currentUser = GBUser(id: 'c1', phone: '9800000000', name: 'आशा', role: 'customer');

    try {
      await HttpOverrides.runZoned(() async {
        await tester.pumpWidget(_wrapCustomer(state, const MapPickerScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_choose_another_location')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('customer_geoapify_map')), findsOneWidget);
        expect(find.byKey(const Key('google_maps_unavailable_panel')), findsNothing);
        expect(find.byType(gmaps.GoogleMap), findsNothing);
      }, createHttpClient: (_) => _FakeHttpClient());
    } finally {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('MapPickerScreen shows non-blocking retry banner when map tiles fail and keeps Confirm Address working',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(id: 'c1', phone: '9800000000', name: 'Asha', role: 'customer');

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        _wrapCustomer(
          state,
          MapPickerScreen(
            existingAddress: GBAddress(
              id: 'addr_fail',
              userId: 'c1',
              title: 'Home',
              recipientName: 'Asha',
              phone: '9800000000',
              latitude: 26.32455,
              longitude: 85.26390,
              village: 'Chaturshi',
              block: 'Minapur',
              district: 'Muzaffarpur',
              state: 'Bihar',
              pinCode: '843128',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger tile failures via the real errorTileCallback wired onto TileLayer
      final tileLayer = tester.widget<fmap.TileLayer>(find.byType(fmap.TileLayer));
      expect(tileLayer.evictErrorTileStrategy, fmap.EvictErrorTileStrategy.dispose);
      expect(tileLayer.errorTileCallback, isNotNull);

      final dummyTile = fmap.TileImage(
        vsync: const TestVSync(),
        coordinates: const fmap.TileCoordinates(0, 0, 0),
        imageProvider: MemoryImage(_kTransparentPng),
        onLoadComplete: (_) {},
        onLoadError: (_, __, ___) {},
        tileDisplay: const fmap.TileDisplay.instantaneous(),
        errorImage: null,
        cancelLoading: Completer<void>(),
      );
      for (int i = 0; i < MapTileFallbackState.fallbackFailureThreshold; i++) {
        tileLayer.errorTileCallback!(dummyTile, Exception('network down'), null);
      }
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('map_tile_error_banner')), findsOneWidget);
      expect(find.text(kMapTilesLoadErrorEn), findsOneWidget);
      expect(find.byKey(const Key('btn_confirm_save_address')), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_retry_map_tiles')));
      await tester.pump();
      expect(find.byKey(const Key('map_tile_error_banner')), findsNothing);
    }, createHttpClient: (_) => _FakeHttpClient());
  });
}
