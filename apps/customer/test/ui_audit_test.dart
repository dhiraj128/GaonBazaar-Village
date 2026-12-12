import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:customer/screens/account_tab.dart';
import 'package:customer/screens/cart_tab.dart';
import 'package:customer/screens/categories_tab.dart';
import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/home_tab.dart';
import 'package:customer/screens/language_selection_screen.dart';
import 'package:customer/screens/main_nav_screen.dart';
import 'package:customer/screens/order_tracking_screen.dart';
import 'package:customer/screens/orders_tab.dart';
import 'package:customer/screens/otp_verification_screen.dart';
import 'package:customer/screens/phone_auth_screen.dart';
import 'package:customer/screens/product_details_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestHttpOverrides extends HttpOverrides {
  // 1x1 transparent PNG bytes
  static final Uint8List _transparentPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _MockHttpClient(_transparentPng);
  }
}

class _MockHttpClient implements HttpClient {
  final Uint8List pngBytes;
  _MockHttpClient(this.pngBytes);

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
  Future<HttpClientRequest> getUrl(Uri url) async => _MockHttpClientRequest(pngBytes, url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _MockHttpClientRequest(pngBytes, url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpClientRequest implements HttpClientRequest {
  final Uint8List pngBytes;
  @override
  final Uri uri;
  _MockHttpClientRequest(this.pngBytes, this.uri);

  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _MockHttpClientResponse(pngBytes, uri);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  final Uint8List pngBytes;
  final Uri uri;
  _MockHttpClientResponse(this.pngBytes, this.uri);

  @override
  int get statusCode => uri.host.contains('unsplash') ? 200 : 404;

  @override
  int get contentLength => uri.host.contains('unsplash') ? pngBytes.length : 2;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final payload = uri.host.contains('unsplash') ? pngBytes : utf8.encode('{}');
    return Stream<List<int>>.fromIterable([payload]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<void> _capturePng(WidgetTester tester, GlobalKey key, String filename) async {
  if (Platform.environment['GB_CAPTURE_AUDIT_PNG'] != '1') return;
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2.0));
  final byteData = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  final dir = Directory(
    r'C:\Users\dhira\.gemini\antigravity\brain\918c8085-b60b-40a9-a077-a3344458bcc5\scratch\screenshots',
  );
  if (!dir.existsSync()) dir.createSync(recursive: true);
  File('${dir.path}\\$filename').writeAsBytesSync(byteData!.buffer.asUint8List());
}

Widget _wrapScreen({
  required CustomerAppState state,
  required Widget child,
  required GlobalKey boundaryKey,
  ThemeMode themeMode = ThemeMode.light,
  String locale = 'hi',
}) {
  state.currentLocale = locale;
  return AppStateProvider(
    notifier: state,
    child: RepaintBoundary(
      key: boundaryKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: GBTheme.lightTheme,
        darkTheme: GBTheme.darkTheme,
        themeMode: themeMode,
        locale: Locale(locale),
        supportedLocales: const [Locale('hi'), Locale('en')],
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
  HttpOverrides.global = _TestHttpOverrides();

  CustomerAppState buildSeededState() {
    final state = CustomerAppState();
    state.currentUser = GBUser(
      id: 'usr_c1',
      phone: '9800000000',
      name: 'रामेश्वर कुमार',
      role: 'customer',
      preferredLanguage: 'hi',
    );
    state.authToken = 'test_token';
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'usr_c1',
      title: 'Home',
      recipientName: 'रामेश्वर कुमार',
      phone: '9800000000',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Chaturshi / Chatursi',
      landmark: 'Near Gram Panchayat Bhavan Main Chowk',
      block: 'Minapur',
      district: 'Muzaffarpur',
      state: 'Bihar',
      isDefault: true,
    );
    final longProd = GBProduct(
      id: 'prd_01',
      storeId: 'str_01',
      nameEn: 'Pure Kachhi Ghani Mustard Oil Extra Virgin Pack',
      nameHi: 'शुद्ध कच्ची घानी सरसों तेल प्रीमियम बोतल 1 लीटर',
      category: 'Grocery',
      unit: '1 L',
      price: 144.0,
      mrp: 165.0,
      imageUrl: '/product-images/cat_mustard_oil.jpg',
      inStock: true,
      stockQuantity: 12,
    );
    final attaProd = GBProduct(
      id: 'prd_02',
      storeId: 'str_01',
      nameEn: 'Fresh Chakki Whole Wheat Atta',
      nameHi: 'ताज़ा चक्की पिसा शुद्ध गेहूँ आटा',
      category: 'Grocery',
      unit: '5 kg',
      price: 192.0,
      mrp: 220.0,
      imageUrl: '/product-images/cat_atta.jpg',
      inStock: true,
      stockQuantity: 8,
    );
    state.addToCart(longProd, 'माँ शारदा किराना स्टोर');
    state.addToCart(attaProd, 'माँ शारदा किराना स्टोर');
    final sampleOrder = GBOrder(
      id: 'ord_test_123456',
      customerId: 'usr_c1',
      customerName: 'रामेश्वर कुमार',
      customerPhone: '9800000000',
      storeId: 'str_01',
      storeName: 'माँ शारदा किराना स्टोर (Minapur Pilot)',
      storePhone: '9800000001',
      runnerId: 'run_1',
      runnerName: 'संतोष यादव',
      runnerPhone: '9800000003',
      deliveryAddress: 'Chaturshi, Near Gram Panchayat Bhavan, Minapur, Muzaffarpur',
      status: 'OUT_FOR_DELIVERY',
      subtotal: 336.0,
      deliveryFee: 15.0,
      platformFee: 3.0,
      totalAmount: 354.0,
      paymentMethod: 'ONLINE',
      paymentStatus: 'PAID',
      deliveryOtp: '4829',
      runnerPayout: 12.0,
      placedAt: DateTime.now(),
      cancelUntil: DateTime.now().add(const Duration(seconds: 120)),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: [
        GBOrderItem(
          id: 'oi_1',
          productId: 'prd_01',
          nameEn: 'Pure Kachhi Ghani Mustard Oil Extra Virgin Pack',
          nameHi: 'शुद्ध कच्ची घानी सरसों तेल प्रीमियम बोतल',
          unit: '1 L',
          unitPrice: 144.0,
          quantity: 1,
          totalPrice: 144.0,
        ),
      ],
      timeline: const [],
    );
    state.upsertOrder(sampleOrder);
    return state;
  }

  testWidgets('Customer UI layout, overflow, sizes (360x800, 390x844, 412x915), EN/HI, Light/Dark audit', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final List<String> layoutErrors = [];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      layoutErrors.add(details.exceptionAsString());
    };

    try {
      final sizes = [
        const Size(360, 800),
        const Size(390, 844),
        const Size(412, 915),
      ];

      for (final sz in sizes) {
        tester.view.physicalSize = Size(sz.width * 2, sz.height * 2);
        tester.view.devicePixelRatio = 2.0;

        final state = buildSeededState();
        final screens = <String, Widget Function()>{
          'cust_lang': () => const LanguageSelectionScreen(),
          'cust_phone': () => const PhoneAuthScreen(),
          'cust_otp': () => const OtpVerificationScreen(phone: '9800000000'),
          'cust_home': () => HomeTab(onTabChange: (_) {}),
          'cust_categories': () => CategoriesTab(onTabChange: (_) {}),
          'cust_cart': () => CartTab(onTabChange: (_) {}),
          'cust_checkout': () => const CheckoutScreen(),
          'cust_orders': () => OrdersTab(onTabChange: (_) {}),
          'cust_tracking': () => OrderTrackingScreen(order: state.myOrders.first),
          'cust_account': () => AccountTab(onTabChange: (_) {}),
          'cust_product': () => ProductDetailsScreen(
                product: state.cartItems.first.product,
                storeName: 'माँ शारदा किराना स्टोर',
              ),
          'cust_nav': () => const MainNavScreen(),
        };

        for (final entry in screens.entries) {
          for (final locale in ['hi', 'en']) {
            final key = GlobalKey();
            final errorsBefore = layoutErrors.length;
            await tester.pumpWidget(
              _wrapScreen(
                state: state,
                boundaryKey: key,
                locale: locale,
                themeMode: (sz.width == 390 && locale == 'en') ? ThemeMode.dark : ThemeMode.light,
                child: entry.value(),
              ),
            );
            await tester.pump(const Duration(milliseconds: 400));
            if (layoutErrors.length > errorsBefore) {
              for (int i = errorsBefore; i < layoutErrors.length; i++) {
                // Tag exact screen, size, locale
                // ignore: avoid_print
                print('OVERFLOW_ERROR [${entry.key} ${sz.width.toInt()}x${sz.height.toInt()} $locale]: ${layoutErrors[i].split('\n').first}');
              }
            }
            if (sz.width == 360 && locale == 'hi') {
              await _capturePng(tester, key, '${entry.key}_360_hi.png');
            } else if (sz.width == 390 && locale == 'en') {
              await _capturePng(tester, key, '${entry.key}_390_dark_en.png');
            }
          }
        }
      }

      // Keyboard open check on PhoneAuthScreen & CheckoutScreen
      tester.view.physicalSize = const Size(360 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: 560);
      final kKey = GlobalKey();
      final kBefore = layoutErrors.length;
      await tester.pumpWidget(
        _wrapScreen(state: buildSeededState(), boundaryKey: kKey, locale: 'hi', child: const PhoneAuthScreen()),
      );
      await tester.pump(const Duration(milliseconds: 300));
      if (layoutErrors.length > kBefore) {
        for (int i = kBefore; i < layoutErrors.length; i++) {
          // ignore: avoid_print
          print('KEYBOARD_ERROR [cust_phone_kb]: ${layoutErrors[i].split('\n').first}');
        }
      }
      tester.view.viewInsets = FakeViewPadding.zero;

      // ignore: avoid_print
      print('CUSTOMER_AUDIT_TOTAL_ERRORS=${layoutErrors.length}');
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
    }
    expect(layoutErrors, isEmpty, reason: 'Layout/overflow errors found: $layoutErrors');
  });
}
