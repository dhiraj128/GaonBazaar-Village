import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/runner_auth_screen.dart';
import 'package:runner/screens/runner_onboarding_wizard.dart';
import 'package:runner/screens/splash_screen.dart';
import 'package:runner/state/runner_session_store.dart';
import 'package:runner/state/runner_state.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _SilentHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _SilentTileHttpClient();
}

class _SilentTileHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _SilentHttpRequest();
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _SilentHttpRequest();
}

class _SilentHttpRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _SilentHttpHeaders();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<HttpClientResponse> close() async => _SilentHttpResponse();
}

class _SilentHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SilentHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  int get statusCode => 200;
  @override
  int get contentLength => _kTransparentPng.length;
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
    return Stream<List<int>>.value(_kTransparentPng).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RegressionRunnerApi extends GBApiClient {
  int refreshCalls = 0;
  int getCurrentUserCalls = 0;
  String? capturedRefreshToken;
  bool logoutCalled = false;

  ApiResponse<GBUser> Function(int call)? onGetCurrentUser;
  ApiResponse<Map<String, dynamic>> Function(String refresh)? onRefresh;
  ApiResponse<Map<String, dynamic>> Function(String? qrData)? onVerifyQr;

  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<bool>> logoutSession({String? refreshToken}) async {
    logoutCalled = true;
    capturedRefreshToken = refreshToken;
    return ApiResponse(isSuccess: true, data: true, statusCode: 200);
  }

  @override
  Future<ApiResponse<GBUser>> getCurrentUser() async {
    getCurrentUserCalls += 1;
    if (onGetCurrentUser != null) return onGetCurrentUser!(getCurrentUserCalls);
    return ApiResponse(
      isSuccess: true,
      data: GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh Partner', role: 'runner'),
      statusCode: 200,
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> refreshSessionToken(String refreshToken) async {
    refreshCalls += 1;
    capturedRefreshToken = refreshToken;
    if (onRefresh != null) return onRefresh!(refreshToken);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'access_token': 'rotated_runner_access',
        'refresh_token': 'rotated_runner_refresh',
        'user': GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh Partner', role: 'runner').toJson(),
      },
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> getRunnerMe() async =>
      ApiResponse(isSuccess: false, errorMessage: 'Runner profile not found', statusCode: 404);

  @override
  Future<ApiResponse<List<GBOrder>>> getRunnerJobs() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<Map<String, dynamic>>> getRunnerFinances() async =>
      ApiResponse(isSuccess: true, data: const {}, statusCode: 200);

  @override
  Future<ApiResponse<List<GBNotification>>> getNotifications() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<List<Map<String, dynamic>>>> searchAddressPlaces(
    String query, {
    double? lat,
    double? lng,
  }) async {
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: [
        {
          'display_name': 'Chaturshi Gram Panchayat, Minapur, Muzaffarpur',
          'latitude': 26.32455,
          'longitude': 85.26390,
          'village': 'Chaturshi',
          'panchayat': 'Chaturshi Gram Panchayat',
          'block': 'Minapur',
          'district': 'Muzaffarpur',
          'state': 'Bihar',
          'pin_code': '843129',
        },
      ],
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> verifyAadhaarQr({
    String? qrData,
    String? fileBase64,
    String? fileName,
    String? pdfPassword,
    String? shareCode,
    String role = 'runner',
    bool consentAccepted = true,
    bool retryOnUnauthorized = true,
  }) async {
    if (onVerifyQr != null) return onVerifyQr!(qrData);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'verified': true,
        'kyc_status': 'aadhaar_qr_verified',
        'verified_identity_name': 'Mahesh Yadav',
        'extracted_details': {
          'name': 'Mahesh Yadav',
          'masked_aadhaar': 'XXXX-XXXX-7741',
          'dob': '02-04-1992',
          'gender': 'M',
          'address_summary': 'Chaturshi, Muzaffarpur, Bihar',
        },
      },
    );
  }
}

Widget _wrapRunner(RunnerAppState state, Widget child) {
  return RunnerStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (context, _) => MaterialApp(
        theme: GBTheme.lightTheme,
        locale: Locale(state.currentLocale),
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

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  final verticalScrollable = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: verticalScrollable.first,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('Runner Aadhaar KYC places Retry Scan below error & clears error when retrying camera scan',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    var cameraAttempts = 0;
    final api = _RegressionRunnerApi()
      ..onVerifyQr = (qrData) {
        if (qrData == 'https://upi.pay?pa=test') {
          return ApiResponse(
            isSuccess: false,
            statusCode: 400,
            errorMessage: 'Scanned a payment or website link instead of your Aadhaar Secure QR.',
          );
        }
        return ApiResponse(
          isSuccess: true,
          statusCode: 200,
          data: {
            'verified': true,
            'verified_identity_name': 'Mahesh Yadav',
            'extracted_details': {
              'name': 'Mahesh Yadav',
              'masked_aadhaar': 'XXXX-XXXX-7741',
              'dob': '02-04-1992',
              'gender': 'M',
            },
          },
        );
      };

    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner');

    await HttpOverrides.runWithHttpOverrides(() async {
      await tester.pumpWidget(
        _wrapRunner(
          state,
          RunnerOnboardingWizard(
            onCaptureQrWithCamera: () async {
              cameraAttempts += 1;
              return cameraAttempts == 1
                  ? 'https://upi.pay?pa=test'
                  : '3051${List.filled(120, '8').join()}';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byKey(const Key('vehicle_option_bicycle')));
      await tester.tap(find.byKey(const Key('vehicle_option_bicycle')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byKey(const Key('runner_wizard_area_search')));
      await tester.enterText(find.byKey(const Key('runner_wizard_area_search')), 'Chaturshi');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Delivery Area'));
      await tester.pumpAndSettle();

      expect(find.text('Digital KYC'), findsWidgets);
      expect(find.textContaining('Ready to Scan'), findsNothing);

      await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.pumpAndSettle();

      final errorFinder = find.text('Scanned a payment or website link instead of your Aadhaar Secure QR.');
      final scanFinder = find.byKey(const Key('btn_scan_aadhaar_qr_camera'));
      final uploadFinder = find.byKey(const Key('btn_upload_aadhaar_file'));
      expect(errorFinder, findsOneWidget);
      expect(scanFinder, findsOneWidget);
      expect(tester.getRect(errorFinder).bottom, lessThanOrEqualTo(tester.getRect(scanFinder).top));
      expect(tester.getRect(scanFinder).bottom, lessThanOrEqualTo(tester.getRect(uploadFinder).top));

      await _scrollTo(tester, scanFinder);
      await tester.tap(scanFinder);
      await tester.pumpAndSettle();

      expect(cameraAttempts, equals(2));
      expect(errorFinder, findsNothing);
      expect(find.text('Verified'), findsOneWidget);
      expect(find.text('XXXX-XXXX-7741'), findsOneWidget);
    }, _SilentHttpOverrides());
  });

  testWidgets('Runner migrates legacy token, rotates refresh token on 401, and logout clears secure storage',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'hi',
      'gb_runner_token': 'legacy_runner_jwt',
    });
    FlutterSecureStorage.setMockInitialValues({
      RunnerSessionStore.secureRefreshKey: 'runner_refresh_v1',
    });

    final api = _RegressionRunnerApi()
      ..onGetCurrentUser = (call) {
        if (call == 1) {
          return ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Expired token');
        }
        return ApiResponse(
          isSuccess: true,
          statusCode: 200,
          data: GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh Partner', role: 'runner'),
        );
      };

    final state = RunnerAppState(apiClient: api, skipHostProbe: true);
    state.init();

    await HttpOverrides.runWithHttpOverrides(() async {
      await tester.pumpWidget(_wrapRunner(state, const RunnerSplashScreen()));
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pumpAndSettle();

      expect(find.byType(RunnerAuthScreen), findsNothing);
      expect(find.byType(RunnerOnboardingWizard), findsOneWidget);
      expect(api.refreshCalls, equals(1));
      expect(state.authToken, equals('rotated_runner_access'));
      expect(state.refreshToken, equals('rotated_runner_refresh'));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('gb_runner_token'), isNull);
      const secure = FlutterSecureStorage();
      expect(await secure.read(key: RunnerSessionStore.secureAccessKey), equals('rotated_runner_access'));
      expect(await secure.read(key: RunnerSessionStore.secureRefreshKey), equals('rotated_runner_refresh'));

      await state.logout();
      expect(api.logoutCalled, isTrue);
      expect(api.capturedRefreshToken, equals('rotated_runner_refresh'));
      expect(await secure.read(key: RunnerSessionStore.secureAccessKey), isNull);
      expect(await secure.read(key: RunnerSessionStore.secureRefreshKey), isNull);
      expect(prefs.getString('gb_runner_locale'), equals('hi'));
    }, _SilentHttpOverrides());
  });

  testWidgets('Incomplete runner onboarding resumes exact step across restart and isolates user drafts',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    FlutterSecureStorage.setMockInitialValues({});
    final api = _RegressionRunnerApi();

    final state1 = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true;
    await state1.setAuth(
      GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner'),
      'tok_r1',
      refreshToken: 'ref_r1',
    );

    await HttpOverrides.runWithHttpOverrides(() async {
      await tester.pumpWidget(_wrapRunner(state1, const RunnerOnboardingWizard()));
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byKey(const Key('vehicle_option_bicycle')));
      await tester.tap(find.byKey(const Key('vehicle_option_bicycle')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byKey(const Key('runner_wizard_area_search')));
      await tester.enterText(find.byKey(const Key('runner_wizard_area_search')), 'Chaturshi');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Delivery Area'));
      await tester.pumpAndSettle();

      expect(find.text('Digital KYC'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      final savedDraftRaw = prefs.getString('gb_r_onboarding_draft_v2_u_r1');
      expect(savedDraftRaw, isNotNull);
      final savedDraft = jsonDecode(savedDraftRaw!) as Map<String, dynamic>;
      expect(savedDraft['page'], equals(2));
      expect(savedDraft['vehicle_type'], equals('Bicycle'));

      final relaunched = RunnerAppState(apiClient: api, skipHostProbe: true);
      relaunched.init();
      await tester.pumpWidget(_wrapRunner(relaunched, const RunnerSplashScreen()));
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pumpAndSettle();

      expect(find.byType(RunnerAuthScreen), findsNothing);
      expect(find.byType(RunnerOnboardingWizard), findsOneWidget);
      expect(find.text('Digital KYC'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final state2 = RunnerAppState(apiClient: api, skipHostProbe: true)
        ..currentLocale = 'en'
        ..hasSavedLocale = true;
      await state2.setAuth(
        GBUser(id: 'u_r2', phone: '9800000098', name: 'Runner Two', role: 'runner'),
        'tok_r2',
        refreshToken: 'ref_r2',
      );
      await tester.pumpWidget(_wrapRunner(state2, const RunnerOnboardingWizard()));
      await tester.pumpAndSettle();
      expect(find.text('Old Aadhaar cards are not supported. Use a new e-Aadhaar.'), findsNothing);
      expect(find.byKey(const Key('vehicle_option_bicycle')), findsOneWidget);
    }, _SilentHttpOverrides());
  });

  testWidgets('Expired access token refreshes ONCE and retries Runner KYC upload cleanly without Session expired',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    FlutterSecureStorage.setMockInitialValues({});
    var verifyCalls = 0;
    final api = _RegressionRunnerApi()
      ..onVerifyQr = (qrData) {
        verifyCalls += 1;
        if (verifyCalls == 1) {
          return ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Invalid or expired authentication token');
        }
        return ApiResponse(
          isSuccess: true,
          statusCode: 200,
          data: {
            'verified': true,
            'verified_identity_name': 'Mahesh Yadav',
            'extracted_details': {'name': 'Mahesh Yadav', 'masked_aadhaar': 'XXXX-XXXX-7741'},
          },
        );
      };
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'expired_access'
      ..refreshToken = 'valid_refresh'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner');

    final res = await state.verifyAadhaarQr(
      fileBytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
      fileName: 'eaadhaar.pdf',
    );
    expect(res['success'], isTrue);
    expect(api.refreshCalls, equals(1));
    expect(verifyCalls, equals(2));
    expect(state.authToken, equals('rotated_runner_access'));
    expect(state.refreshToken, equals('rotated_runner_refresh'));
  });

  testWidgets('Transient 503 during refresh preserves runner session instead of logging out', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    FlutterSecureStorage.setMockInitialValues({});
    final api = _RegressionRunnerApi();
    api.onVerifyQr = (_) => ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Expired');
    api.onRefresh = (_) => ApiResponse(isSuccess: false, statusCode: 503, errorMessage: 'Server busy');
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'expired_access'
      ..refreshToken = 'still_valid_refresh'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner');

    final res = await state.verifyAadhaarQr(qrData: '3051${List.filled(120, '8').join()}');
    expect(res['success'], isFalse);
    expect(res['sessionExpired'], isFalse);
    expect(state.authToken, equals('expired_access'));
    expect(state.currentUser, isNotNull);
  });

  testWidgets('Unrecoverable 401 clears dead session and routes Runner to real OTP login (no KYC loop)',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_r_onboarding_draft_v2_u_r1': jsonEncode({
        'page': 2,
        'vehicle_type': 'Bicycle',
        'village': 'Chaturshi',
        'district': 'Muzaffarpur',
        'lat': 26.32,
        'lng': 85.26,
        'service_area_confirmed': true,
      }),
    });
    FlutterSecureStorage.setMockInitialValues({});
    final api = _RegressionRunnerApi();
    api.onVerifyQr = (_) => ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Expired');
    api.onRefresh = (_) => ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Revoked refresh');
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'dead_access'
      ..refreshToken = 'dead_refresh'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner');

    await HttpOverrides.runWithHttpOverrides(() async {
      await tester.pumpWidget(
        _wrapRunner(
          state,
          RunnerOnboardingWizard(onCaptureQrWithCamera: () async => '3051${List.filled(120, '8').join()}'),
        ),
      );
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.pumpAndSettle();

      expect(state.authToken, isNull);
      expect(state.refreshToken, isNull);
      expect(state.currentUser, isNull);
      expect(find.byType(RunnerAuthScreen), findsOneWidget);
      expect(find.byType(RunnerOnboardingWizard), findsNothing);
    }, _SilentHttpOverrides());
  });
}
