import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'colors.dart';

/// Lifecycle states of Aadhaar Secure QR verification.
enum AadhaarQrScanStatus {
  readyToScan,
  qrDetected,
  verifyingSignature,
  verified,
  qrNotDetected,
  verificationFailed,
}

/// Binary file picked for Aadhaar image or e-Aadhaar PDF upload.
class PickedKycFile {
  final String fileName;
  final Uint8List bytes;

  const PickedKycFile({
    required this.fileName,
    required this.bytes,
  });
}

/// Shared UI section for Aadhaar Secure QR KYC across Gaon Dukaan and Gaon Mitra.
class AadhaarQrKycSection extends StatelessWidget {
  final bool isHindi;
  final AadhaarQrScanStatus status;
  final bool consentAccepted;
  final ValueChanged<bool> onConsentChanged;
  final VoidCallback onScanWithCamera;
  final VoidCallback onUploadDocument;
  final VoidCallback? onRetry;
  final String? verifiedName;
  final String? maskedAadhaar;
  final String? dob;
  final String? gender;
  final String? addressSummary;
  final String? certificateStatus;
  final String? errorMessage;
  final String? selectedFileName;
  final bool needsPdfPassword;
  final TextEditingController? pdfPasswordController;
  final VoidCallback? onSubmitPdfPassword;
  final bool manualReviewRequested;
  final VoidCallback? onRequestManualReview;

  const AadhaarQrKycSection({
    super.key,
    required this.isHindi,
    required this.status,
    required this.consentAccepted,
    required this.onConsentChanged,
    required this.onScanWithCamera,
    required this.onUploadDocument,
    this.onRetry,
    this.verifiedName,
    this.maskedAadhaar,
    this.dob,
    this.gender,
    this.addressSummary,
    this.certificateStatus,
    this.errorMessage,
    this.selectedFileName,
    this.needsPdfPassword = false,
    this.pdfPasswordController,
    this.onSubmitPdfPassword,
    this.manualReviewRequested = false,
    this.onRequestManualReview,
  });

  bool get _isBusy =>
      status == AadhaarQrScanStatus.qrDetected ||
      status == AadhaarQrScanStatus.verifyingSignature;

  @override
  Widget build(BuildContext context) {
    final isHi = isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isHi ? 'अपनी पहचान सत्यापित करें' : 'Verify Your Identity',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          isHi
              ? 'केवल अपने आधार कार्ड या ई-आधार PDF पर छपा आधिकारिक सुरक्षित QR स्कैन या अपलोड करें। पूरा आधार नंबर कभी संग्रहीत नहीं किया जाता।'
              : 'Scan or upload the official Aadhaar Secure QR printed on your Aadhaar letter or e-Aadhaar PDF. Your 12-digit Aadhaar number is never stored.',
          style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white70 : Colors.black54,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),

