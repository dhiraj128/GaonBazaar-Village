import 'dart:convert';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/vendor_auth_screen.dart';
import 'package:vendor/screens/vendor_dashboard_screen.dart';
import 'package:vendor/screens/vendor_language_selection_screen.dart';
import 'package:vendor/screens/vendor_onboarding_wizard.dart';
import 'package:vendor/screens/vendor_pending_approval_screen.dart';
import 'package:vendor/state/vendor_state.dart';

class _OnboardingMockVendorApi extends GBApiClient {
  Map<String, dynamic>? submittedStorePayload;
  String? capturedQrData;
  String? capturedPdfPassword;
  bool simulateLockedPdfOnce = false;
  bool simulateWrongPdfPassword = false;
  bool simulateQrNotDetectedOnce = false;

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
          'display_name': 'Minapur Bazar, Muzaffarpur, Bihar 843128',
          'latitude': 26.2245,
          'longitude': 85.3512,
          'village': 'Minapur',
          'landmark': 'Block Chowk',
          'block': 'Minapur',
          'district': 'Muzaffarpur',
          'state': 'Bihar',
          'pin_code': '843128',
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
        'bank': 'State Bank of India',
        'branch': 'Minapur Branch',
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
    String role = 'vendor',
    bool consentAccepted = true,
    bool retryOnUnauthorized = true,
  }) async {
    capturedQrData = qrData;
    capturedPdfPassword = pdfPassword;

    if (simulateQrNotDetectedOnce) {
      simulateQrNotDetectedOnce = false;
      return ApiResponse(
        isSuccess: false,
        statusCode: 400,
        errorMessage: 'No QR code could be detected in uploaded image.',
      );
    }

    if (simulateLockedPdfOnce && (pdfPassword == null || pdfPassword.isEmpty)) {
      simulateLockedPdfOnce = false;
      return ApiResponse(
        isSuccess: false,
        statusCode: 400,
        errorMessage: 'e-Aadhaar PDF is password-protected. Please enter PDF password.',
      );
    }

    if (simulateWrongPdfPassword && pdfPassword != 'SUNI1989') {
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
        'verified_identity_name': 'Sunita Devi',
        'extracted_details': {
          'name': 'Sunita Devi',
          'masked_aadhaar': 'XXXX-XXXX-4321',
          'dob': '14-08-1989',
          'gender': 'F',
          'address_summary': 'Minapur, Muzaffarpur, Bihar 843128',
        },
      },
    );
  }

  @override
  Future<ApiResponse<GBStore>> onboardStore(Map<String, dynamic> storeData) async {
    submittedStorePayload = Map<String, dynamic>.from(storeData);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: GBStore(
        id: 'str_new_1',
        ownerId: 'u_v1',
        shopName: storeData['shop_name']?.toString() ?? 'Sunita Kirana',
        ownerName: storeData['owner_name']?.toString() ?? 'Sunita Devi',
        category: storeData['category']?.toString() ?? 'Grocery',
        latitude: (storeData['latitude'] as num).toDouble(),
        longitude: (storeData['longitude'] as num).toDouble(),
        village: storeData['village']?.toString() ?? 'Minapur',
        landmark: storeData['landmark']?.toString() ?? 'Near Mandir',
        block: storeData['block']?.toString() ?? 'Minapur',
        district: storeData['district']?.toString() ?? 'Muzaffarpur',
        state: storeData['state']?.toString() ?? 'Bihar',
        pinCode: storeData['pin_code']?.toString() ?? '843128',
        isOnline: false,
        isApproved: false,
        onboardingSubmitted: true,
        payoutMethod: storeData['payout_method']?.toString() ?? 'bank',
        payoutVerificationStatus: 'PENDING_VERIFICATION',
        payoutAccountSummary: 'State Bank of India · XXXX5678 (SBIN0001234)',
      ),
    );
  }

  @override
  Future<ApiResponse<GBUser>> updateProfile({
    String? name,
    String? email,
    String? preferredLanguage,
    String? avatarUrl,
    String? primaryVillage,
    String? primaryPanchayat,
    String? preferredPaymentMethod,
    String? savedUpiId,
  }) async {
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: GBUser(
        id: 'u_v1',
        phone: '9800000001',
        name: name ?? 'Sunita Devi',
        role: 'vendor',
        preferredLanguage: preferredLanguage ?? 'hi',
      ),
    );
  }
}

