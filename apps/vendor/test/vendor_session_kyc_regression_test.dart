import 'dart:convert';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/splash_screen.dart';
import 'package:vendor/screens/vendor_auth_screen.dart';
import 'package:vendor/screens/vendor_onboarding_wizard.dart';
import 'package:vendor/state/vendor_session_store.dart';
import 'package:vendor/state/vendor_state.dart';

class _RegressionVendorApi extends GBApiClient {
  int refreshCalls = 0;
  int getCurrentUserCalls = 0;
  String? capturedRefreshToken;
  String? capturedQrData;

  ApiResponse<GBUser> Function(int call)? onGetCurrentUser;
  ApiResponse<Map<String, dynamic>> Function(String refresh)? onRefresh;
  ApiResponse<Map<String, dynamic>> Function(String? qrData)? onVerifyQr;

  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<bool>> logoutSession({String? refreshToken}) async {
    return ApiResponse(isSuccess: true, data: true, statusCode: 200);
  }

  @override
  Future<ApiResponse<GBUser>> getCurrentUser() async {
    getCurrentUserCalls += 1;
    if (onGetCurrentUser != null) return onGetCurrentUser!(getCurrentUserCalls);
    return ApiResponse(
      isSuccess: true,
      data: GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju Shop', role: 'vendor'),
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
        'access_token': 'rotated_access_v2',
        'refresh_token': 'rotated_refresh_v2',
        'user': GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju Shop', role: 'vendor').toJson(),
      },
    );
  }

  @override
  Future<ApiResponse<GBStore>> getMyStore() async =>
      ApiResponse(isSuccess: false, errorMessage: 'Store not found', statusCode: 404);

  @override
  Future<ApiResponse<List<GBOrder>>> getVendorOrders() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<List<GBProduct>>> getVendorProducts([String? storeId]) async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<Map<String, dynamic>>> getVendorFinances() async =>
      ApiResponse(isSuccess: true, data: const {}, statusCode: 200);

  @override
  Future<ApiResponse<List<GBCategory>>> getCategories() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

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
          'display_name': 'Chaturshi Bazar, Muzaffarpur, Bihar 843129',
          'latitude': 26.3245,
          'longitude': 85.2639,
          'village': 'Chaturshi',
          'landmark': 'Panchayat Bhawan',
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
    String role = 'vendor',
    bool consentAccepted = true,
    bool retryOnUnauthorized = true,
  }) async {
    capturedQrData = qrData;
    if (onVerifyQr != null) return onVerifyQr!(qrData);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'verified': true,
        'kyc_status': 'aadhaar_qr_verified',
        'verified_identity_name': 'Raju Kumar',
        'extracted_details': {
          'name': 'Raju Kumar',
          'masked_aadhaar': 'XXXX-XXXX-8910',
          'dob': '10-05-1990',
          'gender': 'M',
          'address_summary': 'Chaturshi, Muzaffarpur, Bihar',
        },
      },
    );
  }
}

