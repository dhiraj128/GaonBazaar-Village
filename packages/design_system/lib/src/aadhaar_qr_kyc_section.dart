import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'colors.dart';

/// Official UIDAI e-Aadhaar download portal URL.
const String uidaiEaadhhaarDownloadUrl = 'https://myaadhaar.uidai.gov.in/genricDownloadAadhaar/en';

/// Parses an Aadhaar or manual DOB string (`DD-MM-YYYY`, `DD/MM/YYYY`, or `YYYY-MM-DD`).
DateTime? parseAadhaarDobText(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(trimmed);
  int? day;
  int? month;
  int? year;
  if (dmy != null) {
    day = int.tryParse(dmy.group(1)!);
    month = int.tryParse(dmy.group(2)!);
    year = int.tryParse(dmy.group(3)!);
  } else {
    final ymd = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$').firstMatch(trimmed);
    if (ymd != null) {
      year = int.tryParse(ymd.group(1)!);
      month = int.tryParse(ymd.group(2)!);
      day = int.tryParse(ymd.group(3)!);
    }
  }
  if (day == null || month == null || year == null) return null;
  if (year < 1900 || month < 1 || month > 12 || day < 1 || day > 31) return null;
  final dt = DateTime.utc(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) return null;
  return dt;
}

/// Computes exact age in years (IST by default) and whether the partner meets the mandatory 18+ rule.
({bool isValid, bool isAdult, int? ageYears}) evaluatePartnerDobAge(
  String raw, {
  DateTime? referenceDate,
}) {
  final parsed = parseAadhaarDobText(raw);
  if (parsed == null) {
    return (isValid: false, isAdult: false, ageYears: null);
  }
  final today = referenceDate ?? DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  if (parsed.isAfter(DateTime.utc(today.year, today.month, today.day))) {
    return (isValid: false, isAdult: false, ageYears: null);
  }
  int age = today.year - parsed.year;
  if (today.month < parsed.month || (today.month == parsed.month && today.day < parsed.day)) {
    age -= 1;
  }
  return (isValid: age >= 0, isAdult: age >= 18, ageYears: age);
}

/// Lifecycle states of Aadhaar identity verification.
enum AadhaarQrScanStatus {
  readyToScan,
  qrDetected,
  verifyingSignature,
  verified,
  manualSubmitted,
  qrNotDetected,
  verificationFailed,
}

/// Binary file picked for Aadhaar image, e-Aadhaar PDF, or manual review upload.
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

bool _containsDevanagariText(String value) {
  return RegExp(r'[\u0900-\u097F]').hasMatch(value);
}