        // Explicit KYC Consent Card
        Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade50,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: consentAccepted
                  ? GBColors.primary.withValues(alpha: 0.45)
                  : (isDark ? Colors.white12 : Colors.grey.shade300),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: CheckboxListTile(
            key: const Key('kyc_consent_checkbox'),
            value: consentAccepted,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            activeColor: GBColors.primary,
            title: Text(
              isHi
                  ? 'मैं अपने आधिकारिक आधार सुरक्षित QR से नाम, अंतिम 4 अंक और पता सत्यापित करने की सहमति देता/देती हूँ।'
                  : 'I consent to verify my official Aadhaar Secure QR details (Name, Masked Last 4 Digits, and Address) for partner onboarding.',
              style: const TextStyle(fontSize: 12.5, height: 1.35, fontWeight: FontWeight.w500),
            ),
            onChanged: _isBusy ? null : (v) => onConsentChanged(v ?? false),
          ),
        ),
        const SizedBox(height: 16),

        // Status Card
        _buildStatusBanner(context, isHi, isDark),
        const SizedBox(height: 16),

        // Action Buttons (Camera Scan + File Upload)
        if (status != AadhaarQrScanStatus.verified) ...[
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              key: const Key('btn_scan_aadhaar_qr_camera'),
              style: ElevatedButton.styleFrom(
                backgroundColor: GBColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isBusy ? null : onScanWithCamera,
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
              label: Text(
                isHi ? 'कैमरे से आधार QR स्कैन करें' : 'Scan Aadhaar QR with Camera',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('btn_upload_aadhaar_file'),
              style: OutlinedButton.styleFrom(
                foregroundColor: GBColors.primary,
                side: const BorderSide(color: GBColors.primary, width: 1.4),
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isBusy ? null : onUploadDocument,
              icon: const Icon(Icons.upload_file_rounded, size: 22),
              label: Text(
                isHi
                    ? 'आधार फ़ोटो या ई-आधार PDF अपलोड करें'
                    : 'Upload Aadhaar Image or e-Aadhaar PDF',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
          ),
          if (selectedFileName != null && selectedFileName!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              isHi ? 'चयनित फ़ाइल: $selectedFileName' : 'Selected file: $selectedFileName',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ],

        // Password-protected e-Aadhaar PDF prompt
        if (needsPdfPassword && pdfPasswordController != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.shade700),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'ई-आधार PDF पासवर्ड आवश्यक है' : 'e-Aadhaar PDF Password Required',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: Colors.amber.shade900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi
                      ? 'पासवर्ड आमतौर पर आपके नाम के पहले 4 बड़े अक्षर और जन्म वर्ष (8 अक्षर) होता है।'
                      : 'Usually the first 4 UPPERCASE letters of your name followed by your birth year (8 characters).',
                  style: const TextStyle(fontSize: 11.5, color: Colors.black87),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('eaadhaar_pdf_password_field'),
                        controller: pdfPasswordController,
                        obscureText: true,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: isHi ? 'पासवर्ड दर्ज करें' : 'Enter PDF password',
                          border: const OutlineInputBorder(),
                          filled: true,
                          fillColor: isDark ? const Color(0xFF0F172A) : Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      key: const Key('btn_unlock_eaadhaar_pdf'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GBColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                      onPressed: _isBusy ? null : onSubmitPdfPassword,
                      child: Text(isHi ? 'सत्यापित करें' : 'Unlock'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],

        // Retry helper on failure / QR not detected
        if ((status == AadhaarQrScanStatus.qrNotDetected ||
                status == AadhaarQrScanStatus.verificationFailed) &&
            onRetry != null) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('btn_retry_aadhaar_qr'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(isHi ? 'पुनः प्रयास करें' : 'Retry'),
            ),
          ),
        ],

        // Alternative manual Admin review path if Aadhaar QR is unavailable or declined
        if (status != AadhaarQrScanStatus.verified && onRequestManualReview != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: manualReviewRequested
                  ? Colors.amber.withValues(alpha: 0.1)
                  : (isDark ? const Color(0xFF1E293B) : Colors.grey.shade50),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: manualReviewRequested
                    ? Colors.amber.shade700
                    : (isDark ? Colors.white12 : Colors.grey.shade300),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  manualReviewRequested
                      ? (isHi
                          ? 'वैकल्पिक मैनुअल सुपर एडमिन समीक्षा चयनित (आधार QR सत्यापित नहीं)'
                          : 'Manual Super Admin Identity Review Selected (Aadhaar QR Not Verified)')
                      : (isHi
                          ? 'आधार QR उपलब्ध नहीं है या आप इसे साझा नहीं करना चाहते?'
                          : 'Aadhaar QR unavailable or prefer not to verify via Aadhaar?'),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: manualReviewRequested ? Colors.amber.shade900 : null,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi
                      ? 'सुपर एडमिन खाता सक्रिय करने से पहले आपकी पहचान की मैनुअल जांच करेगा।'
                      : 'You can submit your application for manual Super Admin identity review before account approval.',
                  style: const TextStyle(fontSize: 11.5, color: Colors.grey, height: 1.35),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('btn_request_manual_kyc_review'),
                    onPressed: _isBusy ? null : onRequestManualReview,
                    icon: Icon(
                      manualReviewRequested ? Icons.check_circle_outline : Icons.support_agent_rounded,
                      size: 18,
                    ),
                    label: Text(
                      manualReviewRequested
                          ? (isHi ? 'मैनुअल समीक्षा मोड सक्रिय (बदलने के लिए टैप करें)' : 'Manual Review Selected (Tap to Cancel)')
                          : (isHi ? 'आधार QR के बिना जारी रखें (मैनुअल समीक्षा)' : 'Continue Without Aadhaar QR (Manual Admin Review)'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStatusBanner(BuildContext context, bool isHi, bool isDark) {
    switch (status) {
      case AadhaarQrScanStatus.readyToScan:
        return _statusBox(
          bg: GBColors.primary.withValues(alpha: 0.06),
          border: GBColors.primary.withValues(alpha: 0.25),
          icon: Icons.verified_user_outlined,
          iconColor: GBColors.primary,
          title: isHi ? 'स्कैन के लिए तैयार' : 'Ready to Scan',
          subtitle: isHi
              ? 'ऊपर सहमति चुनें और अपना आधार QR स्कैन या अपलोड करें।'
              : 'Accept consent above, then scan your Aadhaar QR or upload your card/PDF.',
        );
      case AadhaarQrScanStatus.qrDetected:
        return _statusBox(
          bg: Colors.blue.withValues(alpha: 0.08),
          border: Colors.blue.withValues(alpha: 0.35),
          icon: Icons.qr_code_2_rounded,
          iconColor: Colors.blue.shade700,
          title: isHi ? 'QR कोड मिल गया' : 'QR Detected',
          subtitle: isHi ? 'आधार डेटा पढ़ा जा रहा है...' : 'Reading official Aadhaar payload...',
          showSpinner: true,
        );
      case AadhaarQrScanStatus.verifyingSignature:
        return _statusBox(
          bg: Colors.blue.withValues(alpha: 0.08),
          border: Colors.blue.withValues(alpha: 0.35),
          icon: Icons.security_rounded,
          iconColor: Colors.blue.shade700,
          title: isHi ? 'हस्ताक्षर सत्यापित किया जा रहा है' : 'Verifying Signature',
          subtitle: isHi
              ? 'UIDAI डिजिटल हस्ताक्षर की जांच की जा रही है...'
              : 'Validating UIDAI digital signature securely...',
          showSpinner: true,
        );
      case AadhaarQrScanStatus.verified:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: GBColors.success.withValues(alpha: 0.09),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: GBColors.success, width: 1.4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.verified_rounded, color: GBColors.success, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isHi ? 'पहचान सत्यापित' : 'Verified',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 15,
                        color: GBColors.success,
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 18),
              if (verifiedName != null && verifiedName!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'सत्यापित कानूनी नाम' : 'Verified Legal Name',
                  verifiedName!.trim(),
                ),
              if (maskedAadhaar != null && maskedAadhaar!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'आधार (सुरक्षित)' : 'Aadhaar (Masked)',
                  maskedAadhaar!.trim(),
                ),
              if ((dob ?? '').trim().isNotEmpty || (gender ?? '').trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'जन्म तिथि / लिंग' : 'DOB / Gender',
                  [
                    if ((dob ?? '').trim().isNotEmpty) dob!.trim(),
                    if ((gender ?? '').trim().isNotEmpty) gender!.trim(),
                  ].join(' • '),
                ),
              if (addressSummary != null && addressSummary!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'सत्यापित पता' : 'Verified Address',
                  addressSummary!.trim(),
                ),
              const SizedBox(height: 6),
              Text(
                isHi
                    ? 'UIDAI डिजिटल हस्ताक्षर सत्यापित है। खाता सक्रिय करने से पहले सुपर एडमिन अंतिम पहचान जांच करेगा।'
                    : 'UIDAI digital signature verified. Final holder identity review and approval remain with Super Admin.',
                style: const TextStyle(fontSize: 11.5, color: Colors.grey, height: 1.35),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onRetry ?? onScanWithCamera,
                  icon: const Icon(Icons.qr_code_scanner, size: 16),
                  label: Text(isHi ? 'QR पुनः स्कैन करें' : 'Re-scan Aadhaar QR'),
                ),
              ),
            ],
          ),
        );
      case AadhaarQrScanStatus.qrNotDetected:
        return _statusBox(
          bg: Colors.orange.withValues(alpha: 0.1),
          border: Colors.orange.shade600,
          icon: Icons.warning_amber_rounded,
          iconColor: Colors.orange.shade800,
          title: isHi ? 'QR कोड नहीं मिला' : 'QR Not Detected',
          subtitle: errorMessage?.trim().isNotEmpty == true
              ? errorMessage!
              : (isHi
                  ? 'साफ़ रोशनी में बड़ा QR कोड स्कैन करें या आधिकारिक ई-आधार PDF अपलोड करें।'
                  : 'Could not read a valid Aadhaar Secure QR. Try in bright light or upload your e-Aadhaar PDF.'),
        );
      case AadhaarQrScanStatus.verificationFailed:
        return _statusBox(
          bg: GBColors.error.withValues(alpha: 0.08),
          border: GBColors.error,
          icon: Icons.error_outline_rounded,
          iconColor: GBColors.error,
          title: isHi ? 'सत्यापन विफल' : 'Verification Failed',
          subtitle: errorMessage?.trim().isNotEmpty == true
              ? errorMessage!
              : (isHi
                  ? 'आधार QR सत्यापित नहीं हो सका। कृपया सही आधिकारिक आधार QR पुनः प्रयास करें।'
                  : 'Aadhaar QR verification failed. Please retry with your official Aadhaar card or e-Aadhaar PDF.'),
        );
    }
  }

  Widget _statusBox({
    required Color bg,
    required Color border,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    bool showSpinner = false,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showSpinner)
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: iconColor),
            )
          else
            Icon(icon, color: iconColor, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: iconColor),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 12.5, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _verifiedRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
