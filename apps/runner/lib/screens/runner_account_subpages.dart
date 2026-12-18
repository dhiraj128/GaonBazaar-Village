import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/runner_state.dart';
import '../theme/runner_theme.dart';
import 'runner_auth_screen.dart';
import 'runner_service_area_picker_screen.dart';

// ============================================================================
// 1. MY PROFILE
// ============================================================================
class RunnerPersonalProfileScreen extends StatefulWidget {
  const RunnerPersonalProfileScreen({super.key});

  @override
  State<RunnerPersonalProfileScreen> createState() => _RunnerPersonalProfileScreenState();
}

class _RunnerPersonalProfileScreenState extends State<RunnerPersonalProfileScreen> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = RunnerStateProvider.of(context);
    _nameCtrl.text = state.runnerProfile?['full_name']?.toString() ?? state.currentUser?.name ?? '';
    _emailCtrl.text = state.currentUser?.email ?? state.runnerProfile?['email']?.toString() ?? '';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final avatarUrl = (state.currentUser?.avatarUrl ?? '').trim();

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'मेरी प्रोफाइल' : 'My Profile'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: Column(
              children: [
                CircleAvatar(
                  radius: 42,
                  backgroundColor: RunnerPalette.royalTint,
                  backgroundImage: avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null,
                  child: avatarUrl.isEmpty
                      ? const Icon(Icons.two_wheeler_rounded, color: RunnerPalette.royalBlue, size: 42)
                      : null,
                ),
                const SizedBox(height: 8),
                Text(
                  state.isAadhaarVerified
                      ? (isHi ? 'आधार सत्यापित डिलीवरी साथी' : 'Aadhaar Verified Delivery Partner')
                      : (isHi ? 'डिलीवरी साथी प्रोफाइल' : 'Delivery Partner Profile'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: state.isAadhaarVerified ? GBColors.success : RunnerPalette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Text(isHi ? 'पूरा नाम *' : 'Full Name *', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'पंजीकृत मोबाइल नंबर' : 'Registered Mobile Number', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            readOnly: true,
            controller: TextEditingController(text: state.currentUser?.phone ?? ''),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.phone_outlined),
              suffixIcon: const Icon(Icons.lock_outline, color: Colors.grey, size: 18),
              filled: true,
              fillColor: Theme.of(context).cardColor,
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'ईमेल पता (वैकल्पिक)' : 'Email Address (Optional)', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              hintText: 'partner@example.com',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.email_outlined),
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: RunnerPalette.royalBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _isSaving
                ? null
                : () async {
                    final name = _nameCtrl.text.trim();
                    if (name.length < 2) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(isHi ? 'कृपया मान्य पूरा नाम दर्ज करें' : 'Please enter a valid full name'),
                          backgroundColor: GBColors.error,
                        ),
                      );
                      return;
                    }
                    setState(() => _isSaving = true);
                    final res = await state.updatePersonalAccountDetails(
                      fullName: name,
                      email: _emailCtrl.text.trim(),
                    );
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          res['success'] == true
                              ? (isHi ? 'प्रोफाइल सुरक्षित हो गई ✓' : 'Changes saved ✓')
                              : (res['error']?.toString() ?? 'Update failed'),
                        ),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) Navigator.of(context).pop();
                  },
            child: Text(
              isHi ? 'बदलाव सहेजें' : 'Save Changes',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 2. VEHICLE DETAILS (No mandatory driving licence)
// ============================================================================
class RunnerVehicleDetailsScreen extends StatefulWidget {
  const RunnerVehicleDetailsScreen({super.key});

  @override
  State<RunnerVehicleDetailsScreen> createState() => _RunnerVehicleDetailsScreenState();
}

class _RunnerVehicleDetailsScreenState extends State<RunnerVehicleDetailsScreen> {
  late String _vehicleType;
  final _vehNoCtrl = TextEditingController();
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = RunnerStateProvider.of(context);
    _vehicleType = state.runnerProfile?['vehicle_type'] ?? 'Motorcycle';
    _vehNoCtrl.text = state.runnerProfile?['vehicle_number'] ?? '';
  }

  @override
  void dispose() {
    _vehNoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isMotorized = _vehicleType == 'Motorcycle' || _vehicleType == 'Scooter';

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'वाहन विवरण' : 'Vehicle Details'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(isHi ? 'डिलीवरी वाहन प्रकार *' : 'Vehicle Type *', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: ['Motorcycle', 'Scooter', 'Bicycle', 'Electric Cycle'].contains(_vehicleType)
                ? _vehicleType
                : 'Motorcycle',
            decoration: InputDecoration(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
            items: [
              DropdownMenuItem(value: 'Motorcycle', child: Text(isHi ? 'मोटरसाइकिल' : 'Motorcycle')),
              DropdownMenuItem(value: 'Scooter', child: Text(isHi ? 'स्कूटर' : 'Scooter')),
              DropdownMenuItem(value: 'Bicycle', child: Text(isHi ? 'साइकिल' : 'Bicycle')),
              DropdownMenuItem(value: 'Electric Cycle', child: Text(isHi ? 'इलेक्ट्रिक साइकिल' : 'Electric Cycle')),
            ],
            onChanged: (val) {
              if (val != null) setState(() => _vehicleType = val);
            },
          ),
          const SizedBox(height: 16),
          if (isMotorized) ...[
            Text(isHi ? 'वाहन पंजीकरण नंबर *' : 'Vehicle Registration Number *', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            TextField(
              controller: _vehNoCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                hintText: 'BR-04-AB-1234',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: RunnerPalette.royalTint,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: RunnerPalette.royalTintBorder),
              ),
              child: Text(
                isHi
                    ? 'साइकिल / ई-बाइक डिलीवरी के लिए वाहन नंबर आवश्यक नहीं है।'
                    : 'Vehicle registration number is not required for Bicycle or Electric Cycle deliveries.',
                style: const TextStyle(color: RunnerPalette.royalBlueDark, fontWeight: FontWeight.w700, fontSize: 12),
              ),
            ),
          ],
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: RunnerPalette.royalBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _isSaving
                ? null
                : () async {
                    if (isMotorized && _vehNoCtrl.text.trim().length < 4) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(isHi ? 'कृपया मान्य वाहन नंबर दर्ज करें' : 'Please enter a valid vehicle registration number'),
                          backgroundColor: GBColors.error,
                        ),
                      );
                      return;
                    }
                    setState(() => _isSaving = true);
                    final res = await state.updateVehicle(
                      vehicleType: _vehicleType,
                      vehicleNumber: isMotorized ? _vehNoCtrl.text.trim().toUpperCase() : 'BICYCLE',
                    );
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          res['success'] == true
                              ? (isHi ? 'वाहन विवरण सुरक्षित हो गया ✓' : 'Vehicle details saved ✓')
                              : (res['error']?.toString() ?? 'Vehicle update failed'),
                        ),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) Navigator.of(context).pop();
                  },
            child: Text(
              isHi ? 'वाहन विवरण सहेजें' : 'Save Vehicle Details',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 3. DELIVERY AREA (Preserves backend radius & independent live GPS)
// ============================================================================
class RunnerDeliveryAreaScreen extends StatefulWidget {
  const RunnerDeliveryAreaScreen({super.key});

  @override
  State<RunnerDeliveryAreaScreen> createState() => _RunnerDeliveryAreaScreenState();
}

class _RunnerDeliveryAreaScreenState extends State<RunnerDeliveryAreaScreen> {
  final _villageCtrl = TextEditingController();
  final _panchayatCtrl = TextEditingController();
  final _blockCtrl = TextEditingController();
  final _districtCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  double? _lat;
  double? _lng;
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = RunnerStateProvider.of(context);
    final prof = state.runnerProfile;
    _lat = state.serviceAreaLatitude ?? state.currentLatitude;
    _lng = state.serviceAreaLongitude ?? state.currentLongitude;
    _villageCtrl.text = (prof?['service_area_village'] ?? prof?['village'] ?? '').toString();
    _panchayatCtrl.text = (prof?['service_area_panchayat'] ?? '').toString();
    _blockCtrl.text = (prof?['service_area_block'] ?? '').toString();
    _districtCtrl.text = (prof?['service_area_district'] ?? '').toString();
    _stateCtrl.text = (prof?['service_area_state'] ?? '').toString();
    _pinCtrl.text = (prof?['service_area_pin_code'] ?? '').toString();
  }

  @override
  void dispose() {
    _villageCtrl.dispose();
    _panchayatCtrl.dispose();
    _blockCtrl.dispose();
    _districtCtrl.dispose();
    _stateCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _openPicker() async {
    final picked = await Navigator.of(context).push<RunnerPickedServiceArea>(
      MaterialPageRoute(
        builder: (_) => RunnerServiceAreaPickerScreen(
          initialLat: _lat,
          initialLng: _lng,
          initialVillage: _villageCtrl.text.trim(),
          initialPanchayat: _panchayatCtrl.text.trim(),
          initialBlock: _blockCtrl.text.trim(),
          initialDistrict: _districtCtrl.text.trim(),
          initialState: _stateCtrl.text.trim(),
          initialPinCode: _pinCtrl.text.trim(),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _lat = picked.latitude;
      _lng = picked.longitude;
      _villageCtrl.text = picked.village;
      _panchayatCtrl.text = picked.panchayat;
      _blockCtrl.text = picked.block;
      _districtCtrl.text = picked.district;
      _stateCtrl.text = picked.stateName;
      _pinCtrl.text = picked.pinCode;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final radiusVal = state.serviceAreaRadiusKm;
    final radiusText = radiusVal == radiusVal.roundToDouble()
        ? radiusVal.toInt().toString()
        : radiusVal.toStringAsFixed(1);

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'डिलीवरी क्षेत्र ($radiusText किमी)' : 'Delivery Area ($radiusText km Zone)'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RunnerPalette.royalTint,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: RunnerPalette.royalTintBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi
                      ? 'सक्रिय केंद्र: ${_villageCtrl.text.trim().isEmpty ? "चयनित नहीं" : _villageCtrl.text.trim()} ($radiusText किमी दायरा)'
                      : 'Active Center: ${_villageCtrl.text.trim().isEmpty ? "Not set" : _villageCtrl.text.trim()} ($radiusText km radius)',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: RunnerPalette.royalBlueDark),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi
                      ? 'यह आपका पंजीकृत कार्य क्षेत्र है (लाइव GPS से अलग)। इसे अपडेट करने से आपकी स्वीकृति प्रभावित नहीं होती।'
                      : 'Stored independently from live GPS updates. Changing this updates eligible jobs within $radiusText km without losing approval.',
                  style: const TextStyle(fontSize: 11.5, color: RunnerPalette.textSecondary),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('btn_open_runner_area_map'),
                    onPressed: _openPicker,
                    icon: const Icon(Icons.map_outlined),
                    label: Text(isHi ? 'मानचित्र से क्षेत्र चुनें' : 'Select Area on Map'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _villageCtrl,
            decoration: InputDecoration(
              labelText: isHi ? 'मुख्य गाँव / ग्राम पंचायत *' : 'Center Village / Locality *',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _blockCtrl,
            decoration: InputDecoration(
              labelText: isHi ? 'प्रखंड / ब्लॉक' : 'Block',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _districtCtrl,
            decoration: InputDecoration(
              labelText: isHi ? 'जिला' : 'District',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: RunnerPalette.royalBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _isSaving || _lat == null || _lng == null
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    final res = await state.updateServiceArea(
                      latitude: _lat!,
                      longitude: _lng!,
                      village: _villageCtrl.text.trim(),
                      panchayat: _panchayatCtrl.text.trim(),
                      block: _blockCtrl.text.trim(),
                      district: _districtCtrl.text.trim(),
                      stateName: _stateCtrl.text.trim(),
                      pinCode: _pinCtrl.text.trim(),
                    );
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          res['success'] == true
                              ? (isHi ? 'कार्य क्षेत्र सुरक्षित हो गया ✓' : 'Delivery area saved ✓')
                              : (res['error']?.toString() ?? 'Failed to save delivery area'),
                        ),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) Navigator.of(context).pop();
                  },
            child: Text(
              isHi ? 'क्षेत्र सहेजें' : 'Save Area',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 4. KYC & PAYOUTS (Unified Identity + Masked Bank/UPI & OTP Security)
// ============================================================================
class RunnerKycPayoutsScreen extends StatelessWidget {
  const RunnerKycPayoutsScreen({super.key});

  String _maskSummary(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s.toLowerCase().contains('not configured')) return raw;
    if (s.contains('@')) {
      final parts = s.split('@');
      final left = parts.first;
      final masked = left.length <= 2 ? '**' : '${left.substring(0, 2)}***${left[left.length - 1]}';
      return '$masked@${parts.last}';
    }
    if (s.length > 6 && !s.contains('*')) {
      return '****${s.substring(s.length - 4)}';
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isApproved = state.isApproved;
    final aadhaarVerified = state.isAadhaarVerified;
    final payoutStatusLabel = PartnerPayoutMethodSection.formatHonestStatus(
      state.payoutVerificationStatus,
      isHindi: isHi,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'KYC व पेआउट विवरण' : 'KYC & Payouts'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isApproved
                  ? Colors.green.withValues(alpha: 0.08)
                  : RunnerPalette.codAmberBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isApproved ? Colors.green.shade400 : RunnerPalette.codAmberBorder,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isApproved ? Icons.verified_user_rounded : Icons.pending_actions_rounded,
                  color: isApproved ? Colors.green.shade700 : RunnerPalette.codAmberText,
                  size: 32,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isApproved
                            ? (isHi ? 'सत्यापित और मंज़ूर डिलीवरी साथी' : 'Verified & Approved Delivery Partner')
                            : (isHi ? 'एडमिन जाँच जारी है' : 'Pending Admin Verification'),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
                          color: isApproved ? Colors.green.shade800 : RunnerPalette.codAmberText,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        isApproved
                            ? (isHi ? 'ड्यूटी चालू करने और कमाई प्राप्त करने के लिए योग्य।' : 'Eligible for missions and weekly settlements.')
                            : (isHi ? 'सुपर एडमिन समीक्षा के बाद सक्रिय होगा।' : 'Activation completes after Super Admin verification.'),
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? RunnerPalette.darkCard : RunnerPalette.pageWhite,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'पहचान और आधार स्थिति' : 'Identity & Aadhaar Status',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(Icons.qr_code_2_rounded, color: RunnerPalette.royalBlue),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.verifiedIdentityName?.isNotEmpty == true
                                ? state.verifiedIdentityName!
                                : (state.submittedIdentityName ?? (isHi ? 'पंजीकृत साथी' : 'Registered Partner')),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            aadhaarVerified
                                ? (isHi ? 'UIDAI डिजिटल हस्ताक्षरित आधार QR सत्यापित' : 'UIDAI Digitally Signed Aadhaar QR Verified')
                                : (state.isManualKycSubmitted
                                    ? (isHi ? 'दस्तावेज़ एडमिन जाँच में हैं' : 'Documents under Admin verification')
                                    : (isHi ? 'पहचान जाँच स्थिति सक्रिय' : 'Partner identity verified by admin')),
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: aadhaarVerified ? const Color(0xFFE8F5E9) : RunnerPalette.royalTint,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        aadhaarVerified
                            ? (isHi ? 'सत्यापित' : 'Verified')
                            : (isHi ? 'रिकॉर्ड में' : 'On File'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: aadhaarVerified ? Colors.green.shade800 : RunnerPalette.royalBlueDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? RunnerPalette.darkCard : RunnerPalette.pageWhite,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'बैंक और UPI पेआउट खाता' : 'Bank & UPI Payout Account',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.account_balance_rounded, color: RunnerPalette.royalBlue),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _maskSummary(state.payoutSummaryText),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${isHi ? "पेआउट स्थिति" : "Verification"}: $payoutStatusLabel',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: RunnerPalette.royalBlue,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const RunnerBankPayoutScreen()),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(
                      isHi ? 'बैंक / UPI पेआउट अपडेट करें' : 'Manage Bank / UPI Payout',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class RunnerIdentityDocumentsScreen extends StatelessWidget {
  const RunnerIdentityDocumentsScreen({super.key});

  @override
  Widget build(BuildContext context) => const RunnerKycPayoutsScreen();
}

// ============================================================================
// RUNNER BANK & UPI PAYOUT SETTINGS (OTP-secured bank updates + UPI setup)
// ============================================================================
class RunnerBankPayoutScreen extends StatefulWidget {
  const RunnerBankPayoutScreen({super.key});

  @override
  State<RunnerBankPayoutScreen> createState() => _RunnerBankPayoutScreenState();
}

class _RunnerBankPayoutScreenState extends State<RunnerBankPayoutScreen> {
  bool _isUpiMode = false;
  final _holderCtrl = TextEditingController();
  final _accountNoCtrl = TextEditingController();
  final _confirmAccountNoCtrl = TextEditingController();
  final _ifscCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();
  bool _isSaving = false;
  bool _isLookingUpIfsc = false;
  bool _otpSent = false;
  bool _sendingOtp = false;
  String? _resolvedBank;
  String? _resolvedBranch;
  String? _ifscMessage;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = RunnerStateProvider.of(context);
    _holderCtrl.text = state.verifiedIdentityName ??
        state.runnerProfile?['full_name']?.toString() ??
        state.currentUser?.name ??
        '';
    _upiCtrl.text = state.linkedUpiId;
    _isUpiMode = state.runnerProfile?['payout_method'] == 'upi' ||
        (state.linkedUpiId.isNotEmpty && state.runnerProfile?['bank_account_configured'] != true);
  }

  @override
  void dispose() {
    _holderCtrl.dispose();
    _accountNoCtrl.dispose();
    _confirmAccountNoCtrl.dispose();
    _ifscCtrl.dispose();
    _upiCtrl.dispose();
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupIfsc(RunnerAppState state, String rawIfsc) async {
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
            ? 'आईएफएससी प्रारूप मान्य है; सत्यापन के बाद विवरण अपडेट होंगे।'
            : 'IFSC format valid; saved for Pending Verification.';
      }
    });
  }

  Future<void> _sendOtpForBank(RunnerAppState state) async {
    final phone = (state.currentUser?.phone ?? '').trim();
    if (phone.isEmpty || _sendingOtp) return;
    setState(() => _sendingOtp = true);
    final res = await state.apiClient.sendOtp(phone: phone, role: 'runner');
    if (!mounted) return;
    setState(() {
      _sendingOtp = false;
      if (res.isSuccess) _otpSent = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? (state.isHindi ? 'पंजीकृत मोबाइल पर OTP भेजा गया' : 'OTP sent to registered mobile')
              : (res.errorMessage ?? 'OTP send failed'),
        ),
        backgroundColor: res.isSuccess ? GBColors.success : GBColors.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final hasPayout = state.hasPayoutConfigured;
    final honestStatus = PartnerPayoutMethodSection.formatHonestStatus(
      state.payoutVerificationStatus,
      isHindi: isHi,
    );
    final needsBankOtp = !_isUpiMode && state.isApproved;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'बैंक और UPI पेआउट' : 'Bank & UPI Payout'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: hasPayout ? RunnerPalette.royalTint : RunnerPalette.codAmberBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: hasPayout ? RunnerPalette.royalTintBorder : RunnerPalette.codAmberBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${isHi ? "पेआउट की स्थिति" : "Payout Status"}: ${hasPayout ? honestStatus : (isHi ? "अभी जुड़ा नहीं है" : "Not Configured")}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 4),
                Text(state.payoutSummaryText, style: const TextStyle(fontSize: 12.5, color: RunnerPalette.textSecondary)),
              ],
            ),
          ),
          const SizedBox(height: 18),
          PartnerPayoutMethodSection(
            isHindi: isHi,
            isUpiMode: _isUpiMode,
            isBusinessPartner: false,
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
          if (needsBankOtp) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: RunnerPalette.codAmberBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: RunnerPalette.codAmberBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isHi
                        ? 'सुरक्षा जांच: बैंक विवरण बदलने के लिए OTP दर्ज करें (24 घंटे कूलडाउन)'
                        : 'Security Check: Enter SMS OTP to update bank account (24h security lock)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: RunnerPalette.codAmberText,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _otpCtrl,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          decoration: InputDecoration(
                            counterText: '',
                            filled: true,
                            fillColor: Colors.white,
                            labelText: isHi ? '6 अंकों का OTP *' : '6-digit SMS OTP *',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: _sendingOtp ? null : () => _sendOtpForBank(state),
                        child: Text(
                          _sendingOtp
                              ? '...'
                              : (_otpSent
                                  ? (isHi ? 'पुनः भेजें' : 'Resend')
                                  : (isHi ? 'OTP भेजें' : 'Send OTP')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: RunnerPalette.royalBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _isSaving
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    final Map<String, dynamic> res;
                    if (needsBankOtp) {
                      if (_accountNoCtrl.text.trim() != _confirmAccountNoCtrl.text.trim()) {
                        setState(() => _isSaving = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(isHi ? 'दोनों खाता नंबर मेल नहीं खाते' : 'Account numbers do not match'),
                            backgroundColor: GBColors.error,
                          ),
                        );
                        return;
                      }
                      res = await state.updateBankDetails(
                        accountHolderName: _holderCtrl.text.trim(),
                        accountNumber: _accountNoCtrl.text.trim(),
                        ifscCode: _ifscCtrl.text.trim().toUpperCase(),
                        otp: _otpCtrl.text.trim(),
                      );
                    } else {
                      res = await state.setupPayout(
                        payoutMethod: _isUpiMode ? 'upi' : 'bank',
                        accountHolderName: _holderCtrl.text.trim(),
                        accountNumber: _isUpiMode ? null : _accountNoCtrl.text.trim(),
                        confirmAccountNumber: _isUpiMode ? null : _confirmAccountNoCtrl.text.trim(),
                        ifscCode: _isUpiMode ? null : _ifscCtrl.text.trim().toUpperCase(),
                        upiId: _isUpiMode ? _upiCtrl.text.trim() : null,
                      );
                    }
                    if (!mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          res['success'] == true
                              ? (isHi ? 'पेआउट खाता सेव हो गया ✓' : 'Payout details saved ✓')
                              : (res['error']?.toString() ?? 'Failed to save payout details'),
                        ),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) Navigator.of(context).pop();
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
// 5. APP PREFERENCES (Language, Appearance, Working Notifications + Sound/Vib)
// ============================================================================
class RunnerAppPreferencesScreen extends StatelessWidget {
  const RunnerAppPreferencesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget sectionTitle(String title) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 8),
          child: Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13.5,
              color: RunnerPalette.royalBlueDark,
            ),
          ),
        );

    Widget notifTile({
      required Key key,
      required IconData icon,
      required String title,
      required String subtitle,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
        ),
        child: SwitchListTile(
          key: key,
          secondary: Icon(icon, color: RunnerPalette.royalBlue),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          subtitle: Text(subtitle, style: const TextStyle(fontSize: 11.5)),
          value: value,
          activeThumbColor: RunnerPalette.royalBlue,
          onChanged: onChanged,
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'ऐप प्राथमिकताएँ' : 'App Preferences'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
        children: [
          sectionTitle(isHi ? 'भाषा (Language)' : 'Language'),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      key: const Key('pref_lang_en'),
                      label: const Center(child: Text('English', style: TextStyle(fontWeight: FontWeight.w700))),
                      selected: !isHi,
                      selectedColor: RunnerPalette.royalTint,
                      onSelected: (_) => state.setLocale('en'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ChoiceChip(
                      key: const Key('pref_lang_hi'),
                      label: const Center(child: Text('हिन्दी', style: TextStyle(fontWeight: FontWeight.w700))),
                      selected: isHi,
                      selectedColor: RunnerPalette.royalTint,
                      onSelected: (_) => state.setLocale('hi'),
                    ),
                  ),
                ],
              ),
            ),
          ),

          sectionTitle(isHi ? 'दिखावट (Appearance)' : 'Appearance'),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      key: const Key('pref_theme_light'),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      label: Center(
                        child: Text(
                          isHi ? 'लाइट' : 'Light',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                      selected: state.themeMode == ThemeMode.light,
                      selectedColor: RunnerPalette.royalTint,
                      onSelected: (_) => state.setTheme(ThemeMode.light),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ChoiceChip(
                      key: const Key('pref_theme_dark'),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      label: Center(
                        child: Text(
                          isHi ? 'डार्क' : 'Dark',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                      selected: state.themeMode == ThemeMode.dark,
                      selectedColor: RunnerPalette.royalTint,
                      onSelected: (_) => state.setTheme(ThemeMode.dark),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ChoiceChip(
                      key: const Key('pref_theme_system'),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      label: Center(
                        child: Text(
                          isHi ? 'सिस्टम' : 'System',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                      selected: state.themeMode == ThemeMode.system,
                      selectedColor: RunnerPalette.royalTint,
                      onSelected: (_) => state.setTheme(ThemeMode.system),
                    ),
                  ),
                ],
              ),
            ),
          ),

          sectionTitle(isHi ? 'सूचनाएँ व अलर्ट' : 'Notifications & Alerts'),
          notifTile(
            key: const Key('pref_notif_new_delivery'),
            icon: Icons.delivery_dining_rounded,
            title: isHi ? 'नई डिलीवरी सूचनाएँ' : 'New Delivery Alerts',
            subtitle: isHi ? 'नया ऑर्डर मिलने पर तुरंत अलर्ट पाएं' : 'Instant alert when a nearby delivery arrives',
            value: state.notifNewDelivery,
            onChanged: (v) => state.setNotificationPreference('new_delivery', v),
          ),
          notifTile(
            key: const Key('pref_notif_order_updates'),
            icon: Icons.sync_rounded,
            title: isHi ? 'ऑर्डर अपडेट' : 'Order Updates',
            subtitle: isHi ? 'पिकअप या ग्राहक संदेश के अपडेट' : 'Updates on packing, readiness, or customer messages',
            value: state.notifOrderUpdates,
            onChanged: (v) => state.setNotificationPreference('order_updates', v),
          ),
          notifTile(
            key: const Key('pref_notif_return_pickups'),
            icon: Icons.assignment_return_outlined,
            title: isHi ? 'रिटर्न पिकअप अलर्ट' : 'Return Pickup Alerts',
            subtitle: isHi ? 'वापसी या बदलाव पिकअप की सूचना' : 'Alerts for customer return and exchange tasks',
            value: state.notifReturnPickups,
            onChanged: (v) => state.setNotificationPreference('return_pickups', v),
          ),
          notifTile(
            key: const Key('pref_notif_settlements'),
            icon: Icons.account_balance_wallet_outlined,
            title: isHi ? 'हिसाब व पेमेंट सूचनाएँ' : 'Settlement Notifications',
            subtitle: isHi ? 'कमाई ट्रांसफर व कैश जमा रसीद अलर्ट' : 'Updates on weekly payout transfers and hub deposits',
            value: state.notifSettlements,
            onChanged: (v) => state.setNotificationPreference('settlements', v),
          ),
          notifTile(
            key: const Key('pref_notif_sound'),
            icon: Icons.volume_up_rounded,
            title: isHi ? 'अलर्ट ध्वनि (Sound)' : 'Sound',
            subtitle: isHi ? 'नए ऑर्डर पर ध्वनि बजाएं' : 'Play chime when new delivery alerts arrive',
            value: state.notifSound,
            onChanged: (v) async {
              await state.setNotificationPreference('sound', v);
              if (v) state.playIncomingAlertCue();
            },
          ),
          notifTile(
            key: const Key('pref_notif_vibration'),
            icon: Icons.vibration_rounded,
            title: isHi ? 'वाइब्रेशन (Vibration)' : 'Vibration',
            subtitle: isHi ? 'नए ऑर्डर पर फोन वाइब्रेट हो' : 'Vibrate device on incoming alerts',
            value: state.notifVibration,
            onChanged: (v) async {
              await state.setNotificationPreference('vibration', v);
              if (v) state.playIncomingAlertCue();
            },
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 6. HELP & SUPPORT (Official Email: contact@apnagaonbazaar.in, FAQs, Tickets)
// ============================================================================
class RunnerHelpSupportScreen extends StatefulWidget {
  const RunnerHelpSupportScreen({super.key});

  @override
  State<RunnerHelpSupportScreen> createState() => _RunnerHelpSupportScreenState();
}

class _RunnerHelpSupportScreenState extends State<RunnerHelpSupportScreen> {
  final _subCtrl = TextEditingController();
  final _msgCtrl = TextEditingController();
  String _category = 'DELIVERY_ASSISTANCE';
  List<Map<String, dynamic>> _tickets = [];
  bool _loadingTickets = true;
  bool _submitting = false;
  bool _loadedOnce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loadedOnce) {
      _loadedOnce = true;
      _loadTickets();
    }
  }

  @override
  void dispose() {
    _subCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTickets() async {
    final state = RunnerStateProvider.of(context);
    setState(() => _loadingTickets = true);
    final res = await state.apiClient.getCustomerTickets();
    if (!mounted) return;
    setState(() {
      _loadingTickets = false;
      if (res.isSuccess && res.data != null) {
        _tickets = List<Map<String, dynamic>>.from(res.data!);
      }
    });
  }

  Future<void> _submitTicket(RunnerAppState state, {String? presetCategory, String? presetSubject, String? presetBody}) async {
    final isHi = state.isHindi;
    final cat = presetCategory ?? _category;
    final sub = (presetSubject ?? _subCtrl.text).trim();
    final body = (presetBody ?? _msgCtrl.text).trim();
    if (sub.length < 3 || body.length < 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'कृपया विषय और समस्या विस्तार से लिखें' : 'Please enter a valid subject and description'),
          backgroundColor: GBColors.error,
        ),
      );
      return;
    }
    setState(() => _submitting = true);
    final res = await state.apiClient.createSupportTicket(
      orderId: state.activeMission?.id,
      category: cat,
      subject: sub,
      message: body,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (res.isSuccess) {
      _subCtrl.clear();
      _msgCtrl.clear();
      await _loadTickets();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'सहायता टिकट दर्ज हो गया ✓' : 'Support ticket submitted ✓'),
          backgroundColor: GBColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'Could not submit ticket'),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final faqs = [
      (
        isHi ? 'पिकअप कोड (Handover PIN) कहाँ दिखता है?' : 'Where is the Store Handover PIN shown?',
        isHi
            ? 'सक्रिय डिलीवरी टैब में ऊपर दाईं ओर 4 अंकों का हैंडओवर पिन दिखता है। दुकानदार को यह बताकर ऑर्डर पिकअप करें।'
            : 'The 4-digit Handover PIN is visible at the top-right of the Active Run tab. Share it with the storekeeper at pickup.'
      ),
      (
        isHi ? 'COD कैश और डिजिटल QR में क्या अंतर है?' : 'What is the difference between COD Cash and Admin QR?',
        isHi
            ? 'कैश लेने पर पास में कैश (Due) जुड़ता है जिसे हब पर जमा करना होता है। ग्राहक द्वारा एडमिन QR भुगतान करने पर कैश बकाया नहीं बढ़ता।'
            : 'Collecting physical COD cash adds to your Cash in Hand balance for hub deposit. Customer Admin QR payments are verified directly without adding cash liability.'
      ),
      (
        isHi ? 'कमाई का पेमेंट कब आता है?' : 'When are delivery earnings settled?',
        isHi
            ? 'प्रत्येक सफल डिलीवरी के 48 घंटे की क्लियरेंस अवधि पूरी होने के बाद कमाई Available Payout में जुड़ती है।'
            : 'Earnings mature after the 48-hour settlement clearance window and move to Available Payout for bank/UPI disbursement.'
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'सहायता और संपर्क' : 'Help & Support'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          // Official Support Contact Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RunnerPalette.royalTint,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: RunnerPalette.royalTintBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'आधिकारिक सहायता ईमेल' : 'Official Support Email',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: RunnerPalette.royalBlueDark, fontSize: 13.5),
                ),
                const SizedBox(height: 6),
                InkWell(
                  onTap: () => launchUrl(Uri.parse('mailto:contact@apnagaonbazaar.in?subject=Gaon%20Mitra%20Support')),
                  child: const Row(
                    children: [
                      Icon(Icons.email_rounded, size: 18, color: RunnerPalette.royalBlue),
                      SizedBox(width: 8),
                      Text(
                        'contact@apnagaonbazaar.in',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          color: RunnerPalette.royalBlue,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.red.shade700,
                          side: BorderSide(color: Colors.red.shade400),
                        ),
                        onPressed: () => _submitTicket(
                          state,
                          presetCategory: 'EMERGENCY_SOS',
                          presetSubject: 'URGENT SOS: Rider Emergency Assistance',
                          presetBody: 'Runner requested emergency roadside / delivery support via Help & Support.',
                        ),
                        icon: const Icon(Icons.sos_rounded, size: 18),
                        label: Text(isHi ? 'आपातकालीन सहायता (SOS)' : 'Emergency SOS'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => launchUrl(Uri.parse('mailto:contact@apnagaonbazaar.in?subject=Gaon%20Mitra%20Partner%20Support')),
                        icon: const Icon(Icons.mail_outline_rounded, size: 18),
                        label: Text(isHi ? 'ईमेल भेजें' : 'Email Support'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          Text(isHi ? 'अक्सर पूछे जाने वाले सवाल (FAQs)' : 'Frequently Asked Questions', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 8),
          ...faqs.map(
            (f) => Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
              ),
              child: ExpansionTile(
                title: Text(f.$1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
                  Text(f.$2, style: TextStyle(fontSize: 12.5, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          Text(isHi ? 'सहायता टिकट दर्ज करें' : 'Raise a Support Ticket', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: InputDecoration(
              labelText: isHi ? 'सहायता प्रकार' : 'Assistance Type',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            items: [
              DropdownMenuItem(value: 'DELIVERY_ASSISTANCE', child: Text(isHi ? 'डिलीवरी सहायता' : 'Delivery Assistance')),
              DropdownMenuItem(value: 'PAYMENT_SETTLEMENT', child: Text(isHi ? 'पेमेंट और हिसाब सहायता' : 'Payment & Settlement Assistance')),
              DropdownMenuItem(value: 'EMERGENCY_SOS', child: Text(isHi ? 'आपातकालीन सहायता' : 'Emergency Assistance')),
              DropdownMenuItem(value: 'RUNNER_SUPPORT', child: Text(isHi ? 'सामान्य सहायता' : 'General Partner Support')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _category = v);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _subCtrl,
            decoration: InputDecoration(
              labelText: isHi ? 'विषय *' : 'Subject *',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _msgCtrl,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: isHi ? 'समस्या लिखें *' : 'Describe your issue *',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: RunnerPalette.royalBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            onPressed: _submitting ? null : () => _submitTicket(state),
            child: Text(isHi ? 'टिकट भेजें' : 'Submit Ticket', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),

          const SizedBox(height: 22),
          Text(isHi ? 'मेरे सहायता टिकट' : 'My Support Tickets', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 8),
          if (_loadingTickets)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_tickets.isEmpty)
            Text(
              isHi ? 'अभी कोई सहायता टिकट नहीं है।' : 'No support tickets raised yet.',
              style: const TextStyle(color: Colors.grey, fontSize: 12.5),
            )
          else
            ..._tickets.map((t) {
              final st = (t['status'] ?? 'OPEN').toString().toUpperCase();
              return Card(
                elevation: 0,
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                ),
                child: ListTile(
                  title: Text((t['subject'] ?? 'Support Ticket').toString(), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  subtitle: Text((t['message'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: st == 'RESOLVED' ? Colors.green.shade50 : RunnerPalette.codAmberBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      st,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: st == 'RESOLVED' ? Colors.green.shade800 : RunnerPalette.codAmberText,
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

// ============================================================================
// 7. LEGAL & POLICIES
// ============================================================================
class RunnerLegalPoliciesScreen extends StatelessWidget {
  const RunnerLegalPoliciesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'कानूनी व नीतियाँ' : 'Legal & Policies'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RunnerPalette.royalTint,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: RunnerPalette.royalTintBorder),
            ),
            child: Text(
              isHi
                  ? 'गाँव मित्र डिलीवरी पार्टनर सेवा शर्तें, गोपनीयता, भुगतान और वापसी नीतियाँ नीचे दी गई हैं।'
                  : 'Applicable Gaon Mitra Delivery Partner terms, privacy, payment, and cancellation policies are linked below.',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: RunnerPalette.navyDeep),
            ),
          ),
          const SizedBox(height: 14),
          GBLegalLinksCard(
            isHindi: isHi,
            onOpenUrl: (url) async {
              final uri = Uri.parse(url);
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 8. ACCOUNT SETTINGS (Logout & Delete Account inside Account Settings only)
// ============================================================================
class RunnerAccountSettingsScreen extends StatelessWidget {
  const RunnerAccountSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'खाता सेटिंग्स' : 'Account Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: ListTile(
              leading: const Icon(Icons.verified_user_outlined, color: RunnerPalette.royalBlue),
              title: Text(isHi ? 'ओटीपी आधारित खाता सुरक्षा' : 'OTP Account Security', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                isHi
                    ? 'पंजीकृत मोबाइल: +91 ${state.currentUser?.phone ?? "-"}'
                    : 'Registered Mobile: +91 ${state.currentUser?.phone ?? "-"}',
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: ListTile(
              leading: const Icon(Icons.privacy_tip_outlined, color: RunnerPalette.royalBlue),
              title: Text(isHi ? 'गोपनीयता व डेटा प्रबंधन' : 'Privacy & Data Management', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('contact@apnagaonbazaar.in'),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => launchUrl(
                Uri.parse('https://www.apnagaonbazaar.in/privacy-policy.html'),
                mode: LaunchMode.externalApplication,
              ),
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            key: const Key('btn_account_logout'),
            style: ElevatedButton.styleFrom(
              backgroundColor: RunnerPalette.navyHeader,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.logout_rounded),
            label: Text(isHi ? 'लॉग आउट करें' : 'Logout', style: const TextStyle(fontWeight: FontWeight.w800)),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(isHi ? 'लॉग आउट' : 'Logout'),
                  content: Text(isHi ? 'क्या आप गाँव मित्र से लॉग आउट करना चाहते हैं?' : 'Do you want to log out of Gaon Mitra?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: RunnerPalette.royalBlue, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(isHi ? 'लॉग आउट' : 'Logout'),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await state.logout();
                if (!context.mounted) return;
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
                  (_) => false,
                );
              }
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('btn_account_delete'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.red.shade700,
              side: BorderSide(color: Colors.red.shade400),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.delete_forever_outlined),
            label: Text(isHi ? 'डिलीवरी पार्टनर खाता हटाएं' : 'Delete Account', style: const TextStyle(fontWeight: FontWeight.w800)),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(isHi ? 'खाता स्थायी रूप से हटाएं' : 'Permanently Delete Account'),
                  content: Text(
                    isHi
                        ? 'क्या आप वाकई अपना गाँव मित्र खाता और लॉगिन डेटा हटाना चाहते हैं?'
                        : 'Are you sure you want to permanently delete your Gaon Mitra account and data?',
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(isHi ? 'नहीं' : 'Cancel')),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(isHi ? 'हाँ, खाता हटाएं' : 'Confirm Delete'),
                    ),
                  ],
                ),
              );
              if (confirm != true || !context.mounted) return;
              final res = await state.deleteAccount();
              if (!context.mounted) return;
              if (res['success'] == true) {
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
                  (_) => false,
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(res['message']?.toString() ?? 'Delete failed'), backgroundColor: GBColors.error),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 9. ABOUT GAON MITRA (23 Verified Expandable Topics + Dynamic Version)
// ============================================================================
class RunnerAboutScreen extends StatelessWidget {
  const RunnerAboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final versionLine = 'v${state.appVersion} (Build ${state.appBuildNumber})';

    final sections = <(String, String)>[
      (
        isHi ? 'गाँव मित्र के बारे में' : 'About Gaon Mitra',
        isHi
            ? 'गाँव मित्र, अपना गाँवबाज़ार प्लेटफॉर्म का समर्पित डिलीवरी पार्टनर ऐप है जो स्थानीय दुकानों से ग्रामीण ग्राहकों तक समय पर ऑर्डर पहुँचाता है।'
            : 'Gaon Mitra is the official delivery partner application for Apna GaonBazaar, connecting local village shops and customers through neighborhood fulfillment.',
      ),
      (
        isHi ? 'अपना गाँवबाज़ार के बारे में' : 'About Apna GaonBazaar',
        isHi
            ? 'अपना गाँवबाज़ार एक हाइपरलोकल ग्रामीण मार्केटप्लेस है जो किराना, फल-सब्जी, डेयरी, भोजन, इलेक्ट्रॉनिक्स व आवश्यक वस्तुओं की स्थानीय उपलब्धता आसान बनाता है।'
            : 'Apna GaonBazaar is a hyperlocal rural marketplace connecting neighborhood stores, customers, and verified local delivery partners.',
      ),
      (
        isHi ? 'हमारा उद्देश्य (Our Mission)' : 'Our Mission',
        isHi
            ? 'स्थानीय दुकानदारों और ग्रामीण डिलीवरी साथियों को डिजिटल तकनीक से जोड़कर विश्वसनीय स्थानीय डिलीवरी सेवा प्रदान करना।'
            : 'To enable dependable local doorstep delivery by empowering neighborhood shops and verified village delivery partners with simple mobile technology.',
      ),
      (
        isHi ? 'हमारी दृष्टि (Our Vision)' : 'Our Vision',
        isHi
            ? 'हर ग्राम पंचायत और कस्बे में पारदर्शी, भरोसेमंद और सुगम डिजिटल वाणिज्य सेवाएँ पहुँचाना।'
            : 'To make everyday hyperlocal commerce transparent, accessible, and sustainable across rural communities.',
      ),
      (
        isHi ? 'गाँव मित्र कैसे काम करता है' : 'How Gaon Mitra Works',
        isHi
            ? 'ड्यूटी चालू करने पर आपके कार्य क्षेत्र के उपलब्ध ऑर्डर मिशन दिखते हैं। मिशन स्वीकार करके दुकान से पिकअप करें और ग्राहक पिन से डिलीवरी पूरी करें।'
            : 'Toggle On Duty to view available delivery missions in your zone, accept a mission, verify pickup with the store, navigate to the customer, and complete delivery using OTP verification.',
      ),
      (
        isHi ? 'डिलीवरी साथियों के लिए लाभ' : 'Benefits for Delivery Partners',
        isHi
            ? 'लचीला ड्यूटी समय, साइकिल व मोटरसाइकिल दोनों के लिए अवसर, 0% प्लेटफॉर्म कटौती और पारदर्शी बहीखाता।'
            : 'Flexible On/Off Duty availability, support for both bicycle and motorized vehicles, 0% platform deduction on delivery share, and transparent trip ledgers.',
      ),
      (
        isHi ? 'ग्रामीण रोजगार अवसर' : 'Rural Employment Opportunities',
        isHi
            ? 'स्थानीय युवक अपने ही गाँव व प्रखंड क्षेत्र में रहते हुए पंजीकरण, आधार QR सत्यापन और एडमिन मंज़ूरी के बाद डिलीवरी मिशन से जुड़ सकते हैं।'
            : 'Local residents can work within their own village or block zone after onboarding verification and Super Admin approval.',
      ),
      (
        isHi ? 'डिलीवरी पार्टनर पंजीकरण' : 'Delivery Partner Registration',
        isHi
            ? 'मोबाइल OTP लॉगिन, वाहन विवरण, कार्य क्षेत्र चयन, आधार Secure QR सत्यापन, बैंक/UPI विवरण और एडमिन स्वीकृति शामिल है। ड्राइविंग लाइसेंस अनिवार्य नहीं है।'
            : 'Includes mobile OTP verification, vehicle details (no mandatory driving licence), delivery zone selection, Aadhaar Secure QR verification, payout setup, and admin review.',
      ),
      (
        isHi ? 'ड्यूटी उपलब्धता (On/Off Duty)' : 'Duty Availability',
        isHi
            ? 'केवल मंज़ूर साथी मिशन टैब से ड्यूटी चालू या बंद कर सकते हैं। ड्यूटी चालू रहने पर ही नए मिशन दिखते हैं और लाइव लोकेशन सिंक होती है।'
            : 'Approved runners can toggle On Duty or Off Duty anytime from the Missions dashboard to control incoming mission availability and live GPS updates.',
      ),
      (
        isHi ? 'डिलीवरी मिशन प्राप्त करना' : 'Receiving Delivery Missions',
        isHi
            ? 'आपके कार्य क्षेत्र की परिधि (डिफ़ॉल्ट 8 किमी) के अंदर तैयार ऑर्डर मिशन सूची में दिखते हैं, जहाँ दुकान और ग्राहक की दूरी पहले से दिखती है।'
            : 'Ready orders within your delivery radius appear in Available Delivery Missions with pickup distance, drop distance, and runner payout shown clearly before accepting.',
      ),
      (
        isHi ? 'दुकान से पिकअप प्रक्रिया' : 'Store Pickup Procedure',
        isHi
            ? 'रास्ता देखें बटन से दुकान पर पहुँचें, 4 अंकों का हैंडओवर पिन दिखाएं, सामान की जाँच करें और पिकअप कन्फर्म दबाएं।'
            : 'Use Navigate to Store, present your 4-digit Handover PIN to the vendor, verify packed items (or serial tags if applicable), and confirm pickup.',
      ),
      (
        isHi ? 'ग्राहक डिलीवरी प्रक्रिया' : 'Customer Delivery Procedure',
        isHi
            ? 'रास्ता देखें से ग्राहक लोकेशन पर जाएँ। आवश्यकता पड़ने पर कॉल या चैट (लाइव लोकेशन सहित) से संपर्क करें।'
            : 'Use Navigate to Customer to reach the drop-off pin. Use Call or Chat (with live location sharing) to coordinate doorstep handover.',
      ),
      (
        isHi ? 'डिलीवरी सत्यापन (OTP)' : 'Delivery Verification',
        isHi
            ? 'हर डिलीवरी ग्राहक के 4 अंकों के डिलीवरी OTP से सत्यापित होती है ताकि सही ग्राहक को ही ऑर्डर प्राप्त हो।'
            : 'Every delivery requires the customer’s 4-digit Delivery PIN to ensure verified handover and prevent premature completion.',
      ),
      (
        isHi ? 'COD कैश प्रबंधन' : 'COD Cash Management',
        isHi
            ? 'COD ऑर्डर पर लिया गया कैश अलग से Pass in Hand (COD) में दिखता है जिसे स्थानीय हब पर जमा कर रसीद नंबर द्वारा मिलान किया जाता है।'
            : 'Cash collected on COD orders is tracked separately from your earnings in Cash in Hand and reconciled when deposited at your local operations hub.',
      ),
      (
        isHi ? 'कमाई और हिसाब (Settlements)' : 'Earnings and Settlements',
        isHi
            ? 'डिलीवरी शुल्क हिस्सेदारी, 48 घंटे क्लियरेंस विंडो, भुगतान इतिहास और किसी भी समायोजन का पूरा विवरण बहीखाता टैब में रहता है।'
            : 'Track delivery earnings, 48-hour clearance timing, Available Payout, settled disbursements, and adjustments in the Ledger tab.',
      ),
      (
        isHi ? 'रिटर्न और एक्सचेंज पिकअप' : 'Returns and Exchange Pickups',
        isHi
            ? 'एडमिन द्वारा स्वीकृत वापसी या बदलाव कार्य मिशन टैब में आते हैं, जिन्हें OTP सत्यापन के साथ पूरा किया जाता है।'
            : 'Approved return pickups and exchange deliveries appear in Missions with pickup and exchange PIN verification.',
      ),
      (
        isHi ? 'सुरक्षा और आपातकालीन सहायता' : 'Safety and Emergency Assistance',
        isHi
            ? 'सक्रिय डिलीवरी के दौरान वाहन खराबी या आपात स्थिति के लिए सक्रिय रन व सहायता अनुभाग में तुरंत SOS टिकट उपलब्ध है।'
            : 'Quick Emergency SOS access is available on Active Run and Help & Support for vehicle breakdown or urgent assistance.',
      ),
      (
        isHi ? 'गोपनीयता व सुरक्षा' : 'Privacy and Security',
        isHi
            ? 'ग्राहक विवरण केवल असाइन किए गए सक्रिय ऑर्डर के लिए दिखता है और OTP व आधार KYC डेटा सुरक्षित रूप से एन्क्रिप्टेड रहता है।'
            : 'Customer contact and exact drop coordinates are scoped strictly to authorized assigned deliveries, with encrypted authentication and masked payout info.',
      ),
      (
        isHi ? 'सहायता जानकारी' : 'Support Information',
        isHi
            ? 'किसी भी सहायता, हिसाब प्रश्न या तकनीकी समस्या के लिए सहायता टिकट बनाएं या contact@apnagaonbazaar.in पर लिखें।'
            : 'For operational, payment, or technical support, raise a ticket inside Help & Support or email contact@apnagaonbazaar.in.',
      ),
      (
        isHi ? 'आधिकारिक वेबसाइट' : 'Official Website',
        'Partner Portal: https://mitra.apnagaonbazaar.in\nPlatform Website: https://www.apnagaonbazaar.in',
      ),
      (
        isHi ? 'संपर्क जानकारी' : 'Contact Information',
        'Apna GaonBazaar Partner Support\nEmail: contact@apnagaonbazaar.in',
      ),
      (
        isHi ? 'एप्लिकेशन संस्करण' : 'Application Version',
        'Gaon Mitra $versionLine',
      ),
      (
        isHi ? 'कॉपीराइट जानकारी' : 'Copyright Information',
        '© 2026 Apna GaonBazaar. All rights reserved.',
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'गाँव मित्र के बारे में' : 'About Gaon Mitra'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [RunnerPalette.navyDeep, RunnerPalette.navyHeader],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.two_wheeler_rounded, color: Colors.white, size: 30),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Gaon Mitra • अपना गाँवबाज़ार',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        versionLine,
                        key: const Key('runner_about_version_text'),
                        style: const TextStyle(color: Color(0xFFDBEAFE), fontWeight: FontWeight.w600, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ...sections.map(
            (item) => Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
              ),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                title: Text(item.$1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      item.$2,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
