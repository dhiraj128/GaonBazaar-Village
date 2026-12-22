import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:file_picker/file_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localization/localization.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/vendor_state.dart';
import '../theme/vendor_theme.dart';
import '../widgets/aadhaar_qr_camera_sheet.dart';
import 'store_location_picker_screen.dart';
import 'vendor_auth_screen.dart';
import 'vendor_pending_approval_screen.dart';

class VendorOnboardingWizard extends StatefulWidget {
  final Future<String?> Function()? onCaptureQrWithCamera;
  final Future<PickedKycFile?> Function()? onPickDocumentFile;
  final Future<PickedKycFile?> Function()? onPickManualFrontFile;
  final Future<PickedKycFile?> Function()? onPickManualBackFile;
  final Future<PickedKycFile?> Function()? onPickManualSelfieFile;
  final Future<PickedKycFile?> Function(String slot)? onPickManualCameraFile;
  final Future<PickedKycFile?> Function(String slot)? onPickManualGalleryFile;
  final Future<bool> Function(Uri uri)? onLaunchUidaiUrl;

  const VendorOnboardingWizard({
    super.key,
    this.onCaptureQrWithCamera,
    this.onPickDocumentFile,
    this.onPickManualFrontFile,
    this.onPickManualBackFile,
    this.onPickManualSelfieFile,
    this.onPickManualCameraFile,
    this.onPickManualGalleryFile,
    this.onLaunchUidaiUrl,
  });

  @override
  State<VendorOnboardingWizard> createState() => _VendorOnboardingWizardState();
}

