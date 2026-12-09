import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/home_tab.dart';
import 'package:customer/screens/product_details_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:design_system/design_system.dart';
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

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _map[name.toLowerCase()] = [value.toString()];

  @override
  void forEach(void Function(String name, List<String> values) action) => _map.forEach(action);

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
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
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
  }) =>
      Stream<List<int>>.fromIterable([_bytes]).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  final Uri uri;
  @override
  final String method;
  final _MockApiResponse Function(Uri, String) handler;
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

  late final Future<HttpClientResponse> _doneFuture = _buildResponse();

  _FakeHttpClientRequest(this.uri, this.method, this.handler);

  Future<HttpClientResponse> _buildResponse() async {
    final res = handler(uri, method);
    final payload = res.body is String ? res.body as String : jsonEncode(res.body);
    return _FakeHttpClientResponse(res.statusCode, utf8.encode(payload));
  }

  @override
  void add(List<int> data) {}
  @override
  void write(Object? obj) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async => await stream.drain<void>();
  @override
  Future<HttpClientResponse> close() => _doneFuture;
  @override
  Future<HttpClientResponse> get done => _doneFuture;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClient implements HttpClient {
  final _MockApiResponse Function(Uri, String) handler;
  _FakeHttpClient(this.handler);

  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _FakeHttpClientRequest(url, method.toUpperCase(), handler);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _wrapCustomer(CustomerAppState state, Widget child, {String locale = 'en'}) {
  return AppStateProvider(
    notifier: state,
    child: MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('hi'), Locale('en')],
      localizationsDelegates: const [
        GBLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: GBTheme.lightTheme,
      home: child,
    ),
  );
}

