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
import 'package:runner/screens/runner_active_delivery_screen.dart';
import 'package:runner/screens/runner_auth_screen.dart';
import 'package:runner/screens/runner_dashboard_screen.dart';
import 'package:runner/screens/runner_language_selection_screen.dart';
import 'package:runner/screens/runner_onboarding_wizard.dart';
import 'package:runner/state/runner_state.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

Widget _wrapRunner({
  required RunnerAppState state,
  required Widget child,
  required GlobalKey boundaryKey,
  ThemeMode themeMode = ThemeMode.light,
  String locale = 'hi',
}) {
  state.currentLocale = locale;
  return RunnerStateProvider(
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

  RunnerAppState buildSeededRunner() {
    final state = RunnerAppState();
    state.currentUser = GBUser(id: 'usr_r1', phone: '9800000003', name: 'संतोष कुमार', role: 'runner');
    state.authToken = 'test_runner_token';
    state.isApproved = true;
    state.isOnline = true;
    state.runnerProfile = {
      'id': 'rn_1',
      'full_name': 'संतोष कुमार',
      'vehicle_type': 'Motorcycle',
      'vehicle_number': 'BR-06-AB-1234',
      'village': 'Minapur',
      'district': 'Muzaffarpur',
      'is_online': true,
      'is_approved': true,
      'upi_id': 'santosh@oksbi',
    };
    final activeOrder = GBOrder(
      id: 'ord_run_9001',
      customerId: 'usr_c1',
      customerName: 'रामेश्वर कुमार',
      customerPhone: '9800000000',
      storeId: 'str_01',
      storeName: 'माँ शारदा किराना स्टोर चतुरसी',
      storePhone: '9800000001',
      runnerId: 'rn_1',
      runnerName: 'संतोष कुमार',
      deliveryAddress: 'Chaturshi, Near Gram Panchayat Bhavan, Minapur, Muzaffarpur',
      status: 'PACKED',
      distanceKm: 2.4,
      subtotal: 200.0,
      deliveryFee: 20.0,
      platformFee: 3.0,
      totalAmount: 223.0,
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
      deliveryOtp: '',
      runnerPayout: 16.0,
      placedAt: DateTime.now(),
      cancelUntil: DateTime.now(),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: [
        GBOrderItem(
          id: 'oi1',
          productId: 'p1',
          nameEn: 'Pure Kachhi Ghani Mustard Oil',
          nameHi: 'कच्ची घानी सरसों तेल',
          unit: '1 L',
          unitPrice: 144.0,
          quantity: 1,
          totalPrice: 144.0,
        ),
      ],
      timeline: const [],
    );
    state.activeJobs = [activeOrder];
    state.finances = {
      'total_delivery_earnings': 120.0,
      'today_earnings': 32.0,
      'weekly_earnings': 120.0,
      'total_paid': 60.0,
      'unpaid_balance': 60.0,
      'payout_status': 'PARTIALLY_PAID',
      'cod_collected_total': 450.0,
      'cod_remitted_total': 227.0,
      'cash_collected_to_remit': 223.0,
      'cash_in_hand': 223.0,
      'payout_history': [],
      'trips': [
        {
          'order_id': 'ord_prev_001',
          'store_name': 'माँ शारदा किराना स्टोर',
          'distance_km': 2.4,
          'runner_payout': 16.0,
          'payment_method': 'COD',
        }
      ],
    };
    return state;
  }

  testWidgets('Runner UI layout, overflow, sizes (360x800, 390x844, 412x915), EN/HI, Light/Dark audit', (tester) async {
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

        final state = buildSeededRunner();
        final screens = <String, Widget Function()>{
          'run_lang': () => const RunnerLanguageSelectionScreen(),
          'run_auth': () => const RunnerAuthScreen(),
          'run_onboard': () => const RunnerOnboardingWizard(),
          'run_dash': () => const RunnerDashboardScreen(),
          'run_active': () => RunnerActiveDeliveryScreen(order: state.activeJobs.first),
        };

        for (final entry in screens.entries) {
          for (final locale in ['hi', 'en']) {
            final key = GlobalKey();
            final before = layoutErrors.length;
            await tester.pumpWidget(
              _wrapRunner(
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
      print('RUNNER_AUDIT_TOTAL_ERRORS=${layoutErrors.length}');
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
    expect(layoutErrors, isEmpty, reason: 'Runner layout errors: $layoutErrors');
  });
}