class _VendorOnboardingWizardState extends State<VendorOnboardingWizard>
    with WidgetsBindingObserver {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  String? _activeDraftUserId;
  bool _isSubmitting = false;
  bool _isGpsLoading = false;
  bool _isSearchingPlace = false;
  bool _isLookingUpIfsc = false;

  // Step 0: Store Details (No manual Owner Name — sourced from Aadhaar QR on Step 2)
  final _shopNameCtrl = TextEditingController();
  final _fssaiCtrl = TextEditingController();
  final _gstCtrl = TextEditingController();
  String _category = 'Grocery';

  static const List<Map<String, String>> _fallbackCategories = [
    {'id': 'Grocery', 'en': 'Grocery & Ration', 'hi': 'किराना व राशन'},
    {'id': 'Vegetables', 'en': 'Fresh Vegetables', 'hi': 'ताज़ी सब्ज़ी'},
    {'id': 'Fruits', 'en': 'Fresh Fruits', 'hi': 'ताज़े फल'},
    {'id': 'Dairy', 'en': 'Dairy & Milk', 'hi': 'दूध व डेयरी'},
    {'id': 'Food', 'en': 'Prepared Food & Restaurants', 'hi': 'तैयार भोजन व रेस्तरां'},
    {'id': 'Snacks', 'en': 'Snacks & Beverages', 'hi': 'नाश्ता व पेय'},
    {'id': 'Fashion', 'en': 'Fashion & Clothing', 'hi': 'कपड़े व फ़ैशन'},
    {'id': 'Footwear', 'en': 'Footwear & Shoes', 'hi': 'जूते व चप्पल'},
    {'id': 'Mobiles', 'en': 'Mobiles & Tablets', 'hi': 'मोबाइल व टैबलेट'},
    {'id': 'Laptops', 'en': 'Laptops & Computers', 'hi': 'लैपटॉप व कंप्यूटर'},
    {'id': 'Electronics', 'en': 'Electronics & TVs', 'hi': 'इलेक्ट्रॉनिक्स व टीवी'},
    {'id': 'MobileAccessories', 'en': 'Mobile Accessories', 'hi': 'मोबाइल एक्सेसरीज़'},
    {'id': 'HomeAppliances', 'en': 'Home Appliances', 'hi': 'घरेलू उपकरण'},
    {'id': 'Beauty', 'en': 'Beauty & Cosmetics', 'hi': 'ब्यूटी व कॉस्मेटिक्स'},
    {'id': 'Pooja', 'en': 'Pooja & Festivals', 'hi': 'पूजा सामग्री'},
    {'id': 'Electrical', 'en': 'Electricals', 'hi': 'इलेक्ट्रिकल व बिजली'},
    {'id': 'PersonalCare', 'en': 'Personal Care', 'hi': 'पर्सनल केयर'},
    {'id': 'Cleaning', 'en': 'Cleaning Products', 'hi': 'सफ़ाई व स्वच्छता'},
    {'id': 'Household', 'en': 'Household & Agri', 'hi': 'घरेलू व कृषि सामान'},
    {'id': 'Kitchen', 'en': 'Home & Kitchen', 'hi': 'घर व रसोई'},
    {'id': 'Stationery', 'en': 'Stationery & Books', 'hi': 'स्टेशनरी व किताबें'},
  ];

  // Step 1: Store Location
  final _placeSearchCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _districtCtrl = TextEditingController();
  final _blockCtrl = TextEditingController();
  final _villageCtrl = TextEditingController();
  final _panchayatCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  final _pinCodeCtrl = TextEditingController();
  final Set<String> _userEditedLocFields = <String>{};
  List<Map<String, dynamic>> _placeResults = <Map<String, dynamic>>[];
  Timer? _searchDebounce;
  double? _latitude;
  double? _longitude;
  bool _locationConfirmed = false;

  // Step 2: Aadhaar Secure QR Verification or Manual Review Submission
  AadhaarQrScanStatus _qrStatus = AadhaarQrScanStatus.readyToScan;
  bool _identityConsent = false;
  String? _verifiedOwnerName;
  String? _verifiedMaskedAadhaar;
  String? _verifiedDob;
  String? _verifiedGender;
  String? _verifiedAddressSummary;
  String? _qrErrorMessage;
  String? _selectedKycFileName;
  PickedKycFile? _pendingEncryptedPdfFile;
  bool _needsPdfPassword = false;
  final _pdfPasswordCtrl = TextEditingController();

  // Manual Aadhaar fallback controllers (Option 2)
  final _manualNameCtrl = TextEditingController();
  final _manualDobCtrl = TextEditingController();
  final _manualLast4Ctrl = TextEditingController();
  PickedKycFile? _manualFrontFile;
  PickedKycFile? _manualBackFile;
  String? _manualSubmittedDob;
  String? _manualSubmittedMaskedAadhaar;

  // Step 3: Payout Setup (Bank Account OR Business UPI ID)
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
    _loadSavedDraftAndStore();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uid = VendorStateProvider.of(context).currentUser?.id;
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
    _shopNameCtrl.dispose();
    _fssaiCtrl.dispose();
    _gstCtrl.dispose();
    _placeSearchCtrl.dispose();
    _stateCtrl.dispose();
    _districtCtrl.dispose();
    _blockCtrl.dispose();
    _villageCtrl.dispose();
    _panchayatCtrl.dispose();
    _landmarkCtrl.dispose();
    _pinCodeCtrl.dispose();
    _pdfPasswordCtrl.dispose();
    _manualNameCtrl.dispose();
    _manualDobCtrl.dispose();
    _manualLast4Ctrl.dispose();
    _accountHolderCtrl.dispose();
    _accountNumberCtrl.dispose();
    _confirmAccountCtrl.dispose();
    _ifscCtrl.dispose();
    _upiCtrl.dispose();
    super.dispose();
  }

  String _normalizeCategoryId(String? raw, List<Map<String, String>> items) {
    final clean = (raw ?? '').trim();
    if (clean.isEmpty) return items.first['id']!;
    if (items.any((e) => e['id'] == clean)) return clean;
    final low = clean.toLowerCase();
    if (low.contains('kirana') || low.contains('general')) return 'Grocery';
    if (low.contains('veg')) return 'Vegetables';
    if (low.contains('dairy') || low.contains('milk')) return 'Dairy';
    if (low.contains('pooja')) return 'Pooja';
    if (low.contains('elec') || low.contains('hard')) return 'Electrical';
    if (low.contains('agri') || low.contains('house')) return 'Household';
    return items.first['id']!;
  }

  List<Map<String, String>> _buildCategoryOptions(VendorAppState state) {
    if (state.categories.isEmpty) return _fallbackCategories;
    final seen = <String>{};
    final out = <Map<String, String>>[];
    for (final c in state.categories) {
      if (c.id.trim().isNotEmpty && seen.add(c.id)) {
        out.add({'id': c.id, 'en': c.nameEn, 'hi': c.nameHi});
      }
    }
    for (final fb in _fallbackCategories) {
      if (seen.add(fb['id']!)) {
        out.add(fb);
      }
    }
    return out;
  }

  String? _draftKeyForUser(String? userId) {
    final clean = (userId ?? '').trim();
    if (clean.isEmpty) return null;
    return 'gb_v_onboarding_draft_v2_$clean';
  }

  Future<void> _loadSavedDraftAndStore() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final state = VendorStateProvider.of(context);
    final existing = state.myStore;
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
      _shopNameCtrl.text = pickStr('shop_name', existing?.shopName);
      final rawCat = (draft['category']?.toString().trim().isNotEmpty == true)
          ? draft['category'].toString()
          : existing?.category;
      _category = _normalizeCategoryId(rawCat, _buildCategoryOptions(state));

      _fssaiCtrl.text = pickStr('fssai', existing?.fssaiLicense);
      _gstCtrl.text = pickStr('gst', existing?.gstNumber);

      _stateCtrl.text = pickStr('state', existing?.state);
      _districtCtrl.text = pickStr('district', existing?.district);
      _blockCtrl.text = pickStr('block', existing?.block);
      _villageCtrl.text = pickStr('village', existing?.village);
      _panchayatCtrl.text = pickStr('panchayat', existing?.panchayat);
      _landmarkCtrl.text = pickStr('landmark', existing?.landmark);
      _pinCodeCtrl.text = pickStr('pin_code', existing?.pinCode);

      if (draft['edited_fields'] is List) {
        _userEditedLocFields.addAll(
          (draft['edited_fields'] as List).map((e) => e.toString()),
        );
      }

      final lat = (draft['lat'] as num?)?.toDouble() ?? existing?.latitude;
      final lng = (draft['lng'] as num?)?.toDouble() ?? existing?.longitude;
      if (lat != null && lng != null && !(lat == 0.0 && lng == 0.0)) {
        _latitude = lat;
        _longitude = lng;
        _locationConfirmed = (draft['location_confirmed'] as bool?) ?? true;
      } else {
        _locationConfirmed = (draft['location_confirmed'] as bool?) ?? false;
      }

      if (state.isAadhaarVerified || draft['qr_verified'] == true) {
        _qrStatus = AadhaarQrScanStatus.verified;
        _identityConsent = true;
        _verifiedOwnerName = state.verifiedIdentityName ??
            (draft['verified_owner_name']?.toString().trim().isNotEmpty == true
                ? draft['verified_owner_name'].toString().trim()
                : state.currentUser?.name);
        _verifiedMaskedAadhaar = draft['verified_masked_aadhaar']?.toString();
        _verifiedDob = draft['verified_dob']?.toString() ?? state.currentUser?.aadhaarDob;
        _verifiedGender = draft['verified_gender']?.toString();
        _verifiedAddressSummary = draft['verified_address']?.toString();
      } else if (state.isManualKycSubmitted || draft['manual_kyc_submitted'] == true) {
        _qrStatus = AadhaarQrScanStatus.manualSubmitted;
        _identityConsent = true;
        _verifiedOwnerName = state.submittedIdentityName ??
            (draft['manual_name']?.toString().trim().isNotEmpty == true
                ? draft['manual_name'].toString().trim()
                : state.currentUser?.name);
        _manualSubmittedDob = state.currentUser?.aadhaarDob ?? draft['manual_dob']?.toString();
        _manualSubmittedMaskedAadhaar = draft['manual_masked_aadhaar']?.toString();
        _manualNameCtrl.text = pickStr('manual_name', _verifiedOwnerName);
        _manualDobCtrl.text = pickStr('manual_dob', _manualSubmittedDob);
        _manualLast4Ctrl.text = draft['manual_last4']?.toString() ?? '';
      } else {
        _identityConsent = (draft['identity_consent'] as bool?) ?? false;
        _manualNameCtrl.text = draft['manual_name']?.toString() ?? '';
        _manualDobCtrl.text = draft['manual_dob']?.toString() ?? '';
        _manualLast4Ctrl.text = draft['manual_last4']?.toString() ?? '';
      }

      final storedUpi = state.linkedUpiId;
      final savedIsUpi = draft['is_upi_mode'] as bool?;
      _isUpiMode = savedIsUpi ?? (existing?.payoutMethod == 'upi' || storedUpi.isNotEmpty);
      _upiCtrl.text = pickStr('upi_id', storedUpi);
      _accountHolderCtrl.text = pickStr(
        'account_holder_name',
        _verifiedOwnerName ?? existing?.ownerName ?? state.currentUser?.name,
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
        'shop_name': _shopNameCtrl.text.trim(),
        'category': _category,
        'fssai': _fssaiCtrl.text.trim(),
        'gst': _gstCtrl.text.trim(),
        'state': _stateCtrl.text.trim(),
        'district': _districtCtrl.text.trim(),
        'block': _blockCtrl.text.trim(),
        'village': _villageCtrl.text.trim(),
        'panchayat': _panchayatCtrl.text.trim(),
        'landmark': _landmarkCtrl.text.trim(),
        'pin_code': _pinCodeCtrl.text.trim(),
        'edited_fields': _userEditedLocFields.toList(),
        if (_latitude != null) 'lat': _latitude,
        if (_longitude != null) 'lng': _longitude,
        'location_confirmed': _locationConfirmed,
        'identity_consent': _identityConsent,
        'qr_verified': _qrStatus == AadhaarQrScanStatus.verified,
        'manual_kyc_submitted': _qrStatus == AadhaarQrScanStatus.manualSubmitted,
        'manual_name': _manualNameCtrl.text.trim(),
        'manual_dob': _manualDobCtrl.text.trim(),
        'manual_last4': _manualLast4Ctrl.text.trim(),
        if (_manualSubmittedMaskedAadhaar != null)
          'manual_masked_aadhaar': _manualSubmittedMaskedAadhaar,
        if (_verifiedOwnerName != null) 'verified_owner_name': _verifiedOwnerName,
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
        'gb_v_pdf_page',
        'gb_v_pdf_shop',
        'gb_v_pdf_cat',
        'gb_v_pdf_state',
        'gb_v_pdf_district',
        'gb_v_pdf_block',
        'gb_v_pdf_village',
        'gb_v_pdf_panchayat',
        'gb_v_pdf_landmark',
        'gb_v_pdf_pin',
        'gb_v_pdf_lat',
        'gb_v_pdf_lng',
        'gb_v_pdf_gps',
        'gb_v_pdf_is_upi',
        'gb_v_pdf_holder',
        'gb_v_pdf_acct',
        'gb_v_pdf_acct_confirm',
        'gb_v_pdf_ifsc',
        'gb_v_pdf_upi',
        'gb_v_pdf_fssai',
        'gb_v_pdf_gst',
      ];
      for (final k in legacyKeys) {
        if (prefs.containsKey(k)) await prefs.remove(k);
      }
    } catch (_) {}
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: GBColors.error),
    );
  }

  void _applyGeocodedLocation(Map<String, dynamic> data, {bool forceOverwrite = false}) {
    final stateName = (data['state'] ?? '').toString().trim();
    final district = (data['district'] ?? '').toString().trim();
    final block = (data['block'] ?? '').toString().trim();
    final village = (data['village'] ?? '').toString().trim();
    final panchayat = (data['panchayat'] ?? data['gram_panchayat'] ?? '').toString().trim();
    final landmark = (data['landmark'] ?? '').toString().trim();
    final pinCode = (data['pin_code'] ?? data['pincode'] ?? '').toString().trim();

    if (forceOverwrite) _userEditedLocFields.clear();
    if (stateName.isNotEmpty && (forceOverwrite || !_userEditedLocFields.contains('state'))) {
      _stateCtrl.text = stateName;
    }
    if (district.isNotEmpty && (forceOverwrite || !_userEditedLocFields.contains('district'))) {
      _districtCtrl.text = district;
    }
    if (block.isNotEmpty && (forceOverwrite || !_userEditedLocFields.contains('block'))) {
      _blockCtrl.text = block;
    }
    if (village.isNotEmpty &&
        (forceOverwrite ||
            (!_userEditedLocFields.contains('village') &&
                (_villageCtrl.text.trim().isEmpty ||
                    village.toLowerCase() != block.toLowerCase())))) {
      _villageCtrl.text = village;
    }
    if (panchayat.isNotEmpty && (forceOverwrite || !_userEditedLocFields.contains('panchayat'))) {
      _panchayatCtrl.text = panchayat;
    }
    if (landmark.isNotEmpty && (forceOverwrite || !_userEditedLocFields.contains('landmark'))) {
      _landmarkCtrl.text = landmark;
    }
    if (pinCode.isNotEmpty && (forceOverwrite || !_userEditedLocFields.contains('pin'))) {
      _pinCodeCtrl.text = pinCode;
    }
  }

  void _onPlaceSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final q = raw.trim();
    if (q.length < 2) {
      setState(() {
        _placeResults = <Map<String, dynamic>>[];
        _isSearchingPlace = false;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () => _searchStorePlace(q));
  }

  Future<void> _searchStorePlace(String query) async {
    if (!mounted) return;
    setState(() => _isSearchingPlace = true);
    final state = VendorStateProvider.of(context);
    final res = await state.apiClient.searchAddressPlaces(
      query,
      lat: _latitude ?? 26.2230,
      lng: _longitude ?? 85.3520,
    );
    if (!mounted) return;
    setState(() {
      _isSearchingPlace = false;
      _placeResults = res.isSuccess && res.data != null ? res.data! : <Map<String, dynamic>>[];
    });
  }

  void _pickSearchSuggestion(Map<String, dynamic> item) {
    final sLat = (item['latitude'] as num?)?.toDouble();
    final sLng = (item['longitude'] as num?)?.toDouble();
    setState(() {
      _placeResults = <Map<String, dynamic>>[];
      _placeSearchCtrl.text = (item['village'] ?? item['display_name'] ?? '').toString();
      _applyGeocodedLocation(item, forceOverwrite: true);
      if (sLat != null && sLng != null && !(sLat == 0.0 && sLng == 0.0)) {
        _latitude = sLat;
        _longitude = sLng;
        _locationConfirmed = true;
      }
    });
    _persistDraft();
  }

  Future<void> _detectGps() async {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    setState(() => _isGpsLoading = true);

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (!mounted) return;
        setState(() => _isGpsLoading = false);
        _showError(isHi ? 'कृपया मोबाइल लोकेशन सेवा चालू करें' : 'Please turn on GPS location services');
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() => _isGpsLoading = false);
        _showError(isHi
            ? 'दुकान पिन करने के लिए लोकेशन अनुमति आवश्यक है या मानचित्र से चुनें।'
            : 'Location permission denied. Enable permission or choose your store on the map.');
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
        _latitude = pos.latitude;
        _longitude = pos.longitude;
        _locationConfirmed = true;
        _isGpsLoading = false;
        if (rev.isSuccess && rev.data != null) {
          _applyGeocodedLocation(rev.data!);
        }
      });
      await _persistDraft();
    } catch (_) {
      if (!mounted) return;
      setState(() => _isGpsLoading = false);
      _showError(isHi
          ? 'लोकेशन सिग्नल नहीं मिल पाया। कृपया मानचित्र से स्थान चुनें।'
          : 'GPS signal unavailable. Please use Choose Location on Map.');
    }
  }

  Future<void> _openPinPicker() async {
    final picked = await Navigator.of(context).push<VendorPickedStoreLocation>(
      MaterialPageRoute(
        builder: (_) => VendorStoreLocationPickerScreen(
          initialLat: _latitude,
          initialLng: _longitude,
          initialVillage: _villageCtrl.text.trim(),
          initialPanchayat: _panchayatCtrl.text.trim(),
          initialLandmark: _landmarkCtrl.text.trim(),
          initialBlock: _blockCtrl.text.trim(),
          initialDistrict: _districtCtrl.text.trim(),
          initialState: _stateCtrl.text.trim(),
          initialPinCode: _pinCodeCtrl.text.trim(),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _latitude = picked.latitude;
        _longitude = picked.longitude;
        _locationConfirmed = true;
        if (picked.village.isNotEmpty) _villageCtrl.text = picked.village;
        if (picked.panchayat.isNotEmpty) _panchayatCtrl.text = picked.panchayat;
        if (picked.landmark.isNotEmpty) _landmarkCtrl.text = picked.landmark;
        if (picked.block.isNotEmpty) _blockCtrl.text = picked.block;
        if (picked.district.isNotEmpty) _districtCtrl.text = picked.district;
        if (picked.stateName.isNotEmpty) _stateCtrl.text = picked.stateName;
        if (picked.pinCode.isNotEmpty) _pinCodeCtrl.text = picked.pinCode;
      });
      await _persistDraft();
    }
  }

  Future<void> _onPinChanged(String raw) async {
    _userEditedLocFields.add('pin');
    _persistDraft();
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 6) {
      final state = VendorStateProvider.of(context);
      final res = await state.apiClient.lookupPostalPincode(digits);
      if (mounted && res.isSuccess && res.data != null) {
        setState(() => _applyGeocodedLocation(res.data!));
        _persistDraft();
      }
    }
  }

  AadhaarKycLabels _kycLabels(BuildContext context) {
    final loc = GBLocalizations.of(context);
    return AadhaarKycLabels(
      screenTitle: loc.tr('kyc_screen_title'),
      oldCardNotice: loc.tr('kyc_old_card_notice'),
      opt1Title: loc.tr('kyc_opt1_title'),
      opt1Subtitle: loc.tr('kyc_opt1_subtitle'),
      opt1Badge: loc.tr('kyc_opt1_badge'),
      opt2Title: loc.tr('kyc_opt2_title'),
      opt2Subtitle: loc.tr('kyc_opt2_subtitle'),
      opt3Title: loc.tr('kyc_opt3_title'),
      opt3Subtitle: loc.tr('kyc_opt3_subtitle'),
      orDivider: loc.tr('kyc_or_divider'),
      opt4Title: loc.tr('kyc_opt4_title'),
      opt4Subtitle: loc.tr('kyc_opt4_subtitle'),
      manualTitle: loc.tr('kyc_manual_title'),
      manualNameLabel: loc.tr('kyc_manual_name_label'),
      manualNameHint: loc.tr('kyc_manual_name_hint'),
      manualFrontTitle: loc.tr('kyc_manual_front_title'),
      manualBackTitle: loc.tr('kyc_manual_back_title'),
      btnTakePhoto: loc.tr('kyc_btn_take_photo'),
      btnUploadGallery: loc.tr('kyc_btn_upload_gallery'),
      btnSubmitContinue: loc.tr('kyc_btn_submit_continue'),
      btnSubmitting: loc.tr('kyc_btn_submitting'),
      btnRescan: loc.tr('kyc_btn_rescan'),
      btnUnlock: loc.tr('kyc_btn_unlock'),
      pdfPwdTitle: loc.tr('kyc_pdf_pwd_title'),
      pdfPwdDesc: loc.tr('kyc_pdf_pwd_desc'),
      pdfPwdHint: loc.tr('kyc_pdf_pwd_hint'),
      zipShareTitle: loc.tr('kyc_zip_share_title'),
      zipShareDesc: loc.tr('kyc_zip_share_desc'),
      zipShareHint: loc.tr('kyc_zip_share_hint'),
      statusUploadedPending: loc.tr('kyc_status_uploaded_pending'),
      statusUploadedNote: loc.tr('kyc_status_uploaded_note'),
      statusVerified: loc.tr('kyc_status_verified'),
      statusDetecting: loc.tr('kyc_status_detecting'),
      statusDetectingDesc: loc.tr('kyc_status_detecting_desc'),
      statusVerifying: loc.tr('kyc_status_verifying'),
      statusVerifyingDesc: loc.tr('kyc_status_verifying_desc'),
      statusFailed: loc.tr('kyc_status_failed'),
      statusNoQr: loc.tr('kyc_status_no_qr'),
      selectedFile: loc.tr('kyc_selected_file'),
      attached: loc.tr('kyc_attached'),
      verifiedName: loc.tr('kyc_verified_name'),
      submittedName: loc.tr('kyc_submitted_name'),
      maskedAadhaar: loc.tr('kyc_masked_aadhaar'),
      dobGender: loc.tr('kyc_dob_gender'),
      verifiedAddress: loc.tr('kyc_verified_address'),
      errLegacyQr: loc.tr('kyc_err_legacy_qr'),
      errSessionExpired: loc.tr('kyc_err_session_expired'),
      errNoQr: loc.tr('kyc_err_no_qr'),
      errInvalidPwd: loc.tr('kyc_err_invalid_pwd'),
      errPdfPwdRequired: loc.tr('kyc_err_pdf_pwd_required'),
      errShareCodeRequired: loc.tr('kyc_err_share_code_required'),
      errSignature: loc.tr('kyc_err_signature'),
      errNetwork: loc.tr('kyc_err_network'),
      errTimeout: loc.tr('kyc_err_timeout'),
      errUnsupportedFile: loc.tr('kyc_err_unsupported_file'),
      errFileTooLarge: loc.tr('kyc_err_file_too_large'),
      errMissingName: loc.tr('kyc_err_missing_name'),
      errMissingFrontBack: loc.tr('kyc_err_missing_front_back'),
      errBrowserOpen: loc.tr('kyc_err_browser_open'),
      errFileRead: loc.tr('kyc_err_file_read'),
      errAgeUnder18: loc.tr('kyc_err_age_under_18'),
      errInvalidDob: loc.tr('kyc_err_invalid_dob'),
      errGeneric: loc.tr('kyc_err_generic'),
    );
  }

  void _redirectToAuthForExpiredSession() {
    if (!mounted) return;
    final loc = GBLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(loc.tr('kyc_err_session_expired')),
        behavior: SnackBarBehavior.floating,
      ),
    );
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const VendorAuthScreen()),
      (r) => false,
    );
  }

  bool _ensureActiveSession(VendorAppState state) {
    if ((state.authToken ?? '').trim().isEmpty) {
      _redirectToAuthForExpiredSession();
      return false;
    }
    return true;
  }

  Future<void> _handleScanWithCamera() async {
    final state = VendorStateProvider.of(context);
    if (!_ensureActiveSession(state)) return;
    final loc = GBLocalizations.of(context);
    final labels = _kycLabels(context);

    String? rawQr;
    if (widget.onCaptureQrWithCamera != null) {
      rawQr = await widget.onCaptureQrWithCamera!();
    } else {
      rawQr = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => VendorAadhaarQrCameraScreen(isHindi: loc.isHindi),
        ),
      );
    }

    if (!mounted) return;
    if (rawQr == null) return;
    if (rawQr.trim().isEmpty) {
      setState(() {
        _qrStatus = AadhaarQrScanStatus.qrNotDetected;
        _qrErrorMessage = labels.errNoQr;
      });
      return;
    }

    setState(() {
      _identityConsent = true;
      _qrStatus = AadhaarQrScanStatus.qrDetected;
      _qrErrorMessage = null;
      _needsPdfPassword = false;
    });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;
      setState(() => _qrStatus = AadhaarQrScanStatus.verifyingSignature);

      final res = await state.verifyAadhaarQr(qrData: rawQr.trim(), consentAccepted: true);
      if (!mounted) return;
      _handleQrVerifyResult(res, loc.isHindi, labels);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _qrStatus = AadhaarQrScanStatus.verificationFailed;
        _qrErrorMessage = labels.errNetwork;
      });
    }
  }

  Future<void> _handleUploadAadhaarFile() async {
    final state = VendorStateProvider.of(context);
    if (!_ensureActiveSession(state)) return;
    final labels = _kycLabels(context);

    PickedKycFile? picked;
    try {
      if (widget.onPickDocumentFile != null) {
        picked = await widget.onPickDocumentFile!();
      } else {
        final result = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['pdf', 'zip', 'xml', 'png', 'jpg', 'jpeg', 'webp'],
        );
        if (result != null) {
          final bytes = await result.readAsBytes().timeout(const Duration(seconds: 10));
          picked = PickedKycFile(fileName: result.name, bytes: bytes);
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _qrStatus = AadhaarQrScanStatus.verificationFailed;
        _qrErrorMessage = labels.errFileRead;
      });
      return;
    }

    if (!mounted || picked == null) return;
    if (picked.bytes.length > 14 * 1024 * 1024) {
      setState(() {
        _selectedKycFileName = picked!.fileName;
        _qrStatus = AadhaarQrScanStatus.verificationFailed;
        _qrErrorMessage = labels.errFileTooLarge;
      });
      return;
    }
    _identityConsent = true;
    _pendingEncryptedPdfFile = picked;
    _pdfPasswordCtrl.clear();
    await _submitPickedFile(picked, pdfPassword: null);
  }

  Future<void> _submitPickedFile(PickedKycFile file, {String? pdfPassword}) async {
    final state = VendorStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final labels = _kycLabels(context);
    setState(() {
      _selectedKycFileName = file.fileName;
      _qrStatus = AadhaarQrScanStatus.verifyingSignature;
      _qrErrorMessage = null;
    });

    try {
      final isZip = file.fileName.toLowerCase().trim().endsWith('.zip');
      final res = await state.verifyAadhaarQr(
        fileBytes: file.bytes,
        fileName: file.fileName,
        pdfPassword: isZip ? null : pdfPassword,
        shareCode: isZip ? pdfPassword : null,
        consentAccepted: true,
      );
      if (!mounted) return;
      _handleQrVerifyResult(res, loc.isHindi, labels, uploadedFile: file);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _qrStatus = AadhaarQrScanStatus.verificationFailed;
        _qrErrorMessage = labels.errNetwork;
      });
    } finally {
      // Never retain e-Aadhaar PDF passwords or ZIP share codes in controller memory.
      _pdfPasswordCtrl.clear();
    }
  }

  Future<void> _openUidaiPortal() async {
    final labels = _kycLabels(context);
    final uri = Uri.parse(uidaiEaadhhaarDownloadUrl);
    try {
      if (widget.onLaunchUidaiUrl != null) {
        final ok = await widget.onLaunchUidaiUrl!(uri);
        if (!ok && mounted) _showError(labels.errBrowserOpen);
        return;
      }
      bool launched = false;
      try {
        launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        launched = false;
      }
      if (!launched) {
        launched = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
      }
      if (!launched && mounted) {
        _showError(labels.errBrowserOpen);
      }
    } catch (_) {
      if (mounted) _showError(labels.errBrowserOpen);
    }
  }

  Future<PickedKycFile?> _pickManualCameraDoc(String slot) async {
    if (widget.onPickManualCameraFile != null) {
      return widget.onPickManualCameraFile!(slot);
    }
    if (slot == 'front' && widget.onPickManualFrontFile != null) {
      return widget.onPickManualFrontFile!();
    }
    if (slot == 'back' && widget.onPickManualBackFile != null) {
      return widget.onPickManualBackFile!();
    }
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 78,
    );
    if (picked == null) return null;
    final bytes = await picked.readAsBytes().timeout(const Duration(seconds: 10));
    return PickedKycFile(fileName: picked.name, bytes: bytes);
  }

  Future<PickedKycFile?> _pickManualGalleryDoc(String slot, BuildContext sheetContext) async {
    if (widget.onPickManualGalleryFile != null) {
      return widget.onPickManualGalleryFile!(slot);
    }
    if (slot == 'front' && widget.onPickManualFrontFile != null) {
      return widget.onPickManualFrontFile!();
    }
    if (slot == 'back' && widget.onPickManualBackFile != null) {
      return widget.onPickManualBackFile!();
    }
    final loc = GBLocalizations.of(sheetContext);
    final choice = await showModalBottomSheet<String>(
      context: sheetContext,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('btn_pick_gallery_photo_option'),
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(loc.tr('kyc_pick_photo_option')),
              onTap: () => Navigator.of(ctx).pop('photo'),
            ),
            ListTile(
              key: const Key('btn_pick_gallery_pdf_option'),
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: Text(loc.tr('kyc_pick_pdf_option')),
              onTap: () => Navigator.of(ctx).pop('pdf'),
            ),
          ],
        ),
      ),
    );
    if (choice == 'photo') {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 78,
      );
      if (picked == null) return null;
      final bytes = await picked.readAsBytes().timeout(const Duration(seconds: 10));
      return PickedKycFile(fileName: picked.name, bytes: bytes);
    }
    if (choice == 'pdf') {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      if (result == null) return null;
      final bytes = await result.readAsBytes().timeout(const Duration(seconds: 10));
      return PickedKycFile(fileName: result.name, bytes: bytes);
    }
    return null;
  }

  Future<void> _handleOpenManualUpload() async {
    final state = VendorStateProvider.of(context);
    if (!_ensureActiveSession(state)) return;
    final loc = GBLocalizations.of(context);
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (routeCtx) => ManualAadhaarUploadScreen(
          isHindi: loc.isHindi,
          labelsBuilder: _kycLabels,
          appBarColor: VendorPalette.forestDeep,
          initialName: _manualNameCtrl.text,
          initialFrontFile: _manualFrontFile,
          initialBackFile: _manualBackFile,
          onPickCamera: _pickManualCameraDoc,
          onPickGallery: (slot) => _pickManualGalleryDoc(slot, routeCtx),
          onSubmit: ({
            required String fullName,
            required PickedKycFile frontFile,
            required PickedKycFile backFile,
          }) async {
            _manualNameCtrl.text = fullName;
            _manualFrontFile = frontFile;
            _manualBackFile = backFile;
            final res = await state.submitManualAadhaarKyc(
              fullName: fullName,
              frontBytes: frontFile.bytes,
              frontFileName: frontFile.fileName,
              backBytes: backFile.bytes,
              backFileName: backFile.fileName,
              consentAccepted: true,
            );
            if (res['success'] == true) {
              final data = res['data'] as Map<String, dynamic>? ?? <String, dynamic>{};
              final submittedName = (data['name'] ?? fullName).toString().trim();
              final submittedDob = (data['dob'] ?? '').toString().trim();
              final masked = (data['masked_aadhaar'] ?? '').toString().trim();
              if (mounted) {
                setState(() {
                  _identityConsent = true;
                  _qrStatus = AadhaarQrScanStatus.manualSubmitted;
                  _verifiedOwnerName = submittedName;
                  _manualSubmittedDob = submittedDob.isNotEmpty ? submittedDob : null;
                  _manualSubmittedMaskedAadhaar = masked.isNotEmpty ? masked : null;
                  _qrErrorMessage = null;
                  _needsPdfPassword = false;
                  _pendingEncryptedPdfFile = null;
                  if (submittedName.isNotEmpty &&
                      !_holderEditedManually &&
                      _accountHolderCtrl.text.trim().isEmpty) {
                    _accountHolderCtrl.text = submittedName;
                  }
                });
                await _persistDraft();
              }
              return (success: true, error: null, data: data);
            }
            if (res['sessionExpired'] == true) {
              return (
                success: true,
                error: null,
                data: <String, dynamic>{'__session_expired': true},
              );
            }
            return (
              success: false,
              error: (res['error'] ?? '').toString(),
              data: null,
            );
          },
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result['__session_expired'] == true) {
      _redirectToAuthForExpiredSession();
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(GBLocalizations.of(context).tr('kyc_status_uploaded_pending')),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _handleQrVerifyResult(
    Map<String, dynamic> res,
    bool isHi,
    AadhaarKycLabels labels, {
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
        _verifiedOwnerName = name.isNotEmpty ? name : _verifiedOwnerName;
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
      if (res['sessionExpired'] == true) {
        _redirectToAuthForExpiredSession();
        return;
      }
      final err = (res['error'] ?? '').toString();
      final statusCode = res['statusCode'] is int ? res['statusCode'] as int : null;
      final low = err.toLowerCase();
      final needsPwd = low.contains('password') ||
          low.contains('protected') ||
          low.contains('share_code_required') ||
          low.contains('share code') ||
          low.contains('पासवर्ड') ||
          low.contains('शेयर कोड');
      final noQr = low.contains('no readable qr') ||
          low.contains('no valid qr') ||
          low.contains('no qr') ||
          low.contains('could not detect') ||
          low.contains('पढ़ा नहीं जा सका') ||
          low.contains('नहीं मिला');
      setState(() {
        _needsPdfPassword = needsPwd && (uploadedFile != null || _pendingEncryptedPdfFile != null);
        _qrStatus = noQr
            ? AadhaarQrScanStatus.qrNotDetected
            : AadhaarQrScanStatus.verificationFailed;
        _qrErrorMessage = formatFriendlyAadhaarKycError(
          err,
          isHindi: isHi,
          labels: labels,
          statusCode: statusCode,
        );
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
      final state = VendorStateProvider.of(context);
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
              ? 'आईएफएससी प्रारूप सही है; बैंक नाम की पुष्टि सत्यापन के समय होगी।'
              : 'IFSC format valid; branch lookup will be checked during Admin review.';
        }
      });
    });
  }

  bool _hasCompletedKycStep(VendorAppState state) {
    return _qrStatus == AadhaarQrScanStatus.verified ||
        state.isAadhaarVerified ||
        _qrStatus == AadhaarQrScanStatus.manualSubmitted ||
        state.isManualKycSubmitted;
  }

  String? _activeKycDob(VendorAppState state) {
    final candidates = [
      _verifiedDob,
      _manualSubmittedDob,
      state.currentUser?.aadhaarDob,
    ];
    for (final c in candidates) {
      if (c != null && c.trim().isNotEmpty) return c.trim();
    }
    return null;
  }

  Future<void> _onNext() async {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;

    if (_currentPage == 0) {
      if (_shopNameCtrl.text.trim().length < 2) {
        _showError(isHi ? 'कृपया दुकान का पूरा नाम दर्ज करें' : 'Please enter your Store Name');
        return;
      }
    } else if (_currentPage == 1) {
      if (_latitude == null || _longitude == null || !_locationConfirmed) {
        _showError(isHi
            ? 'कृपया लोकेशन या मानचित्र पिन से दुकान का स्थान पक्का करें'
            : 'Please set your store pin using Current Location or Choose Location on Map');
        return;
      }
      if (_districtCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया जिले का नाम दर्ज करें' : 'Please enter District');
        return;
      }
      if (_villageCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया गाँव या बाज़ार का नाम दर्ज करें' : 'Please enter Village / Market name');
        return;
      }
      if (_landmarkCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया प्रमुख पहचान चिह्न (लैंडमार्क) दर्ज करें' : 'Please enter a Landmark near your store');
        return;
      }
    } else if (_currentPage == 2) {
      if (!_hasCompletedKycStep(state)) {
        _showError(isHi
            ? 'कृपया आगे बढ़ने के लिए आधार क्यूआर/ई-आधार सत्यापन या मैनुअल आधार दस्तावेज़ जमा करें'
            : 'Please complete Aadhaar QR/e-Aadhaar verification or submit manual Aadhaar documents to continue');
        return;
      }
      final dob = _activeKycDob(state);
      if (dob != null) {
        final ageCheck = evaluatePartnerDobAge(dob);
        if (ageCheck.isValid && !ageCheck.isAdult) {
          _showError(isHi
              ? 'पंजीकरण के लिए उम्र कम से कम 18 वर्ष होनी चाहिए।'
              : 'Partner age must be at least 18 years for onboarding.');
          return;
        }
      }
    } else if (_currentPage == 3) {
      if (_isUpiMode) {
        final upi = _upiCtrl.text.trim().toLowerCase();
        if (!RegExp(r'^[a-z0-9._\-]{2,}@[a-z0-9.\-]{2,}$').hasMatch(upi) ||
            upi == 'vendor@upi' ||
            upi.contains('example')) {
          _showError(isHi ? 'कृपया वैध व्यावसायिक यूपीआई आईडी दर्ज करें' : 'Please enter a valid Business UPI ID');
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
              ? 'दोनों बैंक खाता संख्याएं एक जैसी नहीं हैं'
              : 'Account Number and Re-enter Account Number must match');
          return;
        }
        final ifsc = _ifscCtrl.text.trim().toUpperCase();
        if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(ifsc)) {
          _showError(isHi
              ? 'कृपया मान्य 11 अंकों का आईएफएससी कोड दर्ज करें'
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

  Future<void> _submitApplication(VendorAppState state, bool isHi) async {
    if (!_hasCompletedKycStep(state)) {
      _showError(isHi
          ? 'पंजीकरण पूरा करने के लिए आधार सत्यापन या मैनुअल आधार दस्तावेज़ अपलोड अनिवार्य है'
          : 'Aadhaar verification or manual Aadhaar document upload is mandatory before submitting');
      setState(() => _currentPage = 2);
      if (_pageController.hasClients) {
        _pageController.jumpToPage(2);
      }
      return;
    }

    final dob = _activeKycDob(state);
    if (dob != null) {
      final ageCheck = evaluatePartnerDobAge(dob);
      if (ageCheck.isValid && !ageCheck.isAdult) {
        _showError(isHi
            ? 'पंजीकरण के लिए उम्र कम से कम 18 वर्ष होनी चाहिए।'
            : 'Partner age must be at least 18 years for onboarding.');
        setState(() => _currentPage = 2);
        if (_pageController.hasClients) {
          _pageController.jumpToPage(2);
        }
        return;
      }
    }

    if (!_authenticityConsent) {
      _showError(isHi
          ? 'कृपया पंजीकरण जमा करने से पहले घोषणा स्वीकार करें'
          : 'Please accept the authenticity declaration before submitting');
      return;
    }

    setState(() => _isSubmitting = true);

    final acct = _accountNumberCtrl.text.replaceAll(RegExp(r'\D'), '');
    final confirmAcct = _confirmAccountCtrl.text.replaceAll(RegExp(r'\D'), '');
    final ifsc = _ifscCtrl.text.trim().toUpperCase();
    final upi = _upiCtrl.text.trim().toLowerCase();
    final resolvedOwner = _verifiedOwnerName ??
        state.submittedIdentityName ??
        state.currentUser?.name ??
        'Store Partner';

    final ok = await state.onboardStore({
      'shop_name': _shopNameCtrl.text.trim(),
      if (resolvedOwner.trim().isNotEmpty) 'owner_name': resolvedOwner.trim(),
      'category': _category,
      'latitude': _latitude ?? 26.2230,
      'longitude': _longitude ?? 85.3520,
      'village': _villageCtrl.text.trim(),
      if (_panchayatCtrl.text.trim().isNotEmpty) 'panchayat': _panchayatCtrl.text.trim(),
      'landmark': _landmarkCtrl.text.trim(),
      'block': _blockCtrl.text.trim().isNotEmpty ? _blockCtrl.text.trim() : _districtCtrl.text.trim(),
      'district': _districtCtrl.text.trim(),
      if (_stateCtrl.text.trim().isNotEmpty) 'state': _stateCtrl.text.trim(),
      if (_pinCodeCtrl.text.trim().isNotEmpty) 'pin_code': _pinCodeCtrl.text.trim(),
      if (_fssaiCtrl.text.trim().isNotEmpty) 'fssai_license': _fssaiCtrl.text.trim(),
      if (_gstCtrl.text.trim().isNotEmpty) 'gst_number': _gstCtrl.text.trim(),
      'payout_method': _isUpiMode ? 'upi' : 'bank',
      if (_isUpiMode) 'upi_id': upi,
      if (!_isUpiMode) ...{
        'account_holder_name': _accountHolderCtrl.text.trim().isNotEmpty
            ? _accountHolderCtrl.text.trim()
            : resolvedOwner,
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
        MaterialPageRoute(builder: (_) => const VendorPendingApprovalScreen()),
      );
    } else {
      _showError(
        state.lastOnboardingError ??
            (isHi
                ? 'पंजीकरण जमा करने में समस्या आई। कृपया सभी विवरण जांचें।'
                : 'Submission failed. Please check all details and retry.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;

    final loc = GBLocalizations.of(context);
    final stepTitles = isHi
        ? ['दुकान', 'स्थान', loc.tr('kyc_screen_title'), 'पेआउट', 'सबमिट']
        : ['Store', 'Location', loc.tr('kyc_screen_title'), 'Payout', 'Review'];

    String nextCtaLabel() {
      if (_currentPage == 1) {
        return isHi ? 'दुकान का स्थान पक्का करें' : 'Confirm Store Location';
      }
      if (_currentPage == 4) {
        return isHi ? 'आवेदन जमा करें' : 'Submit Application';
      }
      return isHi ? 'आगे बढ़ें' : 'Next Step';
    }

    return PopScope(
      canPop: _currentPage == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _currentPage <= 0) return;
        _pageController.previousPage(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
        setState(() => _currentPage -= 1);
        _persistDraft();
      },
      child: Scaffold(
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
          isHi ? 'दुकानदार पंजीकरण' : 'Vendor Onboarding',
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
                MaterialPageRoute(builder: (_) => const VendorAuthScreen()),
                (r) => false,
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Step Progress Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            color: GBColors.primary.withValues(alpha: 0.06),
            child: Column(
              children: [
                LinearProgressIndicator(
                  value: (_currentPage + 1) / 5.0,
                  backgroundColor: Colors.grey.shade300,
                  color: GBColors.primary,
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
                                ? GBColors.primary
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
                                color: isCurr ? GBColors.primary : Colors.grey.shade700,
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
                _buildStep0StoreDetails(state, isHi),
                _buildStep1StoreLocation(isHi),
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
    ),
    );
  }

  Widget _buildStep0StoreDetails(VendorAppState state, bool isHi) {
    final categories = _buildCategoryOptions(state);
    final selectedCat = _normalizeCategoryId(_category, categories);
    if (selectedCat != _category) {
      _category = selectedCat;
    }

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          isHi ? 'अपनी दुकान की जानकारी दें' : 'Tell Us About Your Store',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          isHi
              ? 'ग्राहकों को दिखने वाला दुकान का नाम और मुख्य श्रेणी चुनें। 0% कमीशन के साथ शुरुआत करें।'
              : 'Enter your shop name and store category as customers will see it. Enjoy 0% platform commission.',
          style: const TextStyle(fontSize: 13, color: Colors.grey),
        ),
        const SizedBox(height: 20),

        TextField(
          key: const Key('vendor_shop_name_field'),
          controller: _shopNameCtrl,
          decoration: InputDecoration(
            labelText: isHi ? 'दुकान का नाम *' : 'Store Name *',
            hintText: isHi ? 'जैसे: माँ शारदा किराना स्टोर' : 'e.g. Maa Sharda Kirana Store',
            prefixIcon: const Icon(Icons.storefront_outlined),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => _persistDraft(),
        ),
        const SizedBox(height: 16),

        DropdownButtonFormField<String>(
          key: const Key('vendor_category_dropdown'),
          initialValue: selectedCat,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: isHi ? 'दुकान की श्रेणी *' : 'Store Category *',
            prefixIcon: const Icon(Icons.category_outlined),
            border: const OutlineInputBorder(),
          ),
          items: categories.map((c) {
            return DropdownMenuItem<String>(
              value: c['id'],
              child: Text(
                isHi ? (c['hi'] ?? c['en']!) : c['en']!,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            );
          }).toList(),
          onChanged: (val) {
            if (val != null) {
              setState(() => _category = val);
              _persistDraft();
            }
          },
        ),
        const SizedBox(height: 18),

        ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade300),
          ),
          collapsedShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade300),
          ),
          title: Text(
            isHi ? 'वैकल्पिक व्यवसाय पंजीकरण (एफएसएसएआई / जीएसटी)' : 'Optional Business Registration (FSSAI / GST)',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
          ),
          subtitle: Text(
            isHi ? 'यदि उपलब्ध हो तो जोड़ें (अनिवार्य नहीं)' : 'Add only if registered (not mandatory)',
            style: const TextStyle(fontSize: 11.5, color: Colors.grey),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
          children: [
            TextField(
              controller: _fssaiCtrl,
              decoration: InputDecoration(
                labelText: isHi ? 'एफएसएसएआई लाइसेंस नंबर (वैकल्पिक)' : 'FSSAI License Number (Optional)',
                prefixIcon: const Icon(Icons.restaurant_outlined),
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => _persistDraft(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _gstCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: isHi ? 'जीएसटी नंबर (वैकल्पिक)' : 'GSTIN Number (Optional)',
                prefixIcon: const Icon(Icons.receipt_long_outlined),
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => _persistDraft(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStep1StoreLocation(bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          isHi ? 'अपनी दुकान का स्थान चुनें' : 'Set Your Store Location',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          isHi
              ? 'ग्राहकों और डिलीवरी साथी को आपकी दुकान तक सही पहुँचने के लिए सटीक स्थान चुनें।'
              : 'Set your exact store pin so customers within 8 km and Runners find your shop accurately.',
          style: const TextStyle(fontSize: 13, color: Colors.grey),
        ),
        const SizedBox(height: 14),

        TextField(
          key: const Key('vendor_wizard_place_search'),
          controller: _placeSearchCtrl,
          onChanged: _onPlaceSearchChanged,
          decoration: InputDecoration(
            hintText: isHi ? 'गाँव, बाज़ार या पिन कोड खोजें...' : 'Search Store Location (village, market, PIN)...',
            prefixIcon: const Icon(Icons.search, color: GBColors.primary),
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
                    leading: const Icon(Icons.place_outlined, color: GBColors.primary),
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
                    onTap: () => _pickSearchSuggestion(item),
                  );
                },
              ),
            ),
          ),
        const SizedBox(height: 12),

        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            key: const Key('btn_vendor_use_current_location'),
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            onPressed: _isGpsLoading ? null : _detectGps,
            icon: _isGpsLoading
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
            key: const Key('btn_open_vendor_pin_picker'),
            style: OutlinedButton.styleFrom(
              foregroundColor: GBColors.primary,
              side: const BorderSide(color: GBColors.primary, width: 1.4),
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            onPressed: _openPinPicker,
            icon: const Icon(Icons.map_outlined),
            label: Text(
              isHi ? 'मानचित्र पर स्थान चुनें' : 'Choose Location on Map',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(height: 14),

        if (_locationConfirmed && _latitude != null && _longitude != null)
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
                const Icon(Icons.check_circle, color: GBColors.success, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHi ? 'चयनित दुकान स्थान' : 'Selected Store Location',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: GBColors.success),
                      ),
                      Text(
                        '${_villageCtrl.text.trim().isNotEmpty ? "${_villageCtrl.text.trim()} • " : ""}${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

        // Vertical readable address fields (no 2-column clipping; preserves user edits)
        TextField(
          key: const Key('vendor_state_field'),
          controller: _stateCtrl,
          onChanged: (_) {
            _userEditedLocFields.add('state');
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
          key: const Key('vendor_district_field'),
          controller: _districtCtrl,
          onChanged: (_) {
            _userEditedLocFields.add('district');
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
          key: const Key('vendor_block_field'),
          controller: _blockCtrl,
          onChanged: (_) {
            _userEditedLocFields.add('block');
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
          key: const Key('vendor_village_field'),
          controller: _villageCtrl,
          onChanged: (_) {
            _userEditedLocFields.add('village');
            _persistDraft();
          },
          decoration: InputDecoration(
            labelText: isHi ? 'गाँव / बाज़ार *' : 'Village / Market *',
            prefixIcon: const Icon(Icons.home_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('vendor_panchayat_field'),
          controller: _panchayatCtrl,
          onChanged: (_) {
            _userEditedLocFields.add('panchayat');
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
          key: const Key('vendor_landmark_field'),
          controller: _landmarkCtrl,
          onChanged: (_) {
            _userEditedLocFields.add('landmark');
            _persistDraft();
          },
          decoration: InputDecoration(
            labelText: isHi ? 'प्रमुख पहचान चिह्न (लैंडमार्क) *' : 'Landmark / Street *',
            prefixIcon: const Icon(Icons.place_outlined),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('vendor_pin_field'),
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

  Widget _buildStep2IdentityQr(VendorAppState state, bool isHi) {
    final labels = _kycLabels(context);
    final effectiveStatus = (_qrStatus == AadhaarQrScanStatus.readyToScan && state.isManualKycSubmitted)
        ? AadhaarQrScanStatus.manualSubmitted
        : (_qrStatus == AadhaarQrScanStatus.readyToScan && state.isAadhaarVerified)
            ? AadhaarQrScanStatus.verified
            : _qrStatus;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        AadhaarQrKycSection(
          isHindi: isHi,
          labels: labels,
          status: effectiveStatus,
          onScanWithCamera: _handleScanWithCamera,
          onUploadDocument: _handleUploadAadhaarFile,
          onRetry: _handleRetryScan,
          onOpenUidaiPortal: _openUidaiPortal,
          onOpenManualUpload: _handleOpenManualUpload,
          verifiedName: _verifiedOwnerName ?? state.verifiedIdentityName,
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
          manualSubmittedName: _verifiedOwnerName ?? state.submittedIdentityName,
          manualSubmittedDob: _manualSubmittedDob ?? state.currentUser?.aadhaarDob,
          manualSubmittedMaskedAadhaar: _manualSubmittedMaskedAadhaar,
        ),
      ],
    );
  }

  Widget _buildStep3PayoutMethod(VendorAppState state, bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PartnerPayoutMethodSection(
          isHindi: isHi,
          isUpiMode: _isUpiMode,
          isBusinessPartner: true,
          isHolderPrefilledFromAadhaar: (_verifiedOwnerName ?? state.submittedIdentityName ?? '').isNotEmpty,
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

  Widget _buildStep4ReviewAndSubmit(VendorAppState state, bool isHi) {
    final ownerName = _verifiedOwnerName ??
        state.submittedIdentityName ??
        state.currentUser?.name ??
        '';
    final isVerifiedQr = _qrStatus == AadhaarQrScanStatus.verified || state.isAadhaarVerified;
    final isManualKyc = !isVerifiedQr &&
        (_qrStatus == AadhaarQrScanStatus.manualSubmitted || state.isManualKycSubmitted);
    final categoryOpts = _buildCategoryOptions(state);
    final categoryObj = categoryOpts.firstWhere(
      (c) => c['id'] == _category,
      orElse: () => {'id': _category, 'en': _category, 'hi': _category},
    );
    final categoryLabel = isHi ? (categoryObj['hi'] ?? categoryObj['en'] ?? _category) : (categoryObj['en'] ?? _category);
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
              ? 'सबमिट करने से पहले अपनी दुकान, स्थान, पहचान और भुगतान विवरण की जांच कर लें।'
              : 'Review your store, location, Aadhaar identity, and payout details before submitting.',
          style: const TextStyle(fontSize: 13, color: Colors.grey),
        ),
        const SizedBox(height: 16),

        _reviewCard(
          isHi ? 'दुकान का विवरण' : 'Store Details',
          [
            _reviewLine(isHi ? 'दुकान का नाम' : 'Store Name', _shopNameCtrl.text.trim()),
            _reviewLine(isHi ? 'श्रेणी' : 'Category', categoryLabel),
            if (_fssaiCtrl.text.trim().isNotEmpty)
              _reviewLine(isHi ? 'एफएसएसएआई' : 'FSSAI', _fssaiCtrl.text.trim()),
            if (_gstCtrl.text.trim().isNotEmpty)
              _reviewLine(isHi ? 'जीएसटीआईएन' : 'GSTIN', _gstCtrl.text.trim()),
          ],
        ),
        const SizedBox(height: 12),

        _reviewCard(
          isHi ? 'दुकान का स्थान' : 'Store Location',
          [
            _reviewLine(isHi ? 'गाँव / बाज़ार' : 'Village', _villageCtrl.text.trim()),
            if (_panchayatCtrl.text.trim().isNotEmpty)
              _reviewLine(isHi ? 'ग्राम पंचायत' : 'Gram Panchayat', _panchayatCtrl.text.trim()),
            _reviewLine(isHi ? 'पहचान चिह्न' : 'Landmark', _landmarkCtrl.text.trim()),
            _reviewLine(
              isHi ? 'ब्लॉक / जिला' : 'Block / District',
              '${_blockCtrl.text.trim().isNotEmpty ? "${_blockCtrl.text.trim()}, " : ""}${_districtCtrl.text.trim()}',
            ),
            if (_stateCtrl.text.trim().isNotEmpty || _pinCodeCtrl.text.trim().isNotEmpty)
              _reviewLine(
                isHi ? 'राज्य / पिन' : 'State / PIN',
                '${_stateCtrl.text.trim()} ${_pinCodeCtrl.text.trim()}'.trim(),
              ),
          ],
        ),
        const SizedBox(height: 12),

        _reviewCard(
          isManualKyc
              ? (isHi ? 'आधार दस्तावेज़ समीक्षा' : 'Aadhaar Manual Review')
              : (isHi ? 'आधार सुरक्षित क्यूआर पहचान' : 'Verified Identity (Aadhaar QR)'),
          [
            _reviewLine(
              isManualKyc
                  ? (isHi ? 'लिखा गया पूरा नाम' : 'Submitted Name')
                  : (isHi ? 'जाँच किया हुआ पूरा नाम' : 'Verified Name'),
              ownerName,
            ),
            if ((_verifiedDob ?? _manualSubmittedDob) != null)
              _reviewLine(
                isHi ? 'जन्म तिथि' : 'Date of Birth',
                (_verifiedDob ?? _manualSubmittedDob)!,
              ),
            if ((_verifiedMaskedAadhaar ?? _manualSubmittedMaskedAadhaar) != null)
              _reviewLine(
                isHi ? 'आधार' : 'Masked Aadhaar',
                (_verifiedMaskedAadhaar ?? _manualSubmittedMaskedAadhaar)!,
              ),
            _reviewLine(
              isHi ? 'KYC जाँच की स्थिति' : 'KYC Status',
              isManualKyc
                  ? (isHi
                      ? 'कागज़ात की फ़ोटो जमा हो गई है (ऑनलाइन जाँच नहीं) • एडमिन जाँच बाकी है'
                      : 'Manual Documents Submitted (Signature Not Verified) • Pending Admin Review')
                  : (isHi
                      ? 'आधार QR से पक्की जाँच हो गई ✓ • एडमिन की मंज़ूरी बाकी है'
                      : 'UIDAI Signature Verified • Pending Admin Approval'),
            ),
          ],
        ),
        const SizedBox(height: 12),

        _reviewCard(
          isHi ? 'भुगतान विवरण' : 'Payout Method',
          [
            _reviewLine(
              isHi ? 'माध्यम' : 'Method',
              _isUpiMode
                  ? (isHi ? 'व्यावसायिक यूपीआई' : 'Business UPI ID')
                  : (isHi ? 'बैंक खाता' : 'Bank Account'),
            ),
            _reviewLine(
              isHi ? 'खाता / यूपीआई' : 'Destination',
              _isUpiMode ? _upiCtrl.text.trim() : maskedAcct,
            ),
            _reviewLine(
              isHi ? 'जाँच की स्थिति' : 'Status',
              isHi ? 'जाँच बाकी है' : 'Pending Verification',
            ),
          ],
        ),
        const SizedBox(height: 16),

        CheckboxListTile(
          key: const Key('vendor_authenticity_checkbox'),
          value: _authenticityConsent,
          contentPadding: EdgeInsets.zero,
          activeColor: GBColors.primary,
          title: Text(
            isHi
                ? 'मैं पक्का करता हूँ कि दुकान और मेरी पहचान से जुड़ी सारी जानकारी बिल्कुल सही है।'
                : 'I declare that all submitted store, Aadhaar identity, and payout details are authentic and accurate.',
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
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GBColors.primary)),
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
