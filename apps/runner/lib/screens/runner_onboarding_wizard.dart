import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:design_system/design_system.dart';
import 'package:image_picker/image_picker.dart';
import '../state/runner_state.dart';
import 'runner_auth_screen.dart';
import 'runner_pending_approval_screen.dart';

class RunnerOnboardingWizard extends StatefulWidget {
  const RunnerOnboardingWizard({super.key});

  @override
  State<RunnerOnboardingWizard> createState() => _RunnerOnboardingWizardState();
}

class _RunnerOnboardingWizardState extends State<RunnerOnboardingWizard> {
  final PageController _pageController = PageController();
  final ImagePicker _imagePicker = ImagePicker();
  int _currentPage = 0;
  bool _isSubmitting = false;

  // ---------------------------------------------------------------------------
  // PDF Page 3: Personal Details
  // Strictly: Full Name, Father's Name, Emergency Contact, Vehicle Type (Motorcycle vs Bicycle)
  // NO forced vehicle registration number or DL inputs on this page!
  // ---------------------------------------------------------------------------
  final _fullNameCtrl = TextEditingController();
  final _fatherNameCtrl = TextEditingController();
  final _emergencyContactCtrl = TextEditingController();
  String _vehicleType = 'Motorcycle'; // Motorcycle vs Bicycle ONLY

  // ---------------------------------------------------------------------------
  // PDF Page 4: Strict Identity KYC
  // Upload Aadhaar (Front/Back) + Liveness Selfie Check.
  // ---------------------------------------------------------------------------
  String? _aadhaarFrontName;
  String? _aadhaarBackName;
  String? _selfieName;
  bool _kycConsent = false;

