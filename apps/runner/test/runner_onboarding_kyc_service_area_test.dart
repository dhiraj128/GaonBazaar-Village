import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/runner_account_subpages.dart';
import 'package:runner/screens/runner_auth_screen.dart';
import 'package:runner/screens/runner_language_selection_screen.dart';
import 'package:runner/screens/runner_onboarding_wizard.dart';
import 'package:runner/screens/runner_pending_approval_screen.dart';
import 'package:runner/screens/runner_service_area_picker_screen.dart';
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

class _OnboardingMockRunnerApi extends GBApiClient {
  Map<String, dynamic>? submittedRunnerPayload;
  Map<String, dynamic>? updatedServiceAreaPayload;
  String? capturedQrData;
  String? capturedPdfPassword;
  bool simulateLockedPdfOnce = false;
  bool simulateWrongPdfPassword = false;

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
  Future<ApiResponse<Map<String, dynamic>>> lookupIfscDetails(String ifscCode) async {
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'valid': true,
        'resolved': true,
        'ifsc': ifscCode,
        'bank': 'Punjab National Bank',
        'branch': 'Muzaffarpur Main',
      },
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
    capturedQrData = qrData;
    capturedPdfPassword = pdfPassword;
    if (simulateLockedPdfOnce && (pdfPassword == null || pdfPassword.isEmpty)) {
      simulateLockedPdfOnce = false;
      return ApiResponse(
        isSuccess: false,
        statusCode: 400,
        errorMessage: 'PDF_PASSWORD_REQUIRED: e-Aadhaar PDF is password protected.',
      );
    }
    if (simulateWrongPdfPassword && pdfPassword != 'DHIR1995') {
      return ApiResponse(
        isSuccess: false,
        statusCode: 400,
        errorMessage: 'INVALID_PDF_PASSWORD: The PDF password entered is incorrect.',
      );
    }
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'verified': true,
        'kyc_status': 'aadhaar_qr_verified',
        'verified_identity_name': 'Mahesh Kumar',
        'extracted_details': {
          'name': 'Mahesh Kumar',
          'masked_aadhaar': 'XXXX-XXXX-9012',
          'dob': '02-04-1996',
          'gender': 'M',
          'address_summary': 'Chaturshi, Muzaffarpur, Bihar 843129',
        },
      },
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> onboardRunner(Map<String, dynamic> runnerData) async {
    submittedRunnerPayload = Map<String, dynamic>.from(runnerData);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'id': 'rn_new_1',
        'full_name': runnerData['full_name'] ?? 'Mahesh Kumar',
        'vehicle_type': runnerData['vehicle_type'] ?? 'Bicycle',
        'is_approved': false,
        'onboarding_submitted': true,
        'is_online': false,
        'service_area_latitude': runnerData['service_area_latitude'],
        'service_area_longitude': runnerData['service_area_longitude'],
        'service_area_village': runnerData['service_area_village'],
        'payout_method': runnerData['payout_method'],
        'payout_verification_status': 'PENDING_VERIFICATION',
        'has_payout_account': true,
      },
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> updateRunnerServiceArea({
    required double latitude,
    required double longitude,
    String? village,
    String? panchayat,
    String? block,
    String? district,
    String? state,
    String? pinCode,
  }) async {
    updatedServiceAreaPayload = {
      'latitude': latitude,
      'longitude': longitude,
      'village': village,
      'panchayat': panchayat,
      'block': block,
      'district': district,
    };
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: {
        'id': 'rn_1',
        'full_name': 'Mahesh Kumar',
        'vehicle_type': 'Bicycle',
        'is_approved': true,
        'is_online': true,
        'service_area_latitude': latitude,
        'service_area_longitude': longitude,
        'service_area_village': village,
        'service_area_district': district,
        'has_payout_account': true,
      },
    );
  }
}

