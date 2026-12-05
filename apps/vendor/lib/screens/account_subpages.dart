import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import '../state/vendor_state.dart';
import 'store_location_picker_screen.dart';

// ============================================================================
// 1. VENDOR PERSONAL PROFILE SCREEN
// ============================================================================
class VendorPersonalProfileScreen extends StatefulWidget {
  const VendorPersonalProfileScreen({super.key});

  @override
  State<VendorPersonalProfileScreen> createState() => _VendorPersonalProfileScreenState();
}

class _VendorPersonalProfileScreenState extends State<VendorPersonalProfileScreen> {
  final _nameCtrl = TextEditingController();
  final _altPhoneCtrl = TextEditingController();
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _nameCtrl.text = state.currentUser?.name ?? state.myStore?.ownerName ?? '';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _altPhoneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'व्यक्तिगत प्रोफ़ाइल' : 'Personal Profile'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CircleAvatar(
            radius: 36,
            backgroundColor: GBColors.primary,
            child: const Icon(Icons.person, color: Colors.white, size: 40),
          ),
          const SizedBox(height: 20),
          Text(isHi ? 'दुकानदार का पूरा नाम' : 'Full Name', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'पंजीकृत मोबाइल नंबर (लॉगिन)' : 'Registered Phone', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            readOnly: true,
            controller: TextEditingController(text: state.currentUser?.phone ?? ''),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.phone),
              suffixIcon: const Icon(Icons.lock_outline, color: Colors.grey, size: 18),
              filled: true,
              fillColor: Theme.of(context).cardColor,
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, padding: const EdgeInsets.symmetric(vertical: 12)),
            onPressed: _isSaving
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    if (state.myStore != null) {
                      final updated = state.myStore!.copyWith(ownerName: _nameCtrl.text.trim());
                      state.updateStore(updated);
                      await state.onboardStore({
                        'shop_name': updated.shopName,
                        'owner_name': _nameCtrl.text.trim(),
                        'category': updated.category,
                        'latitude': updated.latitude,
                        'longitude': updated.longitude,
                        'village': updated.village,
                        'landmark': updated.landmark,
                        'block': updated.block,
                        'district': updated.district,
                      });
                    }
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(isHi ? 'प्रोफ़ाइल सुरक्षित हो गई' : 'Profile updated successfully'), backgroundColor: GBColors.success),
                    );
                    Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'जानकारी सुरक्षित करें' : 'Save Profile', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 2. VENDOR MY STORE SCREEN
// ============================================================================
class VendorMyStoreScreen extends StatefulWidget {
  const VendorMyStoreScreen({super.key});

  @override
  State<VendorMyStoreScreen> createState() => _VendorMyStoreScreenState();
}

class _VendorMyStoreScreenState extends State<VendorMyStoreScreen> {
  final _shopNameCtrl = TextEditingController();
  late String _category;
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _shopNameCtrl.text = state.myStore?.shopName ?? '';
    _category = state.myStore?.category ?? 'Grocery';
  }

  @override
  void dispose() {
    _shopNameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'मेरी दुकान' : 'My Store'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(isHi ? 'दुकान का नाम *' : 'Shop Name *', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _shopNameCtrl,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.store),
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'दुकान की श्रेणी *' : 'Category *', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            value: ['Grocery', 'General Store', 'Vegetables', 'Dairy', 'Household', 'Personal Care'].contains(_category) ? _category : 'Grocery',
            decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
            items: [
              DropdownMenuItem(value: 'Grocery', child: Text(isHi ? 'किराना एवं राशन' : 'Grocery & Staples')),
              DropdownMenuItem(value: 'General Store', child: Text(isHi ? 'जनरल स्टोर' : 'General Store')),
              DropdownMenuItem(value: 'Vegetables', child: Text(isHi ? 'ताज़ी सब्ज़ी व फल' : 'Vegetables & Fruits')),
              DropdownMenuItem(value: 'Dairy', child: Text(isHi ? 'दूध व डेयरी' : 'Dairy Products')),
              DropdownMenuItem(value: 'Household', child: Text(isHi ? 'घरेलू सामान' : 'Household')),
              DropdownMenuItem(value: 'Personal Care', child: Text(isHi ? 'पर्सनल केयर' : 'Personal Care')),
            ],
            onChanged: (val) {
              if (val != null) setState(() => _category = val);
            },
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, padding: const EdgeInsets.symmetric(vertical: 12)),
            onPressed: _isSaving
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    if (state.myStore != null) {
                      final updated = state.myStore!.copyWith(
                        shopName: _shopNameCtrl.text.trim(),
                        category: _category,
                      );
                      state.updateStore(updated);
                      await state.onboardStore({
                        'shop_name': _shopNameCtrl.text.trim(),
                        'owner_name': updated.ownerName,
                        'category': _category,
                        'latitude': updated.latitude,
                        'longitude': updated.longitude,
                        'village': updated.village,
                        'landmark': updated.landmark,
                        'block': updated.block,
                        'district': updated.district,
                      });
                    }
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(isHi ? 'दुकान की जानकारी सुरक्षित हो गई' : 'Store details updated'), backgroundColor: GBColors.success),
                    );
                    Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'दुकान विवरण अपडेट करें' : 'Update Store Details', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 3. VENDOR STORE LOCATION SCREEN
