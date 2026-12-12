import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:customer/screens/cart_tab.dart';
import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/main_nav_screen.dart';
import 'package:customer/screens/order_chat_screen.dart';
import 'package:customer/screens/product_details_screen.dart';
import 'package:customer/services/razorpay_checkout_helper.dart';
import 'package:customer/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubResp {
  final int statusCode;
  final Object? body;
  const _StubResp(this.statusCode, this.body);
}

class _StubHeaders extends Fake implements HttpHeaders {
  final Map<String, List<String>> _map = {};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _map[name.toLowerCase()] = [value.toString()];
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  @override
  void forEach(void Function(String name, List<String> values) action) =>
      _map.forEach(action);
  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];
  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;
  @override
  ContentType? contentType = ContentType.json;
}

class _StubResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  @override
  final HttpHeaders headers = _StubHeaders()
    ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
  _StubResponse(this.statusCode, this._bytes);
  @override
  int get contentLength => _bytes.length;
  @override
  bool get persistentConnection => false;
  @override
  bool get isRedirect => false;
  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Error';
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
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

class _StubRequest extends Fake implements HttpClientRequest {
  final Uri _uri;
  final String _method;
  final _StubResp Function(Uri, String) _handler;
  @override
  final HttpHeaders headers = _StubHeaders();
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;
  _StubRequest(this._uri, this._method, this._handler);
  @override
  void add(List<int> data) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async {}
  @override
  Future<HttpClientResponse> close() async {
    final res = _handler(_uri, _method);
    final raw = res.body is String ? res.body as String : jsonEncode(res.body);
    return _StubResponse(res.statusCode, utf8.encode(raw));
  }
  @override
  Future<HttpClientResponse> get done => close();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubHttpClient extends Fake implements HttpClient {
  final _StubResp Function(Uri, String) _handler;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  bool autoUncompress = true;
  _StubHttpClient(this._handler);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _StubRequest(url, method, _handler);
  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _StubRequest(url, 'GET', _handler);
  @override
  Future<HttpClientRequest> postUrl(Uri url) async =>
      _StubRequest(url, 'POST', _handler);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _wrapApp(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (_, __) => MaterialApp(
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

http.Response _jsonResp(Object data, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

GBApiClient _okApiClient([Future<http.Response> Function(http.Request)? onReq]) {
  return GBApiClient(
    customBaseUrl: 'http://127.0.0.1:8765/api/v1',
    httpClient: MockClient((request) async {
      if (onReq != null) return onReq(request);
      if (request.url.path.endsWith('/payments/capabilities')) {
        return _jsonResp({'online_enabled': true, 'cod_enabled': true});
      }
      if (request.url.path.endsWith('/products') || request.url.path.endsWith('/orders/pending-verification')) {
        return _jsonResp([]);
      }
      return _jsonResp({});
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Req 8 & 9: Bolo keeps session alive across Home, Categories, Cart; Suno/Hello speak without bubble or search; only explicit Add updates Cart',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final apiClient = _okApiClient((request) async {
      if (request.url.path.endsWith('/cart/sync')) {
        return _jsonResp({
          'subtotal': 45.0,
          'delivery_fee': 15.0,
          'platform_fee': 3.0,
          'cod_fee': 0.0,
          'total_amount': 63.0,
          'is_serviceable': true,
          'distance_km': 0.5,
        });
      }
      if (request.url.path.endsWith('/stores/nearby') || request.url.path.endsWith('/stores')) {
        return _jsonResp([
          {
            'id': 's1',
            'owner_id': 'o1',
            'shop_name': 'Kisan Store',
            'owner_name': 'Owner',
            'category': 'Grocery',
            'latitude': 26.223,
            'longitude': 85.352,
            'village': 'Minapur',
            'is_online': true,
          }
        ]);
      }
      if (request.url.path.endsWith('/stores/s1/products')) {
        return _jsonResp([
          {
            'id': 'sonam-rice',
            'store_id': 's1',
            'name_en': 'Sonam Rice',
            'name_hi': 'सोनम चावल',
            'category': 'Grocery',
            'unit': '1 kg',
            'price': 45.0,
            'in_stock': true,
            'stock_quantity': 6,
            'image_url': '',
          }
        ]);
      }
      if (!request.url.path.endsWith('/ai/conversation')) {
        return _jsonResp([]);
      }
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      final turnType = payload['turn_type']?.toString();
      final q = payload['query']?.toString() ?? '';
      final resp = turnType == 'greeting'
          ? {'action': 'conversation', 'reply': 'Hello!', 'catalog_query': ''}
          : switch (q) {
              'Suno' => {
                  'action': 'conversation',
                  'reply': 'Yes, listening! What would you like?',
                  'catalog_query': '',
                },
              '2 kg of rice' => {
                  'action': 'catalog_search',
                  'reply': '',
                  'catalog_query': '2 kg rice',
                  'pack_size': '2 kg',
                },
              'Add it' => {
                  'action': 'cart_add',
                  'reply': '',
                  'catalog_query': '',
                  'target_query': 'it',
                  'pack_size': '2 kg',
                },
              _ => {
                  'action': 'conversation',
                  'reply': 'Okay!',
                  'catalog_query': '',
                },
            };
      return http.Response(jsonEncode(resp), 200);
    });

    final state = CustomerAppState(apiClient: apiClient, skipHostProbe: true)
      ..isInitialized = true
      ..currentLocale = 'en'
      ..authToken = 'tok-bolo'
      ..currentUser = GBUser(id: 'u1', phone: '9900000099', role: 'customer')
      ..selectedAddress = GBAddress.fromJson({
        'id': 'a1',
        'latitude': 26.223,
        'longitude': 85.352,
        'village': 'Minapur',
      });
    state.cacheBrowseCatalog([
      GBStore.fromJson({
        'id': 's1',
        'shop_name': 'Kisan Store',
        'latitude': 26.223,
        'longitude': 85.352,
        'village': 'Minapur',
        'category': 'Grocery',
      }),
    ], {
      's1': [
        GBProduct(
          id: 'sonam-rice',
          storeId: 's1',
          nameEn: 'Sonam Rice',
          nameHi: 'सोनम चावल',
          category: 'Grocery',
          unit: '1 kg',
          price: 45,
          imageUrl: '',
          stockQuantity: 6,
        ),
      ],
    });

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugin.csdcorp.com/speech_to_text'),
        (call) async => true);

    Completer<Map<String, dynamic>?>? activeListen;
    final speeches = <Completer<bool?>>[];
    final spokenTexts = <String>[];
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.gaonbazaar.customer/tts'), (call) async {
      if (call.method == 'assistantListen') {
        final c = Completer<Map<String, dynamic>?>();
        activeListen = c;
        return c.future;
      }
      if (call.method == 'assistantCancel') {
        if (activeListen != null && !activeListen!.isCompleted) {
          activeListen!.complete(null);
        }
        return null;
      }
      if (call.method == 'speak') {
        spokenTexts.add((call.arguments as Map)['text'].toString());
        final c = Completer<bool?>();
        speeches.add(c);
        return c.future;
      }
      if (call.method == 'stop') {
        if (speeches.isNotEmpty && !speeches.last.isCompleted) {
          speeches.last.complete(false);
        }
        return true;
      }
      return null;
    });

    Future<void> waitFor(bool Function() cond) async {
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (cond()) return;
      }
      fail('Timed out waiting in Bolo test. spoken=$spokenTexts');
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapApp(state, const MainNavScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Bolo').first);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_assistant_mic')));
      await waitFor(() => spokenTexts.length == 1);
      var prevListen = activeListen;
      speeches[0].complete(true);
      await waitFor(() => activeListen != null && activeListen != prevListen);

      // Speak "Suno" -> spoken reply, NO chat bubble, NO search, NO "No products found"
      activeListen!.complete({'text': 'Suno'});
      await waitFor(() => spokenTexts.length == 2);
      expect(spokenTexts[1], contains('listening'));
      expect(find.text('Suno'), findsNothing);
      expect(find.textContaining('No products'), findsNothing);
      prevListen = activeListen;
      speeches[1].complete(true);
      await waitFor(() => activeListen != null && activeListen != prevListen);

      // Speak "2 kg of rice" -> shows product cards & speaks price, does NOT change Cart
      activeListen!.complete({'text': '2 kg of rice'});
      await waitFor(() => spokenTexts.length == 3);
      expect(spokenTexts[2], contains('₹90.00'));
      expect(state.cartCount, 0);
      prevListen = activeListen;
      speeches[2].complete(true);
      await waitFor(() => activeListen != null && activeListen != prevListen);

      // Navigate across Home, Categories, Cart while session stays active with visible indicator + End
      final navBar = find.byType(BottomNavigationBar);
      await tester.tap(find.descendant(of: navBar, matching: find.text('Home')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('bolo_persistent_voice_bar')), findsOneWidget);
      expect(find.byKey(const Key('bolo_persistent_end')), findsOneWidget);

      await tester.tap(find.descendant(of: navBar, matching: find.text('Categories')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('bolo_persistent_voice_bar')), findsOneWidget);
      expect(find.byKey(const Key('bolo_persistent_end')), findsOneWidget);

      await tester.tap(find.descendant(of: navBar, matching: find.text('Cart')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('bolo_persistent_voice_bar')), findsOneWidget);
      expect(find.byKey(const Key('bolo_persistent_end')), findsOneWidget);

      // End session via persistent End control
      await tester.tap(find.byKey(const Key('bolo_persistent_end')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('bolo_persistent_voice_bar')), findsNothing);
    }, createHttpClient: (_) => _StubHttpClient((_, __) => const _StubResp(200, {})));
  });

  testWidgets('Req 10 & 11: Similar Products below Add to Cart on PDP only; Cart footer right CTA < half width', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 1480);
    tester.view.devicePixelRatio = 2.0; // logical width = 360dp
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState(apiClient: _okApiClient(), skipHostProbe: true)
      ..currentLocale = 'en'
      ..selectedAddress = GBAddress.fromJson({
        'id': 'a1',
        'latitude': 26.223,
        'longitude': 85.352,
        'village': 'Minapur',
      });
    final store = GBStore.fromJson({
      'id': 's1',
      'shop_name': 'Kisan Store',
      'latitude': 26.223,
      'longitude': 85.352,
      'village': 'Minapur',
      'category': 'Grocery',
    });
    final rice1 = GBProduct(
      id: 'p_rice_1',
      storeId: 's1',
      nameEn: 'Sonam Rice',
      nameHi: 'सोनम चावल',
      category: 'Grocery',
      unit: '1 kg',
      price: 58,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );
    final rice2 = GBProduct(
      id: 'p_rice_2',
      storeId: 's1',
      nameEn: 'Basmati Rice',
      nameHi: 'बासमती चावल',
      category: 'Grocery',
      unit: '1 kg',
      price: 95,
      imageUrl: '',
      inStock: true,
      stockQuantity: 8,
    );
    state.cacheBrowseCatalog([store], {'s1': [rice1, rice2]});

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        _wrapApp(
          state,
          ProductDetailsScreen(
            product: rice1,
            storeName: 'Kisan Store',
            storeLatitude: 26.223,
            storeLongitude: 85.352,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final addCard = find.byKey(const ValueKey('pdp_main_add_to_cart_card'));
      final buyNowBtn = find.byKey(const Key('btn_pdp_buy_now'));
      final similarCard = find.byKey(const Key('section_similar_products'));
      expect(addCard, findsOneWidget);
      expect(buyNowBtn, findsOneWidget);
      await tester.dragUntilVisible(
        similarCard,
        find.byType(ListView).first,
        const Offset(0, -120),
      );
      await tester.pumpAndSettle();
      expect(similarCard, findsOneWidget);
      expect(find.text('Similar Products'), findsOneWidget);
      expect(find.text('Basmati Rice'), findsOneWidget);
      expect(
        tester.getTopLeft(addCard).dy,
        greaterThan(tester.getTopLeft(similarCard).dy),
      );

      // Cart footer width check (< half of 360dp phone width)
      state.addToCart(rice1, 'Kisan Store', storeLatitude: 26.223, storeLongitude: 85.352);
      await tester.pumpWidget(_wrapApp(state, CartTab(onTabChange: (_) {})));
      await tester.pumpAndSettle();

      final checkoutBtn = find.byKey(const Key('btn_cart_proceed_checkout'));
      final rect = tester.getRect(checkoutBtn);
      expect(rect.width, lessThan(180.0));
      expect(rect.left, greaterThan(120.0));
    }, createHttpClient: (_) => _StubHttpClient((_, __) => const _StubResp(200, [])));
  });

  testWidgets('Req 12, 13 & 14: Checkout hides total while loading, puts Pay inside selected UPI row, and renders OrderConfirmed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 1480);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const upiHelperChannel = MethodChannel('com.gaonbazaar.customer/upi_apps');
    const customUiChannel = MethodChannel('razorpay_flutter_customui');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(upiHelperChannel, (call) async {
      if (call.method == 'getInstalledUpiAppsWithIcons') return <dynamic>[];
      if (call.method == 'isAppInstalled') return true;
      return null;
    });
    messenger.setMockMethodCallHandler(customUiChannel, (call) async {
      if (call.method == 'getAppsWhichSupportUpi') return <String, String>{};
      return null;
    });

    final state = CustomerAppState(apiClient: _okApiClient(), skipHostProbe: true)
      ..currentLocale = 'en'
      ..authToken = 'tok-pay'
      ..currentUser = GBUser(id: 'u1', phone: '9900000099', role: 'customer')
      ..selectedAddress = GBAddress.fromJson({
        'id': 'a1',
        'latitude': 26.223,
        'longitude': 85.352,
        'village': 'Minapur',
      });
    state.addToCart(
      GBProduct(
        id: 'p1',
        storeId: 's1',
        nameEn: 'Sonam Rice',
        nameHi: 'सोनम चावल',
        category: 'Grocery',
        unit: '1 kg',
        price: 162,
        imageUrl: '',
        inStock: true,
        stockQuantity: 10,
      ),
      'Kisan Store',
      storeLatitude: 26.223,
      storeLongitude: 85.352,
    );

    await HttpOverrides.runZoned(() async {
      state.isResolvingStoreLocation = true;
      await tester.pumpWidget(_wrapApp(state, const CheckoutScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Calculating...'), findsWidgets);
      expect(find.text('Pay ₹180'), findsNothing);

      state.isResolvingStoreLocation = false;
      state.notifyListeners();
      await tester.pumpAndSettle();

      final payBtn = find.byKey(const Key('btn_checkout_upi_pay'));
      expect(payBtn, findsOneWidget);
      expect(find.text('Pay ₹180'), findsOneWidget);

      final gpayRow = find.byKey(const Key('upi_row_gpay'));
      final paytmRow = find.byKey(const Key('upi_row_paytm'));
      expect(
        tester.getRect(payBtn).bottom,
        lessThanOrEqualTo(tester.getRect(gpayRow).bottom),
      );
      expect(find.text('Recommended'), findsNothing);

      final gpayLogo = tester.widgetList<UpiAppLogoBadge>(
        find.descendant(of: gpayRow, matching: find.byType(UpiAppLogoBadge)),
      ).first;
      expect(
        tester.getTopRight(find.byWidget(gpayLogo)).dx,
        greaterThan(tester.getTopLeft(find.descendant(of: gpayRow, matching: find.text('Google Pay'))).dx),
      );

      await tester.tap(paytmRow);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const Key('btn_checkout_upi_pay'))).top,
        greaterThan(tester.getRect(paytmRow).top),
      );

      await tester.pumpWidget(
        _wrapApp(
          state,
          OrderConfirmedScreen(
            order: GBOrder(
              id: 'ord_gb123456',
              customerId: 'u1',
              storeId: 's1',
              storeName: 'Kisan Store',
              deliveryAddress: 'Minapur',
              status: 'CONFIRMED',
              subtotal: 162,
              deliveryFee: 15,
              platformFee: 3,
              totalAmount: 180,
              paymentMethod: 'ONLINE',
              paymentStatus: 'PAID',
              deliveryOtp: '4242',
              placedAt: DateTime.now(),
              cancelUntil: DateTime.now().add(const Duration(seconds: 120)),
              canCancel: true,
              cancelSecondsRemaining: 120,
              items: const [],
              timeline: const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('card_order_confirmed')),
          matching: find.text('Order Confirmed'),
        ),
        findsOneWidget,
      );
      expect(find.text('Paid ₹180'), findsOneWidget);
      expect(find.text('Track Order'), findsOneWidget);
      expect(find.text('Similar Products'), findsNothing);
    }, createHttpClient: (_) => _StubHttpClient((_, __) => const _StubResp(200, {})));
  });

  testWidgets('Req 15: Chat puts location pin outside field on left, shows readable place map card without raw coordinates', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 1480);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = _okApiClient((request) async {
      if (request.url.path.contains('/messages')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'm1',
              'order_id': 'ord_1',
              'sender_id': 'u1',
              'sender_role': 'customer',
              'sender_name': 'Ramesh',
              'message_type': 'LIVE_LOCATION',
              'content': 'Near Minapur Main Road',
              'location_title': 'Near Minapur Main Road',
              'latitude': 26.2230,
              'longitude': 85.3520,
              'created_at': DateTime.now().toIso8601String(),
            }
          ]),
          200,
        );
      }
      return http.Response(jsonEncode({}), 200);
    });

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
          orderId: 'ord_1',
          currentRole: 'customer',
          partnerName: 'Santosh',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pinBtn = find.byKey(const Key('btn_chat_location_pin'));
    final textField = find.byType(TextField);
    expect(pinBtn, findsOneWidget);
    expect(
      tester.getRect(pinBtn).right,
      lessThanOrEqualTo(tester.getRect(textField).left),
    );

    expect(find.byKey(const Key('chat_live_location_map_card')), findsOneWidget);
    expect(find.text('Live location'), findsOneWidget);
    expect(find.text('Near Minapur Main Road'), findsOneWidget);
    expect(find.text('View map'), findsOneWidget);
    expect(find.textContaining('26.2230'), findsNothing);
  });
}
