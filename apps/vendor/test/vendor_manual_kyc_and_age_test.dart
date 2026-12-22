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
    bool retryOnUnauthorized = true,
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
    String? dob,
    String? last4Digits,
    required String aadhaarFrontBase64,
    String? aadhaarFrontFileName,
    required String aadhaarBackBase64,
    String? aadhaarBackFileName,
    String? selfieBase64,
    String? selfieFileName,
    String role = 'vendor',
    bool consentAccepted = true,
    bool retryOnUnauthorized = true,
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
        'status_code': 'DOCUMENTS_UPLOADED_PENDING_REVIEW',
        'kyc_status': 'manual_review_pending',
        'digital_signature_verified': false,
        'manual_review_submitted': true,
        'name': fullName,
        'dob': dob ?? '',
        'masked_aadhaar': last4Digits != null ? 'XXXX-XXXX-$last4Digits' : null,
        'message': 'Documents uploaded! Verification is in progress.',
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
    'Vendor Digital KYC 3-screen flow: collapsed Screen 1 -> Option 3 external URL -> Screen 2 vertical manual upload in Hindi with zero English leaks',
    (tester) async {
      SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'hi'});
      Uri? launchedUri;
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
            onLaunchUidaiUrl: (uri) async {
              launchedUri = uri;
              return true;
            },
            onPickManualCameraFile: (slot) async => PickedKycFile(
              fileName: '${slot}_cam.jpg',
              bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
            ),
            onPickManualGalleryFile: (slot) async => PickedKycFile(
              fileName: '${slot}_gal.jpg',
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

      // Screen 1: Digital KYC — strictly vertical, all collapsed, pure Hindi
      expect(find.text('डिजिटल केवाईसी'), findsWidgets);
      expect(find.text('पुराना आधार कार्ड मान्य नहीं है। नया ई-आधार इस्तेमाल करें।'), findsOneWidget);
      expect(find.text('1. आधार क्यूआर कोड स्कैन करें'), findsOneWidget);
      expect(find.text('सबसे तेज़'), findsOneWidget);
      expect(find.text('2. आधार क्यूआर अपलोड करें'), findsOneWidget);
      expect(find.text('3. नया ई-आधार डाउनलोड करें'), findsOneWidget);
      expect(find.text('या'), findsOneWidget);
      expect(find.text('4. आधार मैन्युअल रूप से अपलोड करें'), findsOneWidget);
      expect(find.byKey(const Key('manual_aadhaar_name_field')), findsNothing);
      expect(find.textContaining('Digital KYC'), findsNothing);
      expect(find.textContaining('Fastest'), findsNothing);

      // Option 3 launches existing UIDAI URL directly via external browser / Custom Tabs
      await _scrollTo(tester, find.byKey(const Key('btn_open_uidai_eaadhaar_portal')));
      await tester.tap(find.byKey(const Key('btn_open_uidai_eaadhaar_portal')));
      await tester.pumpAndSettle();
      expect(launchedUri?.toString(), uidaiEaadhhaarDownloadUrl);

      // Legacy QR fails -> localized Hindi message pointing to Option 3 / Option 4
      await _scrollTo(tester, find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.pumpAndSettle();
      expect(find.textContaining('विकल्प 3'), findsOneWidget);
      expect(find.textContaining('विकल्प 4'), findsOneWidget);
      expect(find.textContaining('LEGACY_XML_UNSIGNED'), findsNothing);

      // Option 4 opens Screen 2 (inner screen)
      await _scrollTo(tester, find.byKey(const Key('btn_open_manual_aadhaar_screen')));
      await tester.tap(find.byKey(const Key('btn_open_manual_aadhaar_screen')));
      await tester.pumpAndSettle();

      expect(find.text('आधार मैन्युअल अपलोड'), findsOneWidget);
      expect(find.byKey(const Key('manual_aadhaar_dob_field')), findsNothing);
      expect(find.byKey(const Key('manual_aadhaar_last4_field')), findsNothing);
      expect(find.text('कैमरे से फोटो खींचें'), findsNWidgets(2));
      expect(find.text('गैलरी से अपलोड करें'), findsNWidgets(2));
      expect(find.textContaining('Take Photo'), findsNothing);
      expect(find.textContaining('Submit & Continue'), findsNothing);

      await tester.enterText(find.byKey(const Key('manual_aadhaar_name_field')), 'सुनीता देवी');
      await tester.tap(find.byKey(const Key('btn_manual_front_camera')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('btn_manual_back_gallery')));
      await tester.tap(find.byKey(const Key('btn_manual_back_gallery')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('btn_submit_manual_aadhaar')));
      await tester.pumpAndSettle();

      expect(api.capturedManualPayload?['full_name'], 'सुनीता देवी');
      expect(api.capturedManualPayload?['dob'], isNull);
      expect(state.isAadhaarVerified, isFalse);
      expect(state.isManualKycSubmitted, isTrue);
      expect(find.byKey(const Key('manual_kyc_submitted_banner')), findsOneWidget);
      expect(find.text('दस्तावेज़ अपलोड हो गए हैं! वेरिफिकेशन जारी है।'), findsWidgets);

      // Dismiss SnackBar before continuing
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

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
      expect(find.textContaining('कागज़ात की फ़ोटो जमा हो गई है'), findsWidgets);
      await _scrollTo(tester, find.byKey(const Key('vendor_authenticity_checkbox')));
      await tester.tap(find.byKey(const Key('vendor_authenticity_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GBPrimaryButton, 'आवेदन जमा करें'));
      await tester.pumpAndSettle();

      expect(api.capturedOnboardPayload?['payout_method'], 'upi');
      expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
      expect(find.text('कागज़ात जमा • एडमिन जाँच बाकी'), findsOneWidget);
    },
  );
}
