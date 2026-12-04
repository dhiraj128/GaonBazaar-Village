import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:file_picker/file_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../state/runner_state.dart';
import '../widgets/aadhaar_qr_camera_sheet.dart';
import 'runner_auth_screen.dart';
import 'runner_pending_approval_screen.dart';
import 'runner_service_area_picker_screen.dart';

class RunnerOnboardingWizard extends StatefulWidget {
  final Future<String?> Function()? onCaptureQrWithCamera;
  final Future<PickedKycFile?> Function()? onPickDocumentFile;

  const RunnerOnboardingWizard({
    super.key,
    this.onCaptureQrWithCamera,
    this.onPickDocumentFile,
  });

  @override
  State<RunnerOnboardingWizard> createState() => _RunnerOnboardingWizardState();
}

class _RunnerOnboardingWizardState extends State<RunnerOnboardingWizard>
    with WidgetsBindingObserver {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  String? _activeDraftUserId;
  bool _isSubmitting = false;
  bool _isLocating = false;
  bool _isSearchingPlace = false;
  bool _isLookingUpIfsc = false;

  // Step 0: Delivery Vehicle (No manual Full Name / Father's Name / Emergency Contact)
  String _vehicleType = 'Motorcycle';
  final _vehicleNumberCtrl = TextEditingController();
  final _dlNumberCtrl = TextEditingController();

  // Step 1: Independent 8 km Delivery Service Area
  final _areaSearchCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _districtCtrl = TextEditingController();
  final _blockCtrl = TextEditingController();
  final _villageCtrl = TextEditingController();
  final _panchayatCtrl = TextEditingController();
  final _pinCodeCtrl = TextEditingController();
  final Set<String> _userEditedAreaFields = <String>{};
  List<Map<String, dynamic>> _placeResults = <Map<String, dynamic>>[];
  Timer? _searchDebounce;
  double? _serviceAreaLat;
  double? _serviceAreaLng;
  bool _serviceAreaConfirmed = false;

  // Step 2: Aadhaar Secure QR KYC
  AadhaarQrScanStatus _qrStatus = AadhaarQrScanStatus.readyToScan;
  bool _identityConsent = false;
  String? _verifiedFullName;
  String? _verifiedMaskedAadhaar;
  String? _verifiedDob;
  String? _verifiedGender;
  String? _verifiedAddressSummary;
  String? _qrErrorMessage;
  String? _selectedKycFileName;
  PickedKycFile? _pendingEncryptedPdfFile;
  bool _needsPdfPassword = false;
  final _pdfPasswordCtrl = TextEditingController();
  bool _manualKycReviewRequested = false;
  final _manualLegalNameCtrl = TextEditingController();

  // Step 3: Payout Method (Bank Account OR UPI ID)
  bool _isUpiMode = false;
  final _accountHolderCtrl = TextEditingController();
  final _accountNumberCtrl = TextEditingController();
  final _confirmAccountCtrl = TextEditingController();
  final _ifscCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  Timer? _ifscDebounce;
  String? _resolvedBankName;
  String? _resolvedBranchName;
  String? _ifscLookupNote;
  bool _holderEditedManually = false;

  // Step 4: Declaration & Review
  bool _authenticityConsent = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSavedDraftAndProfile();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uid = RunnerStateProvider.of(context).currentUser?.id;
    if (uid != null && uid.isNotEmpty) {
      _activeDraftUserId = uid;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState appState) {
    if (appState == AppLifecycleState.inactive ||
        appState == AppLifecycleState.paused ||
        appState == AppLifecycleState.detached) {
      _persistDraft();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchDebounce?.cancel();
    _ifscDebounce?.cancel();
    _pageController.dispose();
    _vehicleNumberCtrl.dispose();
    _dlNumberCtrl.dispose();
    _areaSearchCtrl.dispose();
    _stateCtrl.dispose();
    _districtCtrl.dispose();
    _blockCtrl.dispose();
    _villageCtrl.dispose();
    _panchayatCtrl.dispose();
    _pinCodeCtrl.dispose();
    _pdfPasswordCtrl.dispose();
    _manualLegalNameCtrl.dispose();
    _accountHolderCtrl.dispose();
    _accountNumberCtrl.dispose();
    _confirmAccountCtrl.dispose();
    _ifscCtrl.dispose();
    _upiCtrl.dispose();
    super.dispose();
  }

  bool get _isMotorized =>
      _vehicleType == 'Motorcycle' || _vehicleType == 'Scooter';

  String? _draftKeyForUser(String? userId) {
    final clean = (userId ?? '').trim();
    if (clean.isEmpty) return null;
    return 'gb_r_onboarding_draft_v2_$clean';
  }

  Future<void> _loadSavedDraftAndProfile() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final state = RunnerStateProvider.of(context);
    final prof = state.runnerProfile;
    final uid = state.currentUser?.id;
    _activeDraftUserId = uid;

    Map<String, dynamic> draft = const {};
    final draftKey = _draftKeyForUser(uid);
    if (draftKey != null) {
      final rawJson = prefs.getString(draftKey);
      if (rawJson != null && rawJson.isNotEmpty) {
        try {
          final parsed = jsonDecode(rawJson);
          if (parsed is Map<String, dynamic> &&
              (parsed['user_id'] == null || parsed['user_id'] == uid)) {
            draft = parsed;
          }
        } catch (_) {}
      }
    }

    String pickStr(String key, String? fallback) {
      final v = (draft[key] ?? '').toString().trim();
      return v.isNotEmpty ? v : (fallback ?? '');
    }

    setState(() {
      _vehicleType = (draft['vehicle_type']?.toString().trim().isNotEmpty == true
              ? draft['vehicle_type'].toString()
              : prof?['vehicle_type']?.toString() ?? 'Motorcycle')
          .trim();
      if (!['Motorcycle', 'Scooter', 'Bicycle', 'Electric Cycle'].contains(_vehicleType)) {
        _vehicleType = 'Motorcycle';
      }
      _vehicleNumberCtrl.text = pickStr('vehicle_number', prof?['vehicle_number']?.toString());
      _dlNumberCtrl.text = pickStr('dl_number', prof?['dl_number']?.toString());

      _stateCtrl.text = pickStr('state', prof?['service_area_state']?.toString());
      _districtCtrl.text = pickStr('district', prof?['service_area_district']?.toString());
      _blockCtrl.text = pickStr('block', prof?['service_area_block']?.toString());
      _villageCtrl.text = pickStr('village', prof?['service_area_village']?.toString());
      _panchayatCtrl.text = pickStr('panchayat', prof?['service_area_panchayat']?.toString());
      _pinCodeCtrl.text = pickStr('pin_code', prof?['service_area_pin_code']?.toString());

      if (draft['edited_fields'] is List) {
        _userEditedAreaFields.addAll(
          (draft['edited_fields'] as List).map((e) => e.toString()),
        );
      }

      final lat = (draft['lat'] as num?)?.toDouble() ??
          (prof?['service_area_latitude'] as num?)?.toDouble();
      final lng = (draft['lng'] as num?)?.toDouble() ??
          (prof?['service_area_longitude'] as num?)?.toDouble();
      if (lat != null && lng != null && !(lat == 0.0 && lng == 0.0)) {
        _serviceAreaLat = lat;
        _serviceAreaLng = lng;
        _serviceAreaConfirmed = (draft['service_area_confirmed'] as bool?) ?? true;
      } else {
        _serviceAreaConfirmed = (draft['service_area_confirmed'] as bool?) ?? false;
      }

      if (state.isAadhaarVerified || draft['qr_verified'] == true) {
        _qrStatus = AadhaarQrScanStatus.verified;
        _identityConsent = true;
        _verifiedFullName = state.verifiedIdentityName ??
            (draft['verified_full_name']?.toString().trim().isNotEmpty == true
                ? draft['verified_full_name'].toString().trim()
                : prof?['full_name']?.toString());
        _verifiedMaskedAadhaar = draft['verified_masked_aadhaar']?.toString();
        _verifiedDob = draft['verified_dob']?.toString();
        _verifiedGender = draft['verified_gender']?.toString();
        _verifiedAddressSummary = draft['verified_address']?.toString();
      } else {
        _identityConsent = (draft['identity_consent'] as bool?) ?? false;
        _manualKycReviewRequested = (draft['manual_review_requested'] as bool?) ?? false;
        _manualLegalNameCtrl.text = draft['manual_legal_name']?.toString() ?? '';
      }

      final storedUpi = state.linkedUpiId;
      _isUpiMode = (draft['is_upi_mode'] as bool?) ??
          (prof?['payout_method'] == 'upi' || storedUpi.isNotEmpty);
      _upiCtrl.text = pickStr('upi_id', storedUpi);
      _accountHolderCtrl.text = pickStr(
        'account_holder_name',
        _verifiedFullName ?? prof?['full_name']?.toString() ?? state.currentUser?.name,
      );
      _accountNumberCtrl.text = draft['account_number']?.toString() ?? '';
      _confirmAccountCtrl.text =
          draft['confirm_account_number']?.toString() ?? _accountNumberCtrl.text;
      _ifscCtrl.text = draft['ifsc_code']?.toString() ?? '';
      _holderEditedManually = (draft['holder_edited_manually'] as bool?) ?? false;
      _authenticityConsent = (draft['authenticity_consent'] as bool?) ?? false;

      final savedPage = (draft['page'] as num?)?.toInt();
      if (savedPage != null && savedPage >= 0 && savedPage < 5) {
        _currentPage = savedPage;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_pageController.hasClients) {
            _pageController.jumpToPage(savedPage);
          }
        });
      }
    });
  }

  Future<void> _persistDraft() async {
    try {
      final uid = _activeDraftUserId;
      final draftKey = _draftKeyForUser(uid);
      if (draftKey == null) return;
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        'user_id': uid,
        'page': _currentPage,
        'vehicle_type': _vehicleType,
        'vehicle_number': _vehicleNumberCtrl.text.trim().toUpperCase(),
        'dl_number': _dlNumberCtrl.text.trim().toUpperCase(),
        'state': _stateCtrl.text.trim(),
        'district': _districtCtrl.text.trim(),
        'block': _blockCtrl.text.trim(),
        'village': _villageCtrl.text.trim(),
        'panchayat': _panchayatCtrl.text.trim(),
        'pin_code': _pinCodeCtrl.text.trim(),
        'edited_fields': _userEditedAreaFields.toList(),
        if (_serviceAreaLat != null) 'lat': _serviceAreaLat,
        if (_serviceAreaLng != null) 'lng': _serviceAreaLng,
        'service_area_confirmed': _serviceAreaConfirmed,
        'identity_consent': _identityConsent,
        'manual_review_requested': _manualKycReviewRequested,
        'manual_legal_name': _manualLegalNameCtrl.text.trim(),
        'qr_verified': _qrStatus == AadhaarQrScanStatus.verified,
        if (_verifiedFullName != null) 'verified_full_name': _verifiedFullName,
        if (_verifiedMaskedAadhaar != null) 'verified_masked_aadhaar': _verifiedMaskedAadhaar,
        if (_verifiedDob != null) 'verified_dob': _verifiedDob,
        if (_verifiedGender != null) 'verified_gender': _verifiedGender,
        if (_verifiedAddressSummary != null) 'verified_address': _verifiedAddressSummary,
        'is_upi_mode': _isUpiMode,
        'account_holder_name': _accountHolderCtrl.text.trim(),
        'account_number': _accountNumberCtrl.text.trim(),
        'confirm_account_number': _confirmAccountCtrl.text.trim(),
        'ifsc_code': _ifscCtrl.text.trim().toUpperCase(),
        'upi_id': _upiCtrl.text.trim(),
        'holder_edited_manually': _holderEditedManually,
        'authenticity_consent': _authenticityConsent,
      };
      await prefs.setString(draftKey, jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> _clearDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final draftKey = _draftKeyForUser(_activeDraftUserId);
      if (draftKey != null) {
        await prefs.remove(draftKey);
      }
      const legacyKeys = [
        'gb_r_pdf_page',
        'gb_r_pdf_vehicle',
        'gb_r_pdf_veh_no',
        'gb_r_pdf_dl',
        'gb_r_pdf_sa_state',
        'gb_r_pdf_sa_district',
        'gb_r_pdf_sa_block',
        'gb_r_pdf_sa_village',
        'gb_r_pdf_sa_panchayat',
        'gb_r_pdf_sa_pin',
        'gb_r_pdf_sa_lat',
        'gb_r_pdf_sa_lng',
        'gb_r_pdf_is_upi',
        'gb_r_pdf_holder',
        'gb_r_pdf_acct',
        'gb_r_pdf_acct_confirm',
        'gb_r_pdf_ifsc',
        'gb_r_pdf_upi',
      ];
      for (final k in legacyKeys) {
        if (prefs.containsKey(k)) await prefs.remove(k);
      }
    } catch (_) {}
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: GBColors.error),
    );
  }

  void _applyAreaFields(Map<String, dynamic> data, {bool forceOverwrite = false}) {
    final stateName = (data['state'] ?? '').toString().trim();
    final district = (data['district'] ?? '').toString().trim();
    final block = (data['block'] ?? '').toString().trim();
    final village = (data['village'] ?? '').toString().trim();
    final panchayat = (data['panchayat'] ?? data['gram_panchayat'] ?? '').toString().trim();
    final pinCode = (data['pin_code'] ?? data['pincode'] ?? '').toString().trim();

    if (forceOverwrite) _userEditedAreaFields.clear();
    if (stateName.isNotEmpty && (forceOverwrite || !_userEditedAreaFields.contains('state'))) {
      _stateCtrl.text = stateName;
    }
    if (district.isNotEmpty && (forceOverwrite || !_userEditedAreaFields.contains('district'))) {
      _districtCtrl.text = district;
    }
    if (block.isNotEmpty && (forceOverwrite || !_userEditedAreaFields.contains('block'))) {
      _blockCtrl.text = block;
    }
    if (village.isNotEmpty &&
        (forceOverwrite ||
            (!_userEditedAreaFields.contains('village') &&
                (_villageCtrl.text.trim().isEmpty ||
                    village.toLowerCase() != block.toLowerCase())))) {
      _villageCtrl.text = village;
    }
    if (panchayat.isNotEmpty && (forceOverwrite || !_userEditedAreaFields.contains('panchayat'))) {
      _panchayatCtrl.text = panchayat;
    }
    if (pinCode.isNotEmpty && (forceOverwrite || !_userEditedAreaFields.contains('pin'))) {
      _pinCodeCtrl.text = pinCode;
    }
  }

  void _onAreaSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final q = raw.trim();
    if (q.length < 2) {
      setState(() {
        _placeResults = <Map<String, dynamic>>[];
        _isSearchingPlace = false;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () => _searchAreaPlace(q));
  }

  Future<void> _searchAreaPlace(String query) async {
    if (!mounted) return;
    setState(() => _isSearchingPlace = true);
    final state = RunnerStateProvider.of(context);
    final res = await state.apiClient.searchAddressPlaces(
      query,
      lat: _serviceAreaLat ?? 26.2230,
      lng: _serviceAreaLng ?? 85.3520,
    );
    if (!mounted) return;
    setState(() {
      _isSearchingPlace = false;
      _placeResults = res.isSuccess && res.data != null ? res.data! : <Map<String, dynamic>>[];
    });
  }

  void _pickAreaSuggestion(Map<String, dynamic> item) {
    final sLat = (item['latitude'] as num?)?.toDouble();
    final sLng = (item['longitude'] as num?)?.toDouble();
    setState(() {
      _placeResults = <Map<String, dynamic>>[];
      _areaSearchCtrl.text = (item['village'] ?? item['display_name'] ?? '').toString();
      _applyAreaFields(item, forceOverwrite: true);
      if (sLat != null && sLng != null && !(sLat == 0.0 && sLng == 0.0)) {
        _serviceAreaLat = sLat;
        _serviceAreaLng = sLng;
        _serviceAreaConfirmed = true;
      }
    });
    _persistDraft();
  }

  Future<void> _detectCurrentAreaGps() async {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    setState(() => _isLocating = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!mounted) return;
        setState(() => _isLocating = false);
        _showError(isHi ? 'कृपया मोबाइल लोकेशन (GPS) चालू करें' : 'Please turn on GPS location services');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() => _isLocating = false);
        _showError(isHi
            ? 'लोकेशन अनुमति अस्वीकृत है। आप अपना गाँव/ग्राम पंचायत खोजकर या मानचित्र से चुन सकते हैं।'
            : 'Location permission denied. You can search your Village / Gram Panchayat or choose on the map.');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      final rev = await state.apiClient.reverseGeocodeCoordinates(pos.latitude, pos.longitude);
      if (!mounted) return;
      setState(() {
        _serviceAreaLat = pos.latitude;
        _serviceAreaLng = pos.longitude;
        _serviceAreaConfirmed = true;
        _isLocating = false;
        if (rev.isSuccess && rev.data != null) {
          _applyAreaFields(rev.data!);
        }
      });
      await _persistDraft();
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLocating = false);
      _showError(isHi
          ? 'GPS सिग्नल नहीं मिल सका। कृपया गाँव खोजें या मानचित्र चुनें।'
          : 'GPS unavailable. Please search your village or pick on the map.');
    }
  }

  Future<void> _openAreaMapPicker() async {
    final picked = await Navigator.of(context).push<RunnerPickedServiceArea>(
      MaterialPageRoute(
        builder: (_) => RunnerServiceAreaPickerScreen(
          initialLat: _serviceAreaLat,
          initialLng: _serviceAreaLng,
          initialVillage: _villageCtrl.text.trim(),
          initialPanchayat: _panchayatCtrl.text.trim(),
          initialBlock: _blockCtrl.text.trim(),
          initialDistrict: _districtCtrl.text.trim(),
          initialState: _stateCtrl.text.trim(),
          initialPinCode: _pinCodeCtrl.text.trim(),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _serviceAreaLat = picked.latitude;
        _serviceAreaLng = picked.longitude;
        _serviceAreaConfirmed = true;
        if (picked.village.isNotEmpty) _villageCtrl.text = picked.village;
        if (picked.panchayat.isNotEmpty) _panchayatCtrl.text = picked.panchayat;
        if (picked.block.isNotEmpty) _blockCtrl.text = picked.block;
        if (picked.district.isNotEmpty) _districtCtrl.text = picked.district;
        if (picked.stateName.isNotEmpty) _stateCtrl.text = picked.stateName;
        if (picked.pinCode.isNotEmpty) _pinCodeCtrl.text = picked.pinCode;
      });
      await _persistDraft();
    }
  }

  Future<void> _onPinChanged(String raw) async {
    _userEditedAreaFields.add('pin');
    _persistDraft();
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 6) {
      final state = RunnerStateProvider.of(context);
      final res = await state.apiClient.lookupPostalPincode(digits);
      if (mounted && res.isSuccess && res.data != null) {
        setState(() => _applyAreaFields(res.data!));
        _persistDraft();
      }
    }
  }

  Future<void> _handleScanWithCamera() async {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    if (!_identityConsent) {
      _showError(isHi
          ? 'कृपया पहले पहचान सत्यापन की सहमति स्वीकार करें।'
          : 'Please accept the identity verification consent checkbox first.');
      return;
    }

    String? rawQr;
    if (widget.onCaptureQrWithCamera != null) {
      rawQr = await widget.onCaptureQrWithCamera!();
    } else {
      rawQr = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => RunnerAadhaarQrCameraScreen(isHindi: isHi)),
      );
    }

    if (!mounted) return;
    if (rawQr == null || rawQr.trim().isEmpty) {
      setState(() {
        _qrStatus = AadhaarQrScanStatus.qrNotDetected;
        _qrErrorMessage = isHi
            ? 'कोई QR कोड स्कैन नहीं किया गया। पुनः प्रयास करें या ई-आधार PDF अपलोड करें।'
            : 'No QR code captured. Retry camera scan or upload your Aadhaar image / e-Aadhaar PDF.';
      });
      return;
    }

    setState(() {
      _qrStatus = AadhaarQrScanStatus.qrDetected;
      _qrErrorMessage = null;
      _needsPdfPassword = false;
    });
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted) return;
    setState(() => _qrStatus = AadhaarQrScanStatus.verifyingSignature);

    final res = await state.verifyAadhaarQr(qrData: rawQr.trim(), consentAccepted: true);
    if (!mounted) return;
    _handleQrVerifyResult(res, isHi);
  }

  Future<void> _handleUploadAadhaarFile() async {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    if (!_identityConsent) {
      _showError(isHi
          ? 'कृपया पहले पहचान सत्यापन की सहमति स्वीकार करें।'
          : 'Please accept the identity verification consent checkbox first.');
      return;
    }

    PickedKycFile? picked;
    if (widget.onPickDocumentFile != null) {
      picked = await widget.onPickDocumentFile!();
    } else {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
      );
      if (result != null) {
        final bytes = await result.readAsBytes();
        picked = PickedKycFile(fileName: result.name, bytes: bytes);
      }
    }

    if (!mounted || picked == null) return;
    _pendingEncryptedPdfFile = picked;
    _pdfPasswordCtrl.clear();
    await _submitPickedFile(picked, pdfPassword: null);
  }

  Future<void> _submitPickedFile(PickedKycFile file, {String? pdfPassword}) async {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    setState(() {
      _selectedKycFileName = file.fileName;
      _qrStatus = AadhaarQrScanStatus.verifyingSignature;
      _qrErrorMessage = null;
    });

    final res = await state.verifyAadhaarQr(
      fileBytes: file.bytes,
      fileName: file.fileName,
      pdfPassword: pdfPassword,
      consentAccepted: true,
    );
    if (!mounted) return;
    _handleQrVerifyResult(res, isHi, uploadedFile: file);
  }

  void _handleQrVerifyResult(
    Map<String, dynamic> res,
    bool isHi, {
    PickedKycFile? uploadedFile,
  }) {
    if (res['success'] == true) {
      final data = res['data'] as Map<String, dynamic>? ?? {};
      final extracted = data['extracted_details'] as Map<String, dynamic>? ?? {};
      final name = (data['verified_identity_name'] ?? data['name'] ?? extracted['name'] ?? '').toString().trim();
      final masked = (data['masked_aadhaar'] ?? extracted['masked_aadhaar'] ?? '').toString().trim();
      final dob = (data['dob'] ?? extracted['dob'] ?? '').toString().trim();
      final gender = (data['gender'] ?? extracted['gender'] ?? '').toString().trim();
      final address = (data['address'] ?? extracted['address_summary'] ?? '').toString().trim();

      setState(() {
        _qrStatus = AadhaarQrScanStatus.verified;
        _verifiedFullName = name.isNotEmpty ? name : _verifiedFullName;
        _verifiedMaskedAadhaar = masked.isNotEmpty ? masked : null;
        _verifiedDob = dob.isNotEmpty ? dob : null;
        _verifiedGender = gender.isNotEmpty ? gender : null;
        _verifiedAddressSummary = address.isNotEmpty ? address : null;
        _qrErrorMessage = null;
        _needsPdfPassword = false;
        _pendingEncryptedPdfFile = null;
        if (name.isNotEmpty && !_holderEditedManually && _accountHolderCtrl.text.trim().isEmpty) {
          _accountHolderCtrl.text = name;
        }
      });
      _persistDraft();
    } else {
      final err = (res['error'] ?? '').toString();
      final low = err.toLowerCase();
      final needsPwd = low.contains('password') || low.contains('protected') || low.contains('पासवर्ड');
      final noQr = low.contains('no qr') || low.contains('could not detect') || low.contains('नहीं मिला');
      setState(() {
        _needsPdfPassword = needsPwd && (uploadedFile != null || _pendingEncryptedPdfFile != null);
        _qrStatus = noQr
            ? AadhaarQrScanStatus.qrNotDetected
            : AadhaarQrScanStatus.verificationFailed;
        _qrErrorMessage = err.isNotEmpty
            ? err
            : (isHi ? 'आधार QR सत्यापित नहीं हो सका।' : 'Could not verify Aadhaar Secure QR.');
      });
    }
  }

  void _onIfscChanged(String val) {
    _persistDraft();
    _ifscDebounce?.cancel();
    final ifsc = val.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(ifsc)) {
      setState(() {
        _resolvedBankName = null;
        _resolvedBranchName = null;
        _ifscLookupNote = null;
        _isLookingUpIfsc = false;
      });
      return;
    }
    _ifscDebounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      setState(() => _isLookingUpIfsc = true);
      final state = RunnerStateProvider.of(context);
      final res = await state.apiClient.lookupIfscDetails(ifsc);
      if (!mounted) return;
      setState(() {
        _isLookingUpIfsc = false;
        if (res.isSuccess && res.data != null && res.data!['valid'] == true) {
          _resolvedBankName = (res.data!['bank'] ?? '').toString().trim();
          _resolvedBranchName = (res.data!['branch'] ?? '').toString().trim();
          _ifscLookupNote = null;
        } else {
          _resolvedBankName = null;
          _resolvedBranchName = null;
          _ifscLookupNote = state.isHindi
              ? 'IFSC प्रारूप सही है; बैंक नाम की पुष्टि सत्यापन के समय होगी।'
              : 'IFSC format valid; branch details checked during review.';
        }
      });
    });
  }

  Future<void> _onNext() async {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;

    if (_currentPage == 0) {
      if (_isMotorized) {
        if (_vehicleNumberCtrl.text.trim().length < 4) {
          _showError(isHi ? 'कृपया वाहन नंबर दर्ज करें' : 'Please enter Vehicle Number');
          return;
        }
        if (_dlNumberCtrl.text.trim().length < 4) {
          _showError(isHi ? 'कृपया ड्राइविंग लाइसेंस नंबर दर्ज करें' : 'Please enter Driving Licence Number');
          return;
        }
      }
    } else if (_currentPage == 1) {
      if (_serviceAreaLat == null || _serviceAreaLng == null || !_serviceAreaConfirmed) {
        _showError(isHi
            ? 'कृपया GPS, खोज या मानचित्र से अपना 8 किमी डिलीवरी क्षेत्र चुनें'
            : 'Please select your 8 km delivery area center using Current Location, Search, or Map');
        return;
      }
      if (_villageCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया मुख्य गाँव / पंचायत का नाम दर्ज करें' : 'Please enter Center Village / Panchayat');
        return;
      }
      if (_districtCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया जिले का नाम दर्ज करें' : 'Please enter District');
        return;
      }
    } else if (_currentPage == 2) {
      final hasVerifiedQr = _qrStatus == AadhaarQrScanStatus.verified || state.isAadhaarVerified;
      if (!hasVerifiedQr && !_manualKycReviewRequested) {
        _showError(isHi
            ? 'कृपया आगे बढ़ने के लिए अपना आधार सुरक्षित QR सत्यापित करें या मैनुअल समीक्षा चुनें'
            : 'Please complete Aadhaar Secure QR verification or choose Manual Admin Review to continue');
        return;
      }
      if (!hasVerifiedQr && _manualKycReviewRequested && _manualLegalNameCtrl.text.trim().length < 2) {
        _showError(isHi
            ? 'कृपया मैनुअल पहचान समीक्षा के लिए अपना पूरा कानूनी नाम दर्ज करें'
            : 'Please enter your full legal name for manual Admin identity review');
        return;
      }
      if (!hasVerifiedQr && _manualKycReviewRequested && _accountHolderCtrl.text.trim().isEmpty) {
        _accountHolderCtrl.text = _manualLegalNameCtrl.text.trim();
      }
    } else if (_currentPage == 3) {
      if (_isUpiMode) {
        final upi = _upiCtrl.text.trim().toLowerCase();
        if (!RegExp(r'^[a-z0-9._\-]{2,}@[a-z0-9.\-]{2,}$').hasMatch(upi) ||
            upi == 'runner@upi' ||
            upi.contains('example')) {
          _showError(isHi ? 'कृपया वैध यूपीआई आईडी दर्ज करें' : 'Please enter a valid UPI ID');
          return;
        }
      } else {
        if (_accountHolderCtrl.text.trim().length < 2) {
          _showError(isHi ? 'कृपया खाताधारक का नाम दर्ज करें' : 'Please enter Account Holder Name');
          return;
        }
        final acct = _accountNumberCtrl.text.replaceAll(RegExp(r'\D'), '');
        final confirmAcct = _confirmAccountCtrl.text.replaceAll(RegExp(r'\D'), '');
        if (acct.length < 9 || acct.length > 18) {
          _showError(isHi
              ? 'कृपया 9 से 18 अंकों की वैध बैंक खाता संख्या दर्ज करें'
              : 'Please enter a valid 9–18 digit Bank Account Number');
          return;
        }
        if (acct != confirmAcct) {
          _showError(isHi
              ? 'दोनों बैंक खाता संख्याएं मेल नहीं खा रहीं'
              : 'Account Number and Re-enter Account Number must match');
          return;
        }
        final ifsc = _ifscCtrl.text.trim().toUpperCase();
        if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(ifsc)) {
          _showError(isHi
              ? 'कृपया मान्य 11-अंकीय IFSC कोड दर्ज करें (जैसे SBIN0001234)'
              : 'Please enter a valid 11-character IFSC code (e.g. SBIN0001234)');
          return;
        }
      }
    }

    if (_currentPage < 4) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
      setState(() => _currentPage += 1);
      await _persistDraft();
    } else {
      await _persistDraft();
      _submitApplication(state, isHi);
    }
  }

  Future<void> _submitApplication(RunnerAppState state, bool isHi) async {
    if (!_authenticityConsent) {
      _showError(isHi
          ? 'कृपया सबमिट करने से पहले घोषणा स्वीकार करें'
          : 'Please accept the authenticity declaration before submitting');
      return;
    }

    setState(() => _isSubmitting = true);

    final acct = _accountNumberCtrl.text.replaceAll(RegExp(r'\D'), '');
    final confirmAcct = _confirmAccountCtrl.text.replaceAll(RegExp(r'\D'), '');
    final ifsc = _ifscCtrl.text.trim().toUpperCase();
    final upi = _upiCtrl.text.trim().toLowerCase();
    final resolvedName = _verifiedFullName ??
        state.verifiedIdentityName ??
        (_manualKycReviewRequested && _manualLegalNameCtrl.text.trim().isNotEmpty
            ? _manualLegalNameCtrl.text.trim()
            : null) ??
        state.currentUser?.name ??
        'Delivery Partner';

    final ok = await state.onboardRunner({
      if (resolvedName.trim().isNotEmpty) 'full_name': resolvedName.trim(),
      'vehicle_type': _vehicleType,
      if (_isMotorized) 'vehicle_number': _vehicleNumberCtrl.text.trim().toUpperCase(),
      if (_isMotorized) 'driving_licence_no': _dlNumberCtrl.text.trim().toUpperCase(),
      'service_area_latitude': _serviceAreaLat ?? 26.2230,
      'service_area_longitude': _serviceAreaLng ?? 85.3520,
      'service_area_village': _villageCtrl.text.trim(),
      if (_panchayatCtrl.text.trim().isNotEmpty) 'service_area_panchayat': _panchayatCtrl.text.trim(),
      if (_blockCtrl.text.trim().isNotEmpty) 'service_area_block': _blockCtrl.text.trim(),
      'service_area_district': _districtCtrl.text.trim(),
      if (_stateCtrl.text.trim().isNotEmpty) 'service_area_state': _stateCtrl.text.trim(),
      if (_pinCodeCtrl.text.trim().isNotEmpty) 'service_area_pin_code': _pinCodeCtrl.text.trim(),
      'payout_method': _isUpiMode ? 'upi' : 'bank',
      if (_isUpiMode) 'upi_id': upi,
      if (!_isUpiMode) ...{
        'account_holder_name': _accountHolderCtrl.text.trim().isNotEmpty
            ? _accountHolderCtrl.text.trim()
            : resolvedName,
        'account_number': acct,
        'confirm_account_number': confirmAcct,
        'ifsc_code': ifsc,
      },
    });

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (ok) {
      await _clearDraft();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const RunnerPendingApprovalScreen()),
      );
    } else {
      _showError(
        state.lastOnboardingError ??
            (isHi ? 'पंजीकरण जमा करने में त्रुटि हुई।' : 'Submission failed. Please check all details.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;

    final stepTitles = isHi
        ? ['वाहन', 'क्षेत्र', 'आधार QR', 'पेआउट', 'सबमिट']
        : ['Vehicle', 'Area', 'Aadhaar QR', 'Payout', 'Review'];

    String nextCtaLabel() {
      if (_currentPage == 1) {
        return isHi ? 'डिलीवरी क्षेत्र पक्का करें' : 'Confirm Delivery Area';
      }
      if (_currentPage == 4) {
        return isHi ? 'आवेदन जमा करें' : 'Submit Application';
      }
      return isHi ? 'आगे बढ़ें' : 'Next Step';
    }

    return Scaffold(
      appBar: AppBar(
        leading: _currentPage > 0
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  _pageController.previousPage(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOut,
                  );
                  setState(() => _currentPage -= 1);
                  _persistDraft();
                },
              )
            : null,
        automaticallyImplyLeading: false,
        title: Text(
          isHi ? 'डिलीवरी पार्टनर पंजीकरण' : 'Delivery Partner Onboarding',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: isHi ? 'लॉग आउट' : 'Sign Out',
            onPressed: () async {
              await state.logout();
              if (!context.mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
                (r) => false,
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            color: const Color(0xFF1E3A8A).withValues(alpha: 0.07),
            child: Column(
              children: [
                LinearProgressIndicator(
                  value: (_currentPage + 1) / 5.0,
                  backgroundColor: Colors.grey.shade300,
                  color: const Color(0xFF1E3A8A),
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(3),
                ),
                const SizedBox(height: 8),
                Row(
                  children: List.generate(5, (idx) {
                    final isDone = idx < _currentPage;
                    final isCurr = idx == _currentPage;
                    return Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircleAvatar(
                            radius: 9,
                            backgroundColor: isCurr
                                ? const Color(0xFF1E3A8A)
                                : (isDone ? GBColors.success : Colors.grey.shade300),
                            child: isDone
                                ? const Icon(Icons.check, size: 11, color: Colors.white)
                                : Text(
                                    '${idx + 1}',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: isCurr ? Colors.white : Colors.black54,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              stepTitles[idx],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: isCurr ? FontWeight.w800 : FontWeight.w500,
                                color: isCurr ? const Color(0xFF1E3A8A) : Colors.grey.shade700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),

          if (state.isRejected && (state.rejectionReason ?? '').trim().isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.red.shade400),
              ),
              child: Text(
                isHi
                    ? 'सुधार निर्देश: ${state.rejectionReason}'
                    : 'Admin Correction Note: ${state.rejectionReason}',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.red.shade900),
              ),
            ),

          Expanded(
            child: PageView(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildStep0VehicleDetails(isHi),
                _buildStep1DeliveryArea(isHi),
                _buildStep2IdentityQr(state, isHi),
                _buildStep3PayoutMethod(state, isHi),
                _buildStep4ReviewAndSubmit(state, isHi),
              ],
            ),
          ),

          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: GBPrimaryButton(
                label: nextCtaLabel(),
                isLoading: _isSubmitting,
                onPressed: _onNext,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStep0VehicleDetails(bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          isHi ? 'अपना डिलीवरी वाहन चुनें' : 'Select Your Delivery Vehicle',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          isHi
              ? 'अपनी डिलीवरी सवारी चुनें। मोटरसाइकिल/स्कूटर के लिए केवल गाड़ी व लाइसेंस नंबर दर्ज करें।'
              : 'Choose how you will deliver orders. No extra manual personal fields needed — your legal name is verified via Aadhaar QR.',
          style: const TextStyle(fontSize: 13, color: Colors.grey),
        ),
        const SizedBox(height: 20),

        _vehicleOptionCard(
          value: 'Motorcycle',
          title: isHi ? 'मोटरसाइकिल' : 'Motorcycle',
          subtitle: isHi ? 'लंबे 8 किमी रूट के लिए उपयुक्त' : 'Best for full 8 km rural routes',
          icon: Icons.two_wheeler_rounded,
        ),
        const SizedBox(height: 10),
        _vehicleOptionCard(
          value: 'Scooter',
          title: isHi ? 'स्कूटर / स्कूटी' : 'Scooter',
          subtitle: isHi ? 'बाज़ार और गाँव की गलियों के लिए आसान' : 'Easy for village streets and market hops',
          icon: Icons.moped_rounded,
        ),
        const SizedBox(height: 10),
        _vehicleOptionCard(
          value: 'Bicycle',
          title: isHi ? 'साइकिल' : 'Bicycle',
          subtitle: isHi ? 'ड्राइविंग लाइसेंस या आरसी की आवश्यकता नहीं' : 'No driving licence or RC required',
          icon: Icons.pedal_bike_rounded,
        ),
        const SizedBox(height: 10),
        _vehicleOptionCard(
          value: 'Electric Cycle',
          title: isHi ? 'इलेक्ट्रिक साइकिल' : 'Electric Cycle',
          subtitle: isHi ? 'बिना ईंधन किफायती डिलीवरी' : 'Zero-fuel rural deliveries',
          icon: Icons.electric_bike_rounded,
        ),

        if (_isMotorized) ...[
          const SizedBox(height: 20),
          TextField(
            key: const Key('runner_vehicle_number_field'),
            controller: _vehicleNumberCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: isHi ? 'गाड़ी नंबर *' : 'Vehicle Registration Number *',
              hintText: 'BR-06-AB-1234',
              prefixIcon: const Icon(Icons.pin_outlined),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => _persistDraft(),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('runner_dl_number_field'),
            controller: _dlNumberCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: isHi ? 'ड्राइविंग लाइसेंस नंबर *' : 'Driving Licence Number *',
              hintText: 'DL-06-20220012345',
              prefixIcon: const Icon(Icons.credit_card_outlined),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => _persistDraft(),
          ),
        ] else ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: GBColors.success.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: GBColors.success.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_outline, color: GBColors.success),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isHi
                        ? 'साइकिल डिलीवरी के लिए ड्राइविंग लाइसेंस आवश्यक नहीं है।'
                        : 'Driving licence is not required for bicycle delivery.',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _vehicleOptionCard({
    required String value,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final selected = _vehicleType == value;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      key: Key('vehicle_option_${value.toLowerCase().replaceAll(" ", "_")}'),
      onTap: () {
        setState(() => _vehicleType = value);
        _persistDraft();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? const Color(0xFF1E3A8A) : Colors.grey.shade300,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: selected ? const Color(0xFF1E3A8A) : Colors.grey.shade700, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                  Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            ),
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? const Color(0xFF1E3A8A) : Colors.grey,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStep1DeliveryArea(bool isHi) {
    final areaName = _villageCtrl.text.trim().isNotEmpty
        ? _villageCtrl.text.trim()
        : (isHi ? 'आपका केंद्र गाँव' : 'Selected Village');

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          isHi ? 'अपना डिलीवरी क्षेत्र चुनें' : 'Choose Your Delivery Area',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          isHi
              ? 'आप किसी भी गाँव या ग्राम पंचायत को अपना केंद्र चुन सकते हैं। आपको इसके 8 किमी दायरे के सभी योग्य ऑर्डर मिलेंगे।'
              : 'Pick where you want to work. You will see eligible jobs from shops within 8 km of this center area — regardless of your live GPS.',
          style: const TextStyle(fontSize: 13, color: Colors.grey),
        ),
        const SizedBox(height: 14),

        TextField(
          key: const Key('runner_wizard_area_search'),
          controller: _areaSearchCtrl,
          onChanged: _onAreaSearchChanged,
          decoration: InputDecoration(
            hintText: isHi ? 'गाँव, ग्राम पंचायत या पिन खोजें...' : 'Search Village / Gram Panchayat...',
            prefixIcon: const Icon(Icons.search, color: Color(0xFF1E3A8A)),
            suffixIcon: _isSearchingPlace
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : null,
            border: const OutlineInputBorder(),
          ),
        ),
        if (_placeResults.isNotEmpty)
          Material(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              margin: const EdgeInsets.only(top: 6),
              constraints: const BoxConstraints(maxHeight: 190),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _placeResults.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, idx) {
                  final item = _placeResults[idx];
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.place_outlined, color: Color(0xFF1E3A8A)),
                    title: Text(
                      (item['village'] ?? item['display_name'] ?? '').toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [item['block'], item['district'], item['state'], item['pin_code']]
                          .where((e) => e != null && e.toString().trim().isNotEmpty)
                          .join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _pickAreaSuggestion(item),
                  );
                },
              ),
            ),
          ),
        const SizedBox(height: 12),

        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            key: const Key('btn_runner_use_current_location'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            onPressed: _isLocating ? null : _detectCurrentAreaGps,
            icon: _isLocating
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.my_location_rounded),
            label: Text(
              isHi ? 'मेरा वर्तमान स्थान उपयोग करें' : 'Use My Current Location',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('btn_open_runner_area_map'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF1E3A8A),
              side: const BorderSide(color: Color(0xFF1E3A8A), width: 1.4),
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            onPressed: _openAreaMapPicker,
            icon: const Icon(Icons.map_outlined),
            label: Text(
              isHi ? 'मानचित्र पर 8 किमी क्षेत्र चुनें' : 'Choose on Map (8 km radius)',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(height: 14),

        if (_serviceAreaConfirmed && _serviceAreaLat != null && _serviceAreaLng != null)
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: GBColors.success.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: GBColors.success.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                const Icon(Icons.radar_rounded, color: GBColors.success, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHi ? 'चयनित डिलीवरी क्षेत्र' : 'Selected Delivery Area',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: GBColors.success),
                      ),
                      Text(
                        isHi
                            ? '$areaName के 8 किमी के भीतर डिलीवरी (${_serviceAreaLat!.toStringAsFixed(4)}, ${_serviceAreaLng!.toStringAsFixed(4)})'
                            : 'Deliver within 8 km of $areaName (${_serviceAreaLat!.toStringAsFixed(4)}, ${_serviceAreaLng!.toStringAsFixed(4)})',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

        TextField(
          key: const Key('runner_area_state_field'),
          controller: _stateCtrl,
          onChanged: (_) {
            _userEditedAreaFields.add('state');
            _persistDraft();
          },
          decoration: InputDecoration(
            labelText: isHi ? 'राज्य' : 'State',
            prefixIcon: const Icon(Icons.flag_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('runner_area_district_field'),
          controller: _districtCtrl,
          onChanged: (_) {
            _userEditedAreaFields.add('district');
            _persistDraft();
          },
          decoration: InputDecoration(
            labelText: isHi ? 'जिला *' : 'District *',
            prefixIcon: const Icon(Icons.map_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('runner_area_block_field'),
          controller: _blockCtrl,
          onChanged: (_) {
            _userEditedAreaFields.add('block');
            _persistDraft();
          },
          decoration: InputDecoration(
            labelText: isHi ? 'प्रखंड / तहसील' : 'Block / Tehsil',
            prefixIcon: const Icon(Icons.location_city_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('runner_area_village_field'),
          controller: _villageCtrl,
          onChanged: (_) {
            _userEditedAreaFields.add('village');
            _persistDraft();
          },
          decoration: InputDecoration(
            labelText: isHi ? 'मुख्य गाँव / ग्राम पंचायत *' : 'Center Village / Market *',
            prefixIcon: const Icon(Icons.home_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('runner_area_panchayat_field'),
          controller: _panchayatCtrl,
          onChanged: (_) {
            _userEditedAreaFields.add('panchayat');
            _persistDraft();
          },
          decoration: InputDecoration(
            labelText: isHi ? 'ग्राम पंचायत' : 'Gram Panchayat',
            prefixIcon: const Icon(Icons.account_balance_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('runner_area_pin_field'),
          controller: _pinCodeCtrl,
          keyboardType: TextInputType.number,
          maxLength: 6,
          onChanged: _onPinChanged,
          decoration: InputDecoration(
            labelText: isHi ? 'पिन कोड' : 'PIN Code',
            counterText: '',
            prefixIcon: const Icon(Icons.pin_drop_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  Future<void> _handleRetryScan() async {
    setState(() {
      _qrStatus = AadhaarQrScanStatus.readyToScan;
      _qrErrorMessage = null;
      _needsPdfPassword = false;
    });
    await _handleScanWithCamera();
  }

  Widget _buildStep2IdentityQr(RunnerAppState state, bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        AadhaarQrKycSection(
          isHindi: isHi,
          status: _qrStatus,
          consentAccepted: _identityConsent,
          onConsentChanged: (val) {
            setState(() => _identityConsent = val);
            _persistDraft();
          },
          onScanWithCamera: _handleScanWithCamera,
          onUploadDocument: _handleUploadAadhaarFile,
          onRetry: _handleRetryScan,
          verifiedName: _verifiedFullName ?? state.verifiedIdentityName,
          maskedAadhaar: _verifiedMaskedAadhaar,
          dob: _verifiedDob,
          gender: _verifiedGender,
          addressSummary: _verifiedAddressSummary,
          errorMessage: _qrErrorMessage,
          selectedFileName: _selectedKycFileName,
          needsPdfPassword: _needsPdfPassword,
          pdfPasswordController: _pdfPasswordCtrl,
          onSubmitPdfPassword: _pendingEncryptedPdfFile == null
              ? null
              : () => _submitPickedFile(
                    _pendingEncryptedPdfFile!,
                    pdfPassword: _pdfPasswordCtrl.text.trim(),
                  ),
          manualReviewRequested: _manualKycReviewRequested,
          onRequestManualReview: () {
            setState(() => _manualKycReviewRequested = !_manualKycReviewRequested);
            _persistDraft();
          },
        ),
        if (_manualKycReviewRequested && _qrStatus != AadhaarQrScanStatus.verified) ...[
          const SizedBox(height: 14),
          TextField(
            key: const Key('runner_manual_legal_name_field'),
            controller: _manualLegalNameCtrl,
            onChanged: (_) => _persistDraft(),
            decoration: InputDecoration(
              labelText: isHi ? 'पूरा कानूनी नाम (मैनुअल समीक्षा हेतु) *' : 'Full Legal Name (For Manual Admin Review) *',
              prefixIcon: const Icon(Icons.person_outline),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStep3PayoutMethod(RunnerAppState state, bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PartnerPayoutMethodSection(
          isHindi: isHi,
          isUpiMode: _isUpiMode,
          isBusinessPartner: false,
          isHolderPrefilledFromAadhaar: (_verifiedFullName ?? state.verifiedIdentityName ?? '').isNotEmpty,
          onModeChanged: (isUpi) {
            setState(() => _isUpiMode = isUpi);
            _persistDraft();
          },
          holderController: _accountHolderCtrl,
          accountNumberController: _accountNumberCtrl,
          confirmAccountController: _confirmAccountCtrl,
          ifscController: _ifscCtrl,
          upiController: _upiCtrl,
          isLookingUpIfsc: _isLookingUpIfsc,
          resolvedBankName: _resolvedBankName,
          resolvedBranchName: _resolvedBranchName,
          ifscStatusMessage: _ifscLookupNote,
          verificationStatusCode: state.payoutVerificationStatus,
          onChanged: () {
            if (_accountHolderCtrl.text.trim().isNotEmpty) {
              _holderEditedManually = true;
            }
            if (_ifscCtrl.text.trim().length == 11) {
              _onIfscChanged(_ifscCtrl.text);
            } else {
              _persistDraft();
              setState(() {});
            }
          },
        ),
      ],
    );
  }

  Widget _buildStep4ReviewAndSubmit(RunnerAppState state, bool isHi) {
    final hasVerifiedQr = _qrStatus == AadhaarQrScanStatus.verified || state.isAadhaarVerified;
    final fullName = _verifiedFullName ??
        state.verifiedIdentityName ??
        (_manualKycReviewRequested && _manualLegalNameCtrl.text.trim().isNotEmpty
            ? _manualLegalNameCtrl.text.trim()
            : null) ??
        state.currentUser?.name ??
        '';
    final acctDigits = _accountNumberCtrl.text.replaceAll(RegExp(r'\D'), '');
    final maskedAcct = acctDigits.length >= 4
        ? 'XXXX${acctDigits.substring(acctDigits.length - 4)} (${_ifscCtrl.text.trim().toUpperCase()})'
        : _ifscCtrl.text.trim().toUpperCase();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          isHi ? 'समीक्षा करें और सबमिट करें' : 'Review & Submit',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          isHi
              ? 'सबमिट करने से पहले वाहन, 8 किमी क्षेत्र, आधार QR और भुगतान विवरण जांचें।'
              : 'Review your vehicle, 8 km delivery area, verified Aadhaar QR identity, and payout method.',
          style: const TextStyle(fontSize: 13, color: Colors.grey),
        ),
        const SizedBox(height: 16),

        _reviewCard(
          isHi ? 'वाहन विवरण' : 'Vehicle Details',
          [
            _reviewLine(isHi ? 'प्रकार' : 'Vehicle Type', _vehicleType),
            if (_isMotorized) _reviewLine(isHi ? 'वाहन नंबर' : 'Number', _vehicleNumberCtrl.text.trim().toUpperCase()),
            if (_isMotorized) _reviewLine(isHi ? 'लाइसेंस' : 'DL Number', _dlNumberCtrl.text.trim().toUpperCase()),
          ],
        ),
        const SizedBox(height: 12),

        _reviewCard(
          isHi ? 'डिलीवरी कार्य क्षेत्र (8 किमी)' : 'Delivery Area (8 km Radius)',
          [
            _reviewLine(
              isHi ? 'मुख्य केंद्र' : 'Center Area',
              'Deliver within 8 km of ${_villageCtrl.text.trim()}',
            ),
            if (_panchayatCtrl.text.trim().isNotEmpty)
              _reviewLine(isHi ? 'ग्राम पंचायत' : 'Gram Panchayat', _panchayatCtrl.text.trim()),
            _reviewLine(
              isHi ? 'ब्लॉक / जिला' : 'Block / District',
              '${_blockCtrl.text.trim().isNotEmpty ? "${_blockCtrl.text.trim()}, " : ""}${_districtCtrl.text.trim()}',
            ),
          ],
        ),
        const SizedBox(height: 12),

        _reviewCard(
          hasVerifiedQr
              ? (isHi ? 'आधार सुरक्षित QR पहचान' : 'Verified Identity (Aadhaar QR)')
              : (isHi ? 'पहचान समीक्षा (मैनुअल एडमिन जांच)' : 'Identity Verification (Manual Admin Review)'),
          [
            _reviewLine(isHi ? 'कानूनी नाम' : (hasVerifiedQr ? 'Verified Name' : 'Submitted Name'), fullName),
            if (_verifiedMaskedAadhaar != null)
              _reviewLine(isHi ? 'आधार' : 'Masked Aadhaar', _verifiedMaskedAadhaar!),
            _reviewLine(
              isHi ? 'सत्यापन स्थिति' : 'KYC Status',
              hasVerifiedQr
                  ? (isHi ? 'डिजिटल हस्ताक्षर सत्यापित • एडमिन समीक्षा लंबित' : 'UIDAI Signature Verified • Pending Admin Review')
                  : (isHi ? 'आधार QR सत्यापित नहीं • मैनुअल एडमिन समीक्षा' : 'Aadhaar QR Not Verified • Pending Manual Admin Review'),
            ),
          ],
        ),
        const SizedBox(height: 12),

        _reviewCard(
          isHi ? 'भुगतान विवरण' : 'Payout Method',
          [
            _reviewLine(
              isHi ? 'माध्यम' : 'Method',
              _isUpiMode ? (isHi ? 'यूपीआई आईडी' : 'UPI ID') : (isHi ? 'बैंक खाता' : 'Bank Account'),
            ),
            _reviewLine(
              isHi ? 'खाता / यूपीआई' : 'Destination',
              _isUpiMode ? _upiCtrl.text.trim() : maskedAcct,
            ),
            _reviewLine(
              isHi ? 'सत्यापन स्थिति' : 'Status',
              isHi ? 'सत्यापन लंबित' : 'Pending Verification',
            ),
          ],
        ),
        const SizedBox(height: 16),

        CheckboxListTile(
          key: const Key('runner_authenticity_checkbox'),
          value: _authenticityConsent,
          contentPadding: EdgeInsets.zero,
          activeColor: const Color(0xFF1E3A8A),
          title: Text(
            isHi
                ? 'मैं घोषणा करता हूँ कि मेरे द्वारा दी गई सभी पहचान, क्षेत्र और वाहन जानकारी सत्य है।'
                : 'I declare that all submitted identity, delivery area, vehicle, and payout details are accurate.',
            style: const TextStyle(fontSize: 12.5),
          ),
          onChanged: (val) {
            setState(() => _authenticityConsent = val ?? false);
            _persistDraft();
          },
        ),
      ],
    );
  }

  Widget _reviewCard(String title, List<Widget> rows) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Color(0xFF1E3A8A))),
          const Divider(height: 14),
          ...rows,
        ],
      ),
    );
  }

  Widget _reviewLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey))),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              value.isEmpty ? '-' : value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
