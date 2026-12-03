import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';

class PaymentSettingsScreen extends StatefulWidget {
  const PaymentSettingsScreen({super.key});

  @override
  State<PaymentSettingsScreen> createState() => _PaymentSettingsScreenState();
}

class _PaymentSettingsScreenState extends State<PaymentSettingsScreen> {
  static final RegExp _upiRegex = RegExp(r'^[a-zA-Z0-9._-]{2,64}@[a-zA-Z0-9.-]{2,32}$');
  static final RegExp _ifscRegex = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isLoadingCards = false;
  bool _isLoadingBanks = false;
  bool _isLookingUpIfsc = false;
  bool _isEnrollingCard = false;

  // Accordion expand states (inline dropdown layout)
  bool _banksExpanded = false;
  bool _cardsExpanded = false;
  bool _upiExpanded = false;

  // Inline sub-form toggles inside each expanded section
  bool _showAddBankForm = false;
  bool _showAddCardForm = false;
  bool _showAddUpiForm = false;

  bool _tokenizedCardsSupported = false;
  bool _standaloneEnrollmentSupported = false;
  bool _cardConsentChecked = true;
  String? _razorpayCustomerId;

  List<Map<String, dynamic>> _savedBanks = [];
  List<SavedUpiEntry> _upiEntries = [];
  List<Map<String, dynamic>> _savedCards = [];
  String? _banksNote;
  String? _cardsNote;
  String? _statusMessage;

  // Inline Bank form controllers
  final _bankHolderCtrl = TextEditingController();
  final _bankAccountCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  String _bankAccountType = 'SAVINGS';
  String? _verifiedBankName;
  String? _verifiedBranchName;
  String? _bankInlineError;

  // Inline UPI form controllers
  final _upiVpaCtrl = TextEditingController();
  final _upiLabelCtrl = TextEditingController();
  bool _upiMakeDefault = false;
  String? _upiInlineError;

