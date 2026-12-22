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

  bool get isPdf =>
      fileName.toLowerCase().trim().endsWith('.pdf') ||
      (bytes.length >= 4 &&
          bytes[0] == 0x25 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x44 &&
          bytes[3] == 0x46);

  bool get isImage {
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    return false;
  }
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

/// Immutable bundle of localized Digital KYC copy sourced from `GBLocalizations` in Vendor/Runner apps.
class AadhaarKycLabels {
  final String screenTitle;
  final String oldCardNotice;
  final String opt1Title;
  final String opt1Subtitle;
  final String opt1Badge;
  final String opt2Title;
  final String opt2Subtitle;
  final String opt3Title;
  final String opt3Subtitle;
  final String orDivider;
  final String opt4Title;
  final String opt4Subtitle;
  final String manualTitle;
  final String manualNameLabel;
  final String manualNameHint;
  final String manualFrontTitle;
  final String manualBackTitle;
  final String btnTakePhoto;
  final String btnUploadGallery;
  final String btnSubmitContinue;
  final String btnSubmitting;
  final String btnRescan;
  final String btnUnlock;
  final String pdfPwdTitle;
  final String pdfPwdDesc;
  final String pdfPwdExample;
  final String pdfPwdHint;
  final String zipShareTitle;
  final String zipShareDesc;
  final String zipShareHint;
  final String statusUploadedPending;
  final String statusUploadedNote;
  final String statusVerified;
  final String statusDetecting;
  final String statusDetectingDesc;
  final String statusVerifying;
  final String statusVerifyingDesc;
  final String statusFailed;
  final String statusNoQr;
  final String selectedFile;
  final String attached;
  final String verifiedName;
  final String submittedName;
  final String maskedAadhaar;
  final String dobGender;
  final String verifiedAddress;
  final String errLegacyQr;
  final String errSessionExpired;
  final String errNoQr;
  final String errInvalidPwd;
  final String errPdfPwdRequired;
  final String errShareCodeRequired;
  final String errSignature;
  final String errNetwork;
  final String errTimeout;
  final String errUnsupportedFile;
  final String errFileTooLarge;
  final String errMissingName;
  final String errMissingFrontBack;
  final String errBrowserOpen;
  final String errFileRead;
  final String errAgeUnder18;
  final String errInvalidDob;
  final String errGeneric;

  const AadhaarKycLabels({
    required this.screenTitle,
    required this.oldCardNotice,
    required this.opt1Title,
    required this.opt1Subtitle,
    required this.opt1Badge,
    required this.opt2Title,
    required this.opt2Subtitle,
    required this.opt3Title,
    required this.opt3Subtitle,
    required this.orDivider,
    required this.opt4Title,
    required this.opt4Subtitle,
    required this.manualTitle,
    required this.manualNameLabel,
    required this.manualNameHint,
    required this.manualFrontTitle,
    required this.manualBackTitle,
    required this.btnTakePhoto,
    required this.btnUploadGallery,
    required this.btnSubmitContinue,
    required this.btnSubmitting,
    required this.btnRescan,
    required this.btnUnlock,
    required this.pdfPwdTitle,
    required this.pdfPwdDesc,
    this.pdfPwdExample = 'Example: Name: Dhiraj | Birth Year: 1995 → Password: DHIR1995',
    required this.pdfPwdHint,
    required this.zipShareTitle,
    required this.zipShareDesc,
    required this.zipShareHint,
    required this.statusUploadedPending,
    required this.statusUploadedNote,
    required this.statusVerified,
    required this.statusDetecting,
    required this.statusDetectingDesc,
    required this.statusVerifying,
    required this.statusVerifyingDesc,
    required this.statusFailed,
    required this.statusNoQr,
    required this.selectedFile,
    required this.attached,
    required this.verifiedName,
    required this.submittedName,
    required this.maskedAadhaar,
    required this.dobGender,
    required this.verifiedAddress,
    required this.errLegacyQr,
    this.errSessionExpired = 'Session expired. Please sign in again to continue Aadhaar verification.',
    required this.errNoQr,
    required this.errInvalidPwd,
    required this.errPdfPwdRequired,
    required this.errShareCodeRequired,
    required this.errSignature,
    required this.errNetwork,
    required this.errTimeout,
    required this.errUnsupportedFile,
    required this.errFileTooLarge,
    required this.errMissingName,
    required this.errMissingFrontBack,
    required this.errBrowserOpen,
    required this.errFileRead,
    required this.errAgeUnder18,
    required this.errInvalidDob,
    required this.errGeneric,
  });

  /// Convenience builder for standalone widget tests without `GBLocalizations` mounted.
  factory AadhaarKycLabels.forLanguage({required bool isHindi}) =>
      isHindi ? _hiDefaults : _enDefaults;

