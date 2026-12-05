import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/runner_onboarding_wizard.dart';
import 'package:runner/screens/runner_pending_approval_screen.dart';
import 'package:runner/state/runner_state.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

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

class _ManualKycRunnerApi extends GBApiClient {
  Map<String, dynamic>? capturedManualPayload;
  Map<String, dynamic>? capturedOnboardPayload;

  @override
  Future<void> probeAndSelectHost() async {}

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
  }) async {
    return ApiResponse(
      isSuccess: false,
      statusCode: 400,
      errorMessage: 'LEGACY_XML_UNSIGNED: This older Aadhaar QR has no UIDAI digital signature.',
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> submitManualAadhaarKyc({
    required String fullName,
    required String dob,
    String? last4Digits,
    required String aadhaarFrontBase64,
    String? aadhaarFrontFileName,
    required String aadhaarBackBase64,
    String? aadhaarBackFileName,
    String? selfieBase64,
    String? selfieFileName,
    String role = 'runner',
    bool consentAccepted = true,
  }) async {
    capturedManualPayload = {
      'full_name': fullName,
      'dob': dob,
      'last_4_digits': last4Digits,
      'role': role,
    };
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'submitted': true,
        'status': 'MANUAL_REVIEW_PENDING',
        'kyc_status': 'manual_review_pending',
        'digital_signature_verified': false,
        'manual_review_submitted': true,
        'name': fullName,
        'dob': dob,
        'age_years': 30,
        'masked_aadhaar': last4Digits != null ? 'XXXX-XXXX-$last4Digits' : null,
      },
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> onboardRunner(Map<String, dynamic> runnerData) async {
    capturedOnboardPayload = Map<String, dynamic>.from(runnerData);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'id': 'rn_manual_1',
        'full_name': runnerData['full_name'] ?? 'Bhola Kumar',
        'vehicle_type': runnerData['vehicle_type'] ?? 'Bicycle',
        'is_approved': false,
        'onboarding_submitted': true,
        'is_online': false,
        'kyc_status': 'manual_review_pending',
        'aadhaar_verified': false,
        'manual_kyc_submitted': true,
        'service_area_latitude': runnerData['service_area_latitude'],
        'service_area_longitude': runnerData['service_area_longitude'],
        'service_area_village': runnerData['service_area_village'],
        'payout_method': runnerData['payout_method'],
        'payout_verification_status': 'PENDING_VERIFICATION',
        'has_payout_account': true,
      },
    );
  }
}