Widget _wrapRunner(RunnerAppState state, Widget home) {
  return RunnerStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (context, _) => MaterialApp(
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
    ),
  );
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final outerVerticalScrollable = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  await tester.scrollUntilVisible(
    target,
    180,
    scrollable: outerVerticalScrollable.first,
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel('flutter.baseflow.com/geolocator')
      .setMockMethodCallHandler((call) async {
    if (call.method == 'isLocationServiceEnabled') return false;
    if (call.method == 'checkPermission') return 0;
    return null;
  });
  testWidgets(
      'Complete Runner Onboarding: Vehicle (Bicycle skips DL, no Father/Emergency/Selfie) -> 8 km Map Area -> Aadhaar QR -> UPI Payout -> Review',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final api = _OnboardingMockRunnerApi();
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'New Runner', role: 'runner');

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        _wrapRunner(
          state,
          RunnerOnboardingWizard(
            onCaptureQrWithCamera: () async => '98765432109876543210',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 0: Vehicle Details — NO Father's Name, NO Emergency Contact, NO manual Full Name
      expect(find.text('Select Your Delivery Vehicle'), findsOneWidget);
      expect(find.textContaining('Father'), findsNothing);
      expect(find.textContaining('Emergency Contact'), findsNothing);
      await _scrollTo(tester, find.byKey(const Key('runner_vehicle_number_field')));
      expect(find.byKey(const Key('runner_vehicle_number_field')), findsOneWidget);
      expect(find.byKey(const Key('runner_dl_number_field')), findsNothing);
      expect(find.textContaining('Driving Licence'), findsNothing);

      await _scrollTo(tester, find.byKey(const Key('vehicle_option_bicycle')));
      await tester.tap(find.byKey(const Key('vehicle_option_bicycle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('runner_vehicle_number_field')), findsNothing);
      expect(find.byKey(const Key('runner_dl_number_field')), findsNothing);

      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      // Step 1: Independent 8 km Delivery Service Area via Map Picker
      expect(find.text('Choose Your Delivery Area'), findsOneWidget);
      await _scrollTo(tester, find.byKey(const Key('btn_open_runner_area_map')));
      await tester.tap(find.byKey(const Key('btn_open_runner_area_map')));
      await tester.pumpAndSettle();
      expect(find.byType(RunnerServiceAreaPickerScreen), findsOneWidget);

      await tester.enterText(find.byKey(const Key('runner_area_search_field')), 'Chaturshi');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('Deliver within 8 km of Chaturshi'), findsOneWidget);
      await tester.tap(find.byKey(const Key('btn_confirm_runner_service_area')));
      await tester.pumpAndSettle();

      expect(find.text('Selected Delivery Area'), findsOneWidget);
      expect(find.textContaining('Deliver within 8 km of Chaturshi'), findsOneWidget);
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Delivery Area'));
      await tester.pumpAndSettle();

      // Step 2: Digital KYC — collapsed Screen 1
      expect(find.text('Digital KYC'), findsWidgets);
      expect(find.textContaining('Selfie'), findsNothing);
      await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.pumpAndSettle();

      expect(api.capturedQrData, equals('98765432109876543210'));
      expect(find.text('Mahesh Kumar'), findsWidgets);
      expect(find.text('XXXX-XXXX-9012'), findsOneWidget);

      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      // Step 3: Payout Method — Honest status & expandable Bank vs UPI preserving drafts
      expect(find.text('Choose Your Payout Method'), findsOneWidget);
      expect(find.textContaining('Automated'), findsNothing);
      await _scrollTo(tester, find.byKey(const Key('payout_option_upi')));
      await tester.tap(find.byKey(const Key('payout_option_upi')));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const Key('payout_upi_field')));
      await tester.enterText(find.byKey(const Key('payout_upi_field')), 'mahesh@oksbi');

      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      // Step 4: Review & Submit
      expect(find.text('Review & Submit'), findsOneWidget);
      expect(find.text('Mahesh Kumar'), findsWidgets);
      expect(find.text('Deliver within 8 km of Chaturshi'), findsOneWidget);

      await _scrollTo(tester, find.byKey(const Key('runner_authenticity_checkbox')));
      await tester.tap(find.byKey(const Key('runner_authenticity_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Submit Application'));
      await tester.pumpAndSettle();

      expect(api.submittedRunnerPayload, isNotNull);
      expect(api.submittedRunnerPayload!['full_name'], equals('Mahesh Kumar'));
      expect(api.submittedRunnerPayload!['vehicle_type'], equals('Bicycle'));
      expect(api.submittedRunnerPayload!['service_area_village'], equals('Chaturshi'));
      expect((api.submittedRunnerPayload!['service_area_latitude'] as num).toDouble(), closeTo(26.32455, 0.001));
      expect(api.submittedRunnerPayload!['payout_method'], equals('upi'));
      expect(find.byType(RunnerPendingApprovalScreen), findsOneWidget);
      expect(find.text('Registration Submitted Successfully'), findsOneWidget);
    }, createHttpClient: (_) => _SilentTileHttpClient());
  });

  testWidgets('Runner Settings Delivery Area updates independent service_area without losing approval',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final api = _OnboardingMockRunnerApi();
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..isApproved = true
      ..isOnline = true
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh Kumar', role: 'runner')
      ..runnerProfile = {
        'id': 'rn_1',
        'full_name': 'Mahesh Kumar',
        'vehicle_type': 'Bicycle',
        'is_approved': true,
        'is_online': true,
        'service_area_latitude': 26.2230,
        'service_area_longitude': 85.3520,
        'service_area_village': 'Minapur',
        'service_area_district': 'Muzaffarpur',
      };

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapRunner(state, const RunnerDeliveryAreaScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_open_runner_area_map')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('runner_area_search_field')), 'Chaturshi');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('btn_confirm_runner_service_area')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save Area'));
      await tester.tap(find.text('Save Area'));
      await tester.pumpAndSettle();

      expect(api.updatedServiceAreaPayload, isNotNull);
      expect(api.updatedServiceAreaPayload!['village'], equals('Chaturshi'));
      expect(state.isApproved, isTrue);
    }, createHttpClient: (_) => _SilentTileHttpClient());
  });

  testWidgets('Runner small-screen (320x640 w/ keyboard open) EN/HI zero overflow audit', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final state = RunnerAppState(apiClient: _OnboardingMockRunnerApi(), skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner');

    final errors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (d) => errors.add(d.exceptionAsString());

    try {
      tester.view.physicalSize = const Size(320 * 2, 640 * 2);
      tester.view.devicePixelRatio = 2.0;

      for (final loc in ['en', 'hi']) {
        state.currentLocale = loc;
        for (final screen in [
          const RunnerLanguageSelectionScreen(fromSettings: true),
          const RunnerAuthScreen(),
          const RunnerOnboardingWizard(),
          const RunnerPendingApprovalScreen(),
        ]) {
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                viewInsets: EdgeInsets.only(bottom: 240),
              ),
              child: _wrapRunner(state, screen),
            ),
          );
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    expect(errors, isEmpty, reason: 'Small-screen layout errors: $errors');
  });

  testWidgets('Runner cannot bypass mandatory Aadhaar Secure QR and sees no manual identity review options',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final api = _OnboardingMockRunnerApi();
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'New Runner', role: 'runner');

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(_wrapRunner(state, const RunnerOnboardingWizard()));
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

      expect(find.byKey(const Key('link_other_identity_options')), findsNothing);
      expect(find.byKey(const Key('btn_request_manual_kyc_review')), findsNothing);
      expect(find.byKey(const Key('runner_manual_legal_name_field')), findsNothing);
      expect(find.text('Other identity verification options'), findsNothing);
      expect(find.text('Request Manual Admin Review'), findsNothing);

      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();
      expect(
        find.text('Please complete Aadhaar QR/e-Aadhaar verification or submit manual Aadhaar documents to continue'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('payout_option_upi')), findsNothing);
    }, createHttpClient: (_) => _SilentTileHttpClient());
  });

  testWidgets('Motorized Motorcycle registration requires no Driving Licence field, validation, or payload',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final api = _OnboardingMockRunnerApi();
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'New Runner', role: 'runner');

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        _wrapRunner(
          state,
          RunnerOnboardingWizard(
            onCaptureQrWithCamera: () async => '98765432109876543210',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default is Motorcycle: no DL field anywhere
      await _scrollTo(tester, find.byKey(const Key('runner_vehicle_number_field')));
      expect(find.byKey(const Key('runner_vehicle_number_field')), findsOneWidget);
      expect(find.byKey(const Key('runner_dl_number_field')), findsNothing);
      expect(find.textContaining('Driving Licence'), findsNothing);
      await tester.enterText(find.byKey(const Key('runner_vehicle_number_field')), 'BR-06-XY-9876');
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      // Step 1: Delivery Area
      expect(find.text('Choose Your Delivery Area'), findsOneWidget);
      await _scrollTo(tester, find.byKey(const Key('runner_wizard_area_search')));
      await tester.enterText(find.byKey(const Key('runner_wizard_area_search')), 'Chaturshi');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Chaturshi').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Delivery Area'));
      await tester.pumpAndSettle();

      // Step 2: Aadhaar QR
      await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      // Step 3: Payout
      await _scrollTo(tester, find.byKey(const Key('payout_option_upi')));
      await tester.tap(find.byKey(const Key('payout_option_upi')));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const Key('payout_upi_field')));
      await tester.enterText(find.byKey(const Key('payout_upi_field')), 'mahesh@oksbi');
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
      await tester.pumpAndSettle();

      // Step 4: Review omits DL completely & submits cleanly without driving_licence_no
      expect(find.text('DL Number'), findsNothing);
      await _scrollTo(tester, find.byKey(const Key('runner_authenticity_checkbox')));
      await tester.tap(find.byKey(const Key('runner_authenticity_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'Submit Application'));
      await tester.pumpAndSettle();

      expect(api.submittedRunnerPayload!['vehicle_type'], equals('Motorcycle'));
      expect(api.submittedRunnerPayload!['vehicle_number'], equals('BR-06-XY-9876'));
      expect(api.submittedRunnerPayload!.containsKey('driving_licence_no'), isFalse);
      expect(find.byType(RunnerPendingApprovalScreen), findsOneWidget);
    }, createHttpClient: (_) => _SilentTileHttpClient());
  });

  testWidgets('RunnerPendingApprovalScreen removes both logout options while preserving Check Approval Status',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final api = _OnboardingMockRunnerApi();
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner')
      ..runnerProfile = {
        'id': 'rp_1',
        'full_name': 'Mahesh Kumar',
        'vehicle_type': 'Motorcycle',
        'service_area_village': 'Chaturshi',
        'is_approved': false,
        'approval_status': 'PENDING_APPROVAL',
      };

    await tester.pumpWidget(_wrapRunner(state, const RunnerPendingApprovalScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Partner Verification Status'), findsOneWidget);
    expect(find.text('Registration Submitted Successfully'), findsOneWidget);
    expect(find.widgetWithText(GBPrimaryButton, 'Check Approval Status'), findsOneWidget);
    expect(find.byIcon(Icons.language_outlined), findsOneWidget);
    expect(find.byIcon(Icons.logout_rounded), findsNothing);
    expect(find.byIcon(Icons.logout), findsNothing);
    expect(find.text('Sign Out'), findsNothing);
    expect(find.text('लॉग आउट करें'), findsNothing);
  });

  testWidgets('Runner onboarding hides top-right logout and shows Hindi PDF password example with trim & retry',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'hi',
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
    final api = _OnboardingMockRunnerApi()
      ..simulateLockedPdfOnce = true
      ..simulateWrongPdfPassword = true;
    final state = RunnerAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'hi'
      ..hasSavedLocale = true
      ..authToken = 'tok_r'
      ..currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Mahesh', role: 'runner');

    await tester.pumpWidget(
      _wrapRunner(
        state,
        RunnerOnboardingWizard(
          onPickDocumentFile: () async => PickedKycFile(
            fileName: 'eaadhaar.pdf',
            bytes: Uint8List.fromList(utf8.encode('%PDF-1.4-locked')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Onboarding AppBar must not show a top-right logout/exit icon.
    expect(find.byIcon(Icons.logout_rounded), findsNothing);
    expect(find.byIcon(Icons.logout), findsNothing);
    expect(find.text('लॉग आउट'), findsNothing);
    expect(find.text('Sign Out'), findsNothing);

    await _scrollTo(tester, find.byKey(const Key('btn_upload_aadhaar_file')));
    await tester.tap(find.byKey(const Key('btn_upload_aadhaar_file')));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('eaadhaar_pdf_password_field')));
    const hiDesc =
        'आधार पर लिखे नाम के पहले 4 अक्षर (बड़े अंग्रेजी अक्षर) + जन्म का वर्ष (YYYY) डालें। बीच में स्पेस न रखें।';
    const hiExample = 'उदाहरण: नाम: धीरज | जन्म वर्ष: 1995 → पासवर्ड: DHIR1995';
    const hiErr =
        'गलत पासवर्ड। नाम के पहले 4 बड़े अंग्रेजी अक्षर + जन्म वर्ष (4 अंक) बिना स्पेस डालें। उदाहरण: धीरज, 1995 → DHIR1995।';
    expect(find.text(hiDesc), findsOneWidget);
    expect(find.text(hiExample), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('eaadhaar_pdf_password_field'))).decoration?.hintText,
      'जैसे: DHIR1995',
    );
    expect(
      tester.widget<TextField>(find.byKey(const Key('eaadhaar_pdf_password_field'))).textCapitalization,
      TextCapitalization.characters,
    );

    // Wrong password retry keeps the example visible in Hindi.
    await tester.enterText(find.byKey(const Key('eaadhaar_pdf_password_field')), 'WRONG123');
    await tester.tap(find.byKey(const Key('btn_unlock_eaadhaar_pdf')));
    await tester.pumpAndSettle();
    expect(find.text(hiErr), findsOneWidget);
    expect(find.byKey(const Key('eaadhaar_pdf_password_example')), findsOneWidget);

    // Leading/trailing spaces are trimmed before sending to backend.
    await tester.enterText(find.byKey(const Key('eaadhaar_pdf_password_field')), '  DHIR1995  ');
    await tester.tap(find.byKey(const Key('btn_unlock_eaadhaar_pdf')));
    await tester.pumpAndSettle();
    expect(api.capturedPdfPassword, equals('DHIR1995'));
    expect(find.byKey(const Key('kyc_verified_banner')), findsOneWidget);
  });
}