/// Maps technical Aadhaar QR / PDF / Offline XML / manual KYC errors into single-language user guidance.
String formatFriendlyAadhaarKycError(String rawError, {required bool isHindi}) {
  final trimmed = rawError.trim();
  final low = trimmed.toLowerCase();
  if (low.contains('age_under_18') ||
      low.contains('at least 18') ||
      low.contains('कम से कम 18 वर्ष')) {
    return isHindi
        ? 'पंजीकरण के लिए उम्र कम से कम 18 वर्ष होनी चाहिए।'
        : 'Partner age must be at least 18 years for onboarding.';
  }
  if (low.contains('invalid_dob') ||
      low.contains('date of birth') ||
      low.contains('जन्म तिथि')) {
    return isHindi
        ? 'कृपया सही जन्म तिथि दर्ज करें। उम्र 18 वर्ष या उससे अधिक होनी चाहिए।'
        : 'Please enter a valid date of birth (DD-MM-YYYY). Age must be 18 years or above.';
  }
  if (low.contains('invalid_kyc_document')) {
    return isHindi
        ? 'कृपया आधार के आगे और पीछे की स्पष्ट फोटो या पीडीएफ (अधिकतम 8 एमबी) अपलोड करें।'
        : 'Please upload clear Aadhaar Front and Back photos or PDF (up to 8 MB).';
  }
  if (low.contains('share_code_required') || low.contains('share code') || low.contains('शेयर कोड')) {
    return isHindi
        ? 'कृपया यूआईडीएआई वेबसाइट से डाउनलोड की गई ऑफलाइन ई-केवाईसी ज़िप अनलॉक करने के लिए 4 अंकों का शेयर कोड दर्ज करें।'
        : 'Enter the 4-character Share Code set during UIDAI download to unlock your Offline e-KYC ZIP.';
  }
  if (low.contains('pdf_password_required') || low.contains('password') || low.contains('पासवर्ड')) {
    return isHindi
        ? 'ई-आधार पीडीएफ पासवर्ड से सुरक्षित है। कृपया अपने नाम के पहले 4 अंग्रेज़ी बड़े अक्षर और जन्म वर्ष दर्ज करें।'
        : 'e-Aadhaar PDF is password protected. Enter the first 4 UPPERCASE letters of your name followed by your birth year (e.g. RAMK1994).';
  }
  if (low.contains('legacy xml') || low.contains('legacy_xml_unsigned') || low.contains('पुराना आधार')) {
    return isHindi
        ? 'यह पुराना आधार क्यूआर है जिसमें यूआईडीएआई का डिजिटल हस्ताक्षर नहीं है। कृपया आधिकारिक वेबसाइट से नया ई-आधार पीडीएफ डाउनलोड करके अपलोड करें, या सुपर एडमिन समीक्षा के लिए मैनुअल आधार दस्तावेज़ जमा करें।'
        : 'This older Aadhaar QR does not carry a UIDAI digital signature. Please download a fresh e-Aadhaar PDF from the official UIDAI website and upload it, or submit Aadhaar documents manually for Admin review.';
  }
  if (low.contains('no readable qr') ||
      low.contains('no valid qr') ||
      low.contains('no qr') ||
      low.contains('not detected') ||
      low.contains('पढ़ा नहीं जा सका') ||
      low.contains('नहीं मिला')) {
    return isHindi
        ? 'क्यूआर कोड स्पष्ट नहीं पढ़ा जा सका। बिना चमक के तेज़ रोशनी में पूरे चौकोर क्यूआर की साफ़ फ़ोटो लें, या नीचे दिए विकल्पों से ई-आधार पीडीएफ अपलोड करें या मैनुअल दस्तावेज़ जमा करें।'
        : 'QR code could not be read clearly. Retake a sharp close-up photo without glare, upload your official e-Aadhaar PDF, or submit Aadhaar documents manually below.';
  }
  if (low.contains('signature') ||
      low.contains('tamper') ||
      low.contains('corrupted') ||
      low.contains('हस्ताक्षर')) {
    return isHindi
        ? 'यूआईडीएआई डिजिटल हस्ताक्षर सत्यापित नहीं हो सका। कृपया आधिकारिक वेबसाइट से डाउनलोड मूल ई-आधार पीडीएफ अपलोड करें या मैनुअल आधार दस्तावेज़ जमा करें।'
        : 'UIDAI digital signature could not be verified. Please upload an unmodified official e-Aadhaar PDF from UIDAI, or submit Aadhaar documents manually for Admin review.';
  }
  if (trimmed.isNotEmpty) {
    if (isHindi && _containsDevanagariText(trimmed)) return trimmed;
    if (!isHindi && !_containsDevanagariText(trimmed)) return trimmed;
  }
  return isHindi
      ? 'आधार क्यूआर सत्यापित नहीं हो सका। कृपया ई-आधार पीडीएफ अपलोड करें या मैनुअल दस्तावेज़ जमा करें।'
      : 'Aadhaar QR verification could not be completed. Please upload your official e-Aadhaar PDF or submit Aadhaar documents manually.';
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
      bool hasCompressedMagic = false;
      final scanLimit = rawBytes.length < 16 ? rawBytes.length - 1 : 15;
      for (int i = 0; i < scanLimit; i++) {
        final b0 = rawBytes[i];
        final b1 = rawBytes[i + 1];
        if ((b0 == 0x1F && b1 == 0x8B) ||
            (b0 == 0x78 && (b1 == 0x9C || b1 == 0xDA || b1 == 0x01))) {
          hasCompressedMagic = true;
          break;
        }
      }
      final hasCorruptedUtf8 = rawVal.contains('\uFFFD') || rawVal.isEmpty;
      final hasNonAsciiBytes =
          rawBytes.any((b) => b >= 0x80 || (b < 0x20 && b != 0x0A && b != 0x0D && b != 0x09));

      if (hasCompressedMagic || hasCorruptedUtf8 || hasNonAsciiBytes) {
        if (hasCompressedMagic || hasCorruptedUtf8) {
          candidate = 'B64:${base64Encode(rawBytes)}';
        } else if (rawVal.isNotEmpty) {
          final asciiDigitsOnly = ascii.decode(rawBytes, allowInvalid: true).replaceAll(RegExp(r'\s+'), '');
          candidate = RegExp(r'^\d{50,}$').hasMatch(asciiDigitsOnly)
              ? asciiDigitsOnly
              : 'B64:${base64Encode(rawBytes)}';
        } else {
          candidate = 'B64:${base64Encode(rawBytes)}';
        }
      } else if (rawVal.isNotEmpty) {
        candidate = rawVal;
      } else {
        final asciiStr = ascii.decode(rawBytes, allowInvalid: true).trim();
        candidate = asciiStr.isNotEmpty ? asciiStr : 'B64:${base64Encode(rawBytes)}';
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

/// Shared Aadhaar KYC UI across Gaon Dukaan and Gaon Mitra.
/// Always keeps QR scanning first, guides failed/old physical Aadhaar users
/// to official UIDAI e-Aadhaar PDF upload, and provides manual Admin-review submission.
class AadhaarQrKycSection extends StatefulWidget {
  final bool isHindi;
  final AadhaarQrScanStatus status;
  final bool consentAccepted;
  final ValueChanged<bool> onConsentChanged;
  final VoidCallback onScanWithCamera;
  final VoidCallback onUploadDocument;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenUidaiPortal;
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

  // Option 2: Manual Aadhaar Document Upload for Super Admin Review
  final bool isManualSubmitting;
  final TextEditingController? manualNameController;
  final TextEditingController? manualDobController;
  final TextEditingController? manualLast4Controller;
  final VoidCallback? onPickManualDob;
  final String? manualFrontFileName;
  final String? manualBackFileName;
  final String? manualSelfieFileName;
  final VoidCallback? onPickManualFront;
  final VoidCallback? onPickManualBack;
  final VoidCallback? onPickManualSelfie;
  final VoidCallback? onSubmitManualAadhaar;
  final String? manualErrorMessage;
  final String? manualSubmittedName;
  final String? manualSubmittedDob;
  final String? manualSubmittedMaskedAadhaar;

  const AadhaarQrKycSection({
    super.key,
    required this.isHindi,
    required this.status,
    required this.consentAccepted,
    required this.onConsentChanged,
    required this.onScanWithCamera,
    required this.onUploadDocument,
    this.onRetry,
    this.onOpenUidaiPortal,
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
    this.isManualSubmitting = false,
    this.manualNameController,
    this.manualDobController,
    this.manualLast4Controller,
    this.onPickManualDob,
    this.manualFrontFileName,
    this.manualBackFileName,
    this.manualSelfieFileName,
    this.onPickManualFront,
    this.onPickManualBack,
    this.onPickManualSelfie,
    this.onSubmitManualAadhaar,
    this.manualErrorMessage,
    this.manualSubmittedName,
    this.manualSubmittedDob,
    this.manualSubmittedMaskedAadhaar,
  });

  @override
  State<AadhaarQrKycSection> createState() => _AadhaarQrKycSectionState();
}

class _AadhaarQrKycSectionState extends State<AadhaarQrKycSection> {
  bool _showHelpOptions = false;
  bool _showManualForm = false;

  bool get _isBusy =>
      widget.status == AadhaarQrScanStatus.qrDetected ||
      widget.status == AadhaarQrScanStatus.verifyingSignature ||
      widget.isManualSubmitting;

  bool get _hasFailed =>
      widget.status == AadhaarQrScanStatus.qrNotDetected ||
      widget.status == AadhaarQrScanStatus.verificationFailed;

  bool get _isOfflineZip =>
      (widget.selectedFileName ?? '').toLowerCase().trim().endsWith('.zip');

  bool get _hasManualProgress =>
      (widget.manualFrontFileName ?? '').trim().isNotEmpty ||
      (widget.manualBackFileName ?? '').trim().isNotEmpty ||
      (widget.manualSelfieFileName ?? '').trim().isNotEmpty ||
      (widget.manualErrorMessage ?? '').trim().isNotEmpty ||
      widget.isManualSubmitting;

  @override
  Widget build(BuildContext context) {
    final isHi = widget.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isVerified = widget.status == AadhaarQrScanStatus.verified;
    final isManualSubmitted = widget.status == AadhaarQrScanStatus.manualSubmitted;
    final showAlternatives = !isVerified && !isManualSubmitted && (_hasFailed || _showHelpOptions || _hasManualProgress);
    final showManualFields = _showManualForm || _hasManualProgress;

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
              ? 'सबसे पहले अपने आधार कार्ड या ई-आधार पर छपा क्यूआर कोड स्कैन करें।'
              : 'First, scan the QR code printed on your Aadhaar card or e-Aadhaar.',
          style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white70 : Colors.black54,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          isHi
              ? 'अंतिम चरण के लिए उम्र कम से कम 18 वर्ष होनी अनिवार्य है।'
              : 'Minimum partner age of 18 years is required to complete registration.',
          style: TextStyle(
            fontSize: 11.5,
            color: isDark ? Colors.white54 : Colors.black45,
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
              isHi ? 'मैं आधार पहचान सत्यापन की सहमति देता/देती हूँ।' : 'I consent to Aadhaar identity verification.',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            onChanged: _isBusy ? null : (v) => widget.onConsentChanged(v ?? false),
          ),
        ),
        const SizedBox(height: 14),

        // Progress, Error, Verified, or Manual Submitted Banner
        if (widget.status != AadhaarQrScanStatus.readyToScan) ...[
          _buildStatusBanner(context, isHi, isDark),
          const SizedBox(height: 12),
        ],

        // Password-protected e-Aadhaar PDF or Offline e-KYC ZIP Share Code prompt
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
                  _isOfflineZip
                      ? (isHi ? 'ऑफलाइन ई-केवाईसी शेयर कोड दर्ज करें' : 'Offline e-KYC Share Code Required')
                      : (isHi ? 'ई-आधार पीडीएफ पासवर्ड दर्ज करें' : 'e-Aadhaar PDF Password Required'),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: Colors.amber.shade900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _isOfflineZip
                      ? (isHi
                          ? 'आधिकारिक यूआईडीएआई पोर्टल पर बनाया गया 4 अंकों का शेयर कोड दर्ज करें। यह सहेजा नहीं जाता।'
                          : 'Enter the 4-character Share Code you set on UIDAI. It is never stored.')
                      : (isHi
                          ? 'नाम के पहले 4 अंग्रेज़ी बड़े अक्षर और जन्म वर्ष (कुल 8 अक्षर)। पासवर्ड सहेजा नहीं जाता।'
                          : 'First 4 UPPERCASE letters of your name + birth year (8 characters). Never stored.'),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.amber.shade100 : Colors.black87,
                  ),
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
                          hintText: _isOfflineZip
                              ? (isHi ? '4 अंकों का शेयर कोड' : 'Enter 4-char Share Code')
                              : (isHi ? 'पीडीएफ पासवर्ड दर्ज करें' : 'Enter PDF password'),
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

        if (!isVerified && !isManualSubmitted) ...[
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
                  isHi ? 'क्यूआर पुनः स्कैन करें' : 'Retry QR Scan',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ] else ...[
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
                  isHi ? 'आधार क्यूआर स्कैन करें' : 'Scan Aadhaar QR',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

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
                    ? (isHi
                        ? 'दूसरा ई-आधार पीडीएफ या क्यूआर फ़ोटो चुनें'
                        : 'Upload Another e-Aadhaar PDF / QR Photo')
                    : (isHi
                        ? 'ई-आधार पीडीएफ / क्यूआर फ़ोटो अपलोड करें'
                        : 'Upload e-Aadhaar PDF / QR Photo'),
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

          if (!showAlternatives) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('btn_toggle_manual_kyc_help'),
                onPressed: _isBusy ? null : () => setState(() => _showHelpOptions = true),
                icon: const Icon(Icons.help_outline_rounded, size: 17),
                label: Text(
                  isHi
                      ? 'क्यूआर स्कैन नहीं हो पा रहा? ई-आधार या मैनुअल विकल्प देखें'
                      : 'QR not working? View e-Aadhaar PDF & manual options',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],

          if (showAlternatives) ...[
            const SizedBox(height: 14),
            _buildFallbackAlternativesCard(context, isHi, isDark, showManualFields),
          ],
        ],
      ],
    );
  }

  Widget _buildFallbackAlternativesCard(
    BuildContext context,
    bool isHi,
    bool isDark,
    bool showManualFields,
  ) {
    return Container(
      key: const Key('aadhaar_fallback_options_panel'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? Colors.white12 : Colors.blueGrey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.info_outline_rounded, color: GBColors.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isHi ? 'यदि क्यूआर सत्यापित न हो सके, तो ये विकल्प अपनाएं' : 'Alternatives if QR Verification Fails',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Option 1: Official UIDAI e-Aadhaar PDF Download + Upload
          Container(
            key: const Key('option1_eaadhaar_card'),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: GBColors.primary.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: GBColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        isHi ? 'विकल्प 1 • तुरंत सत्यापन' : 'Option 1 • Instant Verification',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: GBColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  isHi ? 'आधिकारिक यूआईडीएआई वेबसाइट से ई-आधार पीडीएफ डाउनलोड करें' : 'Download & Upload Official UIDAI e-Aadhaar PDF',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi
                      ? 'पुराने आधार कार्ड का क्यूआर सत्यापित न होने पर आप सीधे यूआईडीएआई वेबसाइट से नया ई-आधार पीडीएफ डाउनलोड करके यहाँ अपलोड कर सकते हैं।'
                      : 'You can download an official e-Aadhaar PDF directly from the UIDAI portal and upload it above or below for authentic digital signature verification.',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white70 : Colors.black87,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                InkWell(
                  key: const Key('btn_open_uidai_eaadhaar_portal'),
                  onTap: widget.onOpenUidaiPortal,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    decoration: BoxDecoration(
                      color: GBColors.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.open_in_new_rounded, size: 17, color: GBColors.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isHi ? 'आधिकारिक यूआईडीएआई ई-आधार पोर्टल खोलें' : 'Open Official UIDAI e-Aadhaar Portal',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: GBColors.primary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                uidaiEaadhhaarDownloadUrl,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.blue,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('btn_upload_eaadhaar_pdf_shortcut'),
                    onPressed: _isBusy ? null : widget.onUploadDocument,
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                    label: Text(
                      isHi ? 'डाउनलोड किया ई-आधार पीडीएफ अपलोड करें' : 'Upload Downloaded e-Aadhaar PDF',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (widget.onSubmitManualAadhaar != null) ...[
            const SizedBox(height: 12),

            // Option 2: Manual Aadhaar Submission for Super Admin Review
            Container(
              key: const Key('option2_manual_kyc_card'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.6)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      isHi ? 'विकल्प 2 • सुपर एडमिन समीक्षा' : 'Option 2 • Super Admin Review',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isHi ? 'मैनुअल जांच के लिए आधार दस्तावेज़ जमा करें' : 'Submit Aadhaar Documents for Manual Admin Review',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isHi
                        ? 'यदि ई-आधार पीडीएफ उपलब्ध नहीं है, तो आधार कार्ड के आगे और पीछे की स्पष्ट फ़ोटो जमा करें। सुपर एडमिन जांच के बाद आपका खाता सक्रिय किया जाएगा।'
                        : 'If e-Aadhaar PDF cannot be uploaded, submit clear Aadhaar Front & Back documents for manual Super Admin verification.',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white70 : Colors.black87,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (!showManualFields)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const Key('btn_show_manual_aadhaar_form'),
                        onPressed: _isBusy ? null : () => setState(() => _showManualForm = true),
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: Text(
                          isHi ? 'मैनुअल आधार फॉर्म खोलें' : 'Submit Documents Manually Instead',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ),
                    )
                  else ...[
                    if (widget.manualNameController != null) ...[
                      TextField(
                        key: const Key('manual_aadhaar_name_field'),
                        controller: widget.manualNameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: isHi ? 'आधार पर दर्ज पूरा नाम *' : 'Full Name as on Aadhaar *',
                          prefixIcon: const Icon(Icons.person_outline, size: 20),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (widget.manualDobController != null) ...[
                      TextField(
                        key: const Key('manual_aadhaar_dob_field'),
                        controller: widget.manualDobController,
                        keyboardType: TextInputType.datetime,
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: isHi ? 'जन्म तिथि (कम से कम 18 वर्ष) *' : 'Date of Birth (18+ required) *',
                          hintText: isHi ? 'दिन-माह-वर्ष (जैसे 15-08-1995)' : 'DD-MM-YYYY (e.g. 15-08-1995)',
                          prefixIcon: const Icon(Icons.cake_outlined, size: 20),
                          suffixIcon: widget.onPickManualDob != null
                              ? IconButton(
                                  key: const Key('btn_pick_manual_dob'),
                                  onPressed: _isBusy ? null : widget.onPickManualDob,
                                  icon: const Icon(Icons.calendar_today_outlined, size: 18),
                                )
                              : null,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (widget.manualLast4Controller != null) ...[
                      TextField(
                        key: const Key('manual_aadhaar_last4_field'),
                        controller: widget.manualLast4Controller,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        decoration: InputDecoration(
                          isDense: true,
                          counterText: '',
                          labelText: isHi ? 'आधार के अंतिम 4 अंक (वैकल्पिक)' : 'Last 4 Aadhaar Digits (Optional)',
                          hintText: isHi ? 'केवल अंतिम 4 अंक' : 'Only last 4 digits',
                          prefixIcon: const Icon(Icons.pin_outlined, size: 20),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    _ManualDocPickerRow(
                      buttonKey: const Key('btn_upload_manual_aadhaar_front'),
                      label: isHi ? 'आधार सामने की फ़ोटो या पीडीएफ *' : 'Upload Aadhaar Front (Photo / PDF) *',
                      fileName: widget.manualFrontFileName,
                      isHi: isHi,
                      onPressed: _isBusy ? null : widget.onPickManualFront,
                    ),
                    const SizedBox(height: 8),
                    _ManualDocPickerRow(
                      buttonKey: const Key('btn_upload_manual_aadhaar_back'),
                      label: isHi ? 'आधार पीछे की फ़ोटो या पीडीएफ *' : 'Upload Aadhaar Back (Photo / PDF) *',
                      fileName: widget.manualBackFileName,
                      isHi: isHi,
                      onPressed: _isBusy ? null : widget.onPickManualBack,
                    ),
                    if (widget.onPickManualSelfie != null) ...[
                      const SizedBox(height: 8),
                      _ManualDocPickerRow(
                        buttonKey: const Key('btn_upload_manual_aadhaar_selfie'),
                        label: isHi ? 'सेल्फी फ़ोटो (वैकल्पिक)' : 'Upload Selfie Photo (Optional)',
                        fileName: widget.manualSelfieFileName,
                        isHi: isHi,
                        onPressed: _isBusy ? null : widget.onPickManualSelfie,
                      ),
                    ],

                    if (widget.manualErrorMessage != null && widget.manualErrorMessage!.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        widget.manualErrorMessage!,
                        style: const TextStyle(color: GBColors.error, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ],

                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        key: const Key('btn_submit_manual_aadhaar'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.amber.shade800,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _isBusy ? null : widget.onSubmitManualAadhaar,
                        icon: widget.isManualSubmitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                              )
                            : const Icon(Icons.upload_rounded, size: 19),
                        label: Text(
                          widget.isManualSubmitting
                              ? (isHi ? 'दस्तावेज़ भेजे जा रहे हैं...' : 'Submitting Documents...')
                              : (isHi ? 'एडमिन समीक्षा के लिए दस्तावेज़ जमा करें' : 'Submit for Admin Review'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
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
          title: isHi ? 'क्यूआर कोड मिल गया' : 'QR Detected',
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
              ? 'यूआईडीएआई डिजिटल हस्ताक्षर की जांच की जा रही है...'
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
                  label: Text(isHi ? 'क्यूआर पुनः स्कैन करें' : 'Re-scan Aadhaar QR'),
                ),
              ),
            ],
          ),
        );
      case AadhaarQrScanStatus.manualSubmitted:
        return Container(
          key: const Key('manual_kyc_submitted_banner'),
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.amber.shade700, width: 1.4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.hourglass_top_rounded, color: Colors.amber.shade900, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isHi ? 'दस्तावेज़ एडमिन समीक्षा के लिए जमा' : 'Submitted for Admin Review',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 15,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                isHi
                    ? 'डिजिटल क्यूआर हस्ताक्षर सत्यापित नहीं हुआ है। आपका पंजीकरण सुपर एडमिन की मैनुअल जांच तक लंबित रहेगा।'
                    : 'UIDAI digital QR signature is not verified. Your onboarding stays pending manual Super Admin review.',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                  height: 1.35,
                ),
              ),
              const Divider(height: 16),
              if (widget.manualSubmittedName != null && widget.manualSubmittedName!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'दर्ज कानूनी नाम' : 'Submitted Legal Name',
                  widget.manualSubmittedName!.trim(),
                ),
              if (widget.manualSubmittedDob != null && widget.manualSubmittedDob!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'जन्म तिथि' : 'Date of Birth',
                  widget.manualSubmittedDob!.trim(),
                ),
              if (widget.manualSubmittedMaskedAadhaar != null && widget.manualSubmittedMaskedAadhaar!.trim().isNotEmpty)
                _verifiedRow(
                  isHi ? 'आधार (सुरक्षित)' : 'Aadhaar (Masked)',
                  widget.manualSubmittedMaskedAadhaar!.trim(),
                ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('btn_switch_back_to_qr'),
                  onPressed: widget.onScanWithCamera,
                  icon: const Icon(Icons.qr_code_scanner, size: 16),
                  label: Text(isHi ? 'क्यूआर / ई-आधार से तुरंत सत्यापित करें' : 'Verify via QR / e-Aadhaar Instead'),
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
          title: isHi ? 'क्यूआर कोड नहीं मिला' : 'QR Not Detected',
          subtitle: widget.errorMessage?.trim().isNotEmpty == true
              ? widget.errorMessage!
              : (isHi
                  ? 'क्यूआर कोड पढ़ा नहीं जा सका। कृपया पुनः स्कैन करें, ई-आधार पीडीएफ अपलोड करें या नीचे मैनुअल दस्तावेज़ जमा करें।'
                  : 'No valid Aadhaar QR detected. Please retry, upload e-Aadhaar PDF, or submit documents manually below.'),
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
                  ? 'आधार क्यूआर सत्यापित नहीं हो सका। कृपया ई-आधार पीडीएफ अपलोड करें या मैनुअल दस्तावेज़ जमा करें।'
                  : 'Aadhaar QR verification failed. Please upload official e-Aadhaar PDF or submit documents manually.'),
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

class _ManualDocPickerRow extends StatelessWidget {
  final Key buttonKey;
  final String label;
  final String? fileName;
  final bool isHi;
  final VoidCallback? onPressed;

  const _ManualDocPickerRow({
    required this.buttonKey,
    required this.label,
    required this.fileName,
    required this.isHi,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final hasFile = fileName != null && fileName!.trim().isNotEmpty;
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: buttonKey,
        style: OutlinedButton.styleFrom(
          foregroundColor: hasFile ? GBColors.success : GBColors.primary,
          side: BorderSide(color: hasFile ? GBColors.success : Colors.grey.shade400),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        ),
        onPressed: onPressed,
        icon: Icon(hasFile ? Icons.check_circle_rounded : Icons.attach_file_rounded, size: 18),
        label: Text(
          hasFile
              ? (isHi ? 'चयनित: $fileName' : 'Attached: $fileName')
              : label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
