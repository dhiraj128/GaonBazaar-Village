import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/vendor_onboarding_wizard.dart';
import 'package:vendor/screens/vendor_pending_approval_screen.dart';
import 'package:vendor/state/vendor_state.dart';

class _ManualKycVendorApi extends GBApiClient {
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
  Future<ApiResponse<Map<String, dynamic>>> verifyAadhaarQr({
    String? qrData,
    String? fileBase64,
    String? fileName,
    String? pdfPassword,
    String? shareCode,
    String role = 'vendor',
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
    String role = 'vendor',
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
        'age_years': 36,
        'masked_aadhaar': last4Digits != null ? 'XXXX-XXXX-$last4Digits' : null,
      },
    );
  }

  @override
  Future<ApiResponse<GBStore>> onboardStore(Map<String, dynamic> storeData) async {
    capturedOnboardPayload = Map<String, dynamic>.from(storeData);
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: GBStore(
        id: 'str_manual_1',
        ownerId: '11111111-2222-3333-4444-555555555555',
        shopName: storeData['shop_name']?.toString() ?? 'Gaon Kirana',
        ownerName: storeData['owner_name']?.toString() ?? 'Sunita Devi',
        category: storeData['category']?.toString() ?? 'Grocery',
        latitude: (storeData['latitude'] as num).toDouble(),
        longitude: (storeData['longitude'] as num).toDouble(),
        village: storeData['village']?.toString() ?? 'Minapur',
        landmark: storeData['landmark']?.toString() ?? 'Main Road',
        block: storeData['block']?.toString() ?? 'Minapur',
        district: storeData['district']?.toString() ?? 'Muzaffarpur',
        isOnline: false,
        isApproved: false,
        onboardingSubmitted: true,
        kycStatus: 'manual_review_pending',
        aadhaarVerified: false,
        manualKycSubmitted: true,
        payoutMethod: 'upi',
        upiId: storeData['upi_id']?.toString(),
        payoutVerificationStatus: 'PENDING_VERIFICATION',
      ),
    );
  }
}

Widget _wrapVendor(VendorAppState state, Widget home) {
  return VendorStateProvider(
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
    'Vendor QR-first -> failed legacy QR -> UIDAI link + Manual 18+ age check + honest Pending Admin Review in Hindi-only mode',
    (tester) async {
      SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'hi'});
      final api = _ManualKycVendorApi()..currentLanguage = 'hi';
      final state = VendorAppState(apiClient: api, skipHostProbe: true)
        ..currentLocale = 'hi'
        ..hasSavedLocale = true
        ..authToken = 'tok_v'
        ..currentUser = GBUser(
          id: '11111111-2222-3333-4444-555555555555',
          phone: '9800000099',
          role: 'vendor',
        );

      await tester.pumpWidget(
        _wrapVendor(
          state,
          VendorOnboardingWizard(
            onCaptureQrWithCamera: () async => '<PrintLetterBarcodeData uid="1234" />',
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

      // Step 0 -> Step 1
      await tester.enterText(find.byKey(const Key('vendor_shop_name_field')), 'शारदा किराना स्टोर');
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'आगे बढ़ें'));
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byKey(const Key('vendor_wizard_place_search')));
      await tester.enterText(find.byKey(const Key('vendor_wizard_place_search')), 'Minapur');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Minapur').first);
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const Key('vendor_landmark_field')));
      await tester.enterText(find.byKey(const Key('vendor_landmark_field')), 'मंदिर रोड');
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'दुकान का स्थान पक्का करें'));
      await tester.pumpAndSettle();

      // Step 2: QR Scan FIRST
      await _scrollTo(tester, find.byKey(const Key('kyc_consent_checkbox')));
      await tester.tap(find.byKey(const Key('kyc_consent_checkbox')));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.pumpAndSettle();

      // Legacy unsigned QR fails -> shows Option 1 (UIDAI link) + Option 2 (manual upload)
      expect(find.byKey(const Key('aadhaar_fallback_options_panel')), findsOneWidget);
      expect(find.text('https://myaadhaar.uidai.gov.in/genricDownloadAadhaar/en'), findsOneWidget);
      // Verify single-language Hindi only (no English button labels mixed in)
      expect(find.textContaining('Super Admin Review'), findsNothing);
      expect(find.textContaining('Upload Downloaded'), findsNothing);

      // Open Option 2 manual form and verify 18+ age check rejects minor
      await _scrollTo(tester, find.byKey(const Key('btn_show_manual_aadhaar_form')));
      await tester.tap(find.byKey(const Key('btn_show_manual_aadhaar_form')));
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byKey(const Key('manual_aadhaar_name_field')));
      await tester.enterText(find.byKey(const Key('manual_aadhaar_name_field')), 'सुनीता देवी');
      await tester.enterText(find.byKey(const Key('manual_aadhaar_dob_field')), '15-05-2012');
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

      // Fix DOB to 18+ adult and submit manual docs
      await _scrollTo(tester, find.byKey(const Key('manual_aadhaar_dob_field')));
      await tester.enterText(find.byKey(const Key('manual_aadhaar_dob_field')), '14-08-1990');
      await _scrollTo(tester, find.byKey(const Key('manual_aadhaar_last4_field')));
      await tester.enterText(find.byKey(const Key('manual_aadhaar_last4_field')), '4321');
      await _scrollTo(tester, find.byKey(const Key('btn_submit_manual_aadhaar')));
      await tester.tap(find.byKey(const Key('btn_submit_manual_aadhaar')));
      await tester.pumpAndSettle();

      expect(api.capturedManualPayload?['dob'], '14-08-1990');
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
      await tester.enterText(find.byKey(const Key('payout_upi_field')), 'sunita@okaxis');
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'आगे बढ़ें'));
      await tester.pumpAndSettle();

      // Step 4 Review shows honest Manual Review status + submits to Pending Approval Screen
      expect(find.textContaining('मैनुअल दस्तावेज़ जमा'), findsWidgets);
      await _scrollTo(tester, find.byKey(const Key('vendor_authenticity_checkbox')));
      await tester.tap(find.byKey(const Key('vendor_authenticity_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'आवेदन जमा करें'));
      await tester.pumpAndSettle();

      expect(api.capturedOnboardPayload?['payout_method'], 'upi');
      expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
      expect(find.text('मैनुअल दस्तावेज़ • एडमिन समीक्षा लंबित'), findsOneWidget);
    },
  );
}
