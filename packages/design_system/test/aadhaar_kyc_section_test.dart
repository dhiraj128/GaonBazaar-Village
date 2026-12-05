import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AadhaarQrKycSection Offline ZIP Share Code & guidance', () {
    test('formatFriendlyAadhaarKycError enforces strict single-language guidance and 18+ error', () {
      final oldEn = formatFriendlyAadhaarKycError(
        'Legacy XML Aadhaar QR does not contain digital signature',
        isHindi: false,
      );
      expect(oldEn.toLowerCase(), contains('e-aadhaar pdf'));
      expect(oldEn.toLowerCase(), contains('submit aadhaar documents manually'));

      final noQrHi = formatFriendlyAadhaarKycError('No readable QR code detected', isHindi: true);
      expect(noQrHi, contains('बिना चमक'));
      expect(noQrHi, contains('ई-आधार पीडीएफ'));
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(noQrHi), isFalse);

      final ageHi = formatFriendlyAadhaarKycError(
        'AGE_UNDER_18: Partner age must be 18+',
        isHindi: true,
      );
      expect(ageHi, contains('18 वर्ष'));
      expect(RegExp(r'[A-Za-z]{2,}').hasMatch(ageHi), isFalse);

      final sigEn = formatFriendlyAadhaarKycError('UIDAI signature verification failed', isHindi: false);
      expect(sigEn.toLowerCase(), contains('digital signature could not be verified'));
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

    testWidgets('shows Share Code prompt in pure Hindi without English words when ZIP selected', (tester) async {
      final pwdCtrl = TextEditingController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: true,
                status: AadhaarQrScanStatus.verificationFailed,
                consentAccepted: true,
                onConsentChanged: (_) {},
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
    });

    testWidgets('shows Share Code prompt when encrypted Offline e-KYC ZIP is selected', (tester) async {
      final pwdCtrl = TextEditingController();
      var unlockTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: false,
                status: AadhaarQrScanStatus.verificationFailed,
                consentAccepted: true,
                onConsentChanged: (_) {},
                onScanWithCamera: () {},
                onUploadDocument: () {},
                selectedFileName: 'offlineaadhaar2026.zip',
                needsPdfPassword: true,
                pdfPasswordController: pwdCtrl,
                onSubmitPdfPassword: () => unlockTapped = true,
                errorMessage: formatFriendlyAadhaarKycError('SHARE_CODE_REQUIRED', isHindi: false),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Offline e-KYC Share Code Required'), findsOneWidget);
      expect(find.byKey(const Key('eaadhaar_pdf_password_field')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('eaadhaar_pdf_password_field')), '4829');
      await tester.tap(find.byKey(const Key('btn_unlock_eaadhaar_pdf')));
      await tester.pump();
      expect(unlockTapped, isTrue);
      expect(pwdCtrl.text, '4829');
    });

    testWidgets('when QR fails, shows official UIDAI e-Aadhaar portal link and Option 2 manual form',
        (tester) async {
      var uidaiTapped = false;
      var manualSubmittedTapped = false;
      final nameCtrl = TextEditingController(text: 'Ramesh Kumar');
      final dobCtrl = TextEditingController(text: '15-08-1994');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: false,
                status: AadhaarQrScanStatus.verificationFailed,
                consentAccepted: true,
                onConsentChanged: (_) {},
                onScanWithCamera: () {},
                onUploadDocument: () {},
                onRetry: () {},
                onOpenUidaiPortal: () => uidaiTapped = true,
                errorMessage: formatFriendlyAadhaarKycError('LEGACY_XML_UNSIGNED', isHindi: false),
                manualNameController: nameCtrl,
                manualDobController: dobCtrl,
                manualFrontFileName: 'front.jpg',
                manualBackFileName: 'back.jpg',
                onPickManualFront: () {},
                onPickManualBack: () {},
                onSubmitManualAadhaar: () => manualSubmittedTapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('aadhaar_fallback_options_panel')), findsOneWidget);
      expect(find.text('https://myaadhaar.uidai.gov.in/genricDownloadAadhaar/en'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('btn_open_uidai_eaadhaar_portal')));
      await tester.tap(find.byKey(const Key('btn_open_uidai_eaadhaar_portal')));
      await tester.pump();
      expect(uidaiTapped, isTrue);

      await tester.ensureVisible(find.byKey(const Key('btn_submit_manual_aadhaar')));
      await tester.tap(find.byKey(const Key('btn_submit_manual_aadhaar')));
      await tester.pump();
      expect(manualSubmittedTapped, isTrue);
    });

    testWidgets('manualSubmitted state displays honest pending Admin review banner (never verified)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AadhaarQrKycSection(
                isHindi: false,
                status: AadhaarQrScanStatus.manualSubmitted,
                consentAccepted: true,
                onConsentChanged: (_) {},
                onScanWithCamera: () {},
                onUploadDocument: () {},
                manualSubmittedName: 'Sita Devi',
                manualSubmittedDob: '10-05-1990',
                manualSubmittedMaskedAadhaar: 'XXXX-XXXX-4321',
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('manual_kyc_submitted_banner')), findsOneWidget);
      expect(find.text('Submitted for Admin Review'), findsOneWidget);
      expect(find.textContaining('UIDAI digital QR signature is not verified'), findsOneWidget);
      expect(find.text('Sita Devi'), findsOneWidget);
    });
  });
}
