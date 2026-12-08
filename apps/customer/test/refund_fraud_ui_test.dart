import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/order_tracking_screen.dart';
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

class _FakeHttpHeaders extends Fake implements HttpHeaders {
  final Map<String, List<String>> _map = {
    HttpHeaders.contentTypeHeader: ['application/json; charset=utf-8'],
  };

  @override
  ContentType? get contentType => ContentType.json;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _map.forEach(action);
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = [value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }

  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;
}

class _FakeHttpClientResponse extends Fake implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  @override
  final HttpHeaders headers = _FakeHttpHeaders();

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
}

class _FakeHttpClientRequest extends Fake implements HttpClientRequest {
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

  final List<int> _bodyBytes = [];
  final _RequestHandler _handler;
  late final Future<HttpClientResponse> _doneFuture = _buildResponse();

  _FakeHttpClientRequest(this.uri, this.method, this._handler);

  Future<HttpClientResponse> _buildResponse() async {
    final res = _handler(uri, method);
    final payload = res.body is String ? res.body as String : jsonEncode(res.body);
    return _FakeHttpClientResponse(res.statusCode, utf8.encode(payload));
  }

  @override
  void add(List<int> data) => _bodyBytes.addAll(data);

  @override
  void write(Object? object) {
    if (object != null) _bodyBytes.addAll(utf8.encode(object.toString()));
  }

  @override
  Future addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _bodyBytes.addAll(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() => _doneFuture;

  @override
  Future<HttpClientResponse> get done => _doneFuture;
}

class _FakeHttpClient extends Fake implements HttpClient {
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
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _FakeHttpClientRequest(url, 'GET', _handler);
  }

  @override
  void close({bool force = false}) {}
}

Widget _wrapWithState(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (context, _) => MaterialApp(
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
    ),
  );
}

