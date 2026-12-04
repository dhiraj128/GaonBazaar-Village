import 'dart:convert';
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

/// Camera barcode reading normalized across raw text and binary byte streams.
class ScannedCameraQrCandidate {
  final String payload;
  final bool isLikelySecureQr;
  final int score;

  const ScannedCameraQrCandidate({
    required this.payload,
    required this.isLikelySecureQr,
    required this.score,
  });
}

/// Selects the strongest UIDAI Secure QR candidate from detected camera barcodes.
/// Preserves binary GZIP/ZLIB byte payloads via lossless `B64:` framing when UTF-8 decoding lost bytes.
ScannedCameraQrCandidate? selectBestCameraAadhaarQr(
  Iterable<({String? rawValue, Uint8List? rawBytes})> barcodes,
) {
  ScannedCameraQrCandidate? best;

  for (final barcode in barcodes) {
    final rawVal = (barcode.rawValue ?? '').trim();
    final rawBytes = barcode.rawBytes;

    String candidate = '';
    if (rawBytes != null && rawBytes.isNotEmpty) {
      final hasBinaryCompressionMagic =
          (rawBytes.length >= 2 && rawBytes[0] == 0x1F && rawBytes[1] == 0x8B) ||
          (rawBytes.length >= 2 &&
              rawBytes[0] == 0x78 &&
              (rawBytes[1] == 0x9C || rawBytes[1] == 0xDA || rawBytes[1] == 0x01));
      final hasCorruptedUtf8 = rawVal.contains('\uFFFD') || rawVal.isEmpty;
      final hasNonAsciiBytes = rawBytes.any((b) => b >= 0x80 || (b < 0x20 && b != 0x0A && b != 0x0D && b != 0x09));

      if (hasBinaryCompressionMagic || (hasCorruptedUtf8 && hasNonAsciiBytes)) {
        candidate = 'B64:${base64Encode(rawBytes)}';
      } else if (rawVal.isNotEmpty) {
        candidate = rawVal;
      } else {
        final asciiStr = ascii.decode(rawBytes, allowInvalid: true).trim();
        if (asciiStr.isNotEmpty && !asciiStr.contains('\uFFFD')) {
          candidate = asciiStr;
        } else {
          candidate = 'B64:${base64Encode(rawBytes)}';
        }
      }
    } else if (rawVal.isNotEmpty) {
      candidate = rawVal;
    }

    if (candidate.isEmpty) continue;

    final compact = candidate.replaceAll(RegExp(r'[\s\r\n\x00\uFEFF]'), '');
    final lower = candidate.toLowerCase();
    int score = 20;
    bool likelySecure = false;

    if (RegExp(r'^\d{120,}$').hasMatch(compact)) {
      score = 100;
      likelySecure = true;
    } else if (candidate.startsWith('B64:')) {
      score = 95;
      likelySecure = true;
    } else if (compact.length >= 120 && RegExp(r'^[A-Za-z0-9+/_=-]+$').hasMatch(compact)) {
      score = 85;
      likelySecure = true;
    } else if (lower.contains('<printletterbarcodedata') || lower.contains('<?xml')) {
      score = 15;
    } else if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('upi://')) {
      score = 5;
    }

    if (best == null || score > best.score) {
      best = ScannedCameraQrCandidate(
        payload: candidate,
        isLikelySecureQr: likelySecure,
        score: score,
      );
    }
  }

  return best;
}

/// Shared compact Aadhaar Secure QR verification UI across Gaon Dukaan and Gaon Mitra.
class AadhaarQrKycSection extends StatefulWidget {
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

  @override
  State<AadhaarQrKycSection> createState() => _AadhaarQrKycSectionState();
}

class _AadhaarQrKycSectionState extends State<AadhaarQrKycSection> {
  bool _showOtherOptions = false;

  bool get _isBusy =>
      widget.status == AadhaarQrScanStatus.qrDetected ||
      widget.status == AadhaarQrScanStatus.verifyingSignature;

  bool get _hasFailed =>
      widget.status == AadhaarQrScanStatus.qrNotDetected ||
      widget.status == AadhaarQrScanStatus.verificationFailed;

  @override
  void initState() {
    super.initState();
    _showOtherOptions = widget.manualReviewRequested;
  }

