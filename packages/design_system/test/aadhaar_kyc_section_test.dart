import 'dart:typed_data';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Digital KYC Screen 1, Screen 2 & Localization', () {
    test('formatFriendlyAadhaarKycError maps all status/error codes cleanly with zero English in Hindi', () {
      final legacyEn = formatFriendlyAadhaarKycError(
        'LEGACY_XML_UNSIGNED: older Aadhaar QR',
        isHindi: false,
      );
      expect(legacyEn.toLowerCase(), contains('option 3'));
      expect(legacyEn.toLowerCase(), contains('option 4'));

      final legacyHi = formatFriendlyAadhaarKycError(
        'LEGACY_XML_UNSIGNED: older Aadhaar QR',
        isHindi: true,
      );
      expect(legacyHi, contains('विकल्प 3'));
      expect(legacyHi, contains('विकल्प 4'));
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(legacyHi), isFalse);

      final noQrHi = formatFriendlyAadhaarKycError('No readable QR code detected', isHindi: true);
      expect(noQrHi, contains('क्यूआर'));
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(noQrHi), isFalse);

      final invalidPwdEn = formatFriendlyAadhaarKycError(
        'INVALID_PDF_PASSWORD: wrong password',
        isHindi: false,
      );
      expect(
        invalidPwdEn,
        'Wrong password. Use the first 4 CAPITAL letters of your name + 4-digit birth year (no spaces). Example: Dhiraj, 1995 → DHIR1995.',
      );

      final invalidPwdHi = formatFriendlyAadhaarKycError(
        'INVALID_PDF_PASSWORD: wrong password',
        isHindi: true,
      );
      expect(
        invalidPwdHi,
        'गलत पासवर्ड। नाम के पहले 4 बड़े अंग्रेजी अक्षर + जन्म वर्ष (4 अंक) बिना स्पेस डालें। उदाहरण: धीरज, 1995 → DHIR1995।',
      );
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(invalidPwdHi.replaceAll('DHIR1995', '')), isFalse);

      final timeoutHi = formatFriendlyAadhaarKycError('QR_EXTRACT_TIMEOUT', isHindi: true);
      expect(timeoutHi, contains('समय'));
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(timeoutHi), isFalse);

      final pendingHi = formatFriendlyAadhaarKycError(
        'AUTO_VERIFY_TIMEOUT_PENDING_MANUAL',
        isHindi: true,
      );
      expect(pendingHi, 'दस्तावेज़ अपलोड हो गए हैं! वेरिफिकेशन जारी है।');
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(pendingHi), isFalse);

      final pendingEn = formatFriendlyAadhaarKycError(
        'AUTO_VERIFY_ERROR_PENDING_MANUAL',
        isHindi: false,
      );
      expect(pendingEn, 'Documents uploaded! Verification is in progress.');

      final rawEngInHi = formatFriendlyAadhaarKycError(
        'Internal Server Error: Traceback FooBar',
        isHindi: true,
      );
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(rawEngInHi), isFalse);

      final unsupportedHi = formatFriendlyAadhaarKycError('UNSUPPORTED_FILE_TYPE', isHindi: true);
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(unsupportedHi), isFalse);

      final ageHi = formatFriendlyAadhaarKycError('AGE_UNDER_18: must be 18+', isHindi: true);
      expect(ageHi, contains('18 वर्ष'));
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(ageHi), isFalse);

      final sigEn = formatFriendlyAadhaarKycError('UIDAI signature verification failed', isHindi: false);
      expect(sigEn.toLowerCase(), contains('could not verify the aadhaar qr signature'));

      // Non-401 errors must NEVER show "Session expired"
      final fakeExpired400En = formatFriendlyAadhaarKycError(
        'Session expired due to certificate mismatch',
        isHindi: false,
        statusCode: 400,
      );
      expect(fakeExpired400En.toLowerCase(), isNot(contains('session expired')));

      final fakeExpired400Hi = formatFriendlyAadhaarKycError(
        'सत्र समाप्त हो गया',
        isHindi: true,
        statusCode: 400,
      );
      expect(fakeExpired400Hi, isNot(contains('सत्र समाप्त')));

      // Only real 401 / SESSION_EXPIRED maps to session-expired message
      final real401En = formatFriendlyAadhaarKycError(
        'SESSION_EXPIRED',
        isHindi: false,
        statusCode: 401,
      );
      expect(real401En, 'Session expired. Please sign in again to continue Aadhaar verification.');

      final real401Hi = formatFriendlyAadhaarKycError(
        'SESSION_EXPIRED',
        isHindi: true,
        statusCode: 401,
      );
      expect(real401Hi, contains('साइन इन'));
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(real401Hi), isFalse);

      expect(legacyEn.toLowerCase(), contains('cannot verify this aadhaar qr'));
      expect(legacyHi, contains('यह आधार क्यूआर सत्यापित नहीं हो सका'));
    });

    test('evaluatePartnerDobAge accurately checks 18+ age boundary', () {
      final ref = DateTime.utc(2026, 12, 5);
      final adult = evaluatePartnerDobAge('05-12-2008', referenceDate: ref);
      expect(adult.isValid, isTrue);
      expect(adult.isAdult, isTrue);
      expect(adult.ageYears, 18);

      final minor = evaluatePartnerDobAge('06-12-2008', referenceDate: ref);
      expect(minor.isValid, isTrue);
      expect(minor.isAdult, isFalse);
      expect(minor.ageYears, 17);

      final invalid = evaluatePartnerDobAge('31-02-1999', referenceDate: ref);
      expect(invalid.isValid, isFalse);
      expect(invalid.isAdult, isFalse);
    });

    testWidgets('Screen 1 renders all 4 collapsed vertical options in English without expanded forms',
        (tester) async {
      var scanTapped = false;
      var uploadTapped = false;
      var uidaiTapped = false;
      var manualTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AadhaarQrKycSection(
                isHindi: false,
                status: AadhaarQrScanStatus.readyToScan,
                onScanWithCamera: () => scanTapped = true,
                onUploadDocument: () => uploadTapped = true,
                onOpenUidaiPortal: () => uidaiTapped = true,
                onOpenManualUpload: () => manualTapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Digital KYC'), findsOneWidget);
      expect(find.text('Old Aadhaar cards are not supported. Use a new e-Aadhaar.'), findsOneWidget);
      expect(find.text('1. Scan Aadhaar QR Code'), findsOneWidget);
      expect(find.text('Fastest'), findsOneWidget);
      expect(find.text('2. Upload Aadhaar QR'), findsOneWidget);
      expect(find.text('3. Download New e-Aadhaar'), findsOneWidget);
      expect(find.text('OR'), findsOneWidget);
      expect(find.text('4. Upload Aadhaar Manually'), findsOneWidget);

      // No expanded form fields on Screen 1
      expect(find.byKey(const Key('manual_aadhaar_name_field')), findsNothing);
      expect(find.byKey(const Key('btn_manual_front_camera')), findsNothing);

      // Strict vertical ordering
      final r1 = tester.getRect(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      final r2 = tester.getRect(find.byKey(const Key('btn_upload_aadhaar_file')));
      final r3 = tester.getRect(find.byKey(const Key('btn_open_uidai_eaadhaar_portal')));
      final r4 = tester.getRect(find.byKey(const Key('btn_open_manual_aadhaar_screen')));
      expect(r1.bottom, lessThanOrEqualTo(r2.top));
      expect(r2.bottom, lessThanOrEqualTo(r3.top));
      expect(r3.bottom, lessThanOrEqualTo(r4.top));

      await tester.tap(find.byKey(const Key('btn_scan_aadhaar_qr_camera')));
      await tester.tap(find.byKey(const Key('btn_upload_aadhaar_file')));
      await tester.tap(find.byKey(const Key('btn_open_uidai_eaadhaar_portal')));
      await tester.tap(find.byKey(const Key('btn_open_manual_aadhaar_screen')));
      expect(scanTapped, isTrue);
      expect(uploadTapped, isTrue);
      expect(uidaiTapped, isTrue);
      expect(manualTapped, isTrue);
    });

    testWidgets('Screen 1 renders pure Hindi copy with zero hardcoded English fallback', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AadhaarQrKycSection(
                isHindi: true,
                status: AadhaarQrScanStatus.readyToScan,
                onScanWithCamera: () {},
                onUploadDocument: () {},
                onOpenUidaiPortal: () {},
                onOpenManualUpload: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('डिजिटल केवाईसी'), findsOneWidget);
      expect(find.text('पुराना आधार कार्ड मान्य नहीं है। नया ई-आधार इस्तेमाल करें।'), findsOneWidget);
      expect(find.text('1. आधार क्यूआर कोड स्कैन करें'), findsOneWidget);
      expect(find.text('सबसे तेज़'), findsOneWidget);
      expect(find.text('2. आधार क्यूआर अपलोड करें'), findsOneWidget);
      expect(find.text('3. नया ई-आधार डाउनलोड करें'), findsOneWidget);
      expect(find.text('या'), findsOneWidget);
      expect(find.text('4. आधार मैन्युअल रूप से अपलोड करें'), findsOneWidget);

      expect(find.textContaining('Digital KYC'), findsNothing);
      expect(find.textContaining('Fastest'), findsNothing);
      expect(find.textContaining('Download New'), findsNothing);
      expect(find.textContaining('Upload Aadhaar'), findsNothing);
    });

    testWidgets('shows Share Code prompt in pure Hindi when Offline ZIP selected', (tester) async {
      final pwdCtrl = TextEditingController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: true,
                status: AadhaarQrScanStatus.verificationFailed,
                onScanWithCamera: () {},
                onUploadDocument: () {},
                selectedFileName: 'offlineaadhaar2026.zip',
                needsPdfPassword: true,
                pdfPasswordController: pwdCtrl,
                onSubmitPdfPassword: () {},
                errorMessage: formatFriendlyAadhaarKycError('SHARE_CODE_REQUIRED', isHindi: true),
              ),
            ),
          ),
        ),
      );

      expect(find.text('ऑफलाइन ई-केवाईसी शेयर कोड दर्ज करें'), findsOneWidget);
      expect(find.textContaining('Offline e-KYC'), findsNothing);
      expect(find.textContaining('ZIP'), findsNothing);
      expect(find.byKey(const Key('eaadhaar_pdf_password_example')), findsNothing);
      final zipField = tester.widget<TextField>(find.byKey(const Key('eaadhaar_pdf_password_field')));
      expect(zipField.textCapitalization, TextCapitalization.none);
    });

    testWidgets('shows clear e-Aadhaar PDF password rule & DHIR1995 example in EN and HI', (tester) async {
      final enCtrl = TextEditingController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: false,
                status: AadhaarQrScanStatus.verificationFailed,
                onScanWithCamera: () {},
                onUploadDocument: () {},
                selectedFileName: 'eaadhaar.pdf',
                needsPdfPassword: true,
                pdfPasswordController: enCtrl,
                onSubmitPdfPassword: () {},
                errorMessage: formatFriendlyAadhaarKycError('PDF_PASSWORD_REQUIRED', isHindi: false),
              ),
            ),
          ),
        ),
      );

      expect(
        find.text('Enter the first 4 letters of your name (CAPITAL) + your birth year (YYYY). No spaces.'),
        findsOneWidget,
      );
      expect(
        find.text('Example: Name: Dhiraj | Birth Year: 1995 → Password: DHIR1995'),
        findsOneWidget,
      );
      final enExampleRect = tester.getRect(find.byKey(const Key('eaadhaar_pdf_password_example')));
      final enFieldRect = tester.getRect(find.byKey(const Key('eaadhaar_pdf_password_field')));
      expect(enExampleRect.bottom, lessThanOrEqualTo(enFieldRect.top));
      final enField = tester.widget<TextField>(find.byKey(const Key('eaadhaar_pdf_password_field')));
      expect(enField.textCapitalization, TextCapitalization.characters);
      expect(enField.decoration?.hintText, 'e.g. DHIR1995');

      final hiCtrl = TextEditingController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: true,
                status: AadhaarQrScanStatus.verificationFailed,
                onScanWithCamera: () {},
                onUploadDocument: () {},
                selectedFileName: 'eaadhaar.pdf',
                needsPdfPassword: true,
                pdfPasswordController: hiCtrl,
                onSubmitPdfPassword: () {},
                errorMessage: formatFriendlyAadhaarKycError('INVALID_PDF_PASSWORD', isHindi: true),
              ),
            ),
          ),
        ),
      );

      const hiDesc =
          'आधार पर लिखे नाम के पहले 4 अक्षर (बड़े अंग्रेजी अक्षर) + जन्म का वर्ष (YYYY) डालें। बीच में स्पेस न रखें।';
      const hiExample = 'उदाहरण: नाम: धीरज | जन्म वर्ष: 1995 → पासवर्ड: DHIR1995';
      const hiErr =
          'गलत पासवर्ड। नाम के पहले 4 बड़े अंग्रेजी अक्षर + जन्म वर्ष (4 अंक) बिना स्पेस डालें। उदाहरण: धीरज, 1995 → DHIR1995।';
      expect(find.text(hiDesc), findsOneWidget);
      expect(find.text(hiExample), findsOneWidget);
      expect(find.text(hiErr), findsOneWidget);
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(hiDesc.replaceAll('YYYY', '')), isFalse);
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(hiExample.replaceAll('DHIR1995', '')), isFalse);
      final hiField = tester.widget<TextField>(find.byKey(const Key('eaadhaar_pdf_password_field')));
      expect(hiField.textCapitalization, TextCapitalization.characters);
      expect(hiField.decoration?.hintText, 'जैसे: DHIR1995');
    });

    testWidgets('Screen 2 renders vertical Name + Front/Back Camera & Gallery options in Hindi & submits cleanly',
        (tester) async {
      String? submittedName;
      await tester.pumpWidget(
        MaterialApp(
          home: ManualAadhaarUploadScreen(
            isHindi: true,
            onPickCamera: (slot) async => PickedKycFile(
              fileName: '${slot}_cam.jpg',
              bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
            ),
            onPickGallery: (slot) async => PickedKycFile(
              fileName: '${slot}_gal.pdf',
              bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
            ),
            onSubmit: ({
              required String fullName,
              required PickedKycFile frontFile,
              required PickedKycFile backFile,
            }) async {
              submittedName = fullName;
              return (success: true, error: null, data: <String, dynamic>{'name': fullName});
            },
          ),
        ),
      );

      expect(find.text('आधार मैन्युअल अपलोड'), findsOneWidget);
      expect(find.text('आधार कार्ड पर लिखा नाम'), findsOneWidget);
      expect(find.text('आधार का आगे का फोटो'), findsOneWidget);
      expect(find.text('आधार का पीछे का फोटो'), findsOneWidget);
      expect(find.text('कैमरे से फोटो खींचें'), findsNWidgets(2));
      expect(find.text('गैलरी से अपलोड करें'), findsNWidgets(2));
      expect(find.text('सबमिट करें और आगे बढ़ें'), findsOneWidget);
      // Zero unrequested DOB/last-4 fields
      expect(find.byKey(const Key('manual_aadhaar_dob_field')), findsNothing);
      expect(find.byKey(const Key('manual_aadhaar_last4_field')), findsNothing);
      // Zero English labels leaking in Hindi mode
      expect(find.textContaining('Take Photo'), findsNothing);
      expect(find.textContaining('Upload from Gallery'), findsNothing);
      expect(find.textContaining('Submit & Continue'), findsNothing);

      await tester.enterText(find.byKey(const Key('manual_aadhaar_name_field')), 'राम कुमार');
      await tester.tap(find.byKey(const Key('btn_manual_front_camera')));
      await tester.pumpAndSettle();
      expect(find.text('front_cam.jpg'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('btn_manual_back_gallery')));
      await tester.tap(find.byKey(const Key('btn_manual_back_gallery')));
      await tester.pumpAndSettle();
      expect(find.text('back_gal.pdf'), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_submit_manual_aadhaar')));
      await tester.pumpAndSettle();
      expect(submittedName, 'राम कुमार');
    });

    testWidgets('manualSubmitted state shows localized pending progress message', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: false,
                status: AadhaarQrScanStatus.manualSubmitted,
                onScanWithCamera: () {},
                onUploadDocument: () {},
                manualSubmittedName: 'Sita Devi',
                manualSubmittedMaskedAadhaar: 'XXXX-XXXX-4321',
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('manual_kyc_submitted_banner')), findsOneWidget);
      expect(find.text('Documents uploaded! Verification is in progress.'), findsOneWidget);
      expect(find.text('Sita Devi'), findsOneWidget);
    });
  });
}