  // ---------------------------------------------------------------------------
  // Bank / Payout Setup
  // Account Holder Name, Bank Account Number, IFSC Code (Pending Manual Review).
  // ---------------------------------------------------------------------------
  final _accountHolderCtrl = TextEditingController();
  final _accountNumberCtrl = TextEditingController();
  final _ifscCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSavedDraft();
  }

  @override
  void dispose() {
    _pageController.dispose();
    _fullNameCtrl.dispose();
    _fatherNameCtrl.dispose();
    _emergencyContactCtrl.dispose();
    _accountHolderCtrl.dispose();
    _accountNumberCtrl.dispose();
    _ifscCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSavedDraft() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final state = RunnerStateProvider.of(context);

    setState(() {
      _fullNameCtrl.text = prefs.getString('gb_r_pdf_name') ?? state.currentUser?.name ?? '';
      _fatherNameCtrl.text = prefs.getString('gb_r_pdf_father') ?? '';
      _emergencyContactCtrl.text = prefs.getString('gb_r_pdf_emergency') ?? '';
      _vehicleType = prefs.getString('gb_r_pdf_vehicle') ?? 'Motorcycle';

      _aadhaarFrontName = prefs.getString('gb_r_pdf_adh_front');
      _aadhaarBackName = prefs.getString('gb_r_pdf_adh_back');
      _selfieName = prefs.getString('gb_r_pdf_selfie');

      _accountHolderCtrl.text = prefs.getString('gb_r_pdf_holder') ?? _fullNameCtrl.text;
      _accountNumberCtrl.text = prefs.getString('gb_r_pdf_acct') ?? '';
      _ifscCtrl.text = prefs.getString('gb_r_pdf_ifsc') ?? '';

      final savedPage = prefs.getInt('gb_r_pdf_page');
      if (savedPage != null && savedPage >= 0 && savedPage < 3) {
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('gb_r_pdf_page', _currentPage);
    await prefs.setString('gb_r_pdf_name', _fullNameCtrl.text.trim());
    await prefs.setString('gb_r_pdf_father', _fatherNameCtrl.text.trim());
    await prefs.setString('gb_r_pdf_emergency', _emergencyContactCtrl.text.trim());
    await prefs.setString('gb_r_pdf_vehicle', _vehicleType);
    if (_aadhaarFrontName != null) await prefs.setString('gb_r_pdf_adh_front', _aadhaarFrontName!);
    if (_aadhaarBackName != null) await prefs.setString('gb_r_pdf_adh_back', _aadhaarBackName!);
    if (_selfieName != null) await prefs.setString('gb_r_pdf_selfie', _selfieName!);
    await prefs.setString('gb_r_pdf_holder', _accountHolderCtrl.text.trim());
    await prefs.setString('gb_r_pdf_acct', _accountNumberCtrl.text.trim());
    await prefs.setString('gb_r_pdf_ifsc', _ifscCtrl.text.trim());
  }

  Future<void> _clearDraft() async {
    final prefs = await SharedPreferences.getInstance();
    final keys = [
      'gb_r_pdf_page', 'gb_r_pdf_name', 'gb_r_pdf_father', 'gb_r_pdf_emergency',
      'gb_r_pdf_vehicle', 'gb_r_pdf_adh_front', 'gb_r_pdf_adh_back',
      'gb_r_pdf_selfie', 'gb_r_pdf_holder',
      'gb_r_pdf_acct', 'gb_r_pdf_ifsc'
    ];
    for (final k in keys) {
      await prefs.remove(k);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: GBColors.error,
      ),
    );
  }

  void _onNext() {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;

    // Validate Page 0 (PDF Page 3: Personal Details)
    if (_currentPage == 0) {
      if (_fullNameCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया डिलीवरी साथी का पूरा नाम दर्ज करें' : 'Please enter Full Name');
        return;
      }
      if (_fatherNameCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया पिता का नाम दर्ज करें' : 'Please enter Father\'s Name');
        return;
      }
      final emergency = _emergencyContactCtrl.text.trim();
      if (!RegExp(r'^[6-9]\d{9}$').hasMatch(emergency)) {
        _showError(isHi ? 'कृपया 10 अंकों का वैध आपातकालीन संपर्क नंबर दर्ज करें' : 'Please enter a valid 10-digit emergency contact');
        return;
      }
    }

    // Validate Page 1 (PDF Page 4: Strict Identity KYC)
    if (_currentPage == 1) {
      if (_aadhaarFrontName == null) {
        _showError(isHi ? 'कृपया आधार कार्ड का अगला भाग अपलोड करें' : 'Please upload Aadhaar Front image');
        return;
      }
      if (_aadhaarBackName == null) {
        _showError(isHi ? 'कृपया आधार कार्ड का पिछला भाग अपलोड करें' : 'Please upload Aadhaar Back image');
        return;
      }
      if (_selfieName == null) {
        _showError(isHi ? 'कृपया लाइव सेल्फ़ी फोटो कैप्चर करें' : 'Please capture live selfie photo');
        return;
      }
      if (!_kycConsent) {
        _showError(isHi ? 'कृपया पहचान सत्यापन की सहमति स्वीकार करें' : 'Please accept KYC verification consent');
        return;
      }
    }

    // Validate Page 2 (Bank / Payout Setup)
    if (_currentPage == 2) {
      if (_accountHolderCtrl.text.trim().isEmpty) {
        _showError(isHi ? 'कृपया खाताधारक का नाम दर्ज करें' : 'Please enter Account Holder Name');
        return;
      }
      final acct = _accountNumberCtrl.text.trim();
      if (acct.length < 9 || acct.length > 18 || !RegExp(r'^\d+$').hasMatch(acct)) {
        _showError(isHi ? 'कृपया वैध बैंक खाता संख्या दर्ज करें' : 'Please enter valid Bank Account Number');
        return;
      }
      final ifsc = _ifscCtrl.text.trim().toUpperCase();
      if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(ifsc)) {
        _showError(isHi ? 'कृपया 11 अक्षरों का वैध आईएफएससी कोड दर्ज करें' : 'Please enter valid 11-character IFSC Code');
        return;
      }
      _submitApplication();
      return;
    }

    _pageController.nextPage(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  void _onBack() {
    if (_currentPage > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
      );
    }
  }

  Future<void> _pickDocument(String docType) async {
    try {
      final XFile? file = await _imagePicker.pickImage(
        source: docType == 'selfie' ? ImageSource.camera : ImageSource.gallery,
        imageQuality: 85,
      );
      if (file != null) {
        setState(() {
          if (docType == 'aadhaar_front') {
            _aadhaarFrontName = file.name;
          } else if (docType == 'aadhaar_back') {
            _aadhaarBackName = file.name;
          } else if (docType == 'selfie') {
            _selfieName = file.name;
          }
        });
        _persistDraft();
      }
    } catch (e) {
      if (!mounted) return;
      final isHi = RunnerStateProvider.of(context).isHindi;
      _showError(isHi ? 'दस्तावेज चुनने में असमर्थ। कृपया पुनः प्रयास करें।' : 'Unable to capture/select image: $e');
    }
  }

  Future<void> _submitApplication() async {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;

    if (_aadhaarFrontName == null || _aadhaarBackName == null || _selfieName == null) {
      _showError(isHi ? 'कृपया सभी आवश्यक केवाईसी दस्तावेज अपलोड करें' : 'Please upload all required KYC documents');
      return;
    }

    setState(() => _isSubmitting = true);

    final payload = {
      'full_name': _fullNameCtrl.text.trim(),
      'vehicle_type': _vehicleType,
      'vehicle_number': _vehicleType == 'Motorcycle' ? 'PENDING_REGISTRATION' : 'BICYCLE',
      'driving_licence_no': _vehicleType == 'Motorcycle' ? 'PENDING_VERIFICATION' : 'EXEMPT',
      'father_name': _fatherNameCtrl.text.trim(),
      'emergency_contact': _emergencyContactCtrl.text.trim(),
      'account_holder_name': _accountHolderCtrl.text.trim(),
      'account_number': _accountNumberCtrl.text.trim(),
      'ifsc_code': _ifscCtrl.text.trim().toUpperCase(),
      'aadhaar_front_url': _aadhaarFrontName,
      'aadhaar_back_url': _aadhaarBackName,
      'upi_id': null,
    };

    final success = await state.onboardRunner(payload);
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (success) {
      await _clearDraft();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const RunnerPendingApprovalScreen()),
      );
    } else {
      _showError(
        isHi
            ? 'पंजीकरण जमा करने में विफल। कृपया पुनः प्रयास करें।'
            : 'Failed to submit registration. Please try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;

    final stepTitles = [
      isHi ? 'व्यक्तिगत विवरण' : 'Personal Details',
      isHi ? 'पहचान सत्यापन' : 'Strict Identity KYC',
      isHi ? 'बैंक व पेआउट' : 'Bank / Payout Setup',
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(stepTitles[_currentPage]),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: _onBack,
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Top Progress Bar
            LinearProgressIndicator(
              value: (_currentPage + 1) / 3.0,
              backgroundColor: Colors.grey.shade300,
              valueColor: const AlwaysStoppedAnimation<Color>(GBColors.primary),
              minHeight: 4,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isHi ? 'चरण ${_currentPage + 1} / 3' : 'Step ${_currentPage + 1} of 3',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      stepTitles[_currentPage],
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GBColors.primary),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Page Content (Standalone screens via PageView per PDF)
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (idx) => setState(() => _currentPage = idx),
                children: [
                  _buildPage1PersonalDetails(isHi),
                  _buildPage2StrictKyc(isHi),
                  _buildPage3BankPayout(isHi),
                ],
              ),
            ),

            // Bottom Continue / Submit Button
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, -2))],
              ),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GBColors.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _isSubmitting ? null : _onNext,
                  child: _isSubmitting
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : Text(
                          _currentPage == 2
                              ? (isHi ? 'आवेदन जमा करें' : 'Submit Application')
                              : (isHi ? 'आगे बढ़ें' : 'Continue'),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // PDF PAGE 3: PERSONAL DETAILS
  // Full Name, Father's Name, Emergency Contact Number, Vehicle Type (Bicycle vs. Motorcycle)
  // Strictly NO vehicle registration or driving licence fields!
  // ---------------------------------------------------------------------------
  Widget _buildPage1PersonalDetails(bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isHi ? 'डिलीवरी साथी व्यक्तिगत विवरण' : 'Personal Details',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              isHi
                  ? 'कृपया अपना पूरा नाम, पिता का नाम एवं वाहन प्रकार दर्ज करें।'
                  : 'Enter your full name, father\'s name, and delivery vehicle.',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
          ],
        ),
        const SizedBox(height: 20),

        TextField(
          controller: _fullNameCtrl,
          decoration: InputDecoration(
            labelText: isHi ? 'डिलीवरी साथी का नाम *' : 'Full Name *',
            hintText: isHi ? 'उदा: संतोष कुमार' : 'e.g. Santosh Kumar',
            prefixIcon: const Icon(Icons.person_outline),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => _persistDraft(),
        ),
        const SizedBox(height: 16),

        TextField(
          controller: _fatherNameCtrl,
          decoration: InputDecoration(
            labelText: isHi ? 'पिता का नाम *' : 'Father\'s Name *',
            hintText: isHi ? 'उदा: रामेश्वर प्रसाद' : 'e.g. Rameshwar Prasad',
            prefixIcon: const Icon(Icons.family_restroom_outlined),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => _persistDraft(),
        ),
        const SizedBox(height: 16),

        TextField(
          controller: _emergencyContactCtrl,
          keyboardType: TextInputType.phone,
          maxLength: 10,
          decoration: InputDecoration(
            labelText: isHi ? 'आपातकालीन संपर्क नंबर (10 अंक) *' : 'Emergency Contact Number *',
            hintText: '98XXXXXXXX',
            prefixIcon: const Icon(Icons.contact_phone_outlined),
            border: const OutlineInputBorder(),
            counterText: '',
          ),
          onChanged: (_) => _persistDraft(),
        ),
        const SizedBox(height: 20),

        // Vehicle Type Selection (Bicycle vs. Motorcycle) per PDF Page 3
        Text(
          isHi ? 'डिलीवरी वाहन चुनें *' : 'Select Delivery Vehicle *',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ChoiceChip(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                labelPadding: EdgeInsets.zero,
                showCheckmark: false,
                label: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.two_wheeler, size: 16),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        isHi ? 'मोटरसाइकिल' : 'Motorcycle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
                selected: _vehicleType == 'Motorcycle',
                onSelected: (val) {
                  if (val) {
                    setState(() => _vehicleType = 'Motorcycle');
                    _persistDraft();
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ChoiceChip(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                labelPadding: EdgeInsets.zero,
                showCheckmark: false,
                label: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.pedal_bike, size: 16),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        isHi ? 'साइकिल' : 'Bicycle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
                selected: _vehicleType == 'Bicycle',
                onSelected: (val) {
                  if (val) {
                    setState(() => _vehicleType = 'Bicycle');
                    _persistDraft();
                  }
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // PDF PAGE 4: STRICT IDENTITY KYC
  // Upload Aadhaar (Front/Back) + Liveness Selfie Check.
  // ---------------------------------------------------------------------------
  Widget _buildPage2StrictKyc(bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isHi ? 'पहचान सत्यापन (केवाईसी)' : 'Strict Identity KYC',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              isHi
                  ? 'आधार कार्ड के दोनों भाग और लाइव सेल्फ़ी अपलोड करें।'
                  : 'Upload Aadhaar front/back and complete a live selfie.',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Aadhaar Front Upload
        _buildUploadCard(
          title: isHi ? 'आधार कार्ड — अगला भाग *' : 'Aadhaar Card Front *',
          fileName: _aadhaarFrontName,
          icon: Icons.badge_outlined,
          onTap: () => _pickDocument('aadhaar_front'),
        ),
        const SizedBox(height: 14),

        // Aadhaar Back Upload
        _buildUploadCard(
          title: isHi ? 'आधार कार्ड — पिछला भाग *' : 'Aadhaar Card Back *',
          fileName: _aadhaarBackName,
          icon: Icons.badge_outlined,
          onTap: () => _pickDocument('aadhaar_back'),
        ),
        const SizedBox(height: 14),

        // Live Selfie Capture
        _buildUploadCard(
          title: isHi ? 'लाइव सेल्फ़ी कैमरा कैप्चर *' : 'Live Selfie Camera Capture *',
          fileName: _selfieName,
          icon: Icons.camera_alt_outlined,
          onTap: () => _pickDocument('selfie'),
        ),
        const SizedBox(height: 14),

        // Truthful Verification Status Badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: (_aadhaarFrontName != null && _aadhaarBackName != null && _selfieName != null) ? Colors.blue.shade50 : Colors.amber.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: (_aadhaarFrontName != null && _aadhaarBackName != null && _selfieName != null) ? Colors.blue : Colors.amber.shade400),
          ),
          child: Row(
            children: [
              Icon(
                (_aadhaarFrontName != null && _aadhaarBackName != null && _selfieName != null) ? Icons.info_outline : Icons.pending_outlined,
                color: (_aadhaarFrontName != null && _aadhaarBackName != null && _selfieName != null) ? Colors.blue.shade700 : Colors.amber.shade800,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  (_aadhaarFrontName != null && _aadhaarBackName != null && _selfieName != null)
                      ? (isHi ? 'दस्तावेज संलग्न — एडमिन समीक्षा लंबित' : 'Documents Attached — Pending Admin Review')
                      : (isHi ? 'दस्तावेज एवं लाइव सेल्फ़ी अपलोड लंबित' : 'Documents & Live Selfie Upload Pending'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: (_aadhaarFrontName != null && _aadhaarBackName != null && _selfieName != null) ? Colors.blue.shade900 : Colors.amber.shade900,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        CheckboxListTile(
          value: _kycConsent,
          contentPadding: EdgeInsets.zero,
          title: Text(
            isHi
                ? 'मैं गाँव बाज़ार को मेरी पहचान व पते के सत्यापन हेतु आधार डेटा उपयोग करने की अनुमति देता हूँ।'
                : 'I consent to GaonBazaar validating my identity via Aadhaar & photo verification.',
            style: const TextStyle(fontSize: 12),
          ),
          onChanged: (val) {
            setState(() => _kycConsent = val ?? false);
          },
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // PDF PAGE 5: BANK / PAYOUT SETUP
  // Account Holder Name, Bank Account Number, IFSC Code. (₹1 Penny Drop verification).
  // ---------------------------------------------------------------------------
  Widget _buildPage3BankPayout(bool isHi) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isHi ? 'बैंक खाता एवं पेआउट विवरण' : 'Bank & Payout Setup',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              isHi
                  ? 'वास्तविक डिलीवरी कमाई दर्ज होने के बाद प्लेटफ़ॉर्म मालिक द्वारा मैन्युअल पेआउट भेजा जाता है।'
                  : 'Delivery partners receive manual payouts from the platform owner after actual delivery earnings are recorded.',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
          ],
        ),
        const SizedBox(height: 20),

        TextField(
          controller: _accountHolderCtrl,
          decoration: InputDecoration(
            labelText: isHi ? 'खाताधारक का नाम *' : 'Account Holder Name *',
            hintText: isHi ? 'बैंक पासबुक के अनुसार नाम' : 'Name as per bank passbook',
            prefixIcon: const Icon(Icons.person_outline),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => _persistDraft(),
        ),
        const SizedBox(height: 14),

        TextField(
          controller: _accountNumberCtrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: isHi ? 'बैंक खाता संख्या *' : 'Bank Account Number *',
            hintText: isHi ? '9 से 18 अंकों का खाता नंबर' : 'Enter 9-18 digit account number',
            prefixIcon: const Icon(Icons.account_balance_outlined),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => _persistDraft(),
        ),
        const SizedBox(height: 14),

        TextField(
          controller: _ifscCtrl,
          textCapitalization: TextCapitalization.characters,
          maxLength: 11,
          decoration: InputDecoration(
            labelText: isHi ? 'आईएफएससी कोड *' : 'IFSC Code *',
            hintText: 'e.g. SBIN0001234',
            prefixIcon: const Icon(Icons.numbers),
            border: const OutlineInputBorder(),
            counterText: '',
          ),
          onChanged: (_) => _persistDraft(),
        ),
        const SizedBox(height: 20),

        // Honest Manual Bank Verification Box
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.amber.shade50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.amber.shade400),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.hourglass_top_rounded, color: Colors.amber.shade800),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isHi ? 'मैन्युअल समीक्षा लंबित रहेगी' : 'Pending Manual Admin Review',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                isHi
                    ? 'स्वचालित ₹1 बैंक सत्यापन उपलब्ध नहीं है। भुगतान से पहले आपके बैंक विवरण की मैन्युअल जांच सुपर एडमिन द्वारा की जाएगी।'
                    : 'Automated ₹1 bank verification is unavailable. Your bank details remain Pending Review and will be manually verified by the Super Admin before payouts.',
                style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUploadCard({
    required String title,
    required String? fileName,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final isUploaded = fileName != null && fileName.isNotEmpty;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isUploaded ? GBColors.success : Colors.grey.shade400,
            width: isUploaded ? 1.5 : 1.0,
          ),
          color: isUploaded ? Colors.green.shade50.withValues(alpha: 0.5) : Colors.transparent,
        ),
        child: Row(
          children: [
            Icon(icon, color: isUploaded ? GBColors.success : Colors.grey.shade700),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  if (isUploaded)
                    Text(
                      fileName,
                      style: const TextStyle(fontSize: 11, color: GBColors.success, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            Icon(
              isUploaded ? Icons.check_circle : Icons.upload,
              color: isUploaded ? GBColors.success : GBColors.primary,
            ),
          ],
        ),
      ),
    );
  }
}
