import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:customer/screens/ai_assistant_tab.dart';
import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/map_picker_screen.dart';
import 'package:customer/screens/payment_settings_screen.dart';
import 'package:customer/services/voice_service.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Part 1: MapPickerScreen arranges location options vertically and exposes Road/Street manual field',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.currentUser = GBUser(
      id: 'cust_loc_1',
      phone: '9905361711',
      name: 'Ramesh',
      role: 'customer',
      preferredLanguage: 'en',
    );
    state.authToken = 'tok_loc';

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.contains('/reverse-geocode')) {
        return const _MockApiResponse(200, {
          'display_name': 'Minapur, Muzaffarpur, Bihar, 843128',
          'formatted_address': 'Minapur, Muzaffarpur, Bihar, 843128',
          'village': 'Minapur',
          'street': 'Station Road',
          'district': 'Muzaffarpur',
          'state': 'Bihar',
          'pin_code': '843128',
          'landmark': 'Shiv Mandir Chowk',
        });
      }
      if (uri.path.contains('/serviceability/check')) {
        return const _MockApiResponse(200, {
          'is_serviceable': false,
          'distance_km': 12.4,
          'nearby_store_count': 0,
          'message': 'Outside 8 km store zone',
        });
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const MapPickerScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Add New Address'), findsOneWidget);
      final chooseBtn = find.byKey(const Key('btn_choose_another_location'));
      final currentBtn = find.byKey(const Key('btn_use_current_location'));
      final editManualBtn = find.byKey(const Key('btn_edit_address_manually'));
      final confirmBtn = find.byKey(const Key('btn_confirm_save_address'));

      expect(chooseBtn, findsOneWidget);
      expect(currentBtn, findsOneWidget);
      expect(editManualBtn, findsOneWidget);
      expect(confirmBtn, findsOneWidget);
      expect(find.text('Selected Delivery Location'), findsOneWidget);

      // Strictly vertical stacking: "Use My Current Location" below "Choose Another Location", never beside
      final chooseRect = tester.getRect(chooseBtn);
      final currentRect = tester.getRect(currentBtn);
      expect(currentRect.top, greaterThan(chooseRect.bottom - 1.0));
      expect((chooseRect.left - currentRect.left).abs(), lessThan(4.0));
      expect((chooseRect.width - currentRect.width).abs(), lessThan(4.0));

      // Open Edit Address Manually and confirm Road / Street field exists alongside Hindi switch state preservation
      await tester.tap(editManualBtn);
      await tester.pumpAndSettle();

      expect(find.text('Road / Street'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets(
      'Part 2.1: Saved Payment Methods shows only Bank Accounts, Cards, and UPI IDs with no promo cards',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_pay_prefs';
    state.currentUser = GBUser(
      id: 'cust_pay_1',
      phone: '9905361711',
      name: 'Ramesh',
      role: 'customer',
      preferredLanguage: 'en',
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/customer-preferences')) {
        return const _MockApiResponse(200, {
          'preferred_payment_method': 'UPI_GPAY',
          'saved_upi_ids': [
            {
              'id': 'upi_1',
              'masked_vpa': 'ra***r@okaxis',
              'label': 'Personal',
              'verified': false,
              'is_default': true,
            }
          ],
          'online_gateway_configured': true,
        });
      }
      if (uri.path.endsWith('/saved-banks')) {
        return const _MockApiResponse(200, {
          'banks': [
            {
              'id': 'bank_1',
              'account_holder_name': 'Ramesh Kumar',
              'masked_account': '••••1234',
              'last4': '1234',
              'ifsc_code': 'SBIN0001234',
              'bank_name': 'State Bank of India',
              'account_type': 'SAVINGS',
              'is_default': true,
            }
          ],
          'supported_purpose': 'refunds_only',
        });
      }
      if (uri.path.endsWith('/saved-cards')) {
        return const _MockApiResponse(200, {
          'cards': [
            {
              'token_id': 'tok_card_1',
              'network': 'Visa',
              'last4': '4242',
              'expiry_month': 12,
              'expiry_year': 2029,
              'issuer': 'SBI',
            }
          ],
          'tokenized_cards_supported': true,
        });
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const PaymentSettingsScreen()));
      await tester.pumpAndSettle();

      // Strictly 3 vertical headings
      expect(find.text('1. Bank Accounts'), findsOneWidget);
      expect(find.text('2. Debit & Credit Cards'), findsOneWidget);
      expect(find.text('3. UPI IDs'), findsOneWidget);

      await tester.tap(find.byKey(const Key('section_banks_header')));
      await tester.tap(find.byKey(const Key('section_cards_header')));
      await tester.tap(find.byKey(const Key('section_upi_header')));
      await tester.pumpAndSettle();

      // Masked records rendered cleanly inside inline expanded sections
      expect(find.text('State Bank of India ••••1234'), findsOneWidget);
      expect(find.textContaining('Visa •••• 4242'), findsOneWidget);
      expect(find.text('ra***r@okaxis'), findsOneWidget);

      // No Preferred Payment Method promo cards for Google Pay / PhonePe / Paytm
      expect(find.text('Preferred Payment Method'), findsNothing);
      expect(find.text('Google Pay'), findsNothing);
      expect(find.text('PhonePe'), findsNothing);
      expect(find.text('Paytm UPI'), findsNothing);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets(
      'Part 2.2: Checkout 3-accordion structure applies exact ₹10 COD handling fee only for COD',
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
    state.authToken = 'tok_chk_1';
    state.currentUser = GBUser(
      id: 'cust_chk_1',
      phone: '9905361711',
      name: 'Ramesh',
      role: 'customer',
      preferredLanguage: 'en',
      preferredPaymentMethod: 'UPI_GPAY',
    );
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'cust_chk_1',
      recipientName: 'Ramesh',
      phone: '9905361711',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );
    // Subtotal ₹210 + Delivery ₹15 + Platform ₹3 = ₹228 online, ₹238 COD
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
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/saved-cards')) {
        return const _MockApiResponse(200, {
          'cards': [
            {
              'token_id': 'tok_c_1',
              'network': 'Mastercard',
              'last4': '8899',
              'expiry_month': 10,
              'expiry_year': 2028,
            }
          ],
          'tokenized_cards_supported': true,
        });
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, const CheckoutScreen()));
      await tester.pumpAndSettle();

      // Default UPI accordion expanded -> Pay ₹228, no ₹10 COD handling fee in bill summary
      expect(find.byKey(const Key('btn_checkout_upi_pay')), findsOneWidget);
      expect(find.text('Pay ₹228'), findsOneWidget);
      expect(find.byKey(const Key('btn_checkout_cod_confirm')), findsNothing);
      expect(find.byKey(const Key('btn_checkout_card_pay')), findsNothing);
      expect(find.text('NetBanking'), findsNothing);

      // Expand Card accordion -> UPI collapses, saved card + Add New Card visible, still ₹228
      await tester.ensureVisible(find.text('2. Debit / Credit Card'));
      await tester.tap(find.text('2. Debit / Credit Card'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('btn_checkout_card_pay')), findsOneWidget);
      expect(find.byKey(const Key('btn_checkout_upi_pay')), findsNothing);
      expect(find.text('Select Saved Card'), findsOneWidget);
      expect(find.textContaining('Mastercard •••• 8899'), findsOneWidget);
      expect(find.text('Add New Card'), findsOneWidget);
      expect(find.text('Pay ₹228'), findsOneWidget);

      // Expand COD accordion -> Card collapses, ₹10 handling fee shown & Total becomes ₹238
      await tester.ensureVisible(find.text('3. Cash on Delivery (COD)'));
      await tester.tap(find.text('3. Cash on Delivery (COD)'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('btn_checkout_cod_confirm')), findsOneWidget);
      expect(find.text('Confirm COD Order (₹238)'), findsOneWidget);
      expect(find.text('₹238'), findsWidgets);

      // Switch back to UPI -> Total returns cleanly to ₹228 without retaining ₹10 COD fee
      await tester.ensureVisible(find.text('1. UPI'));
      await tester.tap(find.text('1. UPI'));
      await tester.pumpAndSettle();

      expect(find.text('Pay ₹228'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });

  testWidgets(
      'Part 3 & 4: Smart Shopping Assistant layout (centered mic, bottom input), friendly speech errors, verified cart add, EN/HI switch preserves cart',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Friendly speech error mapping (never raw error codes)
    expect(
      VoiceService.formatFriendlySpeechError('error_no_match', isHi: false),
      "I couldn't hear that clearly. Please try again.",
    );
    expect(
      VoiceService.formatFriendlySpeechError('error_speech_timeout', isHi: true),
      'मैं आपकी बात स्पष्ट रूप से नहीं सुन पाया। कृपया दोबारा बोलें।',
    );

    final state = CustomerAppState();
    state.setLocale('en');
    state.authToken = 'tok_ai_1';
    state.currentUser = GBUser(
      id: 'cust_ai_1',
      phone: '9905361711',
      name: 'Ramesh',
      role: 'customer',
      preferredLanguage: 'en',
    );
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'cust_ai_1',
      recipientName: 'Ramesh',
      phone: '9905361711',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );

    _MockApiResponse handler(Uri uri, String method) {
      if (uri.path.endsWith('/ai/query')) {
        if (uri.toString().isNotEmpty) {
          return const _MockApiResponse(200, {
            'intent': 'ADD_TO_CART',
            'query': 'Add 1 litre milk',
            'quantity': 1,
            'reply': 'Added 1 litre Fresh Cow Milk to cart.',
            'reply_en': 'Added 1 litre Fresh Cow Milk to cart.',
            'reply_hi': '1 लीटर ताज़ा गाय का दूध कार्ट में जोड़ा गया।',
            'items': [
              {
                'quantity': 1,
                'product': {
                  'id': 'prd_milk',
                  'store_id': 'str_01',
                  'store_name': 'Kisan Store',
                  'name_en': 'Fresh Cow Milk',
                  'name_hi': 'ताज़ा गाय का दूध',
                  'unit': '1 L',
                  'price': 60.0,
                  'mrp': 65.0,
                  'in_stock': true,
                  'stock_quantity': 10,
                }
              }
            ],
            'follow_up_suggestions': ['Show my cart'],
          });
        }
      }
      return const _MockApiResponse(200, <String, dynamic>{});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapWithState(state, AiAssistantTab(onTabChange: (_) {})));
      await tester.pumpAndSettle();

      // Top heading & centered mic & Tap to Speak label
      expect(find.text('Smart Shopping Assistant'), findsOneWidget);
      final micFinder = find.byKey(const Key('btn_assistant_mic'));
      final tapSpeakFinder = find.text('Tap to Speak');
      final bottomInputFinder = find.byKey(const Key('assistant_bottom_input_bar'));

      expect(micFinder, findsOneWidget);
      expect(tapSpeakFinder, findsOneWidget);
      expect(bottomInputFinder, findsOneWidget);

      // Zero permanent support instructions on initial assistant screen
      expect(find.text('Open Support Chat'), findsNothing);

      // Layout geometry check: centered mic in middle, bottom input anchored near bottom below mic & label
      final micRect = tester.getRect(micFinder);
      final tapLabelRect = tester.getRect(tapSpeakFinder);
      final inputRect = tester.getRect(bottomInputFinder);
      expect(tapLabelRect.top, greaterThan(micRect.bottom - 2.0));
      expect(inputRect.top, greaterThan(tapLabelRect.bottom + 80.0));
      expect(inputRect.bottom, greaterThan(1000.0));

      // Submit text query -> item actually added to cart
      await tester.enterText(find.byKey(const Key('assistant_text_input')), 'Add 1 litre milk');
      await tester.tap(find.byKey(const Key('assistant_send_btn')));
      await tester.pumpAndSettle();

      expect(state.cartCount, 1);
      expect(state.cartSubtotal, 60.0);
      expect(find.textContaining('Fresh Cow Milk'), findsWidgets);

      // Switching app language to Hindi preserves cart, address, and updates UI labels
      state.setLocale('hi');
      await tester.pumpAndSettle();

      expect(state.cartCount, 1);
      expect(state.selectedAddress.village, 'Minapur');
      expect(find.text('स्मार्ट शॉपिंग सहायक'), findsOneWidget);
      expect(find.text('बोलने के लिए टैप करें'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeHttpClient(handler));
  });
}