Widget _wrapVendor(VendorAppState state, Widget home) {
  return VendorStateProvider(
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
  testWidgets(
      'Complete Vendor Onboarding: Store Details (no Owner field) -> Location -> Aadhaar QR -> Payout accordion w/ IFSC -> Review & Submit',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final api = _OnboardingMockVendorApi();
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_v'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'New Partner', role: 'vendor');

    await tester.pumpWidget(
      _wrapVendor(
        state,
        VendorOnboardingWizard(
          onCaptureQrWithCamera: () async => '12345678901234567890',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Step 0: Store Details — no manual Owner Name input on Step 1
    expect(find.text('Tell Us About Your Store'), findsOneWidget);
    expect(find.textContaining('Owner Name'), findsNothing);
    await tester.enterText(find.byKey(const Key('vendor_shop_name_field')), 'Sunita Gramin Kirana');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();

    // Step 1: Store Location — Search & Manual Edit Protection
    expect(find.text('Set Your Store Location'), findsOneWidget);
    await _scrollTo(tester, find.byKey(const Key('vendor_wizard_place_search')));
    await tester.enterText(find.byKey(const Key('vendor_wizard_place_search')), 'Minapur');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Minapur').first);
    await tester.pumpAndSettle();

    expect(find.text('Selected Store Location'), findsOneWidget);
    await _scrollTo(tester, find.byKey(const Key('vendor_landmark_field')));
    await tester.enterText(find.byKey(const Key('vendor_landmark_field')), 'Near Panchayat Mandir');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Store Location'));
    await tester.pumpAndSettle();

    // Step 2: Digital KYC — collapsed Screen 1 -> Camera scan -> Verified identity reuse
    expect(find.text('Digital KYC'), findsWidgets);
    await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
    await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
    await tester.pumpAndSettle();

    expect(api.capturedQrData, equals('12345678901234567890'));
    expect(find.text('Verified'), findsWidgets);
    expect(find.text('Sunita Devi'), findsWidgets);
    expect(find.text('XXXX-XXXX-4321'), findsOneWidget);

    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();

    // Step 3: Payout Method — Holder pre-filled from Aadhaar QR, IFSC resolves Bank+Branch, draft preserved on toggle
    expect(find.text('Choose Your Payout Method'), findsOneWidget);
    expect(find.textContaining('Automated'), findsNothing);

    await _scrollTo(tester, find.byKey(const Key('payout_account_number_field')));
    await tester.enterText(find.byKey(const Key('payout_account_number_field')), '123456785678');
    await _scrollTo(tester, find.byKey(const Key('payout_confirm_account_field')));
    await tester.enterText(find.byKey(const Key('payout_confirm_account_field')), '123456785678');
    await _scrollTo(tester, find.byKey(const Key('payout_ifsc_field')));
    await tester.enterText(find.byKey(const Key('payout_ifsc_field')), 'SBIN0001234');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('State Bank of India • Minapur Branch'));
    expect(find.text('State Bank of India • Minapur Branch'), findsOneWidget);

    // Toggle to UPI, enter UPI, then toggle back to Bank — Bank draft stays intact!
    await _scrollTo(tester, find.byKey(const Key('payout_option_upi')));
    await tester.tap(find.byKey(const Key('payout_option_upi')));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('payout_upi_field')));
    await tester.enterText(find.byKey(const Key('payout_upi_field')), 'sunita@oksbi');
    await _scrollTo(tester, find.byKey(const Key('payout_option_bank')));
    await tester.tap(find.byKey(const Key('payout_option_bank')));
    await tester.pumpAndSettle();
    expect(find.text('123456785678'), findsWidgets);

    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();

    // Step 4: Review & Submit — verified Aadhaar legal name appears automatically, Declaration required
    expect(find.text('Review & Submit'), findsOneWidget);
    expect(find.text('Sunita Devi'), findsWidgets);
    expect(find.text('Sunita Gramin Kirana'), findsOneWidget);

    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Submit Application'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorPendingApprovalScreen), findsNothing); // blocked without declaration
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('vendor_authenticity_checkbox')));
    await tester.tap(find.byKey(const Key('vendor_authenticity_checkbox')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Submit Application'));
    await tester.pumpAndSettle();

    expect(api.submittedStorePayload, isNotNull);
    expect(api.submittedStorePayload!['owner_name'], equals('Sunita Devi'));
    expect(api.submittedStorePayload!['payout_method'], equals('bank'));
    expect(api.submittedStorePayload!['landmark'], equals('Near Panchayat Mandir'));
    expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
    expect(find.text('Registration Submitted Successfully'), findsOneWidget);
  });

  testWidgets('Vendor Aadhaar QR handles encrypted e-Aadhaar PDF password prompt & QR-not-detected retry',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final api = _OnboardingMockVendorApi()
      ..simulateLockedPdfOnce = true
      ..simulateWrongPdfPassword = true;
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_v'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Partner', role: 'vendor');

    await tester.pumpWidget(
      _wrapVendor(
        state,
        VendorOnboardingWizard(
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
    expect(find.text('Sign Out'), findsNothing);

    // Advance through steps 0 & 1 cleanly
    await tester.enterText(find.byKey(const Key('vendor_shop_name_field')), 'Sita Kirana');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('vendor_wizard_place_search')));
    await tester.enterText(find.byKey(const Key('vendor_wizard_place_search')), 'Minapur');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Minapur').first);
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('vendor_landmark_field')));
    await tester.enterText(find.byKey(const Key('vendor_landmark_field')), 'Middle School');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Store Location'));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('btn_upload_aadhaar_file')));
    await tester.tap(find.byKey(const Key('btn_upload_aadhaar_file')));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('eaadhaar_pdf_password_field')));
    expect(find.byKey(const Key('eaadhaar_pdf_password_field')), findsOneWidget);
    expect(
      find.text('Enter the first 4 letters of your name (CAPITAL) + your birth year (YYYY). No spaces.'),
      findsOneWidget,
    );
    expect(
      find.text('Example: Name: Dhiraj | Birth Year: 1995 → Password: DHIR1995'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byKey(const Key('eaadhaar_pdf_password_field'))).textCapitalization,
      TextCapitalization.characters,
    );

    // Wrong password retry keeps the example visible and shows exact guidance.
    await tester.enterText(find.byKey(const Key('eaadhaar_pdf_password_field')), 'BAD11999');
    await tester.tap(find.byKey(const Key('btn_unlock_eaadhaar_pdf')));
    await tester.pumpAndSettle();
    expect(
      find.text('Wrong password. Use the first 4 CAPITAL letters of your name + 4-digit birth year (no spaces). Example: Dhiraj, 1995 → DHIR1995.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('eaadhaar_pdf_password_example')), findsOneWidget);

    // Leading/trailing spaces are trimmed before sending to backend.
    await tester.enterText(find.byKey(const Key('eaadhaar_pdf_password_field')), '  SUNI1989  ');
    await tester.tap(find.byKey(const Key('btn_unlock_eaadhaar_pdf')));
    await tester.pumpAndSettle();

    expect(api.capturedPdfPassword, equals('SUNI1989'));
    expect(find.text('Sunita Devi'), findsWidgets);
    expect(find.text('XXXX-XXXX-4321'), findsOneWidget);
  });

  testWidgets('Vendor Change App Language from Settings & small-screen (320x640 w/ keyboard) EN/HI zero overflow audit',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final api = _OnboardingMockVendorApi();
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_v'
      ..isStoreApproved = true
      ..isStoreOnline = true
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Sunita Devi', role: 'vendor')
      ..myStore = GBStore(
        id: 'str_1',
        ownerId: 'u_v1',
        shopName: 'Sunita Kirana',
        ownerName: 'Sunita Devi',
        category: 'Grocery',
        latitude: 26.22,
        longitude: 85.35,
        village: 'Minapur',
        block: 'Minapur',
        district: 'Muzaffarpur',
        isOnline: true,
        isApproved: true,
      );

    final errors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (d) => errors.add(d.exceptionAsString());

    try {
      tester.view.physicalSize = const Size(320 * 2, 640 * 2);
      tester.view.devicePixelRatio = 2.0;

      for (final loc in ['en', 'hi']) {
        state.currentLocale = loc;
        for (final screen in [
          const VendorLanguageSelectionScreen(fromSettings: true),
          const VendorAuthScreen(),
          const VendorOnboardingWizard(),
          const VendorPendingApprovalScreen(),
        ]) {
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                viewInsets: EdgeInsets.only(bottom: 240),
              ),
              child: _wrapVendor(state, screen),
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

    // Verify Profile -> App Preferences inline language switches EN -> HI cleanly
    await state.setLocale('en');
    await tester.pumpWidget(_wrapVendor(state, const VendorDashboardScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('App Preferences'));
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);
    await tester.tap(find.text('हिंदी (आसान बोलचाल)'));
    await tester.pumpAndSettle();
    expect(state.currentLocale, equals('hi'));
  });

  testWidgets('Vendor cannot bypass mandatory Aadhaar Secure QR and sees no manual identity review options',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final api = _OnboardingMockVendorApi();
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_v'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'New Partner', role: 'vendor');

    await tester.pumpWidget(_wrapVendor(state, const VendorOnboardingWizard()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('vendor_shop_name_field')), 'Kisan Ration Kendra');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byKey(const Key('vendor_wizard_place_search')));
    await tester.enterText(find.byKey(const Key('vendor_wizard_place_search')), 'Minapur');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Minapur').first);
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('vendor_landmark_field')));
    await tester.enterText(find.byKey(const Key('vendor_landmark_field')), 'Main Road');
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Confirm Store Location'));
    await tester.pumpAndSettle();

    // Verify zero manual review / fallback identity controls exist
    expect(find.byKey(const Key('link_other_identity_options')), findsNothing);
    expect(find.byKey(const Key('btn_request_manual_kyc_review')), findsNothing);
    expect(find.byKey(const Key('vendor_manual_legal_name_field')), findsNothing);
    expect(find.text('Other identity verification options'), findsNothing);
    expect(find.text('Request Manual Admin Review'), findsNothing);

    // Attempting to advance without Aadhaar QR/PDF or manual document submission is strictly blocked
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Next Step'));
    await tester.pumpAndSettle();
    expect(
      find.text('Please complete Aadhaar QR/e-Aadhaar verification or submit manual Aadhaar documents to continue'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('payout_option_upi')), findsNothing);
  });

  testWidgets('VendorPendingApprovalScreen removes both logout options while preserving Check Approval Status',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final api = _OnboardingMockVendorApi();
    final state = VendorAppState(apiClient: api, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..authToken = 'tok_v'
      ..currentUser = GBUser(id: 'u_v1', phone: '9800000001', name: 'Ramesh', role: 'vendor')
      ..myStore = GBStore(
        id: 'st_1',
        ownerId: 'u_v1',
        shopName: 'Ramesh Kirana',
        ownerName: 'Ramesh',
        category: 'Kirana / Grocery',
        latitude: 26.1501,
        longitude: 85.3902,
        village: 'Minapur',
        isApproved: false,
        onboardingSubmitted: true,
      );

    await tester.pumpWidget(_wrapVendor(state, const VendorPendingApprovalScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Store Verification Status'), findsOneWidget);
    expect(find.text('Registration Submitted Successfully'), findsOneWidget);
    expect(find.widgetWithText(GBPrimaryButton, 'Check Approval Status'), findsOneWidget);
    expect(find.byIcon(Icons.language_outlined), findsOneWidget);
    expect(find.byIcon(Icons.logout_rounded), findsNothing);
    expect(find.byIcon(Icons.logout), findsNothing);
    expect(find.text('Sign Out'), findsNothing);
    expect(find.text('लॉग आउट करें'), findsNothing);
  });
}