  Razorpay? _razorpay;
  String? _pendingEnrollOrderId;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      try {
        _razorpay = Razorpay();
        _razorpay!.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handleCardEnrollSuccess);
        _razorpay!.on(Razorpay.EVENT_PAYMENT_ERROR, _handleCardEnrollError);
      } catch (_) {
        _razorpay = null;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPreferences());
  }

  @override
  void dispose() {
    _bankHolderCtrl.dispose();
    _bankAccountCtrl.dispose();
    _bankIfscCtrl.dispose();
    _upiVpaCtrl.dispose();
    _upiLabelCtrl.dispose();
    try {
      _razorpay?.clear();
    } catch (_) {}
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    if (!mounted) return;
    final state = AppStateProvider.of(context);
    setState(() {
      _upiEntries = List<SavedUpiEntry>.from(state.savedUpiIds);
      _isLoading = false;
      _statusMessage = null;
    });

    if (state.authToken == null) return;

    setState(() {
      _isLoadingBanks = true;
      _isLoadingCards = true;
    });

    final results = await Future.wait([
      state.fetchCustomerPaymentPreferences(),
      state.apiClient.getSavedBanks(),
      state.apiClient.getSavedCards(),
    ]);
    if (!mounted) return;

    final prefData = results[0] as Map<String, dynamic>?;
    final banksRes = results[1] as dynamic;
    final cardsRes = results[2] as dynamic;

    setState(() {
      _upiEntries = List<SavedUpiEntry>.from(state.savedUpiIds);
      if (_upiEntries.isEmpty && prefData != null && prefData['saved_upi_ids'] is List) {
        _upiEntries = (prefData['saved_upi_ids'] as List)
            .whereType<Map>()
            .map((e) => SavedUpiEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }

      if (banksRes.isSuccess == true && banksRes.data != null) {
        _savedBanks = ((banksRes.data['banks'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _banksNote = banksRes.data['note']?.toString();
      } else {
        _savedBanks = [];
        _banksNote = banksRes.errorMessage?.toString();
      }
      _isLoadingBanks = false;

      if (cardsRes.isSuccess == true && cardsRes.data != null) {
        _tokenizedCardsSupported = cardsRes.data['tokenized_cards_supported'] == true;
        final rawStandalone = cardsRes.data['standalone_enrollment_supported'];
        _standaloneEnrollmentSupported = rawStandalone is bool ? rawStandalone : _tokenizedCardsSupported;
        _razorpayCustomerId = cardsRes.data['razorpay_customer_id']?.toString();
        _savedCards = ((cardsRes.data['cards'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _cardsNote = cardsRes.data['note']?.toString();
      } else {
        _tokenizedCardsSupported = false;
        _standaloneEnrollmentSupported = false;
        _savedCards = [];
        _cardsNote = cardsRes.errorMessage?.toString();
      }
      _isLoadingCards = false;
    });
  }

  Future<void> _onIfscChanged(String val) async {
    final clean = val.trim().toUpperCase();
    if (!_ifscRegex.hasMatch(clean)) {
      if (_verifiedBankName != null || _verifiedBranchName != null || _bankInlineError != null) {
        setState(() {
          _verifiedBankName = null;
          _verifiedBranchName = null;
          _bankInlineError = null;
        });
      }
      return;
    }

    setState(() {
      _isLookingUpIfsc = true;
      _bankInlineError = null;
    });
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.lookupIfscDetails(clean);
    if (!mounted) return;
    setState(() {
      _isLookingUpIfsc = false;
      if (res.isSuccess && res.data != null) {
        _verifiedBankName = (res.data!['bank'] ?? '').toString().trim();
        _verifiedBranchName = (res.data!['branch'] ?? '').toString().trim();
      } else {
        _verifiedBankName = null;
        _verifiedBranchName = null;
        _bankInlineError = res.errorMessage;
      }
    });
  }

  Future<void> _submitInlineBankAccount(bool isHi) async {
    final holder = _bankHolderCtrl.text.trim();
    final acc = _bankAccountCtrl.text.replaceAll(RegExp(r'\s+'), '');
    final ifsc = _bankIfscCtrl.text.trim().toUpperCase();

    if (holder.length < 2) {
      setState(() => _bankInlineError = isHi ? 'कृपया खाताधारक का नाम दर्ज करें।' : 'Enter account holder name.');
      return;
    }
    if (!RegExp(r'^\d{9,18}$').hasMatch(acc)) {
      setState(() => _bankInlineError = isHi ? 'खाता संख्या 9 से 18 अंकों की होनी चाहिए।' : 'Account number must be 9 to 18 digits.');
      return;
    }
    if (!_ifscRegex.hasMatch(ifsc)) {
      setState(() => _bankInlineError = isHi ? 'अमान्य IFSC कोड (उदा. SBIN0001234)' : 'Invalid IFSC code (e.g. SBIN0001234).');
      return;
    }

    setState(() {
      _isSaving = true;
      _bankInlineError = null;
    });
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.addSavedBank(
      accountHolderName: holder,
      accountNumber: acc,
      ifscCode: ifsc,
      bankName: _verifiedBankName,
      accountType: _bankAccountType,
    );
    if (!mounted) return;

    setState(() {
      _isSaving = false;
      if (res.isSuccess && res.data != null) {
        _savedBanks = ((res.data!['banks'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _bankHolderCtrl.clear();
        _bankAccountCtrl.clear();
        _bankIfscCtrl.clear();
        _verifiedBankName = null;
        _verifiedBranchName = null;
        _showAddBankForm = false;
      } else {
        _bankInlineError = res.errorMessage ?? (isHi ? 'बैंक खाता सहेजा नहीं जा सका।' : 'Could not save bank account.');
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? (isHi ? 'बैंक खाता सफलतापूर्वक सहेजा गया' : 'Bank account saved securely')
              : (res.errorMessage ?? (isHi ? 'बैंक खाता जोड़ने में त्रुटि' : 'Failed to save bank account')),
        ),
        backgroundColor: res.isSuccess ? GBColors.success : GBColors.error,
      ),
    );
  }

  Future<void> _removeSavedBank(String bankId, bool isHi) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.deleteSavedBank(bankId);
    if (!mounted) return;
    setState(() {
      _isSaving = false;
      if (res.isSuccess && res.data != null) {
        _savedBanks = ((res.data!['banks'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? (isHi ? 'बैंक खाता हटाया गया' : 'Saved bank account removed')
              : (res.errorMessage ?? (isHi ? 'बैंक खाता हटाने में त्रुटि' : 'Could not remove bank account')),
        ),
        backgroundColor: res.isSuccess ? GBColors.success : GBColors.error,
      ),
    );
  }

  Future<void> _startStandaloneCardEnrollment(bool isHi) async {
    if (!_standaloneEnrollmentSupported || !_tokenizedCardsSupported || !_cardConsentChecked) {
      return;
    }
    if (_razorpay == null) {
      setState(() {
        _cardsNote = isHi
            ? 'इस डिवाइस पर कार्ड नामांकन SDK उपलब्ध नहीं है।'
            : 'Native Razorpay Card SDK is unavailable in this environment.';
      });
      return;
    }

    setState(() => _isEnrollingCard = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.createCardEnrollmentOrder();
    if (!mounted) return;

    if (!res.isSuccess || res.data == null) {
      setState(() {
        _isEnrollingCard = false;
        _cardsNote = res.errorMessage ??
            (isHi
                ? 'वर्तमान मर्चेंट खाते पर स्वतंत्र कार्ड टोकनाइजेशन उपलब्ध नहीं है।'
                : 'Standalone card enrollment is unsupported on this merchant account.');
        _standaloneEnrollmentSupported = false;
      });
      return;
    }

    final data = res.data!;
    final keyId = (data['key_id'] ?? '').toString();
    final rzpOrderId = (data['razorpay_order_id'] ?? '').toString();
    final custId = (data['razorpay_customer_id'] ?? _razorpayCustomerId ?? '').toString();
    if (keyId.isEmpty || rzpOrderId.isEmpty) {
      setState(() => _isEnrollingCard = false);
      return;
    }

    _pendingEnrollOrderId = rzpOrderId;
    final phone = (state.currentUser?.phone ?? '').replaceAll(RegExp(r'\D'), '');
    final phone10 = phone.length >= 10 ? phone.substring(phone.length - 10) : phone;
    final options = <String, dynamic>{
      'key': keyId,
      'amount': 100,
      'currency': 'INR',
      'name': 'Apna GaonBazaar',
      'description': isHi ? 'कार्ड टोकन सत्यापन (₹1 स्वतः वापस होगा)' : 'Card Tokenization Auth (₹1 auto-refunded)',
      'order_id': rzpOrderId,
      if (custId.isNotEmpty) 'customer_id': custId,
      'save': 1,
      'prefill': {
        'method': 'card',
        if (phone10.isNotEmpty) 'contact': phone10,
        if (state.currentUser?.email != null && state.currentUser!.email!.isNotEmpty) 'email': state.currentUser!.email,
      },
      'theme': {'color': '#1B8B3D'},
    };

    try {
      _razorpay!.open(options);
    } catch (e) {
      setState(() {
        _isEnrollingCard = false;
        _statusMessage = e.toString();
      });
    }
  }

  Future<void> _handleCardEnrollSuccess(PaymentSuccessResponse response) async {
    if (!mounted) return;
    final state = AppStateProvider.of(context);
    final isHi = state.preferredLanguage == 'hi';
    final rzpOrderId = response.orderId ?? _pendingEnrollOrderId ?? '';
    final payId = response.paymentId ?? '';
    final sig = response.signature ?? '';

    final verifyRes = await state.apiClient.verifyCardEnrollment(
      razorpayOrderId: rzpOrderId,
      razorpayPaymentId: payId,
      razorpaySignature: sig,
    );
    if (!mounted) return;

    setState(() => _isEnrollingCard = false);
    final saved = verifyRes.isSuccess && verifyRes.data?['token_saved'] == true;
    final msg = verifyRes.data?['message']?.toString() ??
        verifyRes.errorMessage ??
        (isHi ? 'कार्ड सत्यापन पूर्ण हुआ।' : 'Card verification processed.');

    if (!saved) {
      setState(() {
        _standaloneEnrollmentSupported = false;
        _cardsNote = msg;
      });
    } else {
      setState(() => _showAddCardForm = false);
      await _loadPreferences();
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: saved ? GBColors.success : GBColors.warning,
      ),
    );
  }

  void _handleCardEnrollError(PaymentFailureResponse response) {
    if (!mounted) return;
    final isHi = AppStateProvider.of(context).preferredLanguage == 'hi';
    setState(() => _isEnrollingCard = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          response.message?.isNotEmpty == true
              ? response.message!
              : (isHi ? 'कार्ड सत्यापन रद्द या विफल रहा।' : 'Card verification cancelled or failed.'),
        ),
        backgroundColor: GBColors.error,
      ),
    );
  }

  Future<void> _removeSavedCard(String tokenId, bool isHi) async {
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.deleteSavedCard(tokenId);
    if (!mounted) return;
    if (res.isSuccess) {
      setState(() {
        _savedCards.removeWhere((c) => c['token_id'] == tokenId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'कार्ड हटा दिया गया' : 'Saved card removed'),
          backgroundColor: GBColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? (isHi ? 'कार्ड हटाने में त्रुटि' : 'Unable to remove saved card')),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  List<Map<String, dynamic>> _serializeUpiEntries(List<SavedUpiEntry> list) {
    return list
        .map((e) => {
              'id': e.id,
              if (e.label != null && e.label!.isNotEmpty) 'label': e.label,
              'is_default': e.isDefault,
            })
        .toList();
  }

  Future<bool> _syncUpiList(List<Map<String, dynamic>> payloadList, bool isHi, {String? successMsg}) async {
    setState(() {
      _isSaving = true;
      _statusMessage = null;
    });
    final state = AppStateProvider.of(context);
    final ok = await state.updateCustomerPaymentPreferences(savedUpiIds: payloadList);
    if (!mounted) return false;
    setState(() {
      _upiEntries = List<SavedUpiEntry>.from(state.savedUpiIds);
      _isSaving = false;
      if (!ok) {
        _upiInlineError = isHi ? 'UPI सूची अपडेट नहीं हो सकी। कृपया दोबारा प्रयास करें।' : 'Could not update UPI list right now.';
      }
    });
    if (ok && successMsg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(successMsg), backgroundColor: GBColors.success),
      );
    }
    return ok;
  }

  Future<void> _submitInlineUpi(bool isHi) async {
    final vpa = _upiVpaCtrl.text.trim().toLowerCase();
    final label = _upiLabelCtrl.text.trim();
    if (!_upiRegex.hasMatch(vpa)) {
      setState(() {
        _upiInlineError = isHi ? 'अमान्य UPI ID। उदाहरण: name@okaxis' : 'Invalid UPI ID format. Use name@bankhandle';
      });
      return;
    }
    setState(() => _upiInlineError = null);

    final payload = _serializeUpiEntries(_upiEntries);
    final isDef = _upiMakeDefault || payload.isEmpty;
    if (isDef) {
      for (final item in payload) {
        item['is_default'] = false;
      }
    }
    payload.add({
      'id': 'upi_${DateTime.now().millisecondsSinceEpoch}',
      'vpa': vpa,
      if (label.isNotEmpty) 'label': label,
      'is_default': isDef,
    });

    final ok = await _syncUpiList(
      payload,
      isHi,
      successMsg: isHi ? 'UPI ID सफलतापूर्वक सहेजी गई' : 'UPI ID saved',
    );
    if (ok && mounted) {
      setState(() {
        _upiVpaCtrl.clear();
        _upiLabelCtrl.clear();
        _upiMakeDefault = false;
        _showAddUpiForm = false;
      });
    }
  }

  Future<void> _removeUpiEntry(SavedUpiEntry entry, bool isHi) async {
    final payload = _serializeUpiEntries(_upiEntries.where((e) => e.id != entry.id).toList());
    await _syncUpiList(
      payload,
      isHi,
      successMsg: isHi ? 'UPI ID हटाई गई' : 'Saved UPI ID removed',
    );
  }

  Future<void> _setDefaultUpiEntry(SavedUpiEntry entry, bool isHi) async {
    final payload = _serializeUpiEntries(_upiEntries);
    for (final item in payload) {
      item['is_default'] = item['id'] == entry.id;
    }
    await _syncUpiList(
      payload,
      isHi,
      successMsg: isHi ? 'डिफ़ॉल्ट UPI ID अपडेट की गई' : 'Default UPI ID updated',
    );
  }

  Widget _buildAccordionSection({
    required Key headerKey,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isExpanded,
    required VoidCallback onToggle,
    required bool isDark,
    required Widget expandedChild,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isExpanded
              ? GBColors.primary.withValues(alpha: 0.45)
              : (isDark ? GBColors.borderDark : GBColors.borderLight),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: headerKey,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: GBColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: GBColors.primary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    color: GBColors.primary,
                    size: 24,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: expandedChild,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final isHi = state.preferredLanguage == 'hi';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'सहेजे गए भुगतान तरीके' : 'Saved Payment Methods',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: isHi ? 'ताज़ा करें' : 'Refresh',
            onPressed: _loadPreferences,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadPreferences,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // 1. Bank Accounts (Expandable Inline Section)
                  _buildAccordionSection(
                    headerKey: const Key('section_banks_header'),
                    icon: Icons.account_balance_outlined,
                    title: isHi ? '1. बैंक खाते' : '1. Bank Accounts',
                    subtitle: _savedBanks.isEmpty
                        ? (isHi ? 'रिफंड क्रेडिट हेतु बैंक खाता जोड़ें' : 'Add bank account for refund credits')
                        : (isHi ? '${_savedBanks.length} सहेजे गए खाते' : '${_savedBanks.length} saved account(s)'),
                    isExpanded: _banksExpanded,
                    onToggle: () => setState(() => _banksExpanded = !_banksExpanded),
                    isDark: isDark,
                    expandedChild: _buildBankExpandedContent(isHi, isDark),
                  ),

                  const SizedBox(height: 14),

                  // 2. Debit & Credit Cards (Expandable Inline Section)
                  _buildAccordionSection(
                    headerKey: const Key('section_cards_header'),
                    icon: Icons.credit_card_outlined,
                    title: isHi ? '2. डेबिट और क्रेडिट कार्ड' : '2. Debit & Credit Cards',
                    subtitle: _savedCards.isEmpty
                        ? (isHi ? 'सहेजे गए कार्ड देखें या जोड़ें' : 'View saved cards or add card')
                        : (isHi ? '${_savedCards.length} सहेजे गए कार्ड' : '${_savedCards.length} saved card(s)'),
                    isExpanded: _cardsExpanded,
                    onToggle: () => setState(() => _cardsExpanded = !_cardsExpanded),
                    isDark: isDark,
                    expandedChild: _buildCardsExpandedContent(isHi, isDark),
                  ),

                  const SizedBox(height: 14),

                  // 3. UPI IDs (Expandable Inline Section)
                  _buildAccordionSection(
                    headerKey: const Key('section_upi_header'),
                    icon: Icons.alternate_email,
                    title: isHi ? '3. UPI IDs' : '3. UPI IDs',
                    subtitle: _upiEntries.isEmpty
                        ? (isHi ? 'UPI ID सहेजें और प्रबंधित करें' : 'Save and manage UPI IDs')
                        : (isHi ? '${_upiEntries.length} सहेजी गई UPI ID' : '${_upiEntries.length} saved UPI ID(s)'),
                    isExpanded: _upiExpanded,
                    onToggle: () => setState(() => _upiExpanded = !_upiExpanded),
                    isDark: isDark,
                    expandedChild: _buildUpiExpandedContent(isHi, isDark),
                  ),

                  if (_statusMessage != null) ...[
                    const SizedBox(height: 10),
                    Text(_statusMessage!, style: const TextStyle(fontSize: 12, color: GBColors.error)),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildBankExpandedContent(bool isHi, bool isDark) {
    if (_isLoadingBanks) {
      return const Padding(
        padding: EdgeInsets.all(14),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_savedBanks.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _banksNote ??
                  (isHi
                      ? 'अभी कोई बैंक खाता सहेजा नहीं गया है।'
                      : 'No saved bank accounts yet.'),
              style: TextStyle(fontSize: 12.5, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
            ),
          )
        else ...[
          for (int i = 0; i < _savedBanks.length; i++) ...[
            if (i > 0) const Divider(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.account_balance, color: GBColors.primary, size: 19),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              '${_savedBanks[i]['bank_name'] ?? (isHi ? 'बैंक खाता' : 'Bank Account')} ${_savedBanks[i]['masked_account'] ?? ''}',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                            ),
                          ),
                          if (_savedBanks[i]['is_default'] == true) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: GBColors.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isHi ? 'प्राथमिक' : 'Primary',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.primary),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_savedBanks[i]['account_holder_name'] ?? ''} • IFSC: ${_savedBanks[i]['ifsc_code'] ?? ''} • ${_savedBanks[i]['account_type'] ?? 'SAVINGS'}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: isHi ? 'हटाएं' : 'Delete',
                  icon: const Icon(Icons.delete_outline, color: GBColors.error, size: 20),
                  onPressed: _isSaving ? null : () => _removeSavedBank(_savedBanks[i]['id']?.toString() ?? '', isHi),
                ),
              ],
            ),
          ],
          const Divider(height: 20),
        ],

        if (!_showAddBankForm)
          OutlinedButton.icon(
            key: const Key('btn_add_saved_bank'),
            onPressed: _isSaving ? null : () => setState(() => _showAddBankForm = true),
            icon: const Icon(Icons.add, size: 18),
            label: Text(isHi ? 'बैंक खाता जोड़ें' : 'Add Bank Account'),
          )
        else
          Container(
            key: const Key('inline_bank_form'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? GBColors.surfaceDark : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isHi ? 'नया बैंक खाता जोड़ें' : 'Add Bank Account Details',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bankHolderCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: isHi ? 'खाताधारक का नाम' : 'Account Holder Name',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bankAccountCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 18,
                  decoration: InputDecoration(
                    labelText: isHi ? 'खाता संख्या (9-18 अंक)' : 'Account Number (9-18 digits)',
                    counterText: '',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bankIfscCtrl,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 11,
                  onChanged: _onIfscChanged,
                  decoration: InputDecoration(
                    labelText: isHi ? 'IFSC कोड' : 'IFSC Code',
                    hintText: 'SBIN0001234',
                    counterText: '',
                    isDense: true,
                    suffixIcon: _isLookingUpIfsc
                        ? const Padding(
                            padding: EdgeInsets.all(10),
                            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                          )
                        : null,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_verifiedBankName != null && _verifiedBankName!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(Icons.verified_outlined, size: 15, color: GBColors.success),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _verifiedBranchName != null && _verifiedBranchName!.isNotEmpty
                              ? '$_verifiedBankName • $_verifiedBranchName'
                              : _verifiedBankName!,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: GBColors.success),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(isHi ? 'बचत (Savings)' : 'Savings'),
                      selected: _bankAccountType == 'SAVINGS',
                      onSelected: (_) => setState(() => _bankAccountType = 'SAVINGS'),
                    ),
                    ChoiceChip(
                      label: Text(isHi ? 'चालू (Current)' : 'Current'),
                      selected: _bankAccountType == 'CURRENT',
                      onSelected: (_) => setState(() => _bankAccountType = 'CURRENT'),
                    ),
                  ],
                ),
                if (_bankInlineError != null) ...[
                  const SizedBox(height: 8),
                  Text(_bankInlineError!, style: const TextStyle(fontSize: 12, color: GBColors.error)),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isSaving
                            ? null
                            : () => setState(() {
                                  _showAddBankForm = false;
                                  _bankInlineError = null;
                                }),
                        child: Text(isHi ? 'रद्द करें' : 'Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        key: const Key('btn_submit_inline_bank'),
                        style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                        onPressed: _isSaving ? null : () => _submitInlineBankAccount(isHi),
                        child: Text(isHi ? 'खाता सहेजें' : 'Save Bank'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCardsExpandedContent(bool isHi, bool isDark) {
    if (_isLoadingCards) {
      return const Padding(
        padding: EdgeInsets.all(14),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_savedCards.isNotEmpty) ...[
          for (int i = 0; i < _savedCards.length; i++) ...[
            if (i > 0) const Divider(height: 16),
            Row(
              children: [
                const Icon(Icons.credit_card, color: GBColors.primary, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_savedCards[i]['network'] ?? 'Card'} •••• ${_savedCards[i]['last4'] ?? '****'}',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                      Text(
                        [
                          if (_savedCards[i]['issuer'] != null) _savedCards[i]['issuer'],
                          if (_savedCards[i]['expiry_month'] != null && _savedCards[i]['expiry_year'] != null)
                            'Exp ${_savedCards[i]['expiry_month']}/${_savedCards[i]['expiry_year']}',
                        ].join(' • '),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: isHi ? 'हटाएं' : 'Remove',
                  icon: const Icon(Icons.delete_outline, color: GBColors.error, size: 20),
                  onPressed: () => _removeSavedCard(_savedCards[i]['token_id']?.toString() ?? '', isHi),
                ),
              ],
            ),
          ],
          const Divider(height: 20),
        ] else
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              isHi ? 'अभी कोई टोकनाइज़्ड कार्ड सहेजा नहीं गया है।' : 'No saved cards yet.',
              style: TextStyle(fontSize: 12.5, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
            ),
          ),

        if (!_standaloneEnrollmentSupported || !_tokenizedCardsSupported)
          Container(
            key: const Key('panel_card_unsupported'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, color: Colors.amber.shade900, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _cardsNote ??
                        (isHi
                            ? 'वर्तमान मर्चेंट खाते पर स्वतंत्र कार्ड सेव (Razorpay Customer Vault / CoFT) समर्थित नहीं है। हम कभी भी कार्ड नंबर या CVV संग्रहीत नहीं करते।'
                            : 'Standalone card saving is currently unavailable on this Razorpay merchant account (requires Razorpay Customer Vault / CoFT activation). Raw card numbers and CVVs are never collected or stored.'),
                    style: TextStyle(fontSize: 12, height: 1.4, color: Colors.amber.shade900, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          )
        else if (!_showAddCardForm)
          OutlinedButton.icon(
            key: const Key('btn_saved_cards_add_new'),
            onPressed: _isEnrollingCard ? null : () => setState(() => _showAddCardForm = true),
            icon: const Icon(Icons.add_card_outlined, size: 18),
            label: Text(isHi ? 'नया कार्ड जोड़ें' : 'Add New Card'),
          )
        else
          Container(
            key: const Key('inline_card_panel'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? GBColors.surfaceDark : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isHi
                      ? 'कार्ड सुरक्षित रूप से जोड़ने के लिए ₹1 सत्यापन आवश्यक है (तुरंत स्वतः रिफ़ंड हो जाएगा)।'
                      : 'Adding a card uses Razorpay ₹1 verification auth (automatically refunded).',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: GBColors.primary,
                    value: _cardConsentChecked,
                    onChanged: (v) => setState(() => _cardConsentChecked = v ?? false),
                    title: Text(
                      isHi ? 'Razorpay द्वारा कार्ड टोकन सहेजने की सहमति दें' : 'Consent to tokenize card via Razorpay',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isEnrollingCard ? null : () => setState(() => _showAddCardForm = false),
                        child: Text(isHi ? 'रद्द करें' : 'Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        key: const Key('btn_enroll_card_razorpay'),
                        style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                        onPressed: (!_cardConsentChecked || _isEnrollingCard)
                            ? null
                            : () => _startStandaloneCardEnrollment(isHi),
                        child: _isEnrollingCard
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : Text(isHi ? 'कार्ड सत्यापित व सहेजें' : 'Verify & Save Card'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildUpiExpandedContent(bool isHi, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_upiEntries.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              isHi ? 'अभी कोई UPI ID सहेजी नहीं गई है।' : 'No saved UPI IDs yet.',
              style: TextStyle(fontSize: 12.5, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
            ),
          )
        else ...[
          for (int i = 0; i < _upiEntries.length; i++) ...[
            if (i > 0) const Divider(height: 16),
            Row(
              children: [
                const Icon(Icons.alternate_email, color: GBColors.primary, size: 19),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              _upiEntries[i].maskedVpa,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                            ),
                          ),
                          if (_upiEntries[i].isDefault) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: GBColors.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isHi ? 'डिफ़ॉल्ट' : 'Default',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.primary),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (_upiEntries[i].label != null && _upiEntries[i].label!.isNotEmpty) _upiEntries[i].label!,
                          _upiEntries[i].verified
                              ? (isHi ? 'सत्यापित' : 'Verified')
                              : (isHi ? 'सहेजी गई UPI' : 'Saved UPI'),
                        ].join(' • '),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_upiEntries[i].isDefault)
                  TextButton(
                    onPressed: _isSaving ? null : () => _setDefaultUpiEntry(_upiEntries[i], isHi),
                    child: Text(isHi ? 'डिफ़ॉल्ट' : 'Default', style: const TextStyle(fontSize: 11.5)),
                  ),
                IconButton(
                  tooltip: isHi ? 'हटाएं' : 'Delete',
                  icon: const Icon(Icons.delete_outline, color: GBColors.error, size: 20),
                  onPressed: _isSaving ? null : () => _removeUpiEntry(_upiEntries[i], isHi),
                ),
              ],
            ),
          ],
          const Divider(height: 20),
        ],

        if (!_showAddUpiForm)
          OutlinedButton.icon(
            key: const Key('btn_add_saved_upi'),
            onPressed: _isSaving ? null : () => setState(() => _showAddUpiForm = true),
            icon: const Icon(Icons.add, size: 18),
            label: Text(isHi ? 'UPI ID जोड़ें' : 'Add UPI ID'),
          )
        else
          Container(
            key: const Key('inline_upi_form'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? GBColors.surfaceDark : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isHi ? 'नई UPI ID जोड़ें' : 'Add UPI ID',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _upiVpaCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: 'UPI ID (VPA)',
                    hintText: 'name@okaxis',
                    errorText: _upiInlineError,
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _upiLabelCtrl,
                  maxLength: 30,
                  decoration: InputDecoration(
                    labelText: isHi ? 'लेबल (वैकल्पिक, जैसे Personal)' : 'Label (Optional, e.g. Personal)',
                    counterText: '',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _upiMakeDefault,
                    activeColor: GBColors.primary,
                    onChanged: (v) => setState(() => _upiMakeDefault = v ?? false),
                    title: Text(
                      isHi ? 'डिफ़ॉल्ट UPI ID बनाएं' : 'Set as default UPI ID',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isSaving
                            ? null
                            : () => setState(() {
                                  _showAddUpiForm = false;
                                  _upiInlineError = null;
                                }),
                        child: Text(isHi ? 'रद्द करें' : 'Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        key: const Key('btn_submit_inline_upi'),
                        style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                        onPressed: _isSaving ? null : () => _submitInlineUpi(isHi),
                        child: Text(isHi ? 'UPI सहेजें' : 'Save UPI ID'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
