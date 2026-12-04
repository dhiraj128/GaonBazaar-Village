import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import '../state/runner_state.dart';
import 'runner_service_area_picker_screen.dart';

// ============================================================================
// 1. RUNNER PERSONAL PROFILE SCREEN
// ============================================================================
class RunnerPersonalProfileScreen extends StatefulWidget {
  const RunnerPersonalProfileScreen({super.key});

  @override
  State<RunnerPersonalProfileScreen> createState() => _RunnerPersonalProfileScreenState();
}

class _RunnerPersonalProfileScreenState extends State<RunnerPersonalProfileScreen> {
  final _nameCtrl = TextEditingController();
  final _emergencyPhoneCtrl = TextEditingController();
  bool _isSaving = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final state = RunnerStateProvider.of(context);
    _nameCtrl.text = state.runnerProfile?['full_name'] ?? state.currentUser?.name ?? '';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emergencyPhoneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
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
            child: const Icon(Icons.two_wheeler, color: Colors.white, size: 40),
          ),
          const SizedBox(height: 20),
          Text(isHi ? 'डिलीवरी साथी का पूरा नाम' : 'Full Name', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              prefixIcon: const Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: 16),
          Text(isHi ? 'पंजीकृत मोबाइल नंबर (लॉगिन)' : 'Registered Mobile Number', style: const TextStyle(fontWeight: FontWeight.w700)),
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
                    await state.updateRunnerProfile({'full_name': _nameCtrl.text.trim()});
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
// 2. RUNNER VEHICLE DETAILS SCREEN
// ============================================================================
class RunnerVehicleDetailsScreen extends StatefulWidget {
  const RunnerVehicleDetailsScreen({super.key});

  @override
  State<RunnerVehicleDetailsScreen> createState() => _RunnerVehicleDetailsScreenState();
}

