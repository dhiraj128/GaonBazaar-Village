import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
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
  bool _isLoadingBanks = false;
  bool _isLookingUpIfsc = false;
  bool _isVerifyingUpi = false;

  // Exactly two vertically stacked inline expandable sections
  bool _banksExpanded = false;
  bool _upiExpanded = false;

  // Inline form toggles inside each expanded section (no modal entry forms)
  bool _showAddBankForm = false;
  bool _showAddUpiForm = false;
  String? _editingUpiId;

  List<Map<String, dynamic>> _savedBanks = [];
  List<SavedUpiEntry> _upiEntries = [];
  String? _banksNote;
  String? _statusMessage;

  // Inline Bank form controllers
  final _bankHolderCtrl = TextEditingController();
  final _bankAccountCtrl = TextEditingController();
  final _bankConfirmAccountCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  String _bankAccountType = 'SAVINGS';
  String? _verifiedBankName;
  String? _verifiedBranchName;
  String? _bankInlineError;

  // Inline UPI form controllers
  final _upiVpaCtrl = TextEditingController();
  final _upiLabelCtrl = TextEditingController();
  bool _upiMakeDefault = false;
  bool _upiVerifiedFlag = false;
  String? _upiVerifiedName;
  String? _upiVerificationNote;
  String? _upiInlineError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPreferences());
  }

  @override
  void dispose() {
    _bankHolderCtrl.dispose();
    _bankAccountCtrl.dispose();
    _bankConfirmAccountCtrl.dispose();
    _bankIfscCtrl.dispose();
    _upiVpaCtrl.dispose();
    _upiLabelCtrl.dispose();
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

    setState(() => _isLoadingBanks = true);

    final results = await Future.wait([
      state.fetchCustomerPaymentPreferences(),
      state.apiClient.getSavedBanks(),
    ]);
    if (!mounted) return;

    final prefData = results[0] as Map<String, dynamic>?;
    final banksRes = results[1] as dynamic;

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
    final confirmAcc = _bankConfirmAccountCtrl.text.replaceAll(RegExp(r'\s+'), '');
    final ifsc = _bankIfscCtrl.text.trim().toUpperCase();

    if (holder.length < 2) {
      setState(() => _bankInlineError = isHi ? 'कृपया खाताधारक का नाम दर्ज करें।' : 'Enter account holder name.');
      return;
    }
    if (!RegExp(r'^\d{9,18}$').hasMatch(acc)) {
      setState(() => _bankInlineError = isHi ? 'खाता संख्या 9 से 18 अंकों की होनी चाहिए।' : 'Account number must be 9 to 18 digits.');
      return;
    }
    if (acc != confirmAcc) {
      setState(() => _bankInlineError = isHi ? 'दोनों खाता संख्याएं मेल नहीं खातीं।' : 'Account numbers do not match.');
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
        _bankConfirmAccountCtrl.clear();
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

  Future<void> _confirmRemoveSavedBank(Map<String, dynamic> bank, bool isHi) async {
    final bankId = bank['id']?.toString() ?? '';
    if (bankId.isEmpty || _isSaving) return;
    final label = '${bank['bank_name'] ?? (isHi ? 'बैंक खाता' : 'Bank Account')} ${bank['masked_account'] ?? ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'बैंक खाता हटाएं?' : 'Delete Bank Account?'),
        content: Text(
          isHi
              ? 'क्या आप वाकई $label को हटाना चाहते हैं? भविष्य के रिफ़ंड के लिए आपको नया खाता जोड़ना होगा।'
              : 'Remove $label from your saved refund bank accounts?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isHi ? 'रद्द करें' : 'Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isHi ? 'हटाएं' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _removeSavedBank(bankId, isHi);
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

  Future<void> _verifyUpiVpa(bool isHi) async {
    final vpa = _upiVpaCtrl.text.trim().toLowerCase();
    if (!_upiRegex.hasMatch(vpa)) {
      setState(() {
        _upiVerifiedFlag = false;
        _upiVerifiedName = null;
        _upiVerificationNote = null;
        _upiInlineError = isHi ? 'अमान्य UPI ID। उदाहरण: name@okaxis' : 'Invalid UPI ID format. Use name@bankhandle';
      });
      return;
    }

    setState(() {
      _isVerifyingUpi = true;
      _upiInlineError = null;
      _upiVerificationNote = null;
      _upiVerifiedFlag = false;
      _upiVerifiedName = null;
    });

    final state = AppStateProvider.of(context);
    final res = await state.apiClient.validateCustomerUpiVpa(vpa);
    if (!mounted) return;

    setState(() {
      _isVerifyingUpi = false;
      if (res.isSuccess && res.data != null) {
        final verified = res.data!['verified'] == true;
        final regName = (res.data!['registered_name'] ?? '').toString().trim();
        _upiVerifiedFlag = verified;
        _upiVerifiedName = verified && regName.isNotEmpty ? regName : null;
        if (verified) {
          _upiVerificationNote = isHi
              ? 'UPI ID सत्यापित है${regName.isNotEmpty ? ' ($regName)' : ''}'
              : 'UPI ID verified${regName.isNotEmpty ? ' ($regName)' : ''}';
        } else {
          _upiVerificationNote = isHi
              ? 'प्रारूप सही है, पर लाइव VPA सत्यापन अभी उपलब्ध नहीं है।'
              : 'Format valid — live VPA verification is unavailable on the current gateway.';
        }
      } else {
        _upiVerifiedFlag = false;
        _upiVerifiedName = null;
        _upiInlineError = res.errorMessage ?? (isHi ? 'UPI ID सत्यापित नहीं हो सकी।' : 'Could not validate UPI ID.');
      }
    });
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

  void _openAddUpiInline() {
    setState(() {
      _editingUpiId = null;
      _upiVpaCtrl.clear();
      _upiLabelCtrl.clear();
      _upiMakeDefault = _upiEntries.isEmpty;
      _upiVerifiedFlag = false;
      _upiVerifiedName = null;
      _upiVerificationNote = null;
      _upiInlineError = null;
      _showAddUpiForm = true;
    });
  }

  void _openEditUpiInline(SavedUpiEntry entry) {
    setState(() {
      _editingUpiId = entry.id;
      _upiVpaCtrl.clear();
      _upiLabelCtrl.text = entry.label ?? '';
      _upiMakeDefault = entry.isDefault;
      _upiVerifiedFlag = entry.verified;
      _upiVerifiedName = null;
      _upiVerificationNote = null;
      _upiInlineError = null;
      _showAddUpiForm = true;
    });
  }

  Future<void> _submitInlineUpi(bool isHi) async {
    final vpa = _upiVpaCtrl.text.trim().toLowerCase();
    final label = _upiLabelCtrl.text.trim();
    final isEditing = _editingUpiId != null;

    if (!isEditing || vpa.isNotEmpty) {
      if (!_upiRegex.hasMatch(vpa)) {
        setState(() {
          _upiInlineError = isHi ? 'अमान्य UPI ID। उदाहरण: name@okaxis' : 'Invalid UPI ID format. Use name@bankhandle';
        });
        return;
      }
    }
    setState(() => _upiInlineError = null);

    final payload = _serializeUpiEntries(_upiEntries);
    final isDef = _upiMakeDefault || payload.isEmpty;
    if (isDef) {
      for (final item in payload) {
        item['is_default'] = false;
      }
    }

    if (isEditing) {
      final idx = payload.indexWhere((item) => item['id'] == _editingUpiId);
      if (idx != -1) {
        if (vpa.isNotEmpty) {
          payload[idx]['vpa'] = vpa;
          payload[idx]['verify'] = true;
        }
        if (label.isNotEmpty) {
          payload[idx]['label'] = label;
        } else {
          payload[idx].remove('label');
        }
        payload[idx]['is_default'] = isDef;
      }
    } else {
      payload.add({
        'id': 'upi_${DateTime.now().millisecondsSinceEpoch}',
        'vpa': vpa,
        'verify': true,
        if (label.isNotEmpty) 'label': label,
        'is_default': isDef,
      });
    }

    final ok = await _syncUpiList(
      payload,
      isHi,
      successMsg: isEditing
          ? (isHi ? 'UPI ID सफलतापूर्वक अपडेट की गई' : 'UPI ID updated')
          : (isHi ? 'UPI ID सफलतापूर्वक सहेजी गई' : 'UPI ID saved'),
    );
    if (ok && mounted) {
      setState(() {
        _editingUpiId = null;
        _upiVpaCtrl.clear();
        _upiLabelCtrl.clear();
        _upiMakeDefault = false;
        _upiVerifiedFlag = false;
        _upiVerifiedName = null;
        _upiVerificationNote = null;
        _showAddUpiForm = false;
      });
    }
  }

  Future<void> _confirmRemoveUpiEntry(SavedUpiEntry entry, bool isHi) async {
    if (_isSaving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'UPI ID हटाएं?' : 'Delete UPI ID?'),
        content: Text(
          isHi
              ? 'क्या आप सहेजी गई UPI ID (${entry.maskedVpa}) को हटाना चाहते हैं?'
              : 'Remove saved UPI ID (${entry.maskedVpa})?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isHi ? 'रद्द करें' : 'Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isHi ? 'हटाएं' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _removeUpiEntry(entry, isHi);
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
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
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
                    title: isHi ? 'बैंक खाते' : 'Bank Accounts',
                    subtitle: _savedBanks.isEmpty
                        ? (isHi ? 'रिफंड क्रेडिट हेतु बैंक खाता जोड़ें' : 'Add bank account for supported refund credits')
                        : (isHi ? '${_savedBanks.length} सहेजे गए बैंक खाते' : '${_savedBanks.length} saved bank account(s)'),
                    isExpanded: _banksExpanded,
                    onToggle: () => setState(() => _banksExpanded = !_banksExpanded),
                    isDark: isDark,
                    expandedChild: _buildBankExpandedContent(isHi, isDark),
                  ),

                  const SizedBox(height: 14),

                  // 2. UPI IDs (Expandable Inline Section)
                  _buildAccordionSection(
                    headerKey: const Key('section_upi_header'),
                    icon: Icons.alternate_email,
                    title: isHi ? 'UPI IDs' : 'UPI IDs',
                    subtitle: _upiEntries.isEmpty
                        ? (isHi ? 'अपनी UPI ID सहेजें और प्रबंधित करें' : 'Save and manage your UPI IDs')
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
                        '${_savedBanks[i]['account_holder_name'] ?? ''} • IFSC: ${_savedBanks[i]['ifsc_code'] ?? ''} • ${_savedBanks[i]['account_type'] == 'CURRENT' ? (isHi ? 'चालू' : 'Current') : (isHi ? 'बचत' : 'Savings')}',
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
                  onPressed: _isSaving ? null : () => _confirmRemoveSavedBank(_savedBanks[i], isHi),
                ),
              ],
            ),
          ],
          const Divider(height: 20),
        ],

        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            isHi
                ? 'सहेजे गए बैंक खातों का उपयोग केवल पात्र रिफ़ंड क्रेडिट के लिए किया जाता है।'
                : 'Saved bank accounts are used only for eligible refund credits.',
            style: TextStyle(
              fontSize: 11.5,
              color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
            ),
          ),
        ),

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
                  controller: _bankConfirmAccountCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 18,
                  decoration: InputDecoration(
                    labelText: isHi ? 'खाता संख्या की पुष्टि करें' : 'Confirm Account Number',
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
                      label: Text(isHi ? 'बचत खाता' : 'Savings'),
                      selected: _bankAccountType == 'SAVINGS',
                      onSelected: (_) => setState(() => _bankAccountType = 'SAVINGS'),
                    ),
                    ChoiceChip(
                      label: Text(isHi ? 'चालू खाता' : 'Current'),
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
                          if (_upiEntries[i].verified) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: GBColors.success.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isHi ? 'सत्यापित' : 'Verified',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: GBColors.success),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_upiEntries[i].label != null && _upiEntries[i].label!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          _upiEntries[i].label!,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  key: Key('btn_edit_upi_$i'),
                  tooltip: isHi ? 'संपादित करें' : 'Edit',
                  icon: const Icon(Icons.edit_outlined, color: GBColors.primary, size: 19),
                  onPressed: _isSaving ? null : () => _openEditUpiInline(_upiEntries[i]),
                ),
                if (!_upiEntries[i].isDefault)
                  TextButton(
                    key: Key('btn_default_upi_$i'),
                    onPressed: _isSaving ? null : () => _setDefaultUpiEntry(_upiEntries[i], isHi),
                    child: Text(isHi ? 'डिफ़ॉल्ट' : 'Default', style: const TextStyle(fontSize: 11.5)),
                  ),
                IconButton(
                  key: Key('btn_delete_upi_$i'),
                  tooltip: isHi ? 'हटाएं' : 'Delete',
                  icon: const Icon(Icons.delete_outline, color: GBColors.error, size: 20),
                  onPressed: _isSaving ? null : () => _confirmRemoveUpiEntry(_upiEntries[i], isHi),
                ),
              ],
            ),
          ],
          const Divider(height: 20),
        ],

        if (!_showAddUpiForm)
          OutlinedButton.icon(
            key: const Key('btn_add_saved_upi'),
            onPressed: _isSaving ? null : _openAddUpiInline,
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
                  _editingUpiId != null
                      ? (isHi ? 'UPI ID संपादित करें' : 'Edit UPI ID')
                      : (isHi ? 'नई UPI ID जोड़ें' : 'Add UPI ID'),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _upiVpaCtrl,
                  keyboardType: TextInputType.emailAddress,
                  onChanged: (_) {
                    if (_upiVerifiedFlag || _upiVerificationNote != null) {
                      setState(() {
                        _upiVerifiedFlag = false;
                        _upiVerifiedName = null;
                        _upiVerificationNote = null;
                      });
                    }
                  },
                  decoration: InputDecoration(
                    labelText: _editingUpiId != null
                        ? (isHi ? 'नई UPI ID (बदलने हेतु दर्ज करें)' : 'New UPI ID (optional when editing label)')
                        : (isHi ? 'UPI ID (VPA)' : 'UPI ID (VPA)'),
                    hintText: 'name@okaxis',
                    errorText: _upiInlineError,
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: TextButton(
                      key: const Key('btn_verify_upi_vpa'),
                      onPressed: _isVerifyingUpi ? null : () => _verifyUpiVpa(isHi),
                      child: _isVerifyingUpi
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(isHi ? 'जांचें' : 'Verify', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    ),
                  ),
                ),
                if (_upiVerificationNote != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(
                        _upiVerifiedFlag ? Icons.verified : Icons.info_outline,
                        size: 15,
                        color: _upiVerifiedFlag ? GBColors.success : (isDark ? Colors.white70 : Colors.grey.shade700),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _upiVerifiedName != null && _upiVerifiedFlag
                              ? '$_upiVerificationNote'
                              : _upiVerificationNote!,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: _upiVerifiedFlag ? FontWeight.w700 : FontWeight.w500,
                            color: _upiVerifiedFlag ? GBColors.success : (isDark ? Colors.white70 : Colors.grey.shade700),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _upiLabelCtrl,
                  maxLength: 30,
                  decoration: InputDecoration(
                    labelText: isHi ? 'लेबल (वैकल्पिक, जैसे व्यक्तिगत)' : 'Label (Optional, e.g. Personal)',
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
                                  _editingUpiId = null;
                                  _showAddUpiForm = false;
                                  _upiInlineError = null;
                                  _upiVerificationNote = null;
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
                        child: Text(_editingUpiId != null
                            ? (isHi ? 'अपडेट करें' : 'Update UPI ID')
                            : (isHi ? 'UPI सहेजें' : 'Save UPI ID')),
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
