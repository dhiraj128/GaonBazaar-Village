import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:customer/screens/account_tab.dart';
import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/payment_settings_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:customer/widgets/payment_logos.dart';

class _StubResp {
  final int status;
  final Map<String, dynamic> json;
  const _StubResp(this.status, this.json);
}

class _StubHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  ContentType? contentType = ContentType.json;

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
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  @override
  final HttpHeaders headers = _StubHeaders()
    ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');

  _StubHttpResponse(this.statusCode, Map<String, dynamic> body)
      : _bytes = utf8.encode(jsonEncode(body));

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
  String get reasonPhrase => 'OK';
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.fromIterable([_bytes]).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubHttpRequest implements HttpClientRequest {
  @override
  final Uri uri;
  @override
  final String method;
  @override
  final HttpHeaders headers = _StubHeaders();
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

  _StubHttpRequest(this.uri, this.method, this.resp);
  final _StubResp resp;

  @override
  void add(List<int> data) {}
  @override
  void write(Object? object) {}
  @override
  Future addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }
  @override
  Future<HttpClientResponse> close() async => _StubHttpResponse(resp.status, resp.json);
  @override
  Future<HttpClientResponse> get done async => close();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubHttpClient implements HttpClient {
  final _StubResp Function(Uri uri, String method) onReq;
  _StubHttpClient(this.onReq);

  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _StubHttpRequest(url, method, onReq(url, method));
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _wrapApp(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: MaterialApp(
      locale: Locale(state.currentLocale),
      supportedLocales: const [Locale('en'), Locale('hi')],
      localizationsDelegates: const [
        GBLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData.light(useMaterial3: true),
      home: child,
    ),
  );
}

void main() {
  testWidgets('AccountTab hides Saved Cards when tokenization inactive and opens Saved Cards only when active', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_cards_only';
    state.currentUser = GBUser(id: 'u_cb', phone: '9800000001', name: 'Asha', role: 'customer');
    state.paymentCapabilities = const GBPaymentCapabilities(
      onlineEnabled: true,
      savedCardsEnabled: false,
    );

    await tester.pumpWidget(_wrapApp(state, AccountTab(onTabChange: (_) {})));
    await tester.pumpAndSettle();

    // Always visible in Profile (shows Saved Cards ONLY; never UPI/NetBanking/Preferred Banks)
    expect(find.text('Payment Settings'), findsOneWidget);
    expect(find.text('Saved Cards'), findsOneWidget);
    expect(find.text('Manage UPI'), findsNothing);
    expect(find.text('Preferred Banks'), findsNothing);

    // Also visible and opens Saved Cards when COFT is activated
    state.paymentCapabilities = const GBPaymentCapabilities(
      onlineEnabled: true,
      savedCardsEnabled: true,
    );
    await tester.pumpWidget(_wrapApp(state, AccountTab(onTabChange: (_) {})));
    await tester.pumpAndSettle();
    expect(find.text('Payment Settings'), findsOneWidget);
    expect(find.text('Saved Cards'), findsOneWidget);

    final cardsList = [
      {
        'id': 'card_1',
        'token_id': 'tok_visa_1',
        'network': 'Visa',
        'card_type': 'debit',
        'issuer': 'HDFC Bank',
        'last4': '4242',
        'expiry_month': '09',
        'expiry_year': '2029',
      }
    ];

    _StubResp handler(Uri uri, String method) {
      if (uri.path.endsWith('/payments/capabilities')) {
        return const _StubResp(200, {
          'online_enabled': true,
          'cod_enabled': true,
          'cards_enabled': true,
          'netbanking_enabled': true,
          'emi_enabled': true,
          'saved_cards_enabled': true,
          'saved_cards_status': 'ACTIVE',
          'supported_methods': ['UPI_GPAY', 'CARD', 'NETBANKING', 'EMI', 'COD'],
          'netbanking_banks': [],
        });
      }
      if (uri.path.endsWith('/saved-cards') && method == 'GET') {
        return _StubResp(200, {'saved_cards_enabled': true, 'cards': cardsList});
      }
      if (uri.path.endsWith('/saved-cards/tok_visa_1') && method == 'DELETE') {
        cardsList.clear();
        return const _StubResp(200, {'status': 'DELETED'});
      }
      return const _StubResp(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapApp(state, const PaymentSettingsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Manage UPI'), findsNothing);
      expect(find.text('Preferred Banks'), findsNothing);
      expect(find.text('Default Checkout Preference'), findsNothing);
      expect(find.text('Visa •••• 4242'), findsOneWidget);
      expect(find.textContaining('HDFC Bank'), findsOneWidget);
      expect(find.byKey(const Key('btn_add_tokenized_card')), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_delete_card_tok_visa_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Visa •••• 4242'), findsNothing);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _StubHttpClient(handler));
  });

  testWidgets('Checkout displays 1.UPI (no QR) -> 2.Card -> 3.Net Banking (official codes + searchable) -> 4.EMI -> 5.COD cleanly in order', (tester) async {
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
        return <String, String>{'com.google.android.apps.nbu.paisa.user': 'Google Pay'};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(upiHelperChannel, (call) async {
      if (call.method == 'hasAnyUpiApp') return true;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(customUiChannel, null);
      messenger.setMockMethodCallHandler(upiHelperChannel, null);
    });

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_chk_order';
    state.currentUser = GBUser(id: 'u_ord', phone: '9800000002', name: 'Mohan', role: 'customer');
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'u_ord',
      recipientName: 'Mohan',
      phone: '9800000002',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );
    state.addToCart(
      GBProduct(
        id: 'p_1',
        storeId: 's_1',
        nameEn: 'Smart Watch',
        nameHi: 'स्मार्ट वॉच',
        category: 'Electronics',
        unit: '1 unit',
        price: 3499,
        imageUrl: '',
      ),
      'Gaon Tech',
      storeLatitude: 26.2230,
      storeLongitude: 85.3520,
    );

    _StubResp handler(Uri uri, String method) {
      if (uri.path.endsWith('/payments/capabilities')) {
        return const _StubResp(200, {
          'online_enabled': true,
          'cod_enabled': true,
          'cards_enabled': true,
          'netbanking_enabled': true,
          'emi_enabled': true,
          'credit_card_emi_enabled': true,
          'debit_card_emi_enabled': false,
          'saved_cards_enabled': false,
          'supported_methods': ['UPI_GPAY', 'CARD', 'NETBANKING', 'EMI', 'COD'],
          'netbanking_banks': [
            {'code': 'SBIN', 'name': 'State Bank of India (SBI)'},
            {'code': 'BARB_R', 'name': 'Bank of Baroda'},
            {'code': 'PUNB_R', 'name': 'Punjab National Bank (PNB)'},
            {'code': 'FDRL', 'name': 'Federal Bank'},
          ],
        });
      }
      return const _StubResp(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapApp(state, const CheckoutScreen()));
      await tester.pumpAndSettle();

      expect(find.text('1. UPI'), findsOneWidget);
      expect(find.text('2. Credit / Debit Card'), findsOneWidget);
      expect(find.text('3. Net Banking'), findsOneWidget);
      expect(find.text('4. EMI'), findsOneWidget);
      expect(find.text('5. Cash on Delivery (COD)'), findsOneWidget);
      expect(find.textContaining('Any UPI ID / QR'), findsNothing);

      final y1 = tester.getTopLeft(find.byKey(const Key('accordion_upi'))).dy;
      final y2 = tester.getTopLeft(find.byKey(const Key('accordion_card'))).dy;
      final y3 = tester.getTopLeft(find.byKey(const Key('accordion_netbanking'))).dy;
      final y4 = tester.getTopLeft(find.byKey(const Key('accordion_emi'))).dy;
      final y5 = tester.getTopLeft(find.byKey(const Key('accordion_cod'))).dy;
      expect(y1 < y2 && y2 < y3 && y3 < y4 && y4 < y5, isTrue);

      await tester.ensureVisible(find.byKey(const Key('accordion_netbanking')));
      await tester.tap(find.byKey(const Key('accordion_netbanking')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('input_checkout_search_bank')), 'Punjab');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nb_bank_option_PUNB_R')), findsOneWidget);
      await tester.tap(find.byKey(const Key('nb_bank_option_PUNB_R')));
      await tester.pumpAndSettle();
      expect(find.text('Punjab National Bank (PNB)'), findsWidgets);

      // Main UPI header keeps official UPI logo permanently and policy links are concise
      final upiHeaderLogo = tester.widget<UpiBrandLogo>(
        find.descendant(
          of: find.byKey(const Key('accordion_upi')),
          matching: find.byType(UpiBrandLogo),
        ).first,
      );
      expect(upiHeaderLogo.optionKey, 'UPI');
      await tester.drag(find.byKey(const Key('accordion_upi')), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('120s Cancel Policy'), findsOneWidget);
      expect(find.text('Return Rules'), findsOneWidget);
      expect(find.text('Payment Terms'), findsOneWidget);
      expect(find.text('View Cancellation (120s), Category Return & Payment Policies'), findsNothing);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _StubHttpClient(handler));
  });
}
