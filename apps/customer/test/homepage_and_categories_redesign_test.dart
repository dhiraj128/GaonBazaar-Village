import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:customer/screens/home_tab.dart';
import 'package:customer/screens/main_nav_screen.dart';
import 'package:customer/screens/orders_tab.dart';
import 'package:customer/screens/product_details_screen.dart';
import 'package:customer/screens/store_details_screen.dart';
import 'package:customer/services/verified_product_images.dart';
import 'package:customer/state/app_state.dart';
import 'package:customer/widgets/customer_catalog_helpers.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubResp {
  final int statusCode;
  final Object body;
  const _StubResp(this.statusCode, this.body);
}

class _FakeHeaders implements HttpHeaders {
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

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  @override
  final HttpHeaders headers = _FakeHeaders()
    ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');

  _FakeResponse(this.statusCode, this._bytes);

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
  }) =>
      Stream<List<int>>.fromIterable([_bytes])
          .listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeRequest implements HttpClientRequest {
  @override
  final Uri uri;
  @override
  final String method;
  final _StubResp Function(Uri, String) handler;
  @override
  final HttpHeaders headers = _FakeHeaders();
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
  @override
  bool bufferOutput = true;

  late final Future<HttpClientResponse> _doneFuture = _build();

  _FakeRequest(this.uri, this.method, this.handler);

  Future<HttpClientResponse> _build() async {
    final res = handler(uri, method);
    return _FakeResponse(res.statusCode, utf8.encode(jsonEncode(res.body)));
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
  Future<void> flush() async {}
  @override
  Future<HttpClientResponse> close() => _doneFuture;
  @override
  Future<HttpClientResponse> get done => _doneFuture;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeClient implements HttpClient {
  final _StubResp Function(Uri, String) handler;
  _FakeClient(this.handler);

  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest(url, method, handler);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _wrapApp(CustomerAppState state, Widget child, {String locale = 'en'}) {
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
  test('VerifiedProductImages strips confirmed brand/model/pack/food mismatches and preserves valid matches', () {
    const baseImgUrl = 'https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images';

    GBProduct make(String name, {String? brand, String category = 'Grocery', String unit = '1 piece', required String file}) {
      return GBProduct(
        id: 'p_${name.hashCode}',
        storeId: 's1',
        nameEn: name,
        nameHi: name,
        category: category,
        brand: brand,
        unit: unit,
        price: 99,
        imageUrl: '$baseImgUrl/$file',
      );
    }

    // Explicitly flagged mismatches must clear to neutral placeholder ('')
    expect(VerifiedProductImages.resolveImageUrl(make('Syska 12W Inverter Rechargeable LED Bulb', brand: 'Syska', category: 'Electrical', file: 'cat_led_bulb.jpg')), isEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Amul Salted Pasteurised Table Butter', brand: 'Amul', category: 'Dairy', unit: '100 g', file: 'cat_butter.jpg')), isEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Ghadi Detergent Value Bag', brand: 'Ghadi', category: 'Cleaning', unit: '3 kg', file: 'cat_detergent.jpg')), isEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Rin Refresh Detergent Bar (4x250g)', brand: 'Rin', category: 'Cleaning', file: 'cat_detergent.jpg')), isEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Hyderabadi Veg Paneer Dum Biryani', brand: 'Village Rasoi', category: 'Food', file: 'cat_biryani.jpg')), isEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Egg Tawa Pulao with Raita', brand: 'Village Rasoi', category: 'Food', file: 'cat_biryani.jpg')), isEmpty);

    // Additional audited wrong/garbled stock assets
    expect(VerifiedProductImages.resolveImageUrl(make('Dabur Amla Hair Oil Value Bottle', brand: 'Dabur', category: 'PersonalCare', unit: '275 ml', file: 'cat_hair_oil.jpg')), isEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Heavy Brass Aarti Diya with Cotton Wicks', brand: 'Shubh Pooja', category: 'Pooja', file: 'cat_pooja_diya.jpg')), isEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Desi Street Veg Chowmein Full Plate', brand: 'Village Rasoi', category: 'Food', file: 'cat_chowmein.jpg')), isEmpty);

    // Exact verified matches stay visible
    expect(VerifiedProductImages.resolveImageUrl(make('Philips 9W B22 Cool Daylight LED Bulb', brand: 'Philips', category: 'Electrical', file: 'cat_led_bulb.jpg')), isNotEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Fresh Farm Potato (Jyoti Aloo)', brand: 'Local Farm', category: 'Vegetables', unit: '1 kg', file: 'cat_potato.jpg')), isNotEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Tata Iodized Vacuum Salt', brand: 'Tata Salt', category: 'Grocery', unit: '1 kg', file: 'cat_salt.jpg')), isNotEmpty);
    expect(VerifiedProductImages.resolveImageUrl(make('Terracotta Handcrafted Clay Diya Pack', brand: 'Desi Kumhar', category: 'Pooja', file: 'cat_pooja_diya.jpg')), isNotEmpty);

    // Sanitizer also clears blocked variant image URLs without dropping variants
    final sanitized = VerifiedProductImages.sanitizeProduct(
      GBProduct(
        id: 'p_bulb',
        storeId: 's1',
        nameEn: 'Syska 12W Inverter Rechargeable LED Bulb',
        nameHi: 'सिस्का बल्ब',
        category: 'Electrical',
        brand: 'Syska',
        unit: '1 piece',
        price: 299,
        imageUrl: '$baseImgUrl/cat_led_bulb.jpg',
        variants: const [
          GBProductVariant(
            id: 'v1',
            label: 'Cool Day Light',
            vendorPrice: 280,
            customerPrice: 299,
            stockQuantity: 10,
            inStock: true,
            imageUrl: '$baseImgUrl/cat_led_bulb.jpg',
          ),
        ],
      ),
    );
    expect(sanitized.imageUrl, isEmpty);
    expect(sanitized.variants.length, 1);
    expect(sanitized.variants.first.imageUrl, isEmpty);
  });

  testWidgets('Narrow 360x800 screen: 5 bottom tabs, 2x2 category grids, See All, Categories tab, Account Orders & Add-to-Cart', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0; // exact 360x800 logical dp narrow screen
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState(skipHostProbe: true);
    state.isInitialized = true;
    state.setLocale('en');
    state.authToken = 'tok_test';
    state.currentUser = GBUser(id: 'u1', phone: '6000090001', name: 'Asha', role: 'customer');
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'u1',
      recipientName: 'Asha',
      phone: '6000090001',
      latitude: 26.2650,
      longitude: 85.3200,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );

    _StubResp handler(Uri uri, String method) {
      final path = uri.path;
      if (path.endsWith('/categories')) {
        return const _StubResp(200, [
          {'id': 'Vegetables', 'name_en': 'Vegetables', 'name_hi': 'सब्ज़ी', 'icon_key': 'eco'},
          {'id': 'Grocery', 'name_en': 'Grocery', 'name_hi': 'किराना', 'icon_key': 'shopping_basket'},
          {'id': 'Snacks', 'name_en': 'Snacks', 'name_hi': 'स्नैक्स', 'icon_key': 'cookie'},
          {'id': 'Cleaning', 'name_en': 'Cleaning', 'name_hi': 'सफ़ाई', 'icon_key': 'cleaning_services'},
        ]);
      }
      if (path.endsWith('/stores/nearby')) {
        return const _StubResp(200, [
          {
            'id': 'str_k1',
            'owner_id': 'ven_1',
            'shop_name': 'Sharda Kirana & General',
            'owner_name': 'Rakesh',
            'category': 'Grocery',
            'latitude': 26.2665,
            'longitude': 85.3218,
            'village': 'Minapur',
            'is_online': true,
            'is_approved': true,
            'distance_km': 0.3,
          }
        ]);
      }
      if (path.endsWith('/stores/str_k1/products')) {
        return const _StubResp(200, [
          {'id': 'v1_pot', 'store_id': 'str_k1', 'name_en': 'Fresh Farm Potato (Jyoti Aloo)', 'name_hi': 'ताज़ा आलू', 'category': 'Vegetables', 'subcategory': 'Root Vegetables', 'unit': '1 kg', 'variant': '1 kg', 'price': 33.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 80, 'variants': [{'id': 'pv1', 'label': '1 kg', 'vendor_price': 28, 'customer_price': 33, 'stock_quantity': 80, 'in_stock': true}, {'id': 'pv2', 'label': '2 kg', 'vendor_price': 54, 'customer_price': 59, 'stock_quantity': 45, 'in_stock': true}]},
          {'id': 'g1', 'store_id': 'str_k1', 'name_en': 'Tata Iodized Vacuum Salt', 'name_hi': 'टाटा नमक', 'category': 'Grocery', 'brand': 'Tata Salt', 'unit': '1 kg', 'price': 28.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 20},
          {'id': 'g2', 'store_id': 'str_k1', 'name_en': 'Toor Dal Unpolished', 'name_hi': 'अरहर दाल', 'category': 'Grocery', 'unit': '1 kg', 'price': 142.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 20},
          {'id': 'g3', 'store_id': 'str_k1', 'name_en': 'Split Yellow Moong Dal', 'name_hi': 'मूंग दाल', 'category': 'Grocery', 'unit': '1 kg', 'price': 125.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 20},
          {'id': 'g4', 'store_id': 'str_k1', 'name_en': 'Aashirvaad Shudh Chakki Atta', 'name_hi': 'चक्की आटा', 'category': 'Grocery', 'unit': '5 kg', 'price': 230.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 20},
          {'id': 'g5', 'store_id': 'str_k1', 'name_en': 'Rajdhani Fine Sooji', 'name_hi': 'सूजी', 'category': 'Grocery', 'unit': '500 g', 'price': 36.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 20},
          {'id': 'g6', 'store_id': 'str_k1', 'name_en': 'Fifth Hidden Item Check', 'name_hi': 'छठा उत्पाद', 'category': 'Grocery', 'unit': '250 g', 'price': 44.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 20},
          {'id': 'sn1', 'store_id': 'str_k1', 'name_en': 'Parle-G Gold Biscuits', 'name_hi': 'पारले-जी बिस्कुट', 'category': 'Snacks', 'subcategory': 'Biscuits & Cookies', 'unit': '1 pack', 'price': 10.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 30},
          {'id': 'sn2', 'store_id': 'str_k1', 'name_en': 'Maggi Masala Noodles', 'name_hi': 'मैगी नूडल्स', 'category': 'Snacks', 'subcategory': 'Instant Noodles', 'unit': '1 pack', 'price': 14.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 30},
          {'id': 'cl1', 'store_id': 'str_k1', 'name_en': 'Gala No-Dust Phool Broom', 'name_hi': 'फूल झाड़ू', 'category': 'Cleaning', 'unit': '1 piece', 'price': 160.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 12, 'variants': [{'id': 'v1', 'label': 'Standard', 'size': 'Standard', 'vendor_price': 150, 'customer_price': 160, 'stock_quantity': 12, 'in_stock': true}]},
        ]);
      }
      if (path.endsWith('/orders/my')) {
        return const _StubResp(200, []);
      }
      if (path.endsWith('/notifications')) {
        return const _StubResp(200, []);
      }
      if (path.endsWith('/payments/capabilities')) {
        return const _StubResp(200, {'online_enabled': true, 'cod_enabled': true, 'saved_cards_enabled': false});
      }
      return const _StubResp(200, {});
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapApp(state, const MainNavScreen()));
      await tester.pumpAndSettle();

      // Exact 5 bottom tabs: Home · Categories · Bolo · Cart · Account (Orders removed from bottom bar)
      final navBar = find.byType(BottomNavigationBar);
      expect(find.descendant(of: navBar, matching: find.text('Home')), findsOneWidget);
      expect(find.descendant(of: navBar, matching: find.text('Categories')), findsOneWidget);
      expect(find.descendant(of: navBar, matching: find.text('Bolo')), findsOneWidget);
      expect(find.descendant(of: navBar, matching: find.text('Cart')), findsOneWidget);
      expect(find.descendant(of: navBar, matching: find.text('Account')), findsOneWidget);
      expect(find.descendant(of: navBar, matching: find.text('Orders')), findsNothing);

      // Verify warm cream page background (#F4EFE4), dark green pinned brand header (#085B2E),
      // official circular brand logo (replacing green basket icon), and dark green (#126B40) Shop button
      final homeScaffold = tester.widget<Scaffold>(
        find.descendant(of: find.byType(HomeTab), matching: find.byType(Scaffold)),
      );
      expect(homeScaffold.backgroundColor, const Color(0xFFF4EFE4));
      final pinnedHeader = tester.widget<Container>(find.byKey(const ValueKey('home_pinned_brand_header')));
      expect(pinnedHeader.color, const Color(0xFF085B2E));
      final brandLogoImg = tester.widget<Image>(
        find.descendant(of: find.byKey(const ValueKey('home_brand_logo')), matching: find.byType(Image)),
      );
      expect((brandLogoImg.image as AssetImage).assetName, 'assets/images/apna_gaonbazaar_logo.jpg');
      expect(find.descendant(of: find.byKey(const ValueKey('home_brand_logo')), matching: find.byIcon(Icons.shopping_basket_rounded)), findsNothing);

      // Header, Location, Real Seasonal Photo Banner & Daily Essentials
      expect(find.text('Apna GaonBazaar'), findsOneWidget);
      expect(find.textContaining('Chaturshi, Minapur'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_seasonal_banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_banner_photo_seasonal_harvest')), findsOneWidget);
      expect(find.text('Daily Essentials'), findsOneWidget);

      // Switching featured collection updates photo & tapping Shop opens that exact collection
      await tester.tap(find.byKey(const ValueKey('home_banner_next')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_banner_photo_seasonal_pantry')), findsOneWidget);
      final shopBtn = tester.widget<ElevatedButton>(find.byKey(const ValueKey('home_banner_shop_btn')));
      expect(shopBtn.style?.backgroundColor?.resolve({}), const Color(0xFF126B40));
      await tester.tap(find.byKey(const ValueKey('home_banner_shop_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories_product_grid')), findsOneWidget);
      expect(find.text('Tata Iodized Vacuum Salt'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Nearby Stores (1)'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Nearby Stores (1)'), findsOneWidget);
      expect(find.text('Sharda Kirana & General'), findsOneWidget);
      expect(find.text('0.3 km'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('View Store'), findsOneWidget);

      // Scroll down to Grocery 2x2 grid: at most 4 of the 6 grocery items render in Home section
      final homeScroll = find.descendant(of: find.byType(HomeTab), matching: find.byType(CustomScrollView));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('see_all_grocery')),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(homeScroll, findsOneWidget);
      expect(find.text('Fifth Hidden Item Check'), findsNothing);

      // Subsequent categories appear below with See All; empty categories stay hidden
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('see_all_snacks')),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Snacks & Drinks'), findsOneWidget);
      expect(find.text('Parle-G Gold Biscuits'), findsOneWidget);
      expect(find.text('Cleaning & Laundry'), findsNothing); // Not scrolled yet or check further down
      expect(find.text('Puja & Religious Items'), findsNothing); // Empty category hidden

      // Add an item to cart directly & verify bottom bar Cart badge updates
      final snacksAddFinder = find.descendant(
        of: find.byKey(const ValueKey('home_section_grid_snacks')),
        matching: find.text('ADD'),
      );
      await tester.scrollUntilVisible(
        find.text('Parle-G Gold Biscuits'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(snacksAddFinder.first);
      await tester.pumpAndSettle();
      await tester.tap(snacksAddFinder.first);
      await tester.pumpAndSettle();
      expect(state.cartCount, 1);
      expect(find.descendant(of: navBar, matching: find.text('1')), findsOneWidget);

      // Tap See All on Snacks -> opens full Categories listing with Back button
      await tester.ensureVisible(find.byKey(const ValueKey('see_all_snacks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('see_all_snacks')));
      await tester.pumpAndSettle();
      expect(find.text('Parle-G Gold Biscuits'), findsOneWidget);
      expect(find.text('Maggi Masala Noodles'), findsOneWidget);

      // Navigate back to Home
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Switch to Categories bottom tab -> opens full photo grid first (NO product list or subcategory chips yet)
      await tester.tap(find.descendant(of: navBar, matching: find.text('Categories')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories_photo_grid')), findsOneWidget);
      expect(find.byKey(const ValueKey('categories_product_grid')), findsNothing);
      expect(find.byKey(const ValueKey('categories_subcategory_strip')), findsNothing);
      expect(find.text('Fifth Hidden Item Check'), findsNothing);

      // Selecting a category reveals subcategory filters + products (including 5th/6th items)
      await tester.tap(find.byKey(const ValueKey('cat_grid_card_grocery_essentials')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories_photo_grid')), findsNothing);
      expect(find.byKey(const ValueKey('categories_subcategory_strip')), findsOneWidget);
      expect(find.byKey(const ValueKey('categories_product_grid')), findsOneWidget);

      final catGridScrollable = find.descendant(
        of: find.byKey(const ValueKey('categories_product_grid')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Fifth Hidden Item Check'),
        200,
        scrollable: catGridScrollable,
      );
      expect(find.text('Fifth Hidden Item Check'), findsWidgets);

      // Back arrow inside Categories tab returns to photo grid
      await tester.tap(find.byKey(const ValueKey('categories_back_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories_photo_grid')), findsOneWidget);

      // Open Cleaning & Laundry -> tap variant product Gala No-Dust Phool Broom
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('cat_grid_card_cleaning_laundry')),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('cat_grid_card_cleaning_laundry')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gala No-Dust Phool Broom'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductDetailsScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Switch to Account bottom tab -> verify My Orders card at top opens OrdersTab
      await tester.tap(find.descendant(of: navBar, matching: find.text('Account')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account_orders_card')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('account_orders_card')));
      await tester.pumpAndSettle();
      expect(find.byType(OrdersTab), findsOneWidget);

      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeClient(handler));
  });

  testWidgets('Potato PDP updates size, unit & price everywhere on 2 kg pick and hides grocery Warranty & Box Info; Electrical keeps Warranty', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState(skipHostProbe: true);
    state.setLocale('en');

    final potato = GBProduct(
      id: 'prd_potato',
      storeId: 's1',
      nameEn: 'Fresh Farm Potato (Jyoti Aloo)',
      nameHi: 'ताज़ा आलू',
      category: 'Vegetables',
      brand: 'Local Farm',
      variant: '1 kg',
      unit: '1 kg',
      price: 33,
      imageUrl: '',
      specifications: const {
        'description': 'Clean dry-soil farm potatoes graded for daily curries and fries.',
        'highlights': ['Clean dry-soil farm potatoes graded for daily curries and fries.'],
        'category': 'Vegetables',
        'subcategory': 'Root Vegetables',
      },
      variants: const [
        GBProductVariant(
          id: 'v1kg',
          label: '1 kg',
          vendorPrice: 28,
          customerPrice: 33,
          stockQuantity: 80,
          inStock: true,
        ),
        GBProductVariant(
          id: 'v2kg',
          label: '2 kg',
          vendorPrice: 54,
          customerPrice: 59,
          stockQuantity: 45,
          inStock: true,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrapApp(
        state,
        ProductDetailsScreen(product: potato, storeName: 'Gramin Fresh Fruits, Veg & Dairy'),
      ),
    );
    await tester.pumpAndSettle();

    // Before picking 2 kg, displays base 1 kg / ₹33
    expect(find.descendant(of: find.byKey(const ValueKey('pdp_variant_badge')), matching: find.text('1 kg')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('pdp_unit_seller_line'))).data, contains('Unit: 1 kg'));
    expect(tester.widget<Text>(find.byKey(const ValueKey('pdp_main_price'))).data, '₹33');
    expect(tester.widget<Text>(find.byKey(const ValueKey('pdp_bottom_unit'))).data, '1 kg');

    // Select 2 kg • ₹59 -> size, unit, and price must update in ALL locations
    await tester.ensureVisible(find.text('2 kg • ₹59'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 kg • ₹59'));
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.byKey(const ValueKey('pdp_bottom_price'))).data, '₹59');
    expect(tester.widget<Text>(find.byKey(const ValueKey('pdp_bottom_unit'))).data, '2 kg');

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('pdp_variant_badge')),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('pdp_variant_badge')), matching: find.text('2 kg')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('pdp_variant_badge')), matching: find.text('1 kg')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('pdp_unit_seller_line'))).data, contains('Unit: 2 kg'));
    expect(tester.widget<Text>(find.byKey(const ValueKey('pdp_main_price'))).data, '₹59');

    // Scroll down to verify Warranty & Box Info is hidden while Product Details shows cleanly
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('pdp_product_details_card')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('pdp_warranty_box_card')), findsNothing);
    expect(find.text('Warranty & Box Info'), findsNothing);
    expect(find.byKey(const ValueKey('pdp_product_details_card')), findsOneWidget);
    expect(find.text('Product Details'), findsOneWidget);
    expect(find.textContaining('Clean dry-soil farm potatoes'), findsOneWidget);

    // Electrical item with 1 Year Warranty shows Warranty & Box Info AND keeps neutral placeholder for Syska 12W
    final syskaBulb = GBProduct(
      id: 'prd_syska',
      storeId: 's2',
      nameEn: 'Syska 12W Inverter Rechargeable LED Bulb',
      nameHi: 'सिस्का 12W बल्ब',
      category: 'Electrical',
      brand: 'Syska',
      variant: '12W Backup',
      unit: '1 piece',
      price: 301,
      mrp: 449,
      imageUrl: 'https://vxewgvrjhjpntfvsmuez.supabase.co/storage/v1/object/public/product-images/cat_led_bulb.jpg',
      warrantyInfo: '1 Year Warranty',
      specifications: const {
        'description': 'Automatic 4-hour battery backup LED bulb during rural power cuts.',
      },
    );

    await tester.pumpWidget(
      _wrapApp(
        state,
        ProductDetailsScreen(
          key: const ValueKey('syska_pdp'),
          product: syskaBulb,
          storeName: 'DigiBazaar Electronics',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No Image'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('pdp_warranty_box_card')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('pdp_warranty_box_card')), findsOneWidget);
    expect(find.text('Warranty: 1 Year Warranty'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Every product listing uses square 1:1 centered unclipped CustomerProductCard thumbnails across Home, Search, Categories, See All & Store', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState(skipHostProbe: true);
    state.isInitialized = true;
    state.setLocale('en');
    state.authToken = 'tok_sq';
    state.currentUser = GBUser(id: 'u_sq', phone: '6000090002', name: 'Rani', role: 'customer');
    state.selectedAddress = GBAddress(
      id: 'addr_sq',
      userId: 'u_sq',
      recipientName: 'Rani',
      phone: '6000090002',
      latitude: 26.2650,
      longitude: 85.3200,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
    );

    const storePayload = {
      'id': 'str_sq',
      'owner_id': 'ven_sq',
      'shop_name': 'GaonBazaar Square Mart',
      'owner_name': 'Mohan',
      'category': 'Grocery',
      'latitude': 26.2665,
      'longitude': 85.3218,
      'village': 'Minapur',
      'is_online': true,
      'is_approved': true,
      'distance_km': 0.4,
    };

    const productsPayload = [
      {'id': 'sq1', 'store_id': 'str_sq', 'name_en': 'Tata Iodized Vacuum Salt', 'name_hi': 'टाटा नमक', 'category': 'Grocery', 'unit': '1 kg', 'price': 28.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 25},
      {'id': 'sq2', 'store_id': 'str_sq', 'name_en': 'Fresh Farm Potato', 'name_hi': 'आलू', 'category': 'Vegetables', 'unit': '1 kg', 'price': 33.0, 'image_url': '', 'in_stock': true, 'stock_quantity': 40},
    ];

    _StubResp handler(Uri uri, String method) {
      final path = uri.path;
      if (path.endsWith('/categories')) {
        return const _StubResp(200, [
          {'id': 'Grocery', 'name_en': 'Grocery', 'name_hi': 'किराना', 'icon_key': 'shopping_basket'},
          {'id': 'Vegetables', 'name_en': 'Vegetables', 'name_hi': 'सब्ज़ी', 'icon_key': 'eco'},
        ]);
      }
      if (path.endsWith('/stores/nearby')) {
        return const _StubResp(200, [storePayload]);
      }
      if (path.endsWith('/stores/str_sq/products')) {
        return const _StubResp(200, productsPayload);
      }
      if (path.endsWith('/orders/my') || path.endsWith('/notifications')) {
        return const _StubResp(200, []);
      }
      if (path.endsWith('/payments/capabilities')) {
        return const _StubResp(200, {'online_enabled': true, 'cod_enabled': true, 'saved_cards_enabled': false});
      }
      return const _StubResp(200, {});
    }

    void expectSquareFrames(String label) {
      final frames = find.byKey(const ValueKey('product_thumbnail_frame'));
      expect(frames, findsWidgets, reason: '$label must render shared CustomerSquareProductThumbnail');
      for (final element in frames.evaluate()) {
        final box = element.renderObject as RenderBox;
        expect(
          (box.size.width - box.size.height).abs(),
          lessThan(0.5),
          reason: '$label thumbnail must be 1:1 square, got ${box.size}',
        );
      }
      final images = find.descendant(of: frames, matching: find.byType(GBProductImage));
      expect(images, findsWidgets);
      for (final imgEl in images.evaluate()) {
        final w = imgEl.widget as GBProductImage;
        expect(w.fit, BoxFit.contain, reason: '$label thumbnail must use BoxFit.contain');
      }
    }

    await HttpOverrides.runZoned(() async {
      // 1. Home section & See All / Categories
      await tester.pumpWidget(_wrapApp(state, const MainNavScreen()));
      await tester.pumpAndSettle();
      expectSquareFrames('Home Daily Essentials section');

      // 2. Home Search results
      await tester.enterText(find.byType(TextField).first, 'Tata');
      await tester.pumpAndSettle();
      expectSquareFrames('Home Search results');
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pumpAndSettle();

      // 3. Open See All on Daily Essentials -> Categories listing
      await tester.tap(find.byKey(const ValueKey('see_all_daily_essentials')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories_product_grid')), findsOneWidget);
      expectSquareFrames('See All / Category listing');
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 4. StoreDetailsScreen store product list uses shared CustomerProductCard & square frame
      final storeModel = GBStore.fromJson(storePayload);
      await tester.pumpWidget(_wrapApp(state, StoreDetailsScreen(store: storeModel)));
      await tester.pumpAndSettle();
      expect(find.byType(CustomerProductCard), findsWidgets);
      expect(find.byType(GBProductCard), findsNothing);
      expectSquareFrames('Store product listing');
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _FakeClient(handler));
  });
}