  static const AadhaarKycLabels _enDefaults = AadhaarKycLabels(
    screenTitle: 'Digital KYC',
    oldCardNotice: 'Old Aadhaar cards are not supported. Use a new e-Aadhaar.',
    opt1Title: '1. Scan Aadhaar QR Code',
    opt1Subtitle: 'Tap to open camera scanner',
    opt1Badge: 'Fastest',
    opt2Title: '2. Upload Aadhaar QR',
    opt2Subtitle: 'Tap to upload QR image or PDF',
    opt3Title: '3. Download New e-Aadhaar',
    opt3Subtitle: 'Opens direct Aadhaar download page',
    orDivider: 'OR',
    opt4Title: '4. Upload Aadhaar Manually',
    opt4Subtitle: 'Tap to enter name & upload Front / Back',
    manualTitle: 'Upload Aadhaar Manually',
    manualNameLabel: 'Name as on Aadhaar',
    manualNameHint: 'Enter full name',
    manualFrontTitle: 'Front Photo of Aadhaar',
    manualBackTitle: 'Back Photo of Aadhaar',
    btnTakePhoto: 'Take Photo with Camera',
    btnUploadGallery: 'Upload from Gallery',
    btnSubmitContinue: 'Submit & Continue',
    btnSubmitting: 'Uploading documents...',
    btnRescan: 'Scan Again',
    btnUnlock: 'Unlock',
    pdfPwdTitle: 'e-Aadhaar PDF Password Required',
    pdfPwdDesc: 'Enter the first 4 letters of your name (CAPITAL) + your birth year (YYYY). No spaces.',
    pdfPwdExample: 'Example: Name: Dhiraj | Birth Year: 1995 → Password: DHIR1995',
    pdfPwdHint: 'e.g. DHIR1995',
    zipShareTitle: 'Offline e-KYC Share Code Required',
    zipShareDesc: 'Enter the 4-character Share Code you set on UIDAI. It is never stored.',
    zipShareHint: 'Enter 4-char Share Code',
    statusUploadedPending: 'Documents uploaded! Verification is in progress.',
    statusUploadedNote: 'Your documents are saved and pending manual verification.',
    statusVerified: 'Verified',
    statusDetecting: 'QR Detected',
    statusDetectingDesc: 'Reading Aadhaar payload...',
    statusVerifying: 'Verifying...',
    statusVerifyingDesc: 'Validating Aadhaar QR signature...',
    statusFailed: 'Verification Failed',
    statusNoQr: 'QR Not Detected',
    selectedFile: 'Selected file',
    attached: 'Attached',
    verifiedName: 'Verified Name',
    submittedName: 'Submitted Name',
    maskedAadhaar: 'Aadhaar (Masked)',
    dobGender: 'DOB / Gender',
    verifiedAddress: 'Verified Address',
    errLegacyQr:
        'Cannot verify this Aadhaar QR. Old Aadhaar cards are not supported — download a new e-Aadhaar (Option 3) or upload manually (Option 4).',
    errSessionExpired: 'Session expired. Please sign in again to continue Aadhaar verification.',
    errNoQr:
        'No valid QR code found. Try Option 3 to download a new e-Aadhaar, or Option 4 to upload Aadhaar manually.',
    errInvalidPwd:
        'Wrong password. Use the first 4 CAPITAL letters of your name + 4-digit birth year (no spaces). Example: Dhiraj, 1995 → DHIR1995.',
    errPdfPwdRequired:
        'This e-Aadhaar PDF is password protected. Please enter the PDF password to unlock.',
    errShareCodeRequired: 'Enter the 4-character Share Code set during UIDAI download.',
    errSignature:
        'Could not verify the Aadhaar QR signature. Please use Option 3 to download a new e-Aadhaar, or Option 4 to upload manually.',
    errNetwork: 'Slow or unavailable internet connection. Please check your connection and try again.',
    errTimeout: 'Verification timed out. Please try again or use Option 4 to upload Aadhaar manually.',
    errUnsupportedFile: 'Unsupported file type. Please choose a JPG, PNG, WEBP image or PDF file.',
    errFileTooLarge: 'File is too large. Please upload a smaller image or PDF (max 8 MB).',
    errMissingName: 'Please enter your full name as on Aadhaar.',
    errMissingFrontBack: 'Please upload both Front and Back photos of Aadhaar.',
    errBrowserOpen: 'Could not open the Aadhaar download page in your browser.',
    errFileRead: 'Could not read the selected file. Please choose another clear image or PDF.',
    errAgeUnder18: 'Partner age must be at least 18 years for onboarding.',
    errInvalidDob: 'Please enter a valid date of birth (DD-MM-YYYY).',
    errGeneric: 'Verification could not be completed. Please try Option 3 or Option 4.',
  );

