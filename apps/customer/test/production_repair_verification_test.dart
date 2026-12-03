import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:customer/screens/map_picker_screen.dart';
import 'package:customer/screens/order_chat_screen.dart';
import 'package:customer/screens/order_tracking_screen.dart';
import 'package:customer/screens/orders_tab.dart';
import 'package:customer/state/app_state.dart';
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
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  String? value(String name) => null;
}

class _FakeHttpClientResponse extends Fake implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  _FakeHttpClientResponse(this.statusCode, this._bytes);

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  int get contentLength => _bytes.length;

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
  final Uri _uri;
  final String _method;
  final _RequestHandler _handler;
  final _headers = _FakeHttpHeaders();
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
  HttpHeaders get headers => _headers;

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async {
    final res = _handler(_uri, _method);
    final bytes = utf8.encode(jsonEncode(res.body));
    return _FakeHttpClientResponse(res.statusCode, Uint8List.fromList(bytes));
  }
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

GBOrder _sampleOrder({
  required String id,
  required String status,
  required String paymentMethod,
  required String paymentStatus,
  String? runnerId,
  String? runnerName,
  String? runnerPhone,
}) {
  return GBOrder(
    id: id,
    customerId: 'cust_1',
    storeId: 'str_01',
    storeName: 'Kisan Kirana Store',
    deliveryAddress: 'Chaturshi, Minapur, Muzaffarpur',
    status: status,
    subtotal: 200.0,
    deliveryFee: 25.0,
    platformFee: 3.0,
    codFee: paymentMethod == 'COD' ? 10.0 : 0.0,
    totalAmount: paymentMethod == 'COD' ? 238.0 : 228.0,
    paymentMethod: paymentMethod,
    paymentStatus: paymentStatus,
    deliveryOtp: '4821',
    runnerId: runnerId,
    runnerName: runnerName,
    runnerPhone: runnerPhone,
    placedAt: DateTime(2026, 12, 3, 10, 30),
    cancelUntil: DateTime(2026, 12, 3, 10, 33),
    canCancel: false,
    cancelSecondsRemaining: 0,
    items: [
      GBOrderItem(
        id: 'itm_1',
        productId: 'prd_1',
        nameEn: 'Fresh Tomato',
        nameHi: 'ताज़ा टमाटर',
        unit: '1 kg',
        unitPrice: 40.0,
        quantity: 2,
        totalPrice: 80.0,
      ),
    ],
    timeline: [
      GBOrderTimelineItem(
        status: 'PLACED',
        title: 'Order Placed',
        timestamp: DateTime(2026, 12, 3, 10, 30),
      ),
      GBOrderTimelineItem(
        status: 'CONFIRMED',
        title: 'Payment Confirmed',
        timestamp: DateTime(2026, 12, 3, 10, 30),
      ),
      if (status != 'PLACED' && status != 'CONFIRMED')
        GBOrderTimelineItem(
          status: 'ACCEPTED',
          title: 'Store Accepted',
          timestamp: DateTime(2026, 12, 3, 10, 32),
        ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Part 1: CustomerAppState & OrdersTab never expose unpaid/failed ONLINE orders', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_ord';

    final unpaidOnline = _sampleOrder(
      id: 'ord_unpaid_1',
      status: 'PLACED',
      paymentMethod: 'ONLINE',
      paymentStatus: 'FAILED',
    );
    final codConfirmed = _sampleOrder(
      id: 'ord_cod_1',
      status: 'PLACED',
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
    );

    // State upsertOrder rejects unpaid online attempt, admits confirmed COD order
    state.upsertOrder(unpaidOnline);
    expect(state.myOrders, isEmpty);
    state.upsertOrder(codConfirmed);
    expect(state.myOrders.length, 1);

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/orders')) {
        return const _MockApiResponse(200, [
          {
            'id': 'ord_unpaid_1',
            'customer_id': 'cust_1',
            'store_id': 'str_01',
            'store_name': 'Ghost Failed Order Store',
            'delivery_address': 'Minapur',
            'status': 'PLACED',
            'subtotal': 100.0,
            'delivery_fee': 15.0,
            'platform_fee': 3.0,
            'cod_fee': 0.0,
            'total_amount': 118.0,
            'payment_method': 'ONLINE',
            'payment_status': 'FAILED',
            'delivery_otp': '0000',
            'placed_at': '2026-12-03T10:00:00Z',
            'cancel_until': '2026-12-03T10:03:00Z',
            'can_cancel': false,
            'cancel_seconds_remaining': 0,
            'items': [],
            'timeline': [],
          },
          {
            'id': 'ord_cod_1',
            'customer_id': 'cust_1',
            'store_id': 'str_01',
            'store_name': 'Kisan Kirana Store',
            'delivery_address': 'Minapur',
            'status': 'PLACED',
            'subtotal': 200.0,
            'delivery_fee': 25.0,
            'platform_fee': 3.0,
            'cod_fee': 10.0,
            'total_amount': 238.0,
            'payment_method': 'COD',
            'payment_status': 'PENDING',
            'delivery_otp': '4821',
            'placed_at': '2026-12-03T10:30:00Z',
            'cancel_until': '2026-12-03T10:33:00Z',
            'can_cancel': false,
            'cancel_seconds_remaining': 0,
            'items': [],
            'timeline': [],
          },
        ]);
      }
      if (uri.path.endsWith('/pending-verifications')) {
        return const _MockApiResponse(200, {'pending_orders': [], 'reconciled_paid_order_ids': []});
      }
      return const _MockApiResponse(200, []);
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, OrdersTab(onTabChange: (_) {})));
      await tester.pumpAndSettle();

      expect(find.text('Ghost Failed Order Store'), findsNothing);
      expect(find.text('Kisan Kirana Store'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets(
      'Parts 5, 6 & 7: OrderTrackingScreen enforces 7-stage timeline (no Payment Confirmed), section sequence, divided Chat|Call, standalone Share Live Location, and vertical View Receipt / Buy Again',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_track';

    final order = _sampleOrder(
      id: 'ord_track_777',
      status: 'ACCEPTED',
      paymentMethod: 'ONLINE',
      paymentStatus: 'PAID',
      runnerId: 'run_1',
      runnerName: 'Santosh Kumar',
      runnerPhone: '9800000003',
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/orders/ord_track_777')) {
        return const _MockApiResponse(404, {'detail': 'skip poll'});
      }
      return const _MockApiResponse(200, {});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, OrderTrackingScreen(order: order)));
      await tester.pumpAndSettle();

      // 1. No removed controls or removed timeline stage
      expect(find.text('Payment Confirmed'), findsNothing);
      expect(find.text('Call Store'), findsNothing);
      expect(find.textContaining('Need Help'), findsNothing);
      expect(find.text('Chat & Share GPS Pin'), findsNothing);
      expect(find.text('Share Map Link'), findsNothing);

      // 2. Strict 7 Timeline stages present in English
      expect(find.text('Live Order Timeline'), findsOneWidget);
      expect(find.text('Order Placed'), findsOneWidget);
      expect(find.text('Store Accepted'), findsOneWidget);
      expect(find.text('Package Ready'), findsOneWidget);
      expect(find.text('Runner Assigned'), findsOneWidget);
      expect(find.text('Picked Up by Runner'), findsOneWidget);
      expect(find.text('Out for Delivery'), findsOneWidget);
      expect(find.text('Delivered'), findsOneWidget);

      // 3. Strict vertical layout ordering: Delivery PIN -> Contact Runner -> Share Live Location
      final pinSec = find.byKey(const Key('section_delivery_verification_pin'));
      final contactSec = find.byKey(const Key('section_contact_runner'));
      final liveLocSec = find.byKey(const Key('section_share_live_location'));
      expect(pinSec, findsOneWidget);
      expect(contactSec, findsOneWidget);
      expect(liveLocSec, findsOneWidget);

      expect(tester.getRect(pinSec).bottom, lessThan(tester.getRect(contactSec).top));
      expect(tester.getRect(contactSec).bottom, lessThan(tester.getRect(liveLocSec).top));

      // Inside Contact Runner ONLY: two horizontally divided Chat | Call tabs
      final chatTab = find.byKey(const Key('tab_contact_runner_chat'));
      final callTab = find.byKey(const Key('tab_contact_runner_call'));
      expect(chatTab, findsOneWidget);
      expect(callTab, findsOneWidget);
      expect(tester.getRect(chatTab).right, lessThanOrEqualTo(tester.getRect(callTab).left + 2.0));

      // Bottom actions: View Receipt and Buy Again stacked vertically full-width
      final receiptBtn = find.byKey(const Key('btn_order_view_receipt'));
      final buyAgainBtn = find.byKey(const Key('btn_order_buy_again'));
      await tester.dragUntilVisible(
        buyAgainBtn,
        find.byType(ListView).first,
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();

      final receiptRect = tester.getRect(receiptBtn);
      final buyAgainRect = tester.getRect(buyAgainBtn);
      expect(receiptRect.bottom, lessThan(buyAgainRect.top));
      expect((receiptRect.left - buyAgainRect.left).abs(), lessThan(4.0));
      expect((receiptRect.width - buyAgainRect.width).abs(), lessThan(4.0));

      // Switch to Hindi and confirm localized labels render without error
      state.setLocale('hi');
      await tester.pumpAndSettle();
      expect(find.text('रसीद देखें'), findsOneWidget);
      expect(find.text('पुनः ऑर्डर करें'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets('Part 6: OrderChatScreen has NO Call button and uses clean Share Live Location control',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = GBApiClient();

    _MockApiResponse handler(Uri uri, String method) => const _MockApiResponse(200, []);

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('hi')],
          localizationsDelegates: const [
            GBLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: OrderChatScreen(
            apiClient: client,
            orderId: 'ord_chat_1',
            currentRole: 'customer',
            partnerName: 'Santosh Kumar',
            partnerPhone: '9800000003',
            allowLocationSharing: true,
            isOrderActive: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.phone_in_talk), findsNothing);
      expect(find.byIcon(Icons.phone), findsNothing);
      expect(find.text('Attach GPS Pin'), findsNothing);
      expect(find.text('GPS Speed'), findsNothing);
      expect(find.text('Share Live Location'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets('Parts 9 & 10: MapPickerScreen Step 1 enforces 16-item single-column vertical layout without raw GPS coordinates',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_map';
    state.currentUser = GBUser(
      id: 'cust_map',
      phone: '9905361711',
      name: 'Ramesh',
      role: 'customer',
      preferredLanguage: 'en',
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.contains('/reverse-geocode')) {
        return const _MockApiResponse(200, {
          'display_name': 'Chaturshi, Minapur, Muzaffarpur, Bihar - 843128',
          'formatted_address': 'Chaturshi, Minapur, Muzaffarpur, Bihar, 843128',
          'village': 'Chaturshi',
          'block': 'Minapur',
          'district': 'Muzaffarpur',
          'state': 'Bihar',
          'pin_code': '843128',
          'landmark': '',
        });
      }
      return const _MockApiResponse(200, {'is_serviceable': true, 'distance_km': 2.0, 'nearby_store_count': 1});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const MapPickerScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_edit_address_manually')));
      await tester.pumpAndSettle();

      // Raw GPS coordinate decimals must NOT be displayed in Step 1 Selected Delivery Location card
      expect(find.text('26.2230, 85.3520'), findsNothing);
      expect(find.byKey(const Key('card_step1_selected_location')), findsOneWidget);
      expect(find.byKey(const Key('btn_step1_change_location')), findsOneWidget);

      final panchayat = find.text('Gram Panchayat');
      final postOffice = find.text('Post Office');
      final block = find.text('Block');
      final district = find.text('District');
      final stateField = find.text('State');
      final pinField = find.text('PIN Code');
      final saveBtn = find.byKey(const Key('btn_save_address'));

      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();

      expect(tester.getRect(panchayat).bottom, lessThan(tester.getRect(postOffice).top));
      expect(tester.getRect(postOffice).bottom, lessThan(tester.getRect(block).top));
      expect(tester.getRect(block).bottom, lessThan(tester.getRect(district).top));
      expect(tester.getRect(district).bottom, lessThan(tester.getRect(stateField).top));
      expect(tester.getRect(stateField).bottom, lessThan(tester.getRect(pinField).top));
      expect(tester.getRect(pinField).bottom, lessThan(tester.getRect(saveBtn).top));
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });
}