CustomerAppState _buildCheckoutState({
  bool codDisabled = false,
  bool orderingRestricted = false,
}) {
  final state = CustomerAppState();
  state.setLocale('en');
  state.authToken = 'tok_rf_1';
  state.currentUser = GBUser(
    id: 'cust_rf_1',
    phone: '9905361711',
    name: 'Ramesh',
    role: 'customer',
    preferredLanguage: 'en',
    preferredPaymentMethod: 'COD',
    codDisabled: codDisabled,
    orderingRestricted: orderingRestricted,
  );
  state.selectedAddress = GBAddress(
    id: 'addr_1',
    userId: 'cust_rf_1',
    recipientName: 'Ramesh',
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
      nameEn: 'Atta 5 kg',
      nameHi: 'आटा',
      category: 'Grocery',
      unit: '5 kg',
      price: 210.0,
      imageUrl: '',
    ),
    'Maa Sharda Store',
    storeLatitude: 26.2230,
    storeLongitude: 85.3520,
  );
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void setupPlatformMocks(WidgetTester tester) {
    const customUiChannel = MethodChannel('razorpay_flutter_customui');
    const upiHelperChannel = MethodChannel('com.gaonbazaar.customer/upi_apps');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(customUiChannel, (call) async {
      if (call.method == 'getAppsWhichSupportUpi') {
        return <String, String>{'com.google.android.apps.nbu.paisa.user': 'Google Pay'};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(upiHelperChannel, (call) async {
      if (call.method == 'isAppInstalled') {
        return (call.arguments as Map?)?['packageName'] == 'com.google.android.apps.nbu.paisa.user';
      }
      if (call.method == 'hasAnyUpiApp') return true;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(customUiChannel, null);
      messenger.setMockMethodCallHandler(upiHelperChannel, null);
    });
  }

  testWidgets('Checkout shows COD disabled notice while keeping Online UPI enabled', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    setupPlatformMocks(tester);

    final state = _buildCheckoutState(codDisabled: true, orderingRestricted: false);

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const CheckoutScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Cash on Delivery (COD) Disabled'), findsWidgets);
      // Even though preferredPaymentMethod was COD, CheckoutScreen falls back to Online UPI
      expect(find.byKey(const Key('btn_checkout_upi_pay')), findsOneWidget);
      expect(find.byKey(const Key('btn_checkout_cod_confirm')), findsNothing);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient((_, __) => const _MockApiResponse(200, <String, dynamic>{})));
  });

  testWidgets('Checkout shows New Orders Temporarily Paused banner when orderingRestricted is true', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    setupPlatformMocks(tester);

    final state = _buildCheckoutState(codDisabled: true, orderingRestricted: true);

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const CheckoutScreen()));
      await tester.pumpAndSettle();

      expect(find.text('New Orders Temporarily Paused'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient((_, __) => const _MockApiResponse(200, <String, dynamic>{})));
  });

  testWidgets('OrderTrackingScreen hides Return before delivery and shows post-120s Support CTA', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await HttpOverrides.runZoned(() async {
      final state = CustomerAppState();
      state.setLocale('en');
      state.authToken = 'tok_tr_1';
      state.apiClient.setAuthToken('tok_tr_1');
      state.currentUser = GBUser(id: 'cust_1', phone: '9905361711', role: 'customer', preferredLanguage: 'en');

      final now = DateTime.now().toUtc();
      final activeOrderJson = {
        'id': 'ord_active_1',
        'customer_id': 'cust_1',
        'store_id': 'str_01',
        'store_name': 'Gaon Store',
        'delivery_address': 'Minapur',
        'status': 'PLACED',
        'subtotal': 100.0,
        'delivery_fee': 15.0,
        'platform_fee': 3.0,
        'total_amount': 118.0,
        'payment_method': 'ONLINE',
        'payment_status': 'PAID',
        'delivery_otp': '4321',
        'placed_at': now.subtract(const Duration(minutes: 5)).toIso8601String(),
        'cancel_until': now.subtract(const Duration(minutes: 3)).toIso8601String(),
        'can_cancel': false,
        'cancel_seconds_remaining': 0,
        'items': [
          {
            'id': 'oi_1',
            'product_id': 'prd_1',
            'name_en': 'Atta 5 kg',
            'name_hi': 'आटा',
            'unit': '5 kg',
            'unit_price': 100.0,
            'quantity': 1,
            'total_price': 100.0,
          }
        ],
        'timeline': const [],
      };
      final activeOrder = GBOrder.fromJson(activeOrderJson);

      await tester.pumpWidget(_wrapWithState(state, OrderTrackingScreen(order: activeOrder)));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('btn_order_return_exchange')), findsNothing);
      final supportCta = find.text('Need help after 120s? Contact Support');
      await tester.scrollUntilVisible(supportCta, 300, scrollable: find.byType(Scrollable).first);
      expect(supportCta, findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient((uri, _) {
      if (uri.path.endsWith('/returns')) return const _MockApiResponse(200, <dynamic>[]);
      if (uri.path.contains('/payments/refunds/')) return const _MockApiResponse(200, <dynamic>[]);
      return const _MockApiResponse(200, <String, dynamic>{});
    }));
  });

  testWidgets('OrderTrackingScreen shows Refund Details and Complaint Subtype Sheet on DELIVERED refunded order', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now().toUtc();
    final deliveredOrderJson = {
      'id': 'ord_deliv_1',
      'customer_id': 'cust_1',
      'store_id': 'str_01',
      'store_name': 'Gaon Store',
      'delivery_address': 'Minapur',
      'status': 'DELIVERED',
      'subtotal': 200.0,
      'delivery_fee': 15.0,
      'platform_fee': 3.0,
      'total_amount': 218.0,
      'payment_method': 'ONLINE',
      'payment_status': 'REFUNDED',
      'refund_amount': 218.0,
      'refund_status': 'PROCESSED',
      'refund_method': 'Original UPI Source',
      'refund_timeline': '3-5 business days',
      'delivery_otp': '4321',
      'placed_at': now.subtract(const Duration(hours: 3)).toIso8601String(),
      'delivered_at': now.subtract(const Duration(hours: 2)).toIso8601String(),
      'cancel_until': now.subtract(const Duration(hours: 2, minutes: 58)).toIso8601String(),
      'can_cancel': false,
      'cancel_seconds_remaining': 0,
      'items': [
        {
          'id': 'oi_2',
          'product_id': 'prd_2',
          'name_en': 'Turmeric Powder',
          'name_hi': 'हल्दी पाउडर',
          'unit': '500 g',
          'unit_price': 100.0,
          'quantity': 2,
          'total_price': 200.0,
          'category': 'Grocery',
        }
      ],
      'timeline': const [],
    };

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/orders/ord_deliv_1')) return _MockApiResponse(200, deliveredOrderJson);
      if (uri.path.endsWith('/returns')) return const _MockApiResponse(200, <dynamic>[]);
      if (uri.path.endsWith('/payments/refunds/ord_deliv_1')) {
        return const _MockApiResponse(200, [
          {
            'id': 'rf_1',
            'order_id': 'ord_deliv_1',
            'amount': 218.0,
            'status': 'COMPLETED',
            'refund_method': 'Original UPI Source',
            'gateway_refund_id': 'rfnd_ui_12345',
            'timeline_note': 'Instant - 3 business days',
          }
        ]);
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      final state = CustomerAppState();
      state.setLocale('en');
      state.authToken = 'tok_tr_2';
      state.apiClient.setAuthToken('tok_tr_2');
      state.currentUser = GBUser(id: 'cust_1', phone: '9905361711', role: 'customer', preferredLanguage: 'en');
      final deliveredOrder = GBOrder.fromJson(deliveredOrderJson);

      await tester.pumpWidget(_wrapWithState(state, OrderTrackingScreen(order: deliveredOrder)));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('₹218.0'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Refund Details'), findsOneWidget);
      expect(find.text('₹218.0'), findsOneWidget);
      expect(find.text('COMPLETED'), findsOneWidget);
      expect(find.textContaining('rfnd_ui_12345'), findsOneWidget);
      expect(find.textContaining('Original UPI Source'), findsWidgets);

      final returnBtn = find.byKey(const Key('btn_order_return_exchange'));
      await tester.scrollUntilVisible(returnBtn, 300, scrollable: find.byType(Scrollable).first);
      expect(returnBtn, findsOneWidget);
      await tester.tap(returnBtn);
      await tester.pumpAndSettle();

      // Complaint bottom sheet renders subtype selector + photo evidence button
      expect(find.text('Issue Type'), findsOneWidget);
      expect(find.textContaining('Add Photo Evidence'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });
}