void main() {
  testWidgets('HomeTab displays expanded multi-category departments without overflow', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.setLocale('en');
    state.categories = const [
      GBCategory(id: 'Food', nameEn: 'Food & Restaurants', nameHi: 'ताज़ा भोजन व रेस्टोरेंट', iconKey: 'restaurant', sortOrder: 15),
      GBCategory(id: 'Fashion', nameEn: 'Fashion & Apparel', nameHi: 'फैशन व कपड़े', iconKey: 'checkroom', sortOrder: 60),
      GBCategory(id: 'Footwear', nameEn: 'Footwear & Sandals', nameHi: 'जूते व चप्पल', iconKey: 'hiking', sortOrder: 70),
      GBCategory(id: 'Mobiles', nameEn: 'Mobiles & Tablets', nameHi: 'मोबाइल व टैबलेट', iconKey: 'smartphone', sortOrder: 80),
      GBCategory(id: 'Laptops', nameEn: 'Laptops & Computers', nameHi: 'लैपटॉप व कंप्यूटर', iconKey: 'laptop', sortOrder: 90),
      GBCategory(id: 'HomeAppliances', nameEn: 'Home Appliances', nameHi: 'घरेलू उपकरण', iconKey: 'kitchen', sortOrder: 110),
      GBCategory(id: 'Beauty', nameEn: 'Beauty & Personal Care', nameHi: 'ब्यूटी व देखभाल', iconKey: 'spa', sortOrder: 120),
    ];

    await tester.pumpWidget(_wrapCustomer(state, HomeTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('All'), findsOneWidget);
    final categoryScrollable = find.descendant(
      of: find.byKey(const ValueKey('home_category_strip')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Food & Restaurants'),
      160,
      scrollable: categoryScrollable,
    );
    expect(find.text('Food & Restaurants'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Fashion & Footwear'),
      160,
      scrollable: categoryScrollable,
    );
    expect(find.text('Fashion & Footwear'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProductDetailsScreen requires variant pick for Fashion, shows Size Chart & Food Add-ons, and adds to cart',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = CustomerAppState();
    state.setLocale('en');
    state.paymentCapabilities = const GBPaymentCapabilities(
      cardsEnabled: true,
      netbankingEnabled: true,
      emiEnabled: true,
      savedCardsEnabled: false,
    );

    final kurta = GBProduct(
      id: 'prod_kurta_1',
      storeId: 'str_01',
      nameEn: 'Handloom Cotton Kurta',
      nameHi: 'खादी कॉटन कुर्ता',
      category: 'Fashion',
      unit: '1 piece',
      price: 3250,
      mrp: 3600,
      imageUrl: '',
      inStock: true,
      stockQuantity: 3,
      specifications: const {'fabric': '100% Khadi Cotton', 'fit': 'Regular'},
      warrantyInfo: '14 Days Fabric Assurance',
      variants: const [
        GBProductVariant(
          id: 'var_m_red',
          label: 'M / Red',
          size: 'M',
          colour: 'Red',
          vendorPrice: 3100,
          customerPrice: 3250,
          itemMargin: 150,
          stockQuantity: 2,
          inStock: true,
        ),
        GBProductVariant(
          id: 'var_l_blue',
          label: 'L / Blue',
          size: 'L',
          colour: 'Blue',
          vendorPrice: 3300,
          customerPrice: 3450,
          itemMargin: 150,
          stockQuantity: 1,
          inStock: true,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrapCustomer(state, ProductDetailsScreen(product: kurta, storeName: 'Grameen Vastra Kendra')),
    );
    await tester.pumpAndSettle();

    // Variant required CTA blocks add-to-cart until picked
    expect(find.byKey(const Key('btn_select_variant_required')), findsOneWidget);
    expect(find.textContaining('EMI Available:'), findsOneWidget);
    expect(find.text('Size Chart'), findsOneWidget);

    // Open Size Chart bottom sheet cleanly
    await tester.tap(find.text('Size Chart'));
    await tester.pumpAndSettle();
    expect(find.text('Apparel Size Chart (Inches)'), findsOneWidget);
    Navigator.of(tester.element(find.text('Apparel Size Chart (Inches)'))).pop();
    await tester.pumpAndSettle();

    // Select M / Red variant -> unlocks Add button & adds variant to cart
    await tester.ensureVisible(find.text('M / Red • ₹3250'));
    await tester.tap(find.text('M / Red • ₹3250'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('btn_select_variant_required')), findsNothing);
    expect(find.byType(GBAddToCartButton), findsOneWidget);

    await tester.tap(find.byType(GBAddToCartButton));
    await tester.pumpAndSettle();
    expect(state.cartItems.length, 1);
    expect(state.cartItems.first.selectedVariant?.id, 'var_m_red');
    expect(tester.takeException(), isNull);
  });

  testWidgets('CheckoutScreen shows UPI, Cards, Net Banking, EMI (gated) & COD with +₹10 fee on COD only',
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

    final state = CustomerAppState();
    state.setLocale('en');
    state.paymentCapabilities = const GBPaymentCapabilities(
      cardsEnabled: true,
      netbankingEnabled: true,
      emiEnabled: true,
      cardlessEmiEnabled: false,
      savedCardsEnabled: false,
      netbankingBanks: [
        {'code': 'SBIN', 'name': 'State Bank of India'},
        {'code': 'HDFC', 'name': 'HDFC Bank'},
      ],
    );
    state.currentUser = GBUser(
      id: 'cust_mkt_1',
      phone: '9800000000',
      name: 'Asha Devi',
      role: 'customer',
      preferredLanguage: 'en',
    );
    state.selectedAddress = GBAddress(
      id: 'addr_mkt_1',
      userId: 'cust_mkt_1',
      recipientName: 'Asha Devi',
      phone: '9800000000',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );
    state.addToCart(
      GBProduct(
        id: 'prod_phone_1',
        storeId: 'str_01',
        nameEn: 'Rural Smartphone 4G',
        nameHi: 'ग्रामीण स्मार्टफोन',
        category: 'Mobiles',
        unit: '1 unit',
        price: 4999,
        imageUrl: '',
      ),
      'Bazaar Electronics',
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/payments/capabilities') && method == 'GET') {
        return const _MockApiResponse(200, {
          'online_enabled': true,
          'cod_enabled': true,
          'mode': 'live',
          'upi_intent_enabled': true,
          'cards_enabled': true,
          'debit_card_enabled': true,
          'credit_card_enabled': true,
          'netbanking_enabled': true,
          'emi_enabled': true,
          'cardless_emi_enabled': false,
          'saved_cards_enabled': false,
          'saved_cards_status': 'PENDING_PROVIDER_ACTIVATION',
          'supported_methods': ['UPI_GPAY', 'CARD', 'NETBANKING', 'EMI', 'COD'],
          'netbanking_banks': [
            {'code': 'SBIN', 'name': 'State Bank of India'},
            {'code': 'HDFC', 'name': 'HDFC Bank'},
          ],
        });
      }
      if (uri.path.endsWith('/stores/str_01') && method == 'GET') {
        return const _MockApiResponse(200, {
          'id': 'str_01',
          'owner_id': 'ven_01',
          'shop_name': 'Bazaar Electronics',
          'owner_name': 'Ramesh',
          'category': 'Mobiles',
          'latitude': 26.2230,
          'longitude': 85.3520,
          'village': 'Minapur',
          'is_online': true,
          'is_approved': true,
        });
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapCustomer(state, const CheckoutScreen()));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('accordion_upi')), findsOneWidget);
      expect(find.byKey(const Key('accordion_card')), findsOneWidget);
      expect(find.byKey(const Key('accordion_netbanking')), findsOneWidget);
      expect(find.byKey(const Key('accordion_emi')), findsOneWidget);
      expect(find.byKey(const Key('accordion_cod')), findsOneWidget);

      // RBI COFT gating: zero raw PAN/CVV/PIN inputs or saved card pickers
      expect(find.text('Add New Card'), findsNothing);
      expect(find.text('Select Saved Card'), findsNothing);

      // Expand Card & Net Banking & EMI cleanly
      await tester.ensureVisible(find.byKey(const Key('accordion_card')));
      await tester.tap(find.byKey(const Key('accordion_card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_checkout_card_pay')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('accordion_netbanking')));
      await tester.tap(find.byKey(const Key('accordion_netbanking')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_checkout_netbanking_pay')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('accordion_emi')));
      await tester.tap(find.byKey(const Key('accordion_emi')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_checkout_emi_pay')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('accordion_cod')));
      await tester.tap(find.byKey(const Key('accordion_cod')));
      await tester.pumpAndSettle();
      expect(find.text('+₹10'), findsWidgets);
      expect(find.byKey(const Key('btn_checkout_cod_confirm')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });
}