  static const AadhaarKycLabels _hiDefaults = AadhaarKycLabels(
    screenTitle: 'डिजिटल केवाईसी',
    oldCardNotice: 'पुराना आधार कार्ड मान्य नहीं है। नया ई-आधार इस्तेमाल करें।',
    opt1Title: '1. आधार क्यूआर कोड स्कैन करें',
    opt1Subtitle: 'कैमरा स्कैनर खोलने के लिए टैप करें',
    opt1Badge: 'सबसे तेज़',
    opt2Title: '2. आधार क्यूआर अपलोड करें',
    opt2Subtitle: 'क्यूआर फोटो या पीडीएफ अपलोड करने के लिए टैप करें',
    opt3Title: '3. नया ई-आधार डाउनलोड करें',
    opt3Subtitle: 'सीधा आधार डाउनलोड पेज खुलेगा',
    orDivider: 'या',
    opt4Title: '4. आधार मैन्युअल रूप से अपलोड करें',
    opt4Subtitle: 'नाम डालें और आगे-पीछे की फोटो अपलोड करें',
    manualTitle: 'आधार मैन्युअल अपलोड',
    manualNameLabel: 'आधार कार्ड पर लिखा नाम',
    manualNameHint: 'पूरा नाम लिखें',
    manualFrontTitle: 'आधार का आगे का फोटो',
    manualBackTitle: 'आधार का पीछे का फोटो',
    btnTakePhoto: 'कैमरे से फोटो खींचें',
    btnUploadGallery: 'गैलरी से अपलोड करें',
    btnSubmitContinue: 'सबमिट करें और आगे बढ़ें',
    btnSubmitting: 'दस्तावेज़ अपलोड हो रहे हैं...',
    btnRescan: 'फिर से स्कैन करें',
    btnUnlock: 'अनलॉक',
    pdfPwdTitle: 'ई-आधार पीडीएफ पासवर्ड दर्ज करें',
    pdfPwdDesc: 'आधार पर लिखे नाम के पहले 4 अक्षर (बड़े अंग्रेजी अक्षर) + जन्म का वर्ष (YYYY) डालें। बीच में स्पेस न रखें।',
    pdfPwdExample: 'उदाहरण: नाम: धीरज | जन्म वर्ष: 1995 → पासवर्ड: DHIR1995',
    pdfPwdHint: 'जैसे: DHIR1995',
    zipShareTitle: 'ऑफलाइन ई-केवाईसी शेयर कोड दर्ज करें',
    zipShareDesc: 'आधिकारिक वेबसाइट पर बनाया गया 4 अंकों का शेयर कोड दर्ज करें। यह सहेजा नहीं जाता।',
    zipShareHint: '4 अंकों का शेयर कोड',
    statusUploadedPending: 'दस्तावेज़ अपलोड हो गए हैं! वेरिफिकेशन जारी है।',
    statusUploadedNote: 'आपके दस्तावेज़ सुरक्षित जमा हो गए हैं और मैन्युअल जाँच के लिए लंबित हैं।',
    statusVerified: 'सत्यापित',
    statusDetecting: 'क्यूआर कोड मिल गया',
    statusDetectingDesc: 'आधार जानकारी पढ़ी जा रही है...',
    statusVerifying: 'जाँच जारी है...',
    statusVerifyingDesc: 'आधार क्यूआर हस्ताक्षर की जाँच हो रही है...',
    statusFailed: 'सत्यापन विफल',
    statusNoQr: 'क्यूआर कोड नहीं मिला',
    selectedFile: 'चयनित फ़ाइल',
    attached: 'चयनित',
    verifiedName: 'सत्यापित नाम',
    submittedName: 'दर्ज नाम',
    maskedAadhaar: 'आधार (सुरक्षित)',
    dobGender: 'जन्म तिथि / लिंग',
    verifiedAddress: 'सत्यापित पता',
    errLegacyQr:
        'यह आधार क्यूआर सत्यापित नहीं हो सका। पुराना आधार कार्ड मान्य नहीं है — नया ई-आधार डाउनलोड करें (विकल्प 3) या मैन्युअल अपलोड करें (विकल्प 4)।',
    errSessionExpired:
        'आपका सत्र समाप्त हो गया है। आधार सत्यापन जारी रखने के लिए कृपया फिर से साइन इन करें।',
    errNoQr:
        'कोई मान्य क्यूआर कोड नहीं मिला। कृपया विकल्प 3 से नया ई-आधार डाउनलोड करें या विकल्प 4 से मैन्युअल अपलोड करें।',
    errInvalidPwd:
        'गलत पासवर्ड। नाम के पहले 4 बड़े अंग्रेजी अक्षर + जन्म वर्ष (4 अंक) बिना स्पेस डालें। उदाहरण: धीरज, 1995 → DHIR1995।',
    errPdfPwdRequired:
        'यह ई-आधार पीडीएफ पासवर्ड से सुरक्षित है। कृपया अनलॉक करने के लिए पासवर्ड दर्ज करें।',
    errShareCodeRequired:
        'कृपया डाउनलोड करते समय बनाया गया 4 अंकों का शेयर कोड दर्ज करें।',
    errSignature:
        'आधार क्यूआर हस्ताक्षर की पुष्टि नहीं हो सकी। कृपया विकल्प 3 से नया ई-आधार डाउनलोड करें या विकल्प 4 से मैन्युअल अपलोड करें।',
    errNetwork: 'इंटरनेट धीमा या बंद है। कृपया कनेक्शन जाँचें और फिर प्रयास करें।',
    errTimeout:
        'सत्यापन में ज़्यादा समय लग रहा है। कृपया फिर प्रयास करें या विकल्प 4 से मैन्युअल अपलोड करें।',
    errUnsupportedFile:
        'यह फ़ाइल प्रकार मान्य नहीं है। कृपया फोटो (जेपीजी, पीएनजी, वेबपी) या पीडीएफ चुनें।',
    errFileTooLarge:
        'फ़ाइल बहुत बड़ी है। कृपया 8 एमबी से छोटी फोटो या पीडीएफ अपलोड करें।',
    errMissingName: 'कृपया आधार कार्ड पर लिखा पूरा नाम दर्ज करें।',
    errMissingFrontBack: 'कृपया आधार के आगे और पीछे दोनों फोटो अपलोड करें।',
    errBrowserOpen: 'ब्राउज़र में आधार डाउनलोड पेज नहीं खुल सका।',
    errFileRead: 'चयनित फ़ाइल पढ़ी नहीं जा सकी। कृपया दूसरी स्पष्ट फोटो या पीडीएफ चुनें।',
    errAgeUnder18: 'पंजीकरण के लिए उम्र कम से कम 18 वर्ष होनी चाहिए।',
    errInvalidDob: 'कृपया सही जन्म तिथि (दिन-माह-वर्ष) दर्ज करें।',
    errGeneric: 'सत्यापन पूरा नहीं हो सका। कृपया विकल्प 3 या विकल्प 4 आज़माएं।',
  );
}