Widget _wrapRunner(RunnerAppState state, Widget home) {
  return RunnerStateProvider(
    notifier: state,
    child: MaterialApp(
      theme: GBTheme.lightTheme,
      locale: Locale(state.currentLocale),
      supportedLocales: const [Locale('en'), Locale('hi')],
      localizationsDelegates: const [
        GBLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
    ),
  );
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final outer = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  await tester.scrollUntilVisible(target, 180, scrollable: outer.first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Runner QR-first -> legacy QR fails -> UIDAI link + Manual 18+ age check + honest Pending Admin Review in Hindi-only mode',
    (tester) async {
      SharedPreferences.setMockInitialValues({'gb_runner_locale': 'hi'});
      final api = _ManualKycRunnerApi()..currentLanguage = 'hi';
      final state = RunnerAppState(apiClient: api, skipHostProbe: true)
        ..currentLocale = 'hi'
        ..hasSavedLocale = true
        ..authToken = 'tok_r'
        ..currentUser = GBUser(
          id: '22222222-3333-4444-5555-666666666666',
          phone: '9800000088',
          role: 'runner',
        );

      await HttpOverrides.runZoned(() async {
        await tester.pumpWidget(
          _wrapRunner(
            state,
            RunnerOnboardingWizard(
              onCaptureQrWithCamera: () async => '<PrintLetterBarcodeData uid="9999" />',
              onPickManualFrontFile: () async => PickedKycFile(
                fileName: 'front.jpg',
                bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
              ),
              onPickManualBackFile: () async => PickedKycFile(
                fileName: 'back.jpg',
                bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Step 0 (Bicycle) -> Step 1 (Area)
        await _scrollTo(tester, find.byKey(const Key('vehicle_option_bicycle')));
        await tester.tap(find.byKey(const Key('vehicle_option_bicycle')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(GBPrimaryButton, 'आगे बढ़ें'));
        await tester.pumpAndSettle();

        await _scrollTo(tester, find.byKey(const Key('runner_wizard_area_search')));
        await tester.enterText(find.byKey(const Key('runner_wizard_area_search')), 'Chaturshi');
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(GBPrimaryButton, 'डिलीवरी क्षेत्र पक्का करें'));
        await tester.pumpAndSettle();

        // Step 2: QR Scan first
        await _scrollTo(tester, find.byKey(const Key('kyc_consent_checkbox')));
        await tester.tap(find.byKey(const Key('kyc_consent_checkbox')));
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
        await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('aadhaar_fallback_options_panel')), findsOneWidget);
        expect(find.text('https://myaadhaar.uidai.gov.in/genricDownloadAadhaar/en'), findsOneWidget);
        expect(find.textContaining('Super Admin Review'), findsNothing);

        // Option 2 manual form -> reject minor DOB < 18
        await _scrollTo(tester, find.byKey(const Key('btn_show_manual_aadhaar_form')));
        await tester.tap(find.byKey(const Key('btn_show_manual_aadhaar_form')));
        await tester.pumpAndSettle();

        await _scrollTo(tester, find.byKey(const Key('manual_aadhaar_name_field')));
        await tester.enterText(find.byKey(const Key('manual_aadhaar_name_field')), 'भोला कुमार');
        await tester.enterText(find.byKey(const Key('manual_aadhaar_dob_field')), '10-10-2012');
        await _scrollTo(tester, find.byKey(const Key('btn_upload_manual_aadhaar_front')));
        await tester.tap(find.byKey(const Key('btn_upload_manual_aadhaar_front')));
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.byKey(const Key('btn_upload_manual_aadhaar_back')));
        await tester.tap(find.byKey(const Key('btn_upload_manual_aadhaar_back')));
        await tester.pumpAndSettle();

        await _scrollTo(tester, find.byKey(const Key('btn_submit_manual_aadhaar')));
        await tester.tap(find.byKey(const Key('btn_submit_manual_aadhaar')));
        await tester.pumpAndSettle();
        expect(find.text('पंजीकरण के लिए उम्र कम से कम 18 वर्ष होनी चाहिए।'), findsOneWidget);
        expect(api.capturedManualPayload, isNull);

        // Valid adult DOB submits manual docs cleanly
        await _scrollTo(tester, find.byKey(const Key('manual_aadhaar_dob_field')));
        await tester.enterText(find.byKey(const Key('manual_aadhaar_dob_field')), '05-03-1995');
        await _scrollTo(tester, find.byKey(const Key('btn_submit_manual_aadhaar')));
        await tester.tap(find.byKey(const Key('btn_submit_manual_aadhaar')));
        await tester.pumpAndSettle();

        expect(api.capturedManualPayload?['dob'], '05-03-1995');
        expect(state.isAadhaarVerified, isFalse);
        expect(state.isManualKycSubmitted, isTrue);
        expect(find.byKey(const Key('manual_kyc_submitted_banner')), findsOneWidget);

        // Step 3 -> UPI Payout
        await tester.tap(find.widgetWithText(GBPrimaryButton, 'आगे बढ़ें'));
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.byKey(const Key('payout_option_upi')));
        await tester.tap(find.byKey(const Key('payout_option_upi')));
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.byKey(const Key('payout_upi_field')));
        await tester.enterText(find.byKey(const Key('payout_upi_field')), 'bhola@okaxis');
        await tester.tap(find.widgetWithText(GBPrimaryButton, 'आगे बढ़ें'));
        await tester.pumpAndSettle();

        // Step 4 Review in pure Hindi
        expect(find.textContaining('के 8 किमी दायरे में डिलीवरी'), findsOneWidget);
        expect(find.textContaining('Deliver within 8 km'), findsNothing);
        expect(find.textContaining('मैनुअल दस्तावेज़ जमा'), findsWidgets);

        await _scrollTo(tester, find.byKey(const Key('runner_authenticity_checkbox')));
        await tester.tap(find.byKey(const Key('runner_authenticity_checkbox')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(GBPrimaryButton, 'आवेदन जमा करें'));
        await tester.pumpAndSettle();

        expect(find.byType(RunnerPendingApprovalScreen), findsOneWidget);
        expect(find.text('मैनुअल दस्तावेज़ • एडमिन समीक्षा लंबित'), findsOneWidget);
      }, createHttpClient: (_) => _SilentTileHttpClient());
    },
  );
}
