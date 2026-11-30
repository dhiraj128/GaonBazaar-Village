import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/vendor_auth_screen.dart';
import 'package:vendor/screens/vendor_dashboard_screen.dart';
import 'package:vendor/screens/vendor_inventory_screen.dart';
import 'package:vendor/screens/vendor_language_selection_screen.dart';
import 'package:vendor/screens/vendor_onboarding_wizard.dart';
import 'package:vendor/screens/vendor_settlements_screen.dart';
import 'package:vendor/state/vendor_state.dart';

class _TestHttpOverrides extends HttpOverrides {
  static final Uint8List _transparentPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );
  @override
  HttpClient createHttpClient(SecurityContext? context) => _MockHttpClient(_transparentPng);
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
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    final payload = uri.host.contains('unsplash') ? pngBytes : utf8.encode('{}');
    return Stream<List<int>>.fromIterable([payload])
        .listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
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

Widget _wrapVendor({
  required VendorAppState state,
  required Widget child,
  required GlobalKey boundaryKey,
  ThemeMode themeMode = ThemeMode.light,
  String locale = 'hi',
}) {
  state.currentLocale = locale;
  return VendorStateProvider(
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

  VendorAppState buildSeededVendor() {
    final state = VendorAppState();
    state.currentUser = GBUser(id: 'usr_v1', phone: '9800000001', name: 'राजू प्रसाद', role: 'vendor');
    state.authToken = 'test_vendor_token';
    state.isStoreApproved = true;
    state.isStoreOnline = true;
    state.myStore = GBStore(
      id: 'str_01',
      ownerId: 'usr_v1',
      shopName: 'माँ शारदा किराना स्टोर चतुरसी',
      ownerName: 'राजू प्रसाद',
      category: 'Grocery',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
      isOnline: true,
      isApproved: true,
      upiId: 'raju@oksbi',
    );
    state.myProducts = [
      GBProduct(
        id: 'p1',
        storeId: 'str_01',
        nameEn: 'Pure Kachhi Ghani Mustard Oil Extra Virgin Pack',
        nameHi: 'शुद्ध कच्ची घानी सरसों तेल प्रीमियम बोतल 1 लीटर',
        category: 'Grocery',
        unit: '1 L',
        price: 144.0,
        mrp: 165.0,
        imageUrl: 'https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?w=400',
        inStock: true,
        stockQuantity: 15,
      ),
    ];
    state.storeOrders = [
      GBOrder(
        id: 'ord_vend_1001',
        customerId: 'usr_c1',
        storeId: 'str_01',
        storeName: 'माँ शारदा किराना स्टोर',
        deliveryAddress: 'Chaturshi, Minapur, Muzaffarpur',
        status: 'PLACED',
        subtotal: 200.0,
        deliveryFee: 15.0,
        platformFee: 3.0,
        totalAmount: 218.0,
        paymentMethod: 'COD',
        paymentStatus: 'PENDING',
        deliveryOtp: '1234',
        placedAt: DateTime.now(),
        cancelUntil: DateTime.now().add(const Duration(minutes: 3)),
        canCancel: true,
        cancelSecondsRemaining: 120,
        items: [
          GBOrderItem(
            id: 'oi1',
            productId: 'p1',
            nameEn: 'Pure Kachhi Ghani Mustard Oil Extra Virgin Pack',
            nameHi: 'शुद्ध कच्ची घानी सरसों तेल प्रीमियम बोतल 1 लीटर',
            unit: '1 L',
            unitPrice: 144.0,
            quantity: 1,
            totalPrice: 144.0,
          ),
        ],
        timeline: const [],
      ),
    ];
    state.finances = {
      'gross_sales': 1000.0,
      'online_processing_deduction': 10.0,
      'online_processing_gst': 1.8,
      'total_eligible_earnings': 988.2,
      'total_paid': 500.0,
      'unpaid_balance': 488.2,
      'payout_status': 'PARTIALLY_PAID',
      'today_sales': 200.0,
      'weekly_sales': 988.2,
      'total_delivered_orders': 4,
      'upi_id': 'raju@oksbi',
      'payout_history': [
        {
          'id': 'pay_1',
          'amount': 500.0,
          'payment_method': 'UPI',
          'transaction_reference': 'UTR1234567890',
          'payment_date': '2026-11-30T10:00:00Z',
          'notes': 'Weekly cycle partial settlement',
        }
      ],
      'recent_settlements': [
        {
          'order_id': 'ord_vend_1001',
          'date': '30 Nov 2026, 12:30 PM',
          'amount': '₹97.64',
          'status': 'Paid (Razorpay UPI)',
          'admin_payout_status': 'Awaiting Admin Weekly Payout',
          'total_deduction': 2.36,
          'deduction_amount': '₹2.00',
          'gst_amount': '₹0.36',
        }
      ],
    };
    return state;
  }

  testWidgets('Vendor UI layout, overflow, sizes (360x800, 390x844, 412x915), EN/HI, Light/Dark audit', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final List<String> layoutErrors = [];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      layoutErrors.add(details.exceptionAsString());
    };

    try {
      for (final sz in [const Size(360, 800), const Size(390, 844), const Size(412, 915)]) {
        tester.view.physicalSize = Size(sz.width * 2, sz.height * 2);
        tester.view.devicePixelRatio = 2.0;

        final state = buildSeededVendor();
        final screens = <String, Widget Function()>{
          'vend_lang': () => const VendorLanguageSelectionScreen(),
          'vend_auth': () => const VendorAuthScreen(),
          'vend_onboard': () => const VendorOnboardingWizard(),
          'vend_dash': () => const VendorDashboardScreen(),
          'vend_inv': () => const VendorInventoryScreen(),
          'vend_settle': () => const VendorSettlementsScreen(),
        };

        for (final entry in screens.entries) {
          for (final locale in ['hi', 'en']) {
            final key = GlobalKey();
            final before = layoutErrors.length;
            await tester.pumpWidget(
              _wrapVendor(
                state: state,
                boundaryKey: key,
                locale: locale,
                themeMode: (sz.width == 390 && locale == 'en') ? ThemeMode.dark : ThemeMode.light,
                child: entry.value(),
              ),
            );
            await tester.pump(const Duration(milliseconds: 400));
            if (layoutErrors.length > before) {
              for (int i = before; i < layoutErrors.length; i++) {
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
      // ignore: avoid_print
      print('VENDOR_AUDIT_TOTAL_ERRORS=${layoutErrors.length}');
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
    expect(layoutErrors, isEmpty, reason: 'Vendor layout errors: $layoutErrors');
  });
}