class _RunnerVehicleDetailsScreenState extends State<RunnerVehicleDetailsScreen> {
  late String _vehicleType;
  final _vehNoCtrl = TextEditingController();
  final _dlCtrl = TextEditingController();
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
    _dlCtrl.text = state.runnerProfile?['dl_number'] ?? state.runnerProfile?['driving_licence_no'] ?? '';
  }

  @override
  void dispose() {
    _vehNoCtrl.dispose();
    _dlCtrl.dispose();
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
            initialValue: ['Motorcycle', 'Scooter', 'Bicycle', 'Electric Cycle'].contains(_vehicleType) ? _vehicleType : 'Motorcycle',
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
            Text(isHi ? 'गाड़ी नंबर *' : 'Vehicle Number *', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            TextField(
              controller: _vehNoCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(hintText: 'BR-06-AB-1234', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
            ),
            const SizedBox(height: 16),
            Text(isHi ? 'ड्राइविंग लाइसेंस नंबर *' : 'Driving Licence Number *', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            TextField(
              controller: _dlCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(hintText: 'DL-06-20220012345', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
              child: Text(
                isHi ? 'साइकिल डिलीवरी हेतु ड्राइविंग लाइसेंस आवश्यक नहीं है।' : 'Driving licence is exempt for bicycle delivery.',
                style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 12),
              ),
            ),
          ],
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, padding: const EdgeInsets.symmetric(vertical: 12)),
            onPressed: _isSaving
                ? null
                : () async {
                    setState(() => _isSaving = true);
                    await state.updateRunnerProfile({
                      'full_name': state.runnerProfile?['full_name'] ?? state.currentUser?.name ?? 'Runner',
                      'vehicle_type': _vehicleType,
                      'vehicle_number': isMotorized ? _vehNoCtrl.text.trim().toUpperCase() : 'BICYCLE',
                      'driving_licence_no': isMotorized ? _dlCtrl.text.trim().toUpperCase() : 'EXEMPT',
                    });
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(isHi ? 'वाहन विवरण सुरक्षित हो गया' : 'Vehicle details updated'), backgroundColor: GBColors.success),
                    );
                    Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'वाहन सुरक्षित करें' : 'Save Vehicle Details', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 3. RUNNER IDENTITY & DOCUMENTS SCREEN
// ============================================================================
class RunnerIdentityDocumentsScreen extends StatelessWidget {
  const RunnerIdentityDocumentsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;
    final isApproved = state.isApproved;
    final aadhaarVerified = state.isAadhaarVerified;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'पहचान एवं सत्यापन दस्तावेज' : 'Identity & Documents'),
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
                            ? (isHi ? 'सुपर एडमिन द्वारा स्वीकृत साथी' : 'Admin Approved Delivery Partner')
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
                            ? (isHi ? 'आपकी प्रोफ़ाइल स्वीकृत है। आप ड्यूटी ऑन कर सकते हैं।' : 'Account approved and eligible to go online for missions.')
                            : (isHi ? 'सुपर एडमिन द्वारा समीक्षा जारी है (1–2 कार्य दिवस)।' : 'Super Admin review typically takes 1–2 working days.'),
                        style: const TextStyle(fontSize: 12, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.qr_code_2_rounded, color: GBColors.primary),
            title: Text(isHi ? 'आधार सुरक्षित QR पहचान' : 'Aadhaar Secure QR Identity'),
            subtitle: Text(
              aadhaarVerified
                  ? (state.verifiedIdentityName?.isNotEmpty == true
                      ? state.verifiedIdentityName!
                      : (isHi ? 'UIDAI सुरक्षित QR हस्ताक्षर सत्यापित' : 'UIDAI Secure QR Signature Verified'))
                  : (isHi ? 'QR सत्यापन लंबित' : 'Aadhaar QR Pending'),
            ),
            trailing: Chip(
              label: Text(
                aadhaarVerified ? (isHi ? 'सत्यापित' : 'Verified') : (isHi ? 'लंबित' : 'Pending'),
                style: TextStyle(fontSize: 11, color: aadhaarVerified ? Colors.green : Colors.orange.shade800),
              ),
              backgroundColor: aadhaarVerified ? const Color(0xFFE8F5E9) : Colors.orange.shade50,
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: Colors.grey.shade300)),
            leading: const Icon(Icons.credit_card_outlined, color: GBColors.secondary),
            title: Text(isHi ? 'ड्राइविंग लाइसेंस' : 'Driving Licence'),
            subtitle: Text(state.runnerProfile?['dl_number']?.toString() ?? 'EXEMPT-BICYCLE'),
            trailing: Chip(
              label: Text(isApproved ? 'Approved' : 'Pending', style: TextStyle(fontSize: 11, color: isApproved ? Colors.green : Colors.amber.shade900)),
              backgroundColor: isApproved ? const Color(0xFFE8F5E9) : Colors.amber.shade100,
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 4. RUNNER DELIVERY AREA SCREEN (Independent 8 km Service Area)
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
    _lat = state.serviceAreaLatitude ?? 26.2230;
    _lng = state.serviceAreaLongitude ?? 85.3520;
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

    return Scaffold(
      appBar: AppBar(
        title: Text(isHi ? 'डिलीवरी कार्य क्षेत्र (8 किमी)' : 'Delivery Area (8 km Zone)'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: GBColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi
                      ? 'सक्रिय केंद्र: ${_villageCtrl.text.trim().isEmpty ? "चयनित नहीं" : _villageCtrl.text.trim()} (8 किमी दायरा)'
                      : 'Active Center: ${_villageCtrl.text.trim().isEmpty ? "Not set" : _villageCtrl.text.trim()} (8 km radius)',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GBColors.primary),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi
                      ? 'यह आपका पंजीकृत कार्य क्षेत्र है (लाइव GPS से अलग)। इसे अपडेट करने से आपकी स्वीकृति प्रभावित नहीं होती।'
                      : 'Stored independently from live GPS updates. Changing this updates eligible jobs within 8 km without losing approval.',
                  style: const TextStyle(fontSize: 11.5, color: Colors.grey),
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
              labelText: isHi ? 'मुख्य गाँव / ग्राम पंचायत *' : 'Center Village / Panchayat *',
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
              backgroundColor: GBColors.primary,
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
                              ? (isHi ? 'कार्य क्षेत्र सुरक्षित हो गया' : 'Delivery area saved')
                              : (res['error']?.toString() ?? 'Failed to save delivery area'),
                        ),
                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                      ),
                    );
                    if (res['success'] == true) {
                      Navigator.of(context).pop();
                    }
                  },
            child: Text(isHi ? 'क्षेत्र सुरक्षित करें' : 'Save Area', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 5. RUNNER BANK & UPI PAYOUT SETTINGS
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
            ? 'IFSC प्रारूप मान्य है; सत्यापन के बाद विवरण अपडेट होंगे।'
            : 'IFSC format valid; saved for Pending Verification.';
      }
    });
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
                  '${isHi ? "पेआउट स्थिति" : "Payout Status"}: ${hasPayout ? honestStatus : (isHi ? "सेटअप शेष" : "Not Configured")}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 4),
                Text(state.payoutSummaryText, style: const TextStyle(fontSize: 12.5, color: Colors.grey)),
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
                    if (res['success'] == true) Navigator.of(context).pop();
                  },
            child: Text(isHi ? 'पेआउट विवरण सहेजें' : 'Save Payout Details', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}
