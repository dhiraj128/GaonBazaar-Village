import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';
import 'checkout_screen.dart';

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
  bool _tokenizedCardsSupported = true;
  List<Map<String, dynamic>> _savedBanks = [];
  List<SavedUpiEntry> _upiEntries = [];
  List<Map<String, dynamic>> _savedCards = [];
  String? _banksNote;
  String? _cardsNote;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPreferences());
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
        _tokenizedCardsSupported = cardsRes.data['tokenized_cards_supported'] != false;
        _savedCards = ((cardsRes.data['cards'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _cardsNote = cardsRes.data['note']?.toString();
      } else {
        _tokenizedCardsSupported = false;
        _savedCards = [];
        _cardsNote = cardsRes.errorMessage?.toString();
      }
      _isLoadingCards = false;
    });
  }

  Future<void> _openAddBankAccountDialog(bool isHi) async {
    final holderCtrl = TextEditingController();
    final accCtrl = TextEditingController();
    final ifscCtrl = TextEditingController();
    String accountType = 'SAVINGS';
    String? inlineError;

    final formPayload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isHi ? 'बैंक खाता जोड़ें' : 'Add Bank Account'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi
                      ? 'यह खाता केवल समर्थित रिफंड के लिए सहेजा जाएगा। ऑनलाइन ऑर्डर भुगतान UPI या कार्ड से होता है।'
                      : 'Saved bank accounts are used only for supported refund credits. Checkout online payments use UPI or Card.',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: holderCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: isHi ? 'खाताधारक का नाम' : 'Account Holder Name',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: accCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 18,
                  decoration: InputDecoration(
                    labelText: isHi ? 'खाता संख्या (9-18 अंक)' : 'Account Number (9-18 digits)',
                    counterText: '',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ifscCtrl,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 11,
                  decoration: InputDecoration(
                    labelText: 'IFSC Code',
                    hintText: 'SBIN0001234',
                    counterText: '',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: accountType,
                  decoration: InputDecoration(
                    labelText: isHi ? 'खाते का प्रकार' : 'Account Type',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(value: 'SAVINGS', child: Text(isHi ? 'बचत (Savings)' : 'Savings')),
                    DropdownMenuItem(value: 'CURRENT', child: Text(isHi ? 'चालू (Current)' : 'Current')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => accountType = v);
                  },
                ),
                if (inlineError != null) ...[
                  const SizedBox(height: 8),
                  Text(inlineError!, style: const TextStyle(color: GBColors.error, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(isHi ? 'रद्द करें' : 'Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
              onPressed: () {
                final holder = holderCtrl.text.trim();
                final acc = accCtrl.text.replaceAll(RegExp(r'\s+'), '');
                final ifsc = ifscCtrl.text.trim().toUpperCase();
                if (holder.length < 2) {
                  setDialogState(() => inlineError = isHi ? 'कृपया खाताधारक का नाम दर्ज करें।' : 'Enter account holder name.');
                  return;
                }
                if (!RegExp(r'^\d{9,18}$').hasMatch(acc)) {
                  setDialogState(() => inlineError = isHi ? 'खाता संख्या 9 से 18 अंकों की होनी चाहिए।' : 'Account number must be 9 to 18 digits.');
                  return;
                }
                if (!_ifscRegex.hasMatch(ifsc)) {
                  setDialogState(() => inlineError = isHi ? 'अमान्य IFSC कोड (उदा. SBIN0001234)' : 'Invalid IFSC code (e.g. SBIN0001234).');
                  return;
                }
                Navigator.of(ctx).pop({
                  'holder': holder,
                  'acc': acc,
                  'ifsc': ifsc,
                  'type': accountType,
                });
              },
              child: Text(isHi ? 'सहेजें' : 'Save'),
            ),
          ],
        ),
      ),
    );

    holderCtrl.dispose();
    accCtrl.dispose();
    ifscCtrl.dispose();
    if (formPayload == null || !mounted) return;

    setState(() => _isSaving = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.addSavedBank(
      accountHolderName: formPayload['holder'] as String,
      accountNumber: formPayload['acc'] as String,
      ifscCode: formPayload['ifsc'] as String,
      accountType: formPayload['type'] as String,
    );
    if (!mounted) return;
    setState(() {
      _isSaving = false;
      if (res.isSuccess && res.data != null) {
        _savedBanks = ((res.data!['banks'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _statusMessage = null;
      } else {
        _statusMessage = res.errorMessage;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? (isHi ? 'बैंक खाता सुरक्षित रूप से सहेजा गया' : 'Bank account saved securely')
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

  Future<void> _syncUpiList(List<Map<String, dynamic>> payloadList, bool isHi, {String? successMsg}) async {
    setState(() {
      _isSaving = true;
      _statusMessage = null;
    });
    final state = AppStateProvider.of(context);
    final ok = await state.updateCustomerPaymentPreferences(savedUpiIds: payloadList);
    if (!mounted) return;
    setState(() {
      _upiEntries = List<SavedUpiEntry>.from(state.savedUpiIds);
      _isSaving = false;
      if (!ok) {
        _statusMessage = isHi ? 'UPI सूची अपडेट नहीं हो सकी। कृपया दोबारा प्रयास करें।' : 'Could not update UPI list right now.';
      }
    });
    if (ok && successMsg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(successMsg), backgroundColor: GBColors.success),
      );
    }
  }

  List<Map<String, dynamic>> _serializeEntries(List<SavedUpiEntry> list) {
    return list
        .map((e) => {
              'id': e.id,
              if (e.label != null && e.label!.isNotEmpty) 'label': e.label,
              'is_default': e.isDefault,
            })
        .toList();
  }

  Future<void> _openAddOrEditUpiDialog(bool isHi, {SavedUpiEntry? existing}) async {
    final vpaCtrl = TextEditingController();
    final labelCtrl = TextEditingController(text: existing?.label ?? '');
    bool makeDefault = existing?.isDefault ?? _upiEntries.isEmpty;
    String? inlineError;

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            existing != null
                ? (isHi ? 'UPI ID बदलें' : 'Edit Saved UPI ID')
                : (isHi ? 'नई UPI ID जोड़ें' : 'Add UPI ID'),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi
                      ? 'सही UPI VPA (जैसे name@okaxis या name@ybl) दर्ज करें। हम कभी UPI पिन या बैंक विवरण नहीं मांगते।'
                      : 'Enter a valid UPI VPA (for example, name@okaxis or name@ybl). Adding a UPI ID here saves it for reference; we do not mark unverified IDs as verified or ask for UPI PINs.',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: vpaCtrl,
                  autofocus: true,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: existing != null
                        ? (isHi ? 'नई UPI ID (बदलने के लिए दर्ज करें)' : 'New UPI ID (${existing.maskedVpa})')
                        : 'UPI ID (VPA)',
                    hintText: 'name@bankhandle',
                    errorText: inlineError,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: labelCtrl,
                  maxLength: 30,
                  decoration: InputDecoration(
                    labelText: isHi ? 'लेबल (वैकल्पिक, जैसे Personal)' : 'Label (Optional, e.g. Personal)',
                    counterText: '',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: makeDefault,
                  activeColor: GBColors.primary,
                  onChanged: (v) => setDialogState(() => makeDefault = v ?? false),
                  title: Text(
                    isHi ? 'डिफ़ॉल्ट UPI ID बनाएं' : 'Set as default UPI ID',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(isHi ? 'रद्द करें' : 'Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
              onPressed: () {
                final vpa = vpaCtrl.text.trim().toLowerCase();
                if (existing == null || vpa.isNotEmpty) {
                  if (!_upiRegex.hasMatch(vpa)) {
                    setDialogState(() {
                      inlineError = isHi
                          ? 'अमान्य UPI ID। उदाहरण: name@okaxis'
                          : 'Invalid format. Use name@bankhandle';
                    });
                    return;
                  }
                }
                Navigator.of(ctx).pop({
                  'vpa': vpa,
                  'label': labelCtrl.text.trim(),
                  'is_default': makeDefault,
                });
              },
              child: Text(isHi ? 'सहेजें' : 'Save'),
            ),
          ],
        ),
      ),
    );

    vpaCtrl.dispose();
    labelCtrl.dispose();
    if (result == null || !mounted) return;

    final newVpa = (result['vpa'] as String).trim();
    final newLabel = (result['label'] as String).trim();
    final isDef = result['is_default'] == true;

    final payload = _serializeEntries(_upiEntries);
    if (isDef) {
      for (final item in payload) {
        item['is_default'] = false;
      }
    }

    if (existing != null) {
      final idx = payload.indexWhere((e) => e['id'] == existing.id);
      if (idx >= 0) {
        if (newVpa.isNotEmpty) {
          payload[idx]['vpa'] = newVpa;
        }
        payload[idx]['label'] = newLabel;
        payload[idx]['is_default'] = isDef || existing.isDefault;
      }
    } else {
      payload.add({
        'id': 'upi_${DateTime.now().millisecondsSinceEpoch}',
        'vpa': newVpa,
        if (newLabel.isNotEmpty) 'label': newLabel,
        'is_default': isDef || payload.isEmpty,
      });
    }

    await _syncUpiList(
      payload,
      isHi,
      successMsg: isHi ? 'UPI ID सफलतापूर्वक सहेजी गई' : 'Saved UPI ID updated',
    );
  }

  Future<void> _removeUpiEntry(SavedUpiEntry entry, bool isHi) async {
    final payload = _serializeEntries(_upiEntries.where((e) => e.id != entry.id).toList());
    await _syncUpiList(
      payload,
      isHi,
      successMsg: isHi ? 'UPI ID हटाई गई' : 'Saved UPI ID removed',
    );
  }

  Future<void> _setDefaultUpiEntry(SavedUpiEntry entry, bool isHi) async {
    final payload = _serializeEntries(_upiEntries);
    for (final item in payload) {
      item['is_default'] = item['id'] == entry.id;
    }
    await _syncUpiList(
      payload,
      isHi,
      successMsg: isHi ? 'डिफ़ॉल्ट UPI ID अपडेट की गई' : 'Default UPI ID updated',
    );
  }

  Future<void> _openAddNewCardGuidanceDialog(bool isHi) async {
    final state = AppStateProvider.of(context);
    bool consentChecked = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.add_card_outlined, color: GBColors.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isHi ? 'नया कार्ड जोड़ें (Razorpay टोकन)' : 'Add New Card via Razorpay',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _tokenizedCardsSupported
                    ? (isHi
                        ? 'RBI नियम (Card-on-File Tokenization) के तहत नया डेबिट/क्रेडिट कार्ड सुरक्षित Razorpay चेकआउट पर भुगतान के साथ टोकनाइज़ किया जाता है। हम कभी आपका पूरा कार्ड नंबर या CVV संग्रहीत नहीं करते।'
                        : 'Per RBI tokenization rules, new Debit/Credit cards are securely added and tokenized inside Razorpay Checkout with your consent. Apna GaonBazaar never collects or stores raw card numbers or CVVs.')
                    : (isHi
                        ? 'वर्तमान मर्चेंट खाते पर सेव्ड कार्ड वॉल्ट सीमित है। आप सीधे चेकआउट पर Razorpay कार्ड भुगतान का उपयोग कर सकते हैं।'
                        : 'Saved card tokenization vault is currently limited on this merchant account, though direct Razorpay card entry works at checkout.'),
                style: const TextStyle(fontSize: 12.5, height: 1.4),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: GBColors.primary,
                value: consentChecked,
                onChanged: (v) => setDialogState(() => consentChecked = v ?? false),
                title: Text(
                  isHi
                      ? 'मैं Razorpay द्वारा कार्ड टोकनाइज़ करने की सहमति देता हूँ'
                      : 'I consent to secure RBI card tokenization via Razorpay',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(isHi ? 'बंद करें' : 'Close'),
            ),
            OutlinedButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _loadPreferences();
              },
              child: Text(isHi ? 'कार्ड रिफ़्रेश करें' : 'Refresh Saved Cards'),
            ),
            if (state.cartItems.isNotEmpty)
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                onPressed: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CheckoutScreen(initialSection: 'CARD', openAddCardImmediately: consentChecked),
                    ),
                  ).then((_) => _loadPreferences());
                },
                child: Text(isHi ? 'कार्ड चेकआउट खोलें' : 'Open Card Checkout'),
              ),
          ],
        ),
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
                  // 1. Bank Accounts (Refund / Supported purposes only)
                  _SectionHeading(
                    title: isHi ? '1. बैंक खाते' : '1. Bank Accounts',
                    actionLabel: isHi ? '+ बैंक खाता जोड़ें' : '+ Add Bank Account',
                    onAction: _isSaving ? null : () => _openAddBankAccountDialog(isHi),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                    ),
                    child: _isLoadingBanks
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                          )
                        : _savedBanks.isEmpty
                            ? Column(
                                children: [
                                  const Icon(Icons.account_balance_outlined, size: 32, color: GBColors.textSecondaryLight),
                                  const SizedBox(height: 8),
                                  Text(
                                    isHi ? 'अभी कोई बैंक खाता सहेजा नहीं गया है' : 'No saved bank accounts yet',
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    isHi
                                        ? 'समर्थित रिफंड के लिए केवल मास्क किए गए बैंक विवरण सहेजें। ऑनलाइन चेकआउट भुगतान UPI या कार्ड से होता है।'
                                        : (_banksNote ?? 'Save a masked bank account for supported refund credits. Online checkout uses UPI or Card.'),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
                                  ),
                                  const SizedBox(height: 10),
                                  OutlinedButton.icon(
                                    key: const Key('btn_add_saved_bank'),
                                    onPressed: _isSaving ? null : () => _openAddBankAccountDialog(isHi),
                                    icon: const Icon(Icons.add, size: 18),
                                    label: Text(isHi ? 'बैंक खाता जोड़ें' : 'Add Bank Account'),
                                  ),
                                ],
                              )
                            : Column(
                                children: [
                                  for (int i = 0; i < _savedBanks.length; i++) ...[
                                    if (i > 0) const Divider(height: 16),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: GBColors.primary.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: const Icon(Icons.account_balance, color: GBColors.primary, size: 18),
                                        ),
                                        const SizedBox(width: 12),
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
                                              const SizedBox(height: 2),
                                              Text(
                                                isHi ? 'केवल रिफंड क्रेडिट हेतु' : 'Supported for refund credits only',
                                                style: TextStyle(fontSize: 10.5, color: Colors.teal.shade700, fontWeight: FontWeight.w600),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: isHi ? 'हटाएं' : 'Remove',
                                          icon: const Icon(Icons.delete_outline, color: GBColors.error, size: 20),
                                          onPressed: () => _removeSavedBank(_savedBanks[i]['id']?.toString() ?? '', isHi),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                  ),

                  const SizedBox(height: 22),

                  // 2. Debit & Credit Cards (Strictly tokenized metadata via Razorpay — zero raw card storage)
                  _SectionHeading(
                    title: isHi ? '2. डेबिट और क्रेडिट कार्ड' : '2. Debit & Credit Cards',
                    actionLabel: isHi ? 'नया कार्ड जोड़ें' : 'Add New Card',
                    actionKey: const Key('btn_saved_cards_add_new'),
                    onAction: () => _openAddNewCardGuidanceDialog(isHi),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                    ),
                    child: _isLoadingCards
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!_tokenizedCardsSupported)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.info_outline, color: Colors.orange, size: 22),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        _cardsNote ??
                                            (isHi
                                                ? 'व्यापारी Razorpay खाते पर सेव्ड कार्ड टोकनाइजेशन सक्रिय नहीं है। कृपया चेकआउट पर UPI या कार्ड द्वारा सुरक्षित भुगतान करें।'
                                                : 'Saved card tokenization is currently disabled on the Razorpay merchant account. Please pay securely with UPI or Card directly at checkout.'),
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          height: 1.4,
                                          color: Colors.orange.shade900,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              else if (_savedCards.isEmpty)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.credit_card_outlined, color: GBColors.textSecondaryLight, size: 22),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        _cardsNote ??
                                            (isHi
                                                ? 'अभी कोई टोकनाइज़्ड कार्ड सहेजा नहीं गया है। चेकआउट पर कार्ड भुगतान करते समय नया कार्ड सुरक्षित रूप से टोकनाइज़ किया जा सकता है।'
                                                : 'No saved cards yet. Choose "Add New Card" above or during checkout to tokenize your card securely with Razorpay.'),
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          height: 1.4,
                                          color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              else
                                for (int i = 0; i < _savedCards.length; i++) ...[
                                  if (i > 0) const Divider(height: 16),
                                  Row(
                                    children: [
                                      const Icon(Icons.credit_card, color: GBColors.primary, size: 22),
                                      const SizedBox(width: 12),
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
                            ],
                          ),
                  ),

                  const SizedBox(height: 22),

                  // 3. UPI IDs Section
                  _SectionHeading(
                    title: isHi ? '3. UPI IDs' : '3. UPI IDs',
                    actionLabel: isHi ? '+ नई जोड़ें' : '+ Add UPI ID',
                    onAction: _isSaving ? null : () => _openAddOrEditUpiDialog(isHi),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                    ),
                    child: _upiEntries.isEmpty
                        ? Column(
                            children: [
                              const Icon(Icons.account_balance_wallet_outlined, size: 34, color: GBColors.textSecondaryLight),
                              const SizedBox(height: 8),
                              Text(
                                isHi ? 'अभी कोई UPI ID सहेजी नहीं गई है' : 'No saved UPI IDs yet',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isHi
                                    ? 'त्वरित संदर्भ के लिए अपनी UPI ID (जैसे name@okaxis) जोड़ें।'
                                    : 'Add a UPI ID (for example, name@okaxis) for quick reference.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                key: const Key('btn_add_saved_upi'),
                                onPressed: _isSaving ? null : () => _openAddOrEditUpiDialog(isHi),
                                icon: const Icon(Icons.add, size: 18),
                                label: Text(isHi ? 'UPI ID जोड़ें' : 'Add UPI ID'),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              for (int i = 0; i < _upiEntries.length; i++) ...[
                                if (i > 0) const Divider(height: 16),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: GBColors.primary.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(Icons.alternate_email, color: GBColors.primary, size: 18),
                                    ),
                                    const SizedBox(width: 12),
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
                                          const SizedBox(height: 3),
                                          Text(
                                            [
                                              if (_upiEntries[i].label != null && _upiEntries[i].label!.isNotEmpty) _upiEntries[i].label!,
                                              _upiEntries[i].verified
                                                  ? (isHi ? 'सत्यापित' : 'Verified')
                                                  : (isHi ? 'असत्यापित (केवल सहेजा गया)' : 'Unverified (saved reference)'),
                                            ].join(' • '),
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    PopupMenuButton<String>(
                                      icon: const Icon(Icons.more_vert, size: 19),
                                      onSelected: (action) {
                                        if (action == 'default') {
                                          _setDefaultUpiEntry(_upiEntries[i], isHi);
                                        } else if (action == 'edit') {
                                          _openAddOrEditUpiDialog(isHi, existing: _upiEntries[i]);
                                        } else if (action == 'delete') {
                                          _removeUpiEntry(_upiEntries[i], isHi);
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        if (!_upiEntries[i].isDefault)
                                          PopupMenuItem(
                                            value: 'default',
                                            child: Text(isHi ? 'डिफ़ॉल्ट बनाएं' : 'Set as Default'),
                                          ),
                                        PopupMenuItem(
                                          value: 'edit',
                                          child: Text(isHi ? 'बदलें' : 'Edit'),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text(isHi ? 'हटाएं' : 'Remove', style: const TextStyle(color: GBColors.error)),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                  ),

                  if (_statusMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(_statusMessage!, style: const TextStyle(fontSize: 12, color: GBColors.error)),
                  ],
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: GBColors.primary.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.lock_outline, size: 18, color: GBColors.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isHi
                                ? 'सुरक्षा नोट: हम कभी भी आपका पूरा कार्ड नंबर, CVV, बैंक खाता नंबर या UPI पिन सहेजते या देखते नहीं हैं।'
                                : 'Security notice: We never store raw card numbers, CVVs, full bank account numbers, or UPI PINs. Online transactions happen through Razorpay.',
                            style: TextStyle(fontSize: 11.5, color: isDark ? Colors.white70 : Colors.black87),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final Key? actionKey;
  final VoidCallback? onAction;

  const _SectionHeading({required this.title, this.actionLabel, this.actionKey, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
        ),
        if (actionLabel != null)
          TextButton(
            key: actionKey,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onAction,
            child: Text(actionLabel!, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
          ),
      ],
    );
  }
}
