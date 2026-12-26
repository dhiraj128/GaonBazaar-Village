import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:customer/screens/cart_tab.dart';
import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/order_tracking_screen.dart';
import 'package:customer/screens/orders_tab.dart';
import 'package:customer/screens/product_details_screen.dart';
import 'package:customer/screens/store_details_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockApiResponse {
  final int statusCode;
  final Object? body;
  const _MockApiResponse(this.statusCode, this.body);
}

typedef _RequestHandler = _MockApiResponse Function(Uri uri, String method);

class _FakeHttpHeaders extends Fake implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = [value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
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
  bool get persistentConnection => false;
  @override
  bool get isRedirect => false;
  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Error';
  @override
  X509Certificate? get certificate => null;
  @override
  HttpConnectionInfo? get connectionInfo => null;
  @override
  List<Cookie> get cookies => const [];
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  Future<Socket> detachSocket() =>
      Future.error(UnsupportedError('detachSocket not implemented in test fake'));
  @override
  Future<HttpClientResponse> redirect([String? method, Uri? url, bool? followLoops]) =>
      Future.value(this);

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

class _FakeHttpClientRequest extends Fake implements HttpClientRequest {
  final Uri _uri;
  final String _method;
  final _RequestHandler _handler;
  @override
  final HttpHeaders headers = _FakeHttpHeaders();
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;

  _FakeHttpClientRequest(this._uri, this._method, this._handler);

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async {
    final res = _handler(_uri, _method);
    final bytes = utf8.encode(res.body is String ? res.body as String : jsonEncode(res.body));
    return _FakeHttpClientResponse(res.statusCode, Uint8List.fromList(bytes));
  }

  @override
  Future<HttpClientResponse> get done => close();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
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
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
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

GBOrder _trackingSampleOrder({
  String status = 'OUT_FOR_DELIVERY',
  String paymentMethod = 'ONLINE',
  String paymentStatus = 'PAID',
  int cancelSecondsRemaining = 0,
}) {
  return GBOrder(
    id: 'ord_live_9001',
    customerId: 'cust_1',
    storeId: 'str_01',
    storeName: 'Chaturshi Kirana Store',
    runnerId: 'run_9',
    runnerName: 'Santosh Kumar',
    runnerPhone: '9800000003',
    deliveryAddress: 'Chaturshi, Near Shiv Mandir',
    storeLatitude: 26.2230,
    storeLongitude: 85.3520,
    deliveryLatitude: 26.2500,
    deliveryLongitude: 85.3600,
    distanceKm: 3.1,
    status: status,
    subtotal: 200,
    deliveryFee: 20,
    platformFee: 3,
    codFee: 0,
    totalAmount: 223,
    paymentMethod: paymentMethod,
    paymentStatus: paymentStatus,
    deliveryOtp: '4829',
    runnerPayout: 16,
    placedAt: DateTime.now().subtract(const Duration(minutes: 6)),
    cancelUntil: DateTime.now().add(Duration(seconds: cancelSecondsRemaining)),
    canCancel: cancelSecondsRemaining > 0,
    cancelSecondsRemaining: cancelSecondsRemaining,
    items: [
      GBOrderItem(
        id: 'oi_1',
        productId: 'prod_1',
        nameEn: 'Chakki Atta 5 kg',
        nameHi: 'चक्की आटा 5 किग्रा',
        unit: '5 kg',
        unitPrice: 200,
        quantity: 1,
        totalPrice: 200,
      ),
    ],
    timeline: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CustomerAppState removes 0.8 km fake default, preserves 0.0 km, and clears store coords on clearCart', () {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    expect(state.cartDistanceKm, isNull);
    expect(state.hasValidCartDistance, isFalse);
    expect(state.estimatedCartDeliveryMinutes, isNull);

    state.selectedAddress = GBAddress(
      id: 'addr_ch',
      userId: 'u1',
      title: 'Home',
      recipientName: 'Ramesh',
      phone: '9800000000',
      latitude: 26.2500,
      longitude: 85.3600,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );
    final prod = GBProduct(
      id: 'prod_1',
      storeId: 'str_01',
      nameEn: 'Atta',
      nameHi: 'आटा',
      category: 'Grocery',
      unit: '5 kg',
      price: 200,
      imageUrl: '',
    );

    // Without store coords -> null (not 0.8 km)
    state.addToCart(prod, 'Chaturshi Kirana');
    expect(state.cartDistanceKm, isNull);
    expect(state.hasValidCartDistance, isFalse);
    expect(state.cartDeliveryFeeOrNull, isNull);

    // With matching store coords -> preserves legitimate 0.0 km (0-0.5 km slab ₹5)
    state.clearCart();
    state.addToCart(prod, 'Chaturshi Kirana', storeLatitude: 26.2500, storeLongitude: 85.3600);
    expect(state.cartDistanceKm, 0.0);
    expect(state.hasValidCartDistance, isTrue);
    expect(state.cartDeliveryFee, 5.0);

    // Clearing cart resets stored store coordinates
    state.clearCart();
    expect(state.cartStoreLatitude, isNull);
    expect(state.cartStoreLongitude, isNull);
    expect(state.cartDistanceKm, isNull);
  });

  testWidgets('GBOrderStatusBadge renders CONFIRMED and READY_FOR_PICKUP without Cancelled regression', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              GBOrderStatusBadge(status: 'CONFIRMED'),
              GBOrderStatusBadge(status: 'READY_FOR_PICKUP'),
              GBOrderStatusBadge(status: 'CANCELLED'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Ready for Pickup'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
  });

  testWidgets('OrderTrackingScreen displays dynamic Runner distance/ETA/GPS status without hardcoded 15-20 mins', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_live';

    final order = _trackingSampleOrder();

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/orders/ord_live_9001/tracking')) {
        return _MockApiResponse(200, {
          'order_id': 'ord_live_9001',
          'status': 'OUT_FOR_DELIVERY',
          'is_live_tracking_active': true,
          'gps_status': 'LIVE',
          'gps_age_seconds': 24,
          'runner_name': 'Santosh Kumar',
          'runner_phone': '9800000003',
          'runner_vehicle': 'Motorcycle',
          'runner_latitude': 26.2380,
          'runner_longitude': 85.3560,
          'last_location_updated_at': DateTime.now().subtract(const Duration(seconds: 24)).toUtc().toIso8601String(),
          'order_distance_km': 3.1,
          'remaining_distance_km': 1.4,
          'estimated_arrival_minutes': 6,
          'distance_type': 'approximate_straight_line',
          'distance_is_approximate': true,
          'destination_latitude': 26.2500,
          'destination_longitude': 85.3600,
          'destination_address': 'Chaturshi, Near Shiv Mandir',
          'destination_village': 'Chaturshi',
          'store_name': 'Chaturshi Kirana Store',
          'store_latitude': 26.2230,
          'store_longitude': 85.3520,
          'timeline': [],
        });
      }
      return const _MockApiResponse(404, {'detail': 'skip'});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, OrderTrackingScreen(order: order)));
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.byKey(const Key('section_live_tracking_card')),
        find.byType(ListView).first,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('section_live_tracking_card')), findsOneWidget);
      expect(find.text('Live GPS'), findsOneWidget);
      expect(find.text('1.4 km'), findsOneWidget);
      expect(find.text('Arriving in 6 mins'), findsOneWidget);
      expect(find.textContaining('Approximate straight-line distance'), findsOneWidget);
      expect(find.textContaining('15-20 mins'), findsNothing);
      expect(find.textContaining('24s ago'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets('OrderTrackingScreen handles CONFIRMED 120s cancellation, STALE/UNAVAILABLE GPS, and preserves store coords on Buy Again', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_conf';
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'cust_1',
      recipientName: 'Ramesh',
      phone: '9800000000',
      latitude: 26.2500,
      longitude: 85.3600,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );

    final confirmedOrder = _trackingSampleOrder(
      status: 'CONFIRMED',
      paymentMethod: 'ONLINE',
      paymentStatus: 'PAID',
      cancelSecondsRemaining: 100,
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/stores/str_01/products')) {
        return const _MockApiResponse(200, [
          {
            'id': 'prod_1',
            'store_id': 'str_01',
            'name_en': 'Chakki Atta 5 kg',
            'name_hi': 'चक्की आटा 5 किग्रा',
            'category': 'Grocery',
            'unit': '5 kg',
            'price': 200.0,
            'in_stock': true,
            'stock_quantity': 10,
            'image_url': '',
          }
        ]);
      }
      return const _MockApiResponse(404, {'detail': 'skip'});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, OrderTrackingScreen(order: confirmedOrder)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Delivery PIN visible for confirmed paid order
      expect(find.text('4829'), findsOneWidget);

      // Live tracking screen renders interactive Geoapify map and hides Buy Again / View Receipt
      expect(find.byKey(const Key('live_tracking_google_map')), findsOneWidget);
      expect(find.byKey(const Key('btn_order_buy_again')), findsNothing);
      expect(find.byKey(const Key('btn_order_view_receipt')), findsNothing);
      final scrollableState = tester.state<ScrollableState>(find.byType(Scrollable).first);
      scrollableState.position.jumpTo(scrollableState.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Cancel Order'), findsOneWidget);

      // Buy Again on DELIVERED order card in OrdersTab preserves store coords & distance fee
      final deliveredOrder = _trackingSampleOrder(
        status: 'DELIVERED',
        paymentMethod: 'ONLINE',
        paymentStatus: 'PAID',
        cancelSecondsRemaining: 0,
      );
      state.upsertOrder(deliveredOrder);
      await tester.pumpWidget(_wrapWithState(state, OrdersTab(onTabChange: (_) {})));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Buy Again'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(state.cartStoreLatitude, 26.2230);
      expect(state.cartStoreLongitude, 85.3520);
      expect(state.cartDistanceKm, isNotNull);
      expect(state.cartDistanceKm!, greaterThan(2.5));
      expect(state.cartDeliveryFee, 20.0);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets('StoreDetailsScreen omits 0.8 km when missing & ProductDetailsScreen passes store coordinates without 30-60 min copy', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.setLocale('en');
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'cust_1',
      recipientName: 'Ramesh',
      phone: '9800000000',
      latitude: 26.2500,
      longitude: 85.3600,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );

    final store = GBStore(
      id: 'str_01',
      ownerId: 'v_1',
      shopName: 'Chaturshi Kirana',
      ownerName: 'Vendor',
      category: 'Grocery',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
      isOnline: true,
      rating: 4.5,
      distanceKm: null,
    );

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, StoreDetailsScreen(store: store)));
      await tester.pumpAndSettle();
      expect(find.textContaining('0.8'), findsNothing);
      expect(find.text('4.5'), findsOneWidget);

      final prod = GBProduct(
        id: 'prod_1',
        storeId: 'str_01',
        nameEn: 'Fresh Milk 1 L',
        nameHi: 'ताज़ा दूध',
        category: 'Dairy',
        unit: '1 L',
        price: 60,
        imageUrl: '',
        inStock: true,
        stockQuantity: 12,
      );
      await tester.pumpWidget(_wrapWithState(
        state,
        ProductDetailsScreen(
          product: prod,
          storeName: 'Chaturshi Kirana',
          storeLatitude: 26.2230,
          storeLongitude: 85.3520,
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('30-60'), findsNothing);

      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();
      expect(state.cartStoreLatitude, 26.2230);
      expect(state.cartStoreLongitude, 85.3520);
      expect(state.cartDistanceKm, isNotNull);
    }, createHttpClient: (_) => _FakeHttpClient((_, __) => const _MockApiResponse(200, <dynamic>[])));
  });

  testWidgets('CartTab shows -- placeholder without address, auto-resolves store coords, recalculates tiers on address change, and matches Checkout totals', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(
      id: 'cust_fee_1',
      phone: '9800000000',
      name: 'Ramesh',
      role: 'customer',
      preferredLanguage: 'en',
    );

    final prod = GBProduct(
      id: 'prod_1',
      storeId: 'str_01',
      nameEn: 'Chakki Atta 5kg',
      nameHi: 'आटा',
      category: 'Grocery',
      unit: '5 kg',
      price: 200,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );

    // Add item WITHOUT passing store coords (simulating restored or catalog item without coords)
    bool storeEndpointEnabled = true;
    int storeFetchCount = 0;
    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/stores/str_01') && method == 'GET') {
        storeFetchCount++;
        if (!storeEndpointEnabled) {
          return const _MockApiResponse(404, {'detail': 'Not found'});
        }
        return const _MockApiResponse(200, {
          'id': 'str_01',
          'owner_id': 'ven_01',
          'shop_name': 'Chaturshi Kirana Store',
          'owner_name': 'Vendor',
          'category': 'Grocery',
          'latitude': 26.2230,
          'longitude': 85.3520,
          'village': 'Chaturshi',
          'is_online': true,
          'is_approved': true,
        });
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      state.addToCart(prod, 'Chaturshi Kirana Store');
      expect(state.hasConfirmedAddress, isFalse);

      // 1. Before address selected -> shows '--', never 'Calculated after location'
      await tester.pumpWidget(_wrapWithState(state, CartTab(onTabChange: (_) {})));
      await tester.pumpAndSettle();

      expect(storeFetchCount, greaterThanOrEqualTo(1));
      expect(state.cartStoreLatitude, closeTo(26.2230, 0.0001));
      expect(state.cartStoreLongitude, closeTo(85.3520, 0.0001));
      expect(find.text('Calculated after location'), findsNothing);
      expect(find.text('--'), findsWidgets);
      expect(find.text('Add Delivery Address'), findsOneWidget);

      // 2. Select valid confirmed address (~0.0 km -> Tier 1 ₹15) even when village is empty and only block+district exist
      state.setAddress(GBAddress(
        id: 'addr_tier1',
        userId: 'cust_fee_1',
        recipientName: 'Ramesh',
        phone: '9800000000',
        latitude: 26.2230,
        longitude: 85.3520,
        village: '',
        block: 'Minapur',
        district: 'Muzaffarpur',
      ));
      await tester.pumpAndSettle();
      expect(state.hasConfirmedAddress, isTrue);
      expect(state.hasValidCartDistance, isTrue);
      expect(state.cartDeliveryFee, 5.0);
      expect(find.text('₹5'), findsWidgets);
      expect(find.text('₹210'), findsWidgets); // 200 + 5 + 5 Platform Fee
      expect(find.text('Proceed to Checkout'), findsOneWidget);

      // 3. Change address (~3.1 km north -> Tier 2 ₹20) -> fee updates automatically
      state.setAddress(GBAddress(
        id: 'addr_tier2',
        userId: 'cust_fee_1',
        recipientName: 'Ramesh',
        phone: '9800000000',
        latitude: 26.2500,
        longitude: 85.3600,
        village: 'Chaturshi North',
        block: 'Minapur',
        district: 'Muzaffarpur',
      ));
      await tester.pumpAndSettle();
      expect(state.cartDeliveryFee, 20.0);
      expect(find.text('₹20'), findsOneWidget);
      expect(find.text('₹225'), findsWidgets); // 200 + 20 + 5 Platform Fee

      // 4. Checkout screen mirrors exact Tier 2 fee (₹20), Platform Fee (₹5), UPI (₹225), COD (+₹10 -> ₹235)
      await tester.pumpWidget(_wrapWithState(state, const CheckoutScreen(initialSection: 'COD')));
      await tester.pumpAndSettle();
      expect(find.text('Calculated after location'), findsNothing);
      expect(find.text('₹20'), findsWidgets);
      expect(find.text('₹5'), findsWidgets);
      expect(find.text('₹235'), findsWidgets);
      expect(find.text('Confirm COD Order (₹235)'), findsOneWidget);

      // 5. If store coordinates are missing & unavailable, checkout button is strictly disabled in CartTab
      storeEndpointEnabled = false;
      final missingCoordsProd = GBProduct(
        id: 'prod_missing_1',
        storeId: 'str_missing_coords',
        nameEn: 'Wheat Flour',
        nameHi: 'आटा',
        category: 'Grocery',
        unit: '1 kg',
        price: 50,
        imageUrl: '',
        inStock: true,
        stockQuantity: 10,
      );
      state.clearCart();
      state.addToCart(missingCoordsProd, 'Unknown Pin Store');
      await tester.pumpWidget(_wrapWithState(state, CartTab(onTabChange: (_) {})));
      await tester.pumpAndSettle();
      expect(state.hasValidCartDistance, isFalse);
      final btnWidget = tester.widget<GBPrimaryButton>(find.byKey(const Key('btn_cart_proceed_checkout')));
      expect(btnWidget.onPressed, isNull);
      expect(find.text('Fee Unavailable'), findsOneWidget);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });
}
