import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AadhaarQrKycSection Offline ZIP Share Code & guidance', () {
    test('formatFriendlyAadhaarKycError explains legacy QR, unreadable photo, and invalid signature clearly', () {
      final oldEn = formatFriendlyAadhaarKycError('Legacy XML Aadhaar QR does not contain digital signature', isHindi: false);
      expect(oldEn.toLowerCase(), contains('offline e-kyc'));
      expect(oldEn.toLowerCase(), contains('e-aadhaar pdf'));

      final noQrHi = formatFriendlyAadhaarKycError('No readable QR code detected', isHindi: true);
      expect(noQrHi, contains('glare'));
      expect(noQrHi, contains('Offline e-KYC ZIP'));

      final sigEn = formatFriendlyAadhaarKycError('UIDAI signature verification failed', isHindi: false);
      expect(sigEn.toLowerCase(), contains('signature verification failed'));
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
  });
}