bool _containsDevanagariText(String value) {
  return RegExp(r'[\u0900-\u097F]').hasMatch(value);
}

bool _containsLatinWord(String value) {
  return RegExp(r'[A-Za-z]{2,}').hasMatch(value);
}

/// Maps technical Aadhaar QR / PDF / Offline XML / manual KYC errors into single-language user guidance.
/// Never surfaces raw English backend strings when `isHindi` is true.
/// Never returns "Session expired" for any non-401 error.
String formatFriendlyAadhaarKycError(
  String rawError, {
  required bool isHindi,
  AadhaarKycLabels? labels,
  int? statusCode,
}) {
  final l = labels ?? AadhaarKycLabels.forLanguage(isHindi: isHindi);
  final trimmed = rawError.trim();
  final low = trimmed.toLowerCase();

  if (statusCode == 401 || low == 'session_expired' || low.startsWith('session_expired:')) {
    return l.errSessionExpired;
  }
  if (low.contains('auto_verify_timeout_pending_manual') ||
      low.contains('auto_verify_error_pending_manual') ||
      low.contains('documents_uploaded_pending_review')) {
    return l.statusUploadedPending;
  }
  if (low.contains('age_under_18') ||
      low.contains('at least 18') ||
      low.contains('कम से कम 18 वर्ष')) {
    return l.errAgeUnder18;
  }
  if (low.contains('invalid_dob') ||
      low.contains('date of birth') ||
      low.contains('जन्म तिथि')) {
    return l.errInvalidDob;
  }
  if (low.contains('missing_required_fields') ||
      low.contains('full legal name')) {
    return l.errMissingName;
  }
  if (low.contains('file_too_large') ||
      low.contains('exceeds maximum size') ||
      low.contains('exceeds 14 mb') ||
      low.contains('8 mb or less')) {
    return l.errFileTooLarge;
  }
  if (low.contains('unsupported_file_type') ||
      low.contains('invalid_kyc_document') ||
      low.contains('invalid uploaded document')) {
    return l.errUnsupportedFile;
  }
  if (low.contains('invalid_pdf_password') ||
      low.contains('password entered is incorrect') ||
      low.contains('wrong password') ||
      low.contains('गलत पासवर्ड') ||
      low.contains('गलत पीडीएफ पासवर्ड')) {
    return l.errInvalidPwd;
  }
  if (low.contains('share_code_required') ||
      low.contains('share code') ||
      low.contains('शेयर कोड')) {
    return l.errShareCodeRequired;
  }
  if (low.contains('pdf_password_required') ||
      low.contains('password') ||
      low.contains('protected') ||
      low.contains('पासवर्ड')) {
    return l.errPdfPwdRequired;
  }
  if (low.contains('legacy xml') ||
      low.contains('legacy_xml_unsigned') ||
      low.contains('पुराना आधार')) {
    return l.errLegacyQr;
  }
  if (low.contains('qr_extract_timeout') ||
      low.contains('upload_timeout') ||
      low.contains('timeout') ||
      low.contains('timed out') ||
      low.contains('took too long')) {
    return l.errTimeout;
  }
  if (low.contains('no readable qr') ||
      low.contains('no valid qr') ||
      low.contains('no qr') ||
      low.contains('not detected') ||
      low.contains('could not detect') ||
      low.contains('पढ़ा नहीं जा सका') ||
      low.contains('नहीं मिला')) {
    return l.errNoQr;
  }
  if (low.contains('signature') ||
      low.contains('tamper') ||
      low.contains('corrupted') ||
      low.contains('हस्ताक्षर')) {
    return l.errSignature;
  }
  if (low.contains('socketexception') ||
      low.contains('failed host lookup') ||
      low.contains('network') ||
      low.contains('connection') ||
      low.contains('offline') ||
      low.contains('इंटरनेट')) {
    return l.errNetwork;
  }
  if (low.contains('server error') ||
      low.contains('http 500') ||
      low.contains('status code 500') ||
      low.contains('internal server') ||
      low.contains('session expired') ||
      low.contains('सत्र समाप्त') ||
      low.contains('exception')) {
    return l.errGeneric;
  }
  if (trimmed.isNotEmpty) {
    if (isHindi) {
      if (_containsDevanagariText(trimmed) && !_containsLatinWord(trimmed)) {
        return trimmed;
      }
      return l.errGeneric;
    }
    if (!_containsDevanagariText(trimmed)) {
      return trimmed;
    }
  }
  return l.errGeneric;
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

class _OldAadhaarNoticeBanner extends StatelessWidget {
  final String text;
  final bool isDark;

  const _OldAadhaarNoticeBanner({
    required this.text,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('kyc_old_card_notice_banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: isDark ? 0.16 : 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 19, color: Colors.amber.shade900),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Screen 1: Strictly vertical, all-collapsed Digital KYC menu shared by Vendor & Runner.
/// Reuses existing app `Theme` colors and displays all text from `labels`.
class AadhaarQrKycSection extends StatelessWidget {
  final bool isHindi;
  final AadhaarKycLabels? labels;
  final AadhaarQrScanStatus status;
  final VoidCallback onScanWithCamera;
  final VoidCallback onUploadDocument;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenUidaiPortal;
  final VoidCallback? onOpenManualUpload;
  final String? verifiedName;
  final String? maskedAadhaar;
  final String? dob;
  final String? gender;
  final String? addressSummary;
  final String? errorMessage;
  final String? selectedFileName;
  final bool needsPdfPassword;
  final TextEditingController? pdfPasswordController;
  final VoidCallback? onSubmitPdfPassword;
  final String? manualSubmittedName;
  final String? manualSubmittedDob;
  final String? manualSubmittedMaskedAadhaar;

  const AadhaarQrKycSection({
    super.key,
    required this.isHindi,
    this.labels,
    required this.status,
    required this.onScanWithCamera,
    required this.onUploadDocument,
    this.onRetry,
    this.onOpenUidaiPortal,
    this.onOpenManualUpload,
    this.verifiedName,
    this.maskedAadhaar,
    this.dob,
    this.gender,
    this.addressSummary,
    this.errorMessage,
    this.selectedFileName,
    this.needsPdfPassword = false,
    this.pdfPasswordController,
    this.onSubmitPdfPassword,
    this.manualSubmittedName,
    this.manualSubmittedDob,
    this.manualSubmittedMaskedAadhaar,
  });

  bool get _isBusy =>
      status == AadhaarQrScanStatus.qrDetected ||
      status == AadhaarQrScanStatus.verifyingSignature;

  bool get _isOfflineZip =>
      (selectedFileName ?? '').toLowerCase().trim().endsWith('.zip');

  @override
  Widget build(BuildContext context) {
    final l = labels ?? AadhaarKycLabels.forLanguage(isHindi: isHindi);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final cardBg = theme.cardColor;
    final isVerified = status == AadhaarQrScanStatus.verified;
    final isManualSubmitted = status == AadhaarQrScanStatus.manualSubmitted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l.screenTitle,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        _OldAadhaarNoticeBanner(text: l.oldCardNotice, isDark: isDark),
        const SizedBox(height: 14),

        if (status != AadhaarQrScanStatus.readyToScan) ...[
          _buildStatusBanner(context, l, isDark, primary),
          const SizedBox(height: 12),
        ],

        if (needsPdfPassword && pdfPasswordController != null) ...[
          Container(
            key: const Key('kyc_pdf_password_card'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: isDark ? 0.14 : 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.shade700),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _isOfflineZip ? l.zipShareTitle : l.pdfPwdTitle,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _isOfflineZip ? l.zipShareDesc : l.pdfPwdDesc,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.amber.shade100 : Colors.black87,
                  ),
                ),
                if (!_isOfflineZip) ...[
                  const SizedBox(height: 4),
                  Text(
                    l.pdfPwdExample,
                    key: const Key('eaadhaar_pdf_password_example'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.amber.shade100 : Colors.black87,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('eaadhaar_pdf_password_field'),
                        controller: pdfPasswordController,
                        obscureText: true,
                        textCapitalization: _isOfflineZip
                            ? TextCapitalization.none
                            : TextCapitalization.characters,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: _isOfflineZip ? l.zipShareHint : l.pdfPwdHint,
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
                        backgroundColor: primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                      onPressed: _isBusy ? null : onSubmitPdfPassword,
                      child: Text(l.btnUnlock),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (!isVerified && !isManualSubmitted) ...[
          // Option 1: Scan Aadhaar QR Code (Fastest)
          _KycMenuOptionTile(
            tileKey: const Key('btn_scan_aadhaar_qr_camera'),
            icon: Icons.qr_code_scanner_rounded,
            title: l.opt1Title,
            subtitle: l.opt1Subtitle,
            badgeText: l.opt1Badge,
            primaryColor: primary,
            cardColor: cardBg,
            isDark: isDark,
            highlight: true,
            enabled: !_isBusy,
            trailingIcon: Icons.chevron_right_rounded,
            onTap: onScanWithCamera,
          ),
          const SizedBox(height: 10),

          // Option 2: Upload Aadhaar QR image / PDF
          _KycMenuOptionTile(
            tileKey: const Key('btn_upload_aadhaar_file'),
            icon: Icons.upload_file_rounded,
            title: l.opt2Title,
            subtitle: l.opt2Subtitle,
            primaryColor: primary,
            cardColor: cardBg,
            isDark: isDark,
            enabled: !_isBusy,
            trailingIcon: Icons.chevron_right_rounded,
            onTap: onUploadDocument,
          ),
          if (selectedFileName != null && selectedFileName!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '${l.selectedFile}: ${selectedFileName!.trim()}',
                style: TextStyle(fontSize: 12, color: theme.hintColor),
              ),
            ),
          ],
          const SizedBox(height: 10),

          // Option 3: Download New e-Aadhaar (existing URL in external browser / Custom Tabs)
          _KycMenuOptionTile(
            tileKey: const Key('btn_open_uidai_eaadhaar_portal'),
            icon: Icons.download_rounded,
            title: l.opt3Title,
            subtitle: l.opt3Subtitle,
            primaryColor: primary,
            cardColor: cardBg,
            isDark: isDark,
            enabled: !_isBusy && onOpenUidaiPortal != null,
            trailingIcon: Icons.open_in_new_rounded,
            onTap: onOpenUidaiPortal ?? () {},
          ),

          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: Divider(color: isDark ? Colors.white24 : Colors.grey.shade300)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  l.orDivider,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ),
              Expanded(child: Divider(color: isDark ? Colors.white24 : Colors.grey.shade300)),
            ],
          ),
          const SizedBox(height: 14),

          // Option 4: Navigate to Screen 2 (Manual Upload — never expanded on Screen 1)
          _KycMenuOptionTile(
            tileKey: const Key('btn_open_manual_aadhaar_screen'),
            icon: Icons.badge_outlined,
            title: l.opt4Title,
            subtitle: l.opt4Subtitle,
            primaryColor: primary,
            cardColor: cardBg,
            isDark: isDark,
            enabled: !_isBusy && onOpenManualUpload != null,
            trailingIcon: Icons.chevron_right_rounded,
            onTap: onOpenManualUpload ?? () {},
          ),
        ],
      ],
    );
  }

  Widget _buildStatusBanner(
    BuildContext context,
    AadhaarKycLabels l,
    bool isDark,
    Color primary,
  ) {
    switch (status) {
      case AadhaarQrScanStatus.readyToScan:
        return const SizedBox.shrink();
      case AadhaarQrScanStatus.qrDetected:
        return _statusBox(
          bg: primary.withValues(alpha: 0.08),
          border: primary.withValues(alpha: 0.35),
          icon: Icons.qr_code_2_rounded,
          iconColor: primary,
          title: l.statusDetecting,
          subtitle: l.statusDetectingDesc,
          showSpinner: true,
        );
      case AadhaarQrScanStatus.verifyingSignature:
        return _statusBox(
          bg: primary.withValues(alpha: 0.08),
          border: primary.withValues(alpha: 0.35),
          icon: Icons.security_rounded,
          iconColor: primary,
          title: l.statusVerifying,
          subtitle: l.statusVerifyingDesc,
          showSpinner: true,
        );
      case AadhaarQrScanStatus.verified:
        return Container(
          key: const Key('kyc_verified_banner'),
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
                      l.statusVerified,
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
              if (verifiedName != null && verifiedName!.trim().isNotEmpty)
                _infoRow(l.verifiedName, verifiedName!.trim()),
              if (maskedAadhaar != null && maskedAadhaar!.trim().isNotEmpty)
                _infoRow(l.maskedAadhaar, maskedAadhaar!.trim()),
              if ((dob ?? '').trim().isNotEmpty || (gender ?? '').trim().isNotEmpty)
                _infoRow(
                  l.dobGender,
                  [
                    if ((dob ?? '').trim().isNotEmpty) dob!.trim(),
                    if ((gender ?? '').trim().isNotEmpty) gender!.trim(),
                  ].join(' • '),
                ),
              if (addressSummary != null && addressSummary!.trim().isNotEmpty)
                _infoRow(l.verifiedAddress, addressSummary!.trim()),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onRetry ?? onScanWithCamera,
                  icon: const Icon(Icons.qr_code_scanner, size: 16),
                  label: Text(l.btnRescan),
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
            color: Colors.amber.withValues(alpha: isDark ? 0.14 : 0.1),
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
                      l.statusUploadedPending,
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 14.5,
                        color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                l.statusUploadedNote,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                  height: 1.35,
                ),
              ),
              if ((manualSubmittedName ?? '').trim().isNotEmpty ||
                  (manualSubmittedMaskedAadhaar ?? '').trim().isNotEmpty) ...[
                const Divider(height: 16),
                if (manualSubmittedName != null && manualSubmittedName!.trim().isNotEmpty)
                  _infoRow(l.submittedName, manualSubmittedName!.trim()),
                if (manualSubmittedMaskedAadhaar != null &&
                    manualSubmittedMaskedAadhaar!.trim().isNotEmpty)
                  _infoRow(l.maskedAadhaar, manualSubmittedMaskedAadhaar!.trim()),
              ],
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('btn_switch_back_to_qr'),
                  onPressed: onScanWithCamera,
                  icon: const Icon(Icons.qr_code_scanner, size: 16),
                  label: Text(l.btnRescan),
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
          title: l.statusNoQr,
          subtitle: errorMessage?.trim().isNotEmpty == true ? errorMessage! : l.errNoQr,
        );
      case AadhaarQrScanStatus.verificationFailed:
        return _statusBox(
          bg: GBColors.error.withValues(alpha: 0.08),
          border: GBColors.error,
          icon: Icons.error_outline_rounded,
          iconColor: GBColors.error,
          title: l.statusFailed,
          subtitle: errorMessage?.trim().isNotEmpty == true ? errorMessage! : l.errGeneric,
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

  Widget _infoRow(String label, String value) {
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

class _KycMenuOptionTile extends StatelessWidget {
  final Key tileKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final String? badgeText;
  final Color primaryColor;
  final Color cardColor;
  final bool isDark;
  final bool highlight;
  final bool enabled;
  final IconData trailingIcon;
  final VoidCallback onTap;

  const _KycMenuOptionTile({
    required this.tileKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.badgeText,
    required this.primaryColor,
    required this.cardColor,
    required this.isDark,
    this.highlight = false,
    required this.enabled,
    required this.trailingIcon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = highlight
        ? primaryColor.withValues(alpha: 0.55)
        : (isDark ? Colors.white24 : Colors.grey.shade300);
    return Material(
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: highlight ? 1.4 : 1.0),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: tileKey,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: primaryColor.withValues(alpha: isDark ? 0.22 : 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: primaryColor, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                        if (badgeText != null && badgeText!.trim().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: primaryColor,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              badgeText!,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: isDark ? Colors.white70 : Colors.black54,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(trailingIcon, color: enabled ? primaryColor : Colors.grey, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

/// Screen 2: Strictly vertical manual Aadhaar upload inner screen shared by Vendor & Runner.
/// Opened ONLY when the user taps Option 4 on Screen 1.
class ManualAadhaarUploadScreen extends StatefulWidget {
  final bool isHindi;
  final AadhaarKycLabels? labels;
  final AadhaarKycLabels Function(BuildContext context)? labelsBuilder;
  final Color? appBarColor;
  final String? initialName;
  final PickedKycFile? initialFrontFile;
  final PickedKycFile? initialBackFile;
  final Future<PickedKycFile?> Function(String slot) onPickCamera;
  final Future<PickedKycFile?> Function(String slot) onPickGallery;
  final Future<({bool success, String? error, Map<String, dynamic>? data})> Function({
    required String fullName,
    required PickedKycFile frontFile,
    required PickedKycFile backFile,
  }) onSubmit;

  const ManualAadhaarUploadScreen({
    super.key,
    required this.isHindi,
    this.labels,
    this.labelsBuilder,
    this.appBarColor,
    this.initialName,
    this.initialFrontFile,
    this.initialBackFile,
    required this.onPickCamera,
    required this.onPickGallery,
    required this.onSubmit,
  });

  @override
  State<ManualAadhaarUploadScreen> createState() => _ManualAadhaarUploadScreenState();
}

class _ManualAadhaarUploadScreenState extends State<ManualAadhaarUploadScreen> {
  late final TextEditingController _nameCtrl;
  PickedKycFile? _frontFile;
  PickedKycFile? _backFile;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    _frontFile = widget.initialFrontFile;
    _backFile = widget.initialBackFile;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  AadhaarKycLabels _resolveLabels(BuildContext context) {
    if (widget.labelsBuilder != null) return widget.labelsBuilder!(context);
    return widget.labels ?? AadhaarKycLabels.forLanguage(isHindi: widget.isHindi);
  }

  Future<void> _pick(String slot, {required bool fromCamera}) async {
    final l = _resolveLabels(context);
    PickedKycFile? picked;
    try {
      picked = fromCamera ? await widget.onPickCamera(slot) : await widget.onPickGallery(slot);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = l.errFileRead);
      return;
    }
    if (!mounted || picked == null) return;
    if (picked.bytes.length > 8 * 1024 * 1024) {
      setState(() => _error = l.errFileTooLarge);
      return;
    }
    setState(() {
      if (slot == 'front') {
        _frontFile = picked;
      } else {
        _backFile = picked;
      }
      _error = null;
    });
  }

  Future<void> _handleSubmit() async {
    final l = _resolveLabels(context);
    final name = _nameCtrl.text.trim();
    if (name.length < 2) {
      setState(() => _error = l.errMissingName);
      return;
    }
    if (_frontFile == null || _backFile == null) {
      setState(() => _error = l.errMissingFrontBack);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final res = await widget.onSubmit(
        fullName: name,
        frontFile: _frontFile!,
        backFile: _backFile!,
      );
      if (!mounted) return;
      if (res.success) {
        Navigator.of(context).pop(res.data ?? <String, dynamic>{'name': name});
      } else {
        setState(() {
          _submitting = false;
          _error = formatFriendlyAadhaarKycError(
            res.error ?? '',
            isHindi: widget.isHindi,
            labels: l,
          );
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = formatFriendlyAadhaarKycError(
          e.toString(),
          isHindi: widget.isHindi,
          labels: l,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _resolveLabels(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final appBarBg = widget.appBarColor ?? theme.appBarTheme.backgroundColor ?? primary;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: appBarBg,
        foregroundColor: Colors.white,
        title: Text(
          l.manualTitle,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _OldAadhaarNoticeBanner(text: l.oldCardNotice, isDark: isDark),
                  const SizedBox(height: 18),

                  TextField(
                    key: const Key('manual_aadhaar_name_field'),
                    controller: _nameCtrl,
                    enabled: !_submitting,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: l.manualNameLabel,
                      hintText: l.manualNameHint,
                      prefixIcon: const Icon(Icons.person_outline_rounded),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 18),

                  _ManualUploadSlotCard(
                    sectionKey: const Key('manual_front_section'),
                    cameraButtonKey: const Key('btn_manual_front_camera'),
                    galleryButtonKey: const Key('btn_manual_front_gallery'),
                    title: l.manualFrontTitle,
                    takePhotoLabel: l.btnTakePhoto,
                    uploadGalleryLabel: l.btnUploadGallery,
                    attachedLabel: l.attached,
                    file: _frontFile,
                    primaryColor: primary,
                    cardColor: theme.cardColor,
                    isDark: isDark,
                    enabled: !_submitting,
                    onCamera: () => _pick('front', fromCamera: true),
                    onGallery: () => _pick('front', fromCamera: false),
                  ),
                  const SizedBox(height: 14),

                  _ManualUploadSlotCard(
                    sectionKey: const Key('manual_back_section'),
                    cameraButtonKey: const Key('btn_manual_back_camera'),
                    galleryButtonKey: const Key('btn_manual_back_gallery'),
                    title: l.manualBackTitle,
                    takePhotoLabel: l.btnTakePhoto,
                    uploadGalleryLabel: l.btnUploadGallery,
                    attachedLabel: l.attached,
                    file: _backFile,
                    primaryColor: primary,
                    cardColor: theme.cardColor,
                    isDark: isDark,
                    enabled: !_submitting,
                    onCamera: () => _pick('back', fromCamera: true),
                    onGallery: () => _pick('back', fromCamera: false),
                  ),

                  if (_error != null && _error!.trim().isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Container(
                      key: const Key('manual_upload_error_banner'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: GBColors.error.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: GBColors.error),
                      ),
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          color: GBColors.error,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  key: const Key('btn_submit_manual_aadhaar'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _submitting ? null : _handleSubmit,
                  icon: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                        )
                      : const Icon(Icons.check_circle_outline_rounded, size: 20),
                  label: Text(
                    _submitting ? l.btnSubmitting : l.btnSubmitContinue,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ManualUploadSlotCard extends StatelessWidget {
  final Key sectionKey;
  final Key cameraButtonKey;
  final Key galleryButtonKey;
  final String title;
  final String takePhotoLabel;
  final String uploadGalleryLabel;
  final String attachedLabel;
  final PickedKycFile? file;
  final Color primaryColor;
  final Color cardColor;
  final bool isDark;
  final bool enabled;
  final VoidCallback onCamera;
  final VoidCallback onGallery;

  const _ManualUploadSlotCard({
    required this.sectionKey,
    required this.cameraButtonKey,
    required this.galleryButtonKey,
    required this.title,
    required this.takePhotoLabel,
    required this.uploadGalleryLabel,
    required this.attachedLabel,
    required this.file,
    required this.primaryColor,
    required this.cardColor,
    required this.isDark,
    required this.enabled,
    required this.onCamera,
    required this.onGallery,
  });

  @override
  Widget build(BuildContext context) {
    final hasFile = file != null;
    return Container(
      key: sectionKey,
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: hasFile ? GBColors.success : (isDark ? Colors.white24 : Colors.grey.shade300),
          width: hasFile ? 1.4 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
          ),
          if (hasFile) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: GBColors.success.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: GBColors.success.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  if (file!.isImage)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.memory(
                        file!.bytes,
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox(
                          width: 48,
                          height: 48,
                          child: Icon(Icons.image_outlined, color: GBColors.success),
                        ),
                      ),
                    )
                  else
                    const SizedBox(
                      width: 48,
                      height: 48,
                      child: Icon(Icons.picture_as_pdf_rounded, color: GBColors.success, size: 32),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          attachedLabel,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: GBColors.success,
                          ),
                        ),
                        Text(
                          file!.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.check_circle_rounded, color: GBColors.success, size: 20),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              key: cameraButtonKey,
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: enabled ? onCamera : null,
              icon: const Icon(Icons.camera_alt_outlined, size: 19),
              label: Text(
                takePhotoLabel,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: OutlinedButton.icon(
              key: galleryButtonKey,
              style: OutlinedButton.styleFrom(
                foregroundColor: primaryColor,
                side: BorderSide(color: primaryColor, width: 1.2),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: enabled ? onGallery : null,
              icon: const Icon(Icons.photo_library_outlined, size: 19),
              label: Text(
                uploadGalleryLabel,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