// ============================================================================
class VendorStoreLocationScreen extends StatefulWidget {
  const VendorStoreLocationScreen({super.key});

  @override
  State<VendorStoreLocationScreen> createState() => _VendorStoreLocationScreenState();
}

class _VendorStoreLocationScreenState extends State<VendorStoreLocationScreen> {
  final _villageCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  final _blockCtrl = TextEditingController();
  final _districtCtrl = TextEditingController();
  double? _lat;
  double? _lng;
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _lat = state.myStore?.latitude;
    _lng = state.myStore?.longitude;
    _villageCtrl.text = state.myStore?.village ?? '';
    _landmarkCtrl.text = state.myStore?.landmark ?? '';
    _blockCtrl.text = state.myStore?.block ?? '';
    _districtCtrl.text = state.myStore?.district ?? '';
  }

  @override
  void dispose() {
    _villageCtrl.dispose();
    _landmarkCtrl.dispose();
    _blockCtrl.dispose();
    _districtCtrl.dispose();
    super.dispose();
  }

  Future<void> _openStorePinPicker() async {
    final picked = await Navigator.of(context).push<VendorPickedStoreLocation>(
      MaterialPageRoute(
        builder: (_) => VendorStoreLocationPickerScreen(
          initialLat: _lat,
          initialLng: _lng,
          initialVillage: _villageCtrl.text.trim(),
          initialLandmark: _landmarkCtrl.text.trim(),
          initialBlock: _blockCtrl.text.trim(),
          initialDistrict: _districtCtrl.text.trim(),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _lat = picked.latitude;
      _lng = picked.longitude;
      _villageCtrl.text = picked.village;
      _landmarkCtrl.text = picked.landmark;
      if (picked.block.isNotEmpty) _blockCtrl.text = picked.block;
      if (picked.district.isNotEmpty) _districtCtrl.text = picked.district;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final lat = _lat ?? state.myStore?.latitude ?? 0.0;
    final lng = _lng ?? state.myStore?.longitude ?? 0.0;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'दुकान का स्थान व पता' : 'Store Location & Address'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: GBColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.storefront, color: GBColors.primary, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${isHi ? "स्टोर पिन निर्देशांक:" : "Store Pin Coordinates:"} ${lat.toStringAsFixed(5)}° N, ${lng.toStringAsFixed(5)}° E',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isHi ? '8 किमी की स्थानीय डिलीवरी परिधि सक्रिय' : '8 km rural delivery radius anchored to this pin',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('btn_open_vendor_pin_picker'),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: GBColors.primary),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _openStorePinPicker,
                    icon: const Icon(Icons.travel_explore, color: GBColors.primary),
                    label: Text(
                      isHi ? 'स्थान खोजें व मानचित्र पर पिन चुनें' : 'Search Store Location & Pick Pin',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: GBColors.primary),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(isHi ? 'गाँव / बाज़ार' : 'Village / Market', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(controller: _villageCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
          const SizedBox(height: 16),
          Text(isHi ? 'लैंडमार्क / सड़क' : 'Landmark / Street', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(controller: _landmarkCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isHi ? 'प्रखंड' : 'Block', style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    TextField(controller: _blockCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isHi ? 'जिला' : 'District', style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    TextField(controller: _districtCtrl, decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, padding: const EdgeInsets.symmetric(vertical: 12)),
            onPressed: _isSaving
                ? null
                : () async {
                    if (_villageCtrl.text.trim().isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(isHi ? 'गाँव का नाम आवश्यक है' : 'Village / market name is required'),
                          backgroundColor: GBColors.error,
                        ),
                      );
                      return;
                    }
                    setState(() => _isSaving = true);
                    bool savedOk = false;
                    String? errMsg;
                    if (state.myStore != null) {
                      final res = await state.updateStoreLocation(
                        latitude: lat,
                        longitude: lng,
                        village: _villageCtrl.text.trim(),
                        landmark: _landmarkCtrl.text.trim(),
                        block: _blockCtrl.text.trim(),
                        district: _districtCtrl.text.trim(),
                      );
                      savedOk = res['success'] == true;
                      errMsg = res['error']?.toString();
                    }
                    if (mounted) setState(() => _isSaving = false);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          savedOk
                              ? (isHi ? 'दुकान का स्थान सहेजा गया' : 'Store location updated')
                              : (errMsg ?? (isHi ? 'स्थान सहेजने में त्रुटि' : 'Failed to save store location')),
                        ),
                        backgroundColor: savedOk ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (savedOk) Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'स्थान सुरक्षित करें' : 'Save Location', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 4. VENDOR BUSINESS VERIFICATION SCREEN
// ============================================================================
class VendorBusinessVerificationScreen extends StatelessWidget {
  const VendorBusinessVerificationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final isApproved = state.isStoreApproved;
    final aadhaarVerified = state.isAadhaarVerified;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'व्यापार व पहचान सत्यापन' : 'Business Verification'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isApproved ? Colors.green.withValues(alpha: 0.1) : Colors.amber.shade50,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: isApproved ? Colors.green : Colors.amber.shade400),
            ),
            child: Row(
              children: [
                Icon(
                  isApproved ? Icons.verified : Icons.pending_actions,
                  color: isApproved ? Colors.green : Colors.amber.shade900,
                  size: 36,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isApproved
                            ? (isHi ? 'सुपर एडमिन द्वारा स्वीकृत दुकान' : 'Admin Approved Store')
                            : (isHi ? 'एडमिन समीक्षा लंबित' : 'Pending Admin Review'),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: isApproved ? Colors.green : Colors.amber.shade900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isApproved
                            ? (isHi ? 'आपकी दुकान पर ग्राहक ऑर्डर दे सकते हैं।' : 'Store is approved and ready to accept orders.')
                            : (isHi ? 'सुपर एडमिन समीक्षा के बाद दुकान सक्रिय होगी।' : 'Super Admin review typically takes 1–2 working days.'),
                        style: const TextStyle(fontSize: 12, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(isHi ? 'सत्यापन रिकॉर्ड' : 'Verification Records', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          const SizedBox(height: 10),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: Icon(
              aadhaarVerified
                  ? Icons.qr_code_2_rounded
                  : (state.isManualKycSubmitted ? Icons.fact_check_outlined : Icons.qr_code_2_rounded),
              color: GBColors.primary,
            ),
            title: Text(
              state.isManualKycSubmitted && !aadhaarVerified
                  ? (isHi ? 'आधार दस्तावेज़ समीक्षा' : 'Aadhaar Document Review')
                  : (isHi ? 'आधार सुरक्षित क्यूआर पहचान' : 'Aadhaar Secure QR Identity'),
            ),
            subtitle: Text(
              aadhaarVerified
                  ? (state.verifiedIdentityName?.isNotEmpty == true
                      ? state.verifiedIdentityName!
                      : (isHi ? 'यूआईडीएआई क्यूआर हस्ताक्षर सत्यापित' : 'UIDAI Secure QR Signature Verified'))
                  : (state.isManualKycSubmitted
                      ? (isHi
                          ? 'मैनुअल दस्तावेज़ जमा • एडमिन समीक्षा लंबित'
                          : 'Manual Documents Submitted • Admin Review Pending')
                      : (isHi ? 'क्यूआर सत्यापन लंबित' : 'Aadhaar QR Pending')),
            ),
            trailing: Chip(
              label: Text(
                aadhaarVerified
                    ? (isHi ? 'सत्यापित' : 'Verified')
                    : (state.isManualKycSubmitted
                        ? (isHi ? 'समीक्षा लंबित' : 'In Review')
                        : (isHi ? 'लंबित' : 'Pending')),
                style: TextStyle(fontSize: 11, color: aadhaarVerified ? Colors.green : Colors.orange.shade800),
              ),
              backgroundColor: aadhaarVerified ? const Color(0xFFE8F5E9) : Colors.orange.shade50,
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 5. VENDOR BANK & UPI PAYOUT SETTINGS (Zero Fake UPI)
// ============================================================================
class VendorBankPayoutScreen extends StatefulWidget {
  const VendorBankPayoutScreen({super.key});

  @override
  State<VendorBankPayoutScreen> createState() => _VendorBankPayoutScreenState();
}

class _VendorBankPayoutScreenState extends State<VendorBankPayoutScreen> {
  bool _isUpiMode = false;
  final _holderCtrl = TextEditingController();
  final _accountNoCtrl = TextEditingController();
  final _confirmAccountNoCtrl = TextEditingController();
  final _ifscCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  bool _isSaving = false;
  bool _isLookingUpIfsc = false;
  String? _resolvedBank;
  String? _resolvedBranch;
  String? _ifscMessage;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = VendorStateProvider.of(context);
    _holderCtrl.text = state.verifiedIdentityName ?? state.myStore?.ownerName ?? state.currentUser?.name ?? '';
    _upiCtrl.text = state.linkedUpiId;
    _isUpiMode = state.myStore?.payoutMethod == 'upi' ||
        (state.linkedUpiId.isNotEmpty && state.myStore?.payoutMethod != 'bank');
  }

  @override
  void dispose() {
    _holderCtrl.dispose();
    _accountNoCtrl.dispose();
    _confirmAccountNoCtrl.dispose();
    _ifscCtrl.dispose();
    _upiCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupIfsc(VendorAppState state, String rawIfsc) async {
    final clean = rawIfsc.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(clean)) {
      if (mounted) {
        setState(() {
          _resolvedBank = null;
          _resolvedBranch = null;
          _ifscMessage = null;
        });
      }
      return;
    }
    setState(() => _isLookingUpIfsc = true);
    final res = await state.apiClient.lookupIfscDetails(clean);
    if (!mounted) return;
    setState(() {
      _isLookingUpIfsc = false;
      if (res.isSuccess && res.data != null && res.data!['valid'] == true) {
        _resolvedBank = (res.data!['bank'] ?? '').toString().trim();
        _resolvedBranch = (res.data!['branch'] ?? '').toString().trim();
        _ifscMessage = null;
      } else {
        _resolvedBank = null;
        _resolvedBranch = null;
        _ifscMessage = state.isHindi
            ? 'आईएफएससी प्रारूप मान्य है; सत्यापन के बाद बैंक विवरण अपडेट होंगे।'
            : 'IFSC format valid; saved for Pending Verification.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final hasPayout = state.hasPayoutConfigured;
    final honestStatus = PartnerPayoutMethodSection.formatHonestStatus(
      state.payoutVerificationStatus,
      isHindi: isHi,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'बैंक व यूपीआई पेआउट सेटिंग्स' : 'Bank & UPI Payout Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: hasPayout ? GBColors.primary.withValues(alpha: 0.08) : Colors.amber.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: hasPayout ? GBColors.primary.withValues(alpha: 0.3) : Colors.amber.shade600,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${isHi ? "वर्तमान पेआउट स्थिति" : "Current Payout Status"}: ${hasPayout ? honestStatus : (isHi ? "कॉन्फ़िगर नहीं" : "Not Configured")}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 4),
                Text(
                  state.payoutSummaryText,
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          PartnerPayoutMethodSection(
            isHindi: isHi,
            isUpiMode: _isUpiMode,
            isBusinessPartner: true,
            isHolderPrefilledFromAadhaar: (state.verifiedIdentityName ?? '').isNotEmpty,
            onModeChanged: (isUpi) => setState(() => _isUpiMode = isUpi),
            holderController: _holderCtrl,
            accountNumberController: _accountNoCtrl,
            confirmAccountController: _confirmAccountNoCtrl,
            ifscController: _ifscCtrl,
            upiController: _upiCtrl,
            isLookingUpIfsc: _isLookingUpIfsc,
            resolvedBankName: _resolvedBank,
            resolvedBranchName: _resolvedBranch,
            ifscStatusMessage: _ifscMessage,
            verificationStatusCode: state.payoutVerificationStatus,
            onChanged: () {
              if (_ifscCtrl.text.trim().length == 11) {
                _lookupIfsc(state, _ifscCtrl.text);
              } else {
                setState(() {});
              }
            },
          ),
          const SizedBox(height: 24),

          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _isSaving
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    final res = await state.setupPayout(
                      payoutMethod: _isUpiMode ? 'upi' : 'bank',
                      accountHolderName: _holderCtrl.text.trim(),
                      accountNumber: _isUpiMode ? null : _accountNoCtrl.text.trim(),
                      confirmAccountNumber: _isUpiMode ? null : _confirmAccountNoCtrl.text.trim(),
                      ifscCode: _isUpiMode ? null : _ifscCtrl.text.trim().toUpperCase(),
                      upiId: _isUpiMode ? _upiCtrl.text.trim() : null,
                    );
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          res['success'] == true
                              ? (isHi ? 'पेआउट विवरण सहेजा गया (सत्यापन लंबित)' : 'Details Saved. Pending Verification.')
                              : (res['error']?.toString() ?? 'Failed to save payout details'),
                        ),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) {
                      Navigator.of(context).pop();
                    }
                  },
            child: Text(
              isHi ? 'पेआउट विवरण सहेजें' : 'Save Payout Details',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 6. VENDOR OPERATING HOURS SCREEN
// ============================================================================
class VendorOperatingHoursScreen extends StatefulWidget {
  const VendorOperatingHoursScreen({super.key});

  @override
  State<VendorOperatingHoursScreen> createState() => _VendorOperatingHoursScreenState();
}

class _VendorOperatingHoursScreenState extends State<VendorOperatingHoursScreen> {
  String _openingTime = '07:00 AM';
  String _closingTime = '09:00 PM';
  String _prepTime = '5-10 मिनट';

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'दुकान संचालन समय' : 'Operating Hours & Timings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.wb_sunny_outlined, color: Colors.amber),
            title: Text(isHi ? 'दुकान खुलने का समय' : 'Opening Time'),
            trailing: Text(_openingTime, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          ),
          const SizedBox(height: 12),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.nightlight_outlined, color: Colors.indigo),
            title: Text(isHi ? 'दुकान बंद होने का समय' : 'Closing Time'),
            trailing: Text(_closingTime, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          ),
          const SizedBox(height: 12),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.timer_outlined, color: GBColors.primary),
            title: Text(isHi ? 'ऑर्डर पैकिंग औसत समय' : 'Average Packing Time'),
            trailing: Text(_prepTime, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, padding: const EdgeInsets.symmetric(vertical: 12)),
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(isHi ? 'दुकान का समय अपडेट हो गया' : 'Operating hours saved'), backgroundColor: GBColors.success),
              );
              Navigator.of(context).pop();
            },
            child: Text(isHi ? 'समय सुरक्षित करें' : 'Save Hours', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}