Widget _wrapVendor(VendorAppState state, Widget child) {
  return VendorStateProvider(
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

  test('selectBestCameraAadhaarQr prioritizes numeric & B64 Secure QRs over URL/XML QRs', () {
    final numericSecureQr = '3051${List.filled(140, '9').join()}';
    final chosenNumeric = selectBestCameraAadhaarQr([
      (rawValue: 'https://uidai.gov.in/verify', rawBytes: null),
      (rawValue: '<PrintLetterBarcodeData uid="123456789012" name="Test"/>', rawBytes: null),
      (rawValue: numericSecureQr, rawBytes: null),
    ]);
    expect(chosenNumeric, isNotNull);
    expect(chosenNumeric!.isLikelySecureQr, isTrue);
    expect(chosenNumeric.payload, equals(numericSecureQr));

    // Binary compressed stream with zlib header 0x78 0x9c preserves rawBytes via B64:
    final binarySecureBytes = Uint8List.fromList([0x78, 0x9c, ...List.filled(64, 0xAB)]);
    final chosenBinary = selectBestCameraAadhaarQr([
      (rawValue: 'upi://pay?pa=test@oksbi', rawBytes: null),
      (rawValue: '\uFFFD\uFFFDcorrupted-utf8', rawBytes: binarySecureBytes),
    ]);
    expect(chosenBinary, isNotNull);
    expect(chosenBinary!.isLikelySecureQr, isTrue);
    expect(chosenBinary.payload, startsWith('B64:'));
    expect(base64Decode(chosenBinary.payload.substring(4)), equals(binarySecureBytes));
  });

  testWidgets('Aadhaar KYC simplified UI places Retry Scan directly below error & clears error on retry',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    var cameraAttempts = 0;
    final api = _RegressionVendorApi()
      ..onVerifyQr = (qrData) {
        if (qrData == 'bad_url_qr') {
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
            'verified_identity_name': 'Raju Kumar',
            'extracted_details': {
              'name': 'Raju Kumar',
              'masked_aadhaar': 'XXXX-XXXX-8910',
              'dob': '10-05-1990',
              'gender': 'M',
            },
          },
        );
      };

    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_v'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju', role: 'vendor');

    await tester.pumpWidget(
      _wrapVendor(
        state,
        VendorOnboardingWizard(
          onCaptureQrWithCamera: () async {
            cameraAttempts += 1;
            return cameraAttempts == 1 ? 'bad_url_qr' : '3051${List.filled(120, '7').join()}';
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Advance Step 0 -> Step 1 -> Step 2 (Aadhaar KYC)
    await tester.enterText(find.byKey(const Key('vendor_shop_name_field')), 'Gramin Store');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('vendor_wizard_place_search')));
    await tester.enterText(find.byKey(const Key('vendor_wizard_place_search')), 'Chaturshi');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('vendor_landmark_field')));
    await tester.enterText(find.byKey(const Key('vendor_landmark_field')), 'Near School');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Store Location'));
    await tester.pumpAndSettle();

    // Simplified collapsed Screen 1 copy & layout
    expect(find.text('Digital KYC'), findsWidgets);
    expect(find.text('Old Aadhaar cards are not supported. Use a new e-Aadhaar.'), findsOneWidget);
    expect(find.textContaining('Ready to Scan'), findsNothing);
    expect(find.byKey(const Key('btn_request_manual_kyc_review')), findsNothing);

    await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
    await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
    await tester.pumpAndSettle();

    final errorFinder = find.text('Scanned a payment or website link instead of your Aadhaar Secure QR.');
    expect(errorFinder, findsOneWidget);
    final scanFinder = find.byKey(const Key('btn_scan_aadhaar_qr_camera'));
    final uploadFinder = find.byKey(const Key('btn_upload_aadhaar_file'));
    expect(scanFinder, findsOneWidget);
    expect(uploadFinder, findsOneWidget);
    expect(find.byKey(const Key('link_other_identity_options')), findsNothing);
    expect(find.byKey(const Key('btn_request_manual_kyc_review')), findsNothing);
    expect(find.text('Other identity verification options'), findsNothing);
    expect(find.text('Request Manual Admin Review'), findsNothing);

    // Verify exact vertical order: Error Box -> Option 1 Scan -> Option 2 Upload
    final errorRect = tester.getRect(errorFinder);
    final scanRect = tester.getRect(scanFinder);
    final uploadRect = tester.getRect(uploadFinder);
    expect(errorRect.bottom, lessThanOrEqualTo(scanRect.top));
    expect(scanRect.bottom, lessThanOrEqualTo(uploadRect.top));

    // Tapping Option 1 again clears error & reopens camera scanner -> verifies
    await _scrollTo(tester, scanFinder);
    await tester.tap(scanFinder);
    await tester.pumpAndSettle();

    expect(cameraAttempts, equals(2));
    expect(errorFinder, findsNothing);
    expect(find.text('Verified'), findsOneWidget);
    expect(find.text('XXXX-XXXX-8910'), findsOneWidget);
  });

  testWidgets('Vendor migrates legacy token to secure storage, rotates refresh token on 401, and resumes onboarding without OTP',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'legacy_expired_access',
      // No gb_vendor_user cached to also test token-only hydration!
    });
    FlutterSecureStorage.setMockInitialValues({
      VendorSessionStore.secureRefreshKey: 'stored_refresh_v1',
    });

    final api = _RegressionVendorApi()
      ..onGetCurrentUser = (call) {
        if (call == 1) {
          return ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Expired access token');
        }
        return ApiResponse(
          isSuccess: true,
          statusCode: 200,
          data: GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju Shop', role: 'vendor'),
        );
      };

    final state = VendorAppState(apiClient: api, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_wrapVendor(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    // Never asked for OTP; rotated tokens saved securely & legacy SharedPreferences token cleared
    expect(find.byType(VendorAuthScreen), findsNothing);
    expect(find.byType(VendorOnboardingWizard), findsOneWidget);
    expect(api.refreshCalls, equals(1));
    expect(api.capturedRefreshToken, equals('stored_refresh_v1'));
    expect(state.authToken, equals('rotated_access_v2'));
    expect(state.refreshToken, equals('rotated_refresh_v2'));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_vendor_token'), isNull);
    const secure = FlutterSecureStorage();
    expect(await secure.read(key: VendorSessionStore.secureAccessKey), equals('rotated_access_v2'));
    expect(await secure.read(key: VendorSessionStore.secureRefreshKey), equals('rotated_refresh_v2'));
  });

  testWidgets('Transient 500 on startup preserves vendor session without forcing OTP', (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_user': jsonEncode(
        GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju Shop', role: 'vendor').toJson(),
      ),
    });
    FlutterSecureStorage.setMockInitialValues({
      VendorSessionStore.secureAccessKey: 'valid_access_v1',
      VendorSessionStore.secureRefreshKey: 'valid_refresh_v1',
    });

    final api = _RegressionVendorApi()
      ..onGetCurrentUser = (_) => ApiResponse(isSuccess: false, statusCode: 500, errorMessage: 'Server busy');
    final state = VendorAppState(apiClient: api, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_wrapVendor(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorAuthScreen), findsNothing);
    expect(find.byType(VendorOnboardingWizard), findsOneWidget);
    expect(state.authToken, equals('valid_access_v1'));
  });

  testWidgets('Incomplete vendor onboarding resumes at saved step after app restart and isolates different users',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    FlutterSecureStorage.setMockInitialValues({});
    final api = _RegressionVendorApi();

    final state1 = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true;
    await state1.setAuth(
      GBUser(id: 'u_v1', phone: '9800000001', name: 'User One', role: 'vendor'),
      'tok_u1',
      refreshToken: 'ref_u1',
    );

    await tester.pumpWidget(_wrapVendor(state1, const VendorOnboardingWizard()));
    await tester.pumpAndSettle();

    // Fill Step 0 and Step 1 to land on Step 2 (Aadhaar KYC)
    await tester.enterText(find.byKey(const Key('vendor_shop_name_field')), 'Gramin Mart');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('vendor_wizard_place_search')));
    await tester.enterText(find.byKey(const Key('vendor_wizard_place_search')), 'Chaturshi');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('vendor_landmark_field')));
    await tester.enterText(find.byKey(const Key('vendor_landmark_field')), 'Temple Chowk');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Store Location'));
    await tester.pumpAndSettle();
    expect(find.text('Digital KYC'), findsWidgets);

    // Tear down widget tree & verify user-scoped draft saved page == 2
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final savedDraftRaw = prefs.getString('gb_v_onboarding_draft_v2_u_v1');
    expect(savedDraftRaw, isNotNull);
    final savedDraft = jsonDecode(savedDraftRaw!) as Map<String, dynamic>;
    expect(savedDraft['page'], equals(2));
    expect(savedDraft['shop_name'], equals('Gramin Mart'));

    // Cold relaunch as same user u_v1: Splash skips OTP & resumes Step 2
    final relaunched = VendorAppState(apiClient: api, skipHostProbe: true);
    relaunched.init();
    await tester.pumpWidget(_wrapVendor(relaunched, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorAuthScreen), findsNothing);
    expect(find.byType(VendorOnboardingWizard), findsOneWidget);
    expect(find.text('Digital KYC'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // User u_v2 logging in must NEVER see u_v1's draft
    final state2 = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true;
    await state2.setAuth(
      GBUser(id: 'u_v2', phone: '9800000099', name: 'User Two', role: 'vendor'),
      'tok_u2',
      refreshToken: 'ref_u2',
    );
    await tester.pumpWidget(_wrapVendor(state2, const VendorOnboardingWizard()));
    await tester.pumpAndSettle();

    expect(find.text('Old Aadhaar cards are not supported. Use a new e-Aadhaar.'), findsNothing);
    expect(find.text('Gramin Mart'), findsNothing);
    final shopField = tester.widget<TextField>(find.byKey(const Key('vendor_shop_name_field')));
    expect(shopField.controller?.text ?? '', isEmpty);
  });

  testWidgets('Expired access token refreshes ONCE and retries KYC file upload cleanly without Session expired',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    FlutterSecureStorage.setMockInitialValues({});
    var verifyCalls = 0;
    final api = _RegressionVendorApi()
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
            'verified_identity_name': 'Raju Kumar',
            'extracted_details': {'name': 'Raju Kumar', 'masked_aadhaar': 'XXXX-XXXX-8910'},
          },
        );
      };
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'expired_access'
      ..refreshToken = 'valid_refresh'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju', role: 'vendor');

    final res = await state.verifyAadhaarQr(
      fileBytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
      fileName: 'eaadhaar.pdf',
    );
    expect(res['success'], isTrue);
    expect(api.refreshCalls, equals(1));
    expect(verifyCalls, equals(2));
    expect(state.authToken, equals('rotated_access_v2'));
    expect(state.refreshToken, equals('rotated_refresh_v2'));
  });

  testWidgets('Transient 503 during refresh preserves vendor session instead of logging out', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    FlutterSecureStorage.setMockInitialValues({});
    final api = _RegressionVendorApi();
    api.onVerifyQr = (_) => ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Expired');
    api.onRefresh = (_) => ApiResponse(isSuccess: false, statusCode: 503, errorMessage: 'Server busy');
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'expired_access'
      ..refreshToken = 'still_valid_refresh'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju', role: 'vendor');

    final res = await state.verifyAadhaarQr(qrData: '3051${List.filled(120, '7').join()}');
    expect(res['success'], isFalse);
    expect(res['sessionExpired'], isFalse);
    expect(state.authToken, equals('expired_access'));
    expect(state.currentUser, isNotNull);
  });

  testWidgets('Unrecoverable 401 clears dead session and routes Vendor to real OTP login (no KYC loop)',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_v_onboarding_draft_v2_u_v1': jsonEncode({
        'page': 2,
        'shop_name': 'Gramin Mart',
        'village': 'Chaturshi',
        'landmark': 'School',
        'district': 'Muzaffarpur',
        'lat': 26.32,
        'lng': 85.26,
        'location_confirmed': true,
      }),
    });
    FlutterSecureStorage.setMockInitialValues({});
    final api = _RegressionVendorApi();
    api.onVerifyQr = (_) => ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Expired');
    api.onRefresh = (_) => ApiResponse(isSuccess: false, statusCode: 401, errorMessage: 'Revoked refresh');
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'dead_access'
      ..refreshToken = 'dead_refresh'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju', role: 'vendor');

    await tester.pumpWidget(
      _wrapVendor(
        state,
        VendorOnboardingWizard(onCaptureQrWithCamera: () async => '3051${List.filled(120, '7').join()}'),
      ),
    );
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
    await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
    await tester.pumpAndSettle();

    expect(state.authToken, isNull);
    expect(state.refreshToken, isNull);
    expect(state.currentUser, isNull);
    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(find.byType(VendorOnboardingWizard), findsNothing);
  });
}
