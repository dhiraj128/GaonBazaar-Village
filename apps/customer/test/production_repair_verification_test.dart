import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:customer/screens/map_picker_screen.dart';
import 'package:customer/screens/order_chat_screen.dart';
import 'package:customer/screens/order_tracking_screen.dart';
import 'package:customer/screens/orders_tab.dart';
import 'package:customer/screens/payment_settings_screen.dart';
import 'package:customer/screens/policies_screen.dart';
import 'package:customer/screens/privacy_security_screen.dart';
import 'package:customer/screens/profile_screen.dart';
import 'package:customer/screens/support_hub_screen.dart';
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
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Error';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  X509Certificate? get certificate => null;

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  List<Cookie> get cookies => const [];

  @override
  Future<Socket> detachSocket() =>
      Future.error(UnsupportedError('detachSocket not implemented in test fake'));

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) =>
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

      await tester.tap(find.byKey(const Key('btn_choose_another_location')));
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

  testWidgets('ProfileScreen displays only Username and Email Address without delivery-address fields', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(
      id: 'usr_p1',
      phone: '9800000000',
      name: 'Anita Devi',
      email: 'anita@example.com',
      primaryVillage: 'Chaturshi',
      primaryPanchayat: 'Chaturshi',
      role: 'customer',
    );

    await tester.pumpWidget(_wrapWithState(state, const ProfileScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Email Address'), findsOneWidget);
    expect(find.byKey(const Key('field_profile_username')), findsOneWidget);
    expect(find.byKey(const Key('field_profile_email')), findsOneWidget);
    expect(find.text('Primary Village & Tola'), findsNothing);
    expect(find.text('Gram Panchayat'), findsNothing);
    expect(find.text('Mobile Number'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PrivacySecurityScreen opens Privacy Center (6 rows) and dedicated PrivacyPolicyScreen without Card claims', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(id: 'usr_ps1', phone: '9800000000', role: 'customer');

    await tester.pumpWidget(_wrapWithState(state, const PrivacySecurityScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Privacy Center'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Request My Data'), findsOneWidget);
    expect(find.text('Consent Management'), findsOneWidget);
    expect(find.text('Grievance Redressal'), findsOneWidget);
    expect(find.text('Deactivate My Account'), findsOneWidget);
    expect(find.text('Delete My Account'), findsOneWidget);
    expect(find.text('OTP-Verified Mobile Session'), findsNothing);
    expect(find.text('Contact Support Chat'), findsNothing);

    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();

    expect(find.text('Apna GaonBazaar — Privacy Policy'), findsOneWidget);
    expect(find.text('1. Information We Collect'), findsOneWidget);
    expect(find.text('3. Payment Security'), findsOneWidget);
    expect(find.textContaining('Card'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SupportHubScreen exposes Contact Support Chat under Help & Support', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(id: 'usr_sup1', phone: '9800000000', role: 'customer');

    await tester.pumpWidget(_wrapWithState(state, const SupportHubScreen()));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('tile_help_contact_support_chat')), findsOneWidget);
    expect(find.text('Contact Support Chat'), findsOneWidget);
  });

  testWidgets('PaymentSettingsScreen inline dropdowns support Bank+Confirm+IFSC save/delete with dialog and UPI save/verify without Cards',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_inline_pay';
    state.currentUser = GBUser(id: 'usr_pay', phone: '9800000000', name: 'Ramesh', role: 'customer');

    final banks = <Map<String, dynamic>>[];
    final upis = <Map<String, dynamic>>[];

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/customer-preferences')) {
        if (method == 'PUT') {
          if (upis.isEmpty) {
            upis.add({
              'id': 'upi_new_1',
              'masked_vpa': 'ra***h@okaxis',
              'label': 'Personal',
              'verified': false,
              'is_default': true,
            });
          } else {
            upis.clear();
          }
        }
        return _MockApiResponse(200, {'preferred_payment_method': 'UPI_GPAY', 'saved_upi_ids': upis});
      }
      if (uri.path.endsWith('/ifsc/SBIN0001234')) {
        return const _MockApiResponse(200, {'valid': true, 'ifsc': 'SBIN0001234', 'bank': 'State Bank of India', 'branch': 'Muzaffarpur'});
      }
      if (uri.path.endsWith('/saved-banks')) {
        if (method == 'POST') {
          banks.add({
            'id': 'bank_new_1',
            'account_holder_name': 'Ramesh Kumar',
            'masked_account': '••••7890',
            'last4': '7890',
            'ifsc_code': 'SBIN0001234',
            'bank_name': 'State Bank of India',
            'account_type': 'SAVINGS',
            'is_default': true,
          });
        }
        return _MockApiResponse(200, {'banks': banks});
      }
      if (uri.path.contains('/saved-banks/') && method == 'DELETE') {
        banks.clear();
        return _MockApiResponse(200, {'banks': banks});
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const PaymentSettingsScreen()));
      await tester.pumpAndSettle();

      // Strictly 2 vertical headers (no Card section)
      expect(find.text('Bank Accounts'), findsOneWidget);
      expect(find.text('UPI IDs'), findsOneWidget);
      expect(find.textContaining('Debit & Credit Cards'), findsNothing);

      // Expand 1. Bank Accounts inline
      await tester.tap(find.byKey(const Key('section_banks_header')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('btn_add_saved_bank')));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const Key('inline_bank_form')), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Account Holder Name'), 'Ramesh Kumar');
      await tester.enterText(find.widgetWithText(TextField, 'Account Number (9-18 digits)'), '1234567890');
      await tester.enterText(find.widgetWithText(TextField, 'Confirm Account Number'), '1234567890');
      await tester.enterText(find.widgetWithText(TextField, 'IFSC Code'), 'SBIN0001234');
      await tester.pumpAndSettle();

      expect(find.textContaining('State Bank of India'), findsOneWidget);
      await tester.tap(find.byKey(const Key('btn_submit_inline_bank')));
      await tester.pumpAndSettle();

      expect(find.text('State Bank of India ••••7890'), findsOneWidget);

      // Delete bank requires confirmation dialog
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('State Bank of India ••••7890'), findsNothing);

      // Expand 2. UPI IDs -> save & verify inline
      await tester.tap(find.byKey(const Key('section_upi_header')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('btn_add_saved_upi')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('inline_upi_form')), findsOneWidget);
      expect(find.byKey(const Key('btn_verify_upi_vpa')), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'UPI ID (VPA)'), 'ramesh@okaxis');
      await tester.tap(find.byKey(const Key('btn_submit_inline_upi')));
      await tester.pumpAndSettle();

      expect(find.text('ra***h@okaxis'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets('Order placedAt UTC ISO string converts to identical local time on OrdersTab and OrderTrackingScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final parsedPlaced = parseApiDateTimeToLocal('2026-12-03T07:36:00Z');
    final expectedHr = parsedPlaced.hour > 12 ? parsedPlaced.hour - 12 : (parsedPlaced.hour == 0 ? 12 : parsedPlaced.hour);
    final expectedAmPm = parsedPlaced.hour >= 12 ? 'PM' : 'AM';
    final expectedTimeToken = '$expectedHr:${parsedPlaced.minute.toString().padLeft(2, '0')} $expectedAmPm';

    final order = GBOrder.fromJson({
      'id': 'ord_tz_check_1',
      'customer_id': 'usr_tz',
      'store_id': 'str_01',
      'store_name': 'Sharda Kirana',
      'delivery_address': 'Chaturshi, Minapur',
      'status': 'PLACED',
      'subtotal': 100.0,
      'delivery_fee': 15.0,
      'platform_fee': 3.0,
      'total_amount': 118.0,
      'payment_method': 'COD',
      'payment_status': 'PENDING',
      'delivery_otp': '9911',
      'placed_at': '2026-12-03T07:36:00',
      'cancel_until': '2026-12-03T07:39:00Z',
      'can_cancel': false,
      'cancel_seconds_remaining': 0,
      'items': [
        {
          'id': 'oi_1',
          'product_id': 'prd_1',
          'name_en': 'Milk',
          'name_hi': 'दूध',
          'unit': '500 ml',
          'unit_price': 50.0,
          'quantity': 2,
          'total_price': 100.0,
        }
      ],
      'timeline': [
        {
          'status': 'PLACED',
          'title': 'Order Placed',
          'timestamp': '2026-12-03T07:36:00+00:00',
        }
      ],
    });

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(id: 'usr_tz', phone: '9800000000', role: 'customer');
    state.authToken = 'tok_tz';
    state.upsertOrder(order);

    await tester.pumpWidget(_wrapWithState(state, OrdersTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.textContaining(expectedTimeToken), findsOneWidget);

    await tester.pumpWidget(_wrapWithState(state, OrderTrackingScreen(order: order)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining(expectedTimeToken), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MapPickerScreen extracts Chaturshi from SubCentre POI and never promotes Minapur block into village',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_map_rural';
    state.currentUser = GBUser(id: 'cust_r', phone: '9800000000', name: 'Ramesh', role: 'customer');

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.contains('/reverse-geocode')) {
        return const _MockApiResponse(200, {
          'display_name': 'SubCentre, Chatursi, NH527C, Minapur, Muzaffarpur, Bihar, 843129, India',
          'formatted_address': 'SubCentre, Chatursi, NH527C, Minapur, Muzaffarpur, Bihar, 843129, India',
          'village': '',
          'block': 'Minapur',
          'district': 'Muzaffarpur',
          'state': 'Bihar',
          'pin_code': '843129',
          'landmark': '',
        });
      }
      return const _MockApiResponse(200, {'is_serviceable': false, 'distance_km': 14.3, 'nearby_store_count': 0});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const MapPickerScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_choose_another_location')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_edit_address_manually')));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextFormField, 'Chaturshi'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets('PoliciesScreen renders FAQ & Terms with 15 accurate FAQs, Browse Help filter, legal docs, and no Affiliate Policy',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');

    await tester.pumpWidget(_wrapWithState(state, const PoliciesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('FAQ & Terms'), findsOneWidget);
    expect(find.text('Browse Help'), findsOneWidget);
    expect(find.text('15/15'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, -1400));
    await tester.pumpAndSettle();

    expect(find.text('Terms of Use'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Applicable Marketplace Policies'), findsOneWidget);
    expect(find.text('Third-Party Licenses'), findsOneWidget);
    expect(find.textContaining('Affiliate'), findsNothing);

    // Search filters cleanly in Hindi too
    state.setLocale('hi');
    await tester.pumpAndSettle();
    expect(find.text('सवाल-जवाब व शर्तें'), findsOneWidget);
    expect(find.text('शर्तें, नीतियां और लाइसेंस'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Privacy Center workflows execute Request My Data, Consent Management, Grievance Redressal, and Deactivate',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_priv';
    state.currentUser = GBUser(id: 'usr_priv', phone: '9800000000', name: 'Anita', role: 'customer');

    bool promoConsent = false;
    final grievances = <Map<String, dynamic>>[];

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/privacy/data-export')) {
        return const _MockApiResponse(200, {
          'request_id': 'EXP-20261203-AA11BB',
          'status': 'READY',
          'requested_at': '2026-12-03T10:00:00Z',
          'profile': {'name': 'Anita', 'phone': '9800000000', 'preferred_language': 'en'},
          'addresses': [],
          'payment_references': {'saved_upi_ids': [], 'saved_bank_accounts': []},
          'orders_summary': {'total_orders': 1},
          'grievances_count': 0,
        });
      }
      if (uri.path.endsWith('/privacy/consents')) {
        if (method == 'PUT') promoConsent = true;
        return _MockApiResponse(200, {
          'optional_consents': {
            'promotional_updates': promoConsent,
            'personalized_suggestions': true,
            'analytics_diagnostics': false,
          },
          'mandatory_processing': [
            {
              'key': 'order_fulfillment_and_delivery',
              'title_en': 'Order Fulfillment & GPS Delivery Verification',
              'description_en': 'Required for 8 km delivery.',
              'required': true,
              'editable': false,
            }
          ],
        });
      }
      if (uri.path.endsWith('/privacy/grievances')) {
        if (method == 'POST') {
          grievances.insert(0, {
            'id': 'grv_1',
            'reference_number': 'GRV-20261203-112233',
            'category': 'PRIVACY_CONCERN',
            'subject': 'Verify stored data',
            'description': 'Please confirm data export audit log entry.',
            'status': 'SUBMITTED',
          });
          return _MockApiResponse(201, {'grievance': grievances.first});
        }
        return _MockApiResponse(200, {
          'grievance_officer': {'email': 'contact@apnagaonbazaar.in'},
          'grievances': grievances,
        });
      }
      if (uri.path.endsWith('/privacy/deactivate')) {
        return const _MockApiResponse(200, {'status': 'DEACTIVATED'});
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const PrivacySecurityScreen()));
      await tester.pumpAndSettle();

      // 1. Open Request My Data
      await tester.tap(find.text('Request My Data'));
      await tester.pumpAndSettle();
      expect(find.textContaining('EXP-20261203-AA11BB'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Open Consent Management
      await tester.tap(find.text('Consent Management'));
      await tester.pumpAndSettle();
      expect(find.text('Promotional Offers & Updates'), findsOneWidget);
      expect(find.text('Required'), findsOneWidget);
      await tester.tap(find.text('Save Consent Preferences'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 3. Open Grievance Redressal
      await tester.tap(find.text('Grievance Redressal'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Subject'), 'Verify stored data');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Description'),
        'Please confirm data export audit log entry.',
      );
      await tester.tap(find.text('Submit Grievance'));
      await tester.pumpAndSettle();
      expect(find.textContaining('GRV-20261203-112233'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 4. Open Deactivate My Account dialog
      await tester.tap(find.text('Deactivate My Account'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Temporary Deactivation'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });
}