  @override
  void didUpdateWidget(covariant AadhaarQrKycSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.manualReviewRequested && !_showOtherOptions) {
      _showOtherOptions = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHi = widget.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isVerified = widget.status == AadhaarQrScanStatus.verified;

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
              ? 'अपने आधार कार्ड या ई-आधार पर छपा QR स्कैन या अपलोड करें।'
              : 'Scan or upload the QR printed on your Aadhaar card or e-Aadhaar.',
          style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white70 : Colors.black54,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 14),

        // Single compact consent checkbox
        Material(
          color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade50,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: widget.consentAccepted
                  ? GBColors.primary.withValues(alpha: 0.45)
                  : (isDark ? Colors.white12 : Colors.grey.shade300),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: CheckboxListTile(
            key: const Key('kyc_consent_checkbox'),
            value: widget.consentAccepted,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            activeColor: GBColors.primary,
            title: Text(
              isHi ? 'मैं आधार QR सत्यापन की सहमति देता/देती हूँ।' : 'I consent to Aadhaar QR verification.',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            onChanged: _isBusy ? null : (v) => widget.onConsentChanged(v ?? false),
          ),
        ),
        const SizedBox(height: 14),

        // Progress, Error + Immediate Retry Scan, or Verified Details
        if (widget.status != AadhaarQrScanStatus.readyToScan) ...[
          _buildStatusBanner(context, isHi, isDark),
          const SizedBox(height: 12),
        ],

        // Password-protected e-Aadhaar PDF prompt right below error when needed
        if (widget.needsPdfPassword && widget.pdfPasswordController != null) ...[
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
                  isHi ? 'ई-आधार PDF पासवर्ड दर्ज करें' : 'e-Aadhaar PDF Password Required',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: Colors.amber.shade900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi
                      ? 'नाम के पहले 4 बड़े अक्षर और जन्म वर्ष (8 अक्षर)।'
                      : 'First 4 UPPERCASE letters of your name + birth year (8 characters).',
                  style: const TextStyle(fontSize: 11.5, color: Colors.black87),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('eaadhaar_pdf_password_field'),
                        controller: widget.pdfPasswordController,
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
                      onPressed: _isBusy ? null : widget.onSubmitPdfPassword,
                      child: Text(isHi ? 'अनलॉक' : 'Unlock'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Immediate Retry Scan right below failure banner (never shown before a scan fails)
        if (_hasFailed && widget.onRetry != null) ...[
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              key: const Key('btn_retry_aadhaar_qr'),
              style: ElevatedButton.styleFrom(
                backgroundColor: GBColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isBusy ? null : widget.onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 20),
              label: Text(
                isHi ? 'पुनः स्कैन करें' : 'Retry Scan',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ] else if (!isVerified) ...[
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              key: const Key('btn_scan_aadhaar_qr_camera'),
              style: ElevatedButton.styleFrom(
                backgroundColor: GBColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isBusy ? null : widget.onScanWithCamera,
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
              label: Text(
                isHi ? 'आधार QR स्कैन करें' : 'Scan Aadhaar QR',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Secondary upload / upload-again action
        if (!isVerified) ...[
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              key: const Key('btn_upload_aadhaar_file'),
              style: OutlinedButton.styleFrom(
                foregroundColor: GBColors.primary,
                side: const BorderSide(color: GBColors.primary, width: 1.4),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isBusy ? null : widget.onUploadDocument,
              icon: const Icon(Icons.upload_file_rounded, size: 20),
              label: Text(
                (_hasFailed && widget.selectedFileName != null && !widget.needsPdfPassword)
                    ? (isHi ? 'नया QR फोटो / PDF अपलोड करें' : 'Upload Another Image / PDF')
                    : (isHi ? 'QR फोटो / PDF अपलोड करें' : 'Upload QR Image / PDF'),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
          ),
          if (widget.selectedFileName != null && widget.selectedFileName!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              isHi ? 'चयनित फ़ाइल: ${widget.selectedFileName}' : 'Selected file: ${widget.selectedFileName}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ],

        // Compact secondary link near bottom for alternative manual Admin review
        if (!isVerified && widget.onRequestManualReview != null) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              key: const Key('link_other_identity_options'),
              borderRadius: BorderRadius.circular(8),
              onTap: _isBusy
                  ? null
                  : () => setState(() => _showOtherOptions = !_showOtherOptions),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isHi ? 'अन्य पहचान सत्यापन विकल्प' : 'Other identity verification options',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white70 : Colors.grey.shade700,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _showOtherOptions ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: isDark ? Colors.white70 : Colors.grey.shade700,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_showOtherOptions || widget.manualReviewRequested) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: widget.manualReviewRequested
                    ? Colors.amber.withValues(alpha: 0.1)
                    : (isDark ? const Color(0xFF1E293B) : Colors.grey.shade50),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: widget.manualReviewRequested
                      ? Colors.amber.shade700
                      : (isDark ? Colors.white12 : Colors.grey.shade300),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.manualReviewRequested
                        ? (isHi
                            ? 'मैनुअल सुपर एडमिन समीक्षा चयनित (आधार QR सत्यापित नहीं)'
                            : 'Manual Super Admin Identity Review Selected')
                        : (isHi
                            ? 'आधार QR उपलब्ध न होने पर एडमिन अनुमोदन से पहले मैनुअल समीक्षा का अनुरोध करें।'
                            : 'Request manual Super Admin identity review before account approval.'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: widget.manualReviewRequested ? FontWeight.w700 : FontWeight.w500,
                      color: widget.manualReviewRequested
                          ? Colors.amber.shade900
                          : (isDark ? Colors.white70 : Colors.black87),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    key: const Key('btn_request_manual_kyc_review'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _isBusy ? null : widget.onRequestManualReview,
                    icon: Icon(
                      widget.manualReviewRequested
                          ? Icons.check_circle_outline
                          : Icons.support_agent_rounded,
                      size: 17,
                    ),
                    label: Text(
                      widget.manualReviewRequested
                          ? (isHi ? 'चयन रद्द करें' : 'Cancel Manual Review')
                          : (isHi ? 'मैनुअल एडमिन समीक्षा चुनें' : 'Request Manual Admin Review'),
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildStatusBanner(BuildContext context, bool isHi, bool isDark) {
    switch (widget.status) {
      case AadhaarQrScanStatus.readyToScan:
        return const SizedBox.shrink();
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
          title: isHi ? 'सत्यापन जारी है' : 'Verifying Signature',
          subtitle: isHi
              ? 'UIDAI डिजिटल हस्ताक्षर की जांच की जा रही है...'
              : 'Validating UIDAI digital signature...',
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
              const Divider(height: 16),
              if (widget.verifiedName != null && widget.verifiedName!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'सत्यापित कानूनी नाम' : 'Verified Legal Name',
                  widget.verifiedName!.trim(),
                ),
              if (widget.maskedAadhaar != null && widget.maskedAadhaar!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'आधार (सुरक्षित)' : 'Aadhaar (Masked)',
                  widget.maskedAadhaar!.trim(),
                ),
              if ((widget.dob ?? '').trim().isNotEmpty || (widget.gender ?? '').trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'जन्म तिथि / लिंग' : 'DOB / Gender',
                  [
                    if ((widget.dob ?? '').trim().isNotEmpty) widget.dob!.trim(),
                    if ((widget.gender ?? '').trim().isNotEmpty) widget.gender!.trim(),
                  ].join(' • '),
                ),
              if (widget.addressSummary != null && widget.addressSummary!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'सत्यापित पता' : 'Verified Address',
                  widget.addressSummary!.trim(),
                ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: widget.onRetry ?? widget.onScanWithCamera,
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
          subtitle: widget.errorMessage?.trim().isNotEmpty == true
              ? widget.errorMessage!
              : (isHi
                  ? 'QR कोड पढ़ा नहीं जा सका। कृपया पुनः प्रयास करें।'
                  : 'No valid Aadhaar QR detected. Please try again.'),
        );
      case AadhaarQrScanStatus.verificationFailed:
        return _statusBox(
          bg: GBColors.error.withValues(alpha: 0.08),
          border: GBColors.error,
          icon: Icons.error_outline_rounded,
          iconColor: GBColors.error,
          title: isHi ? 'सत्यापन विफल' : 'Verification Failed',
          subtitle: widget.errorMessage?.trim().isNotEmpty == true
              ? widget.errorMessage!
              : (isHi
                  ? 'आधार QR सत्यापित नहीं हो सका। कृपया पुनः स्कैन करें।'
                  : 'Aadhaar QR verification failed. Please retry.'),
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
