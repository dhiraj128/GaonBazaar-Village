import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import '../state/app_state.dart';

class PaymentSettingsScreen extends StatefulWidget {
  const PaymentSettingsScreen({super.key});

  @override
  State<PaymentSettingsScreen> createState() => _PaymentSettingsScreenState();
}

class _PaymentSettingsScreenState extends State<PaymentSettingsScreen> {
  static final RegExp _upiRegex = RegExp(r'^[a-zA-Z0-9._-]{2,64}@[a-zA-Z0-9.-]{2,32}$');

  bool _isLoading = true;
  bool _isSaving = false;
  bool _onlineGatewayConfigured = false;
  List<String> _supportedMethods = const ['UPI_GPAY', 'UPI_PHONEPE', 'UPI_PAYTM', 'UPI_OTHER', 'CARD', 'NETBANKING', 'COD'];
  String _selectedMethod = 'UPI_GPAY';
  String? _savedUpiMasked;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPreferences());
  }

  Future<void> _loadPreferences() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _statusMessage = null;
    });
    final state = AppStateProvider.of(context);
    final res = await state.fetchCustomerPaymentPreferences();
    if (!mounted) return;

    setState(() {
      _selectedMethod = state.preferredPaymentMethod ?? 'UPI_GPAY';
      _savedUpiMasked = state.savedUpiId;
      if (res != null) {
        _onlineGatewayConfigured = res['online_gateway_configured'] == true;
        final rawSupported = (res['supported_methods'] as List?)?.map((e) => e.toString()).toList();
        if (rawSupported != null && rawSupported.isNotEmpty) {
          _supportedMethods = rawSupported;
        }
      }
      _isLoading = false;
    });
  }

  Future<void> _selectPreferredMethod(String method) async {
    if (_isSaving) return;
    setState(() {
      _isSaving = true;
      _selectedMethod = method;
      _statusMessage = null;
    });
    final state = AppStateProvider.of(context);
    final ok = await state.updateCustomerPaymentPreferences(preferredMethod: method);
    if (!mounted) return;
    final isHi = state.preferredLanguage == 'hi';
    setState(() => _isSaving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (isHi ? 'पसंदीदा भुगतान तरीका सहेजा गया' : 'Preferred payment method saved')
              : (isHi ? 'सर्वर से सिंक नहीं हो सका, स्थानीय रूप से सहेजा गया' : 'Saved locally; server sync pending'),
        ),
        backgroundColor: ok ? GBColors.success : GBColors.warning,
      ),
    );
  }

  Future<void> _openEditUpiDialog(bool isHi) async {
    final ctrl = TextEditingController();
    String? inlineError;

    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isHi ? 'UPI ID (VPA) जोड़ें या बदलें' : 'Add or Update Saved UPI ID'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isHi
                    ? 'केवल UPI VPA (जैसे name@okaxis या name@ybl) दर्ज करें। UPI पिन या बैंक विवरण कभी नहीं मांगे जाते।'
                    : 'Enter a valid UPI VPA (e.g. name@okaxis or name@ybl). We never ask for or store UPI PINs, CVV, or bank account numbers.',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'UPI ID (VPA)',
                  hintText: 'username@okaxis',
                  errorText: inlineError,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
            ElevatedButton(
              onPressed: () {
                final raw = ctrl.text.trim().toLowerCase();
                if (!_upiRegex.hasMatch(raw)) {
                  setDialogState(() {
                    inlineError = isHi ? 'मान्य UPI ID दर्ज करें (उदा. name@okaxis)' : 'Enter a valid UPI ID (e.g. name@okaxis)';
                  });
                  return;
                }
                Navigator.pop(ctx, raw);
              },
              child: Text(isHi ? 'सहेजें' : 'Save UPI ID'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (entered == null || !mounted) return;

    setState(() => _isSaving = true);
    final state = AppStateProvider.of(context);
    final ok = await state.updateCustomerPaymentPreferences(savedUpiId: entered);
    if (!mounted) return;
    setState(() {
      _savedUpiMasked = state.savedUpiId;
      _isSaving = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (isHi ? 'UPI ID सुरक्षित रूप से सहेजी गई' : 'Saved UPI ID securely (masked)')
              : (isHi ? 'UPI ID सहेजने में त्रुटि' : 'Could not save UPI ID'),
        ),
        backgroundColor: ok ? GBColors.success : GBColors.error,
      ),
    );
  }

  Future<void> _removeSavedUpi(bool isHi) async {
    setState(() => _isSaving = true);
    final state = AppStateProvider.of(context);
    final ok = await state.updateCustomerPaymentPreferences(savedUpiId: '');
    if (!mounted) return;
    setState(() {
      _savedUpiMasked = state.savedUpiId;
      _isSaving = false;
    });
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'सहेजी गई UPI ID हटा दी गई' : 'Saved UPI ID removed'),
          backgroundColor: GBColors.info,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final isHi = state.preferredLanguage == 'hi';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final options = <Map<String, dynamic>>[
      {
        'id': 'UPI_GPAY',
        'title': 'Google Pay (UPI)',
        'subtitle': isHi ? 'तेज़ UPI ऐप भुगतान' : 'Fast UPI Intent payment',
        'icon': Icons.account_balance_wallet_outlined,
      },
      {
        'id': 'UPI_PHONEPE',
        'title': 'PhonePe (UPI)',
        'subtitle': isHi ? 'PhonePe UPI से भुगतान' : 'Pay using PhonePe UPI',
        'icon': Icons.phone_android_outlined,
      },
      {
        'id': 'UPI_PAYTM',
        'title': 'Paytm (UPI)',
        'subtitle': isHi ? 'Paytm UPI से भुगतान' : 'Pay using Paytm UPI',
        'icon': Icons.qr_code_2_outlined,
      },
      {
        'id': 'UPI_OTHER',
        'title': isHi ? 'अन्य UPI ऐप / UPI ID' : 'Any UPI App / UPI ID',
        'subtitle': _savedUpiMasked != null
            ? (isHi ? 'सहेजी गई VPA: $_savedUpiMasked' : 'Saved VPA: $_savedUpiMasked')
            : (isHi ? 'BHIM, Amazon Pay या VPA द्वारा' : 'BHIM, Amazon Pay, or custom UPI ID'),
        'icon': Icons.currency_rupee_outlined,
      },
      {
        'id': 'CARD',
        'title': isHi ? 'डेबिट / क्रेडिट कार्ड' : 'Debit / Credit Card',
        'subtitle': isHi ? 'Razorpay सुरक्षित कार्ड चेकआउट (कोई कार्ड डेटा सेव नहीं)' : 'Secured at Razorpay checkout (no raw card stored)',
        'icon': Icons.credit_card_outlined,
      },
      {
        'id': 'NETBANKING',
        'title': isHi ? 'नेटबैंकिंग' : 'NetBanking',
        'subtitle': isHi ? 'प्रमुख भारतीय बैंक समर्थित' : 'Major Indian banks supported at checkout',
        'icon': Icons.account_balance_outlined,
      },
      {
        'id': 'COD',
        'title': isHi ? 'कैश ऑन डिलीवरी (नकद)' : 'Cash on Delivery (COD)',
        'subtitle': isHi ? 'डिलीवरी पर नकद भुगतान (₹0 अतिरिक्त शुल्क)' : 'Pay cash on delivery (Rs 0 extra fee)',
        'icon': Icons.payments_outlined,
      },
    ];

    final visibleOptions = options.where((o) {
      final id = o['id'] as String;
      if (id == 'COD') return true;
      return _supportedMethods.contains(id) || _onlineGatewayConfigured || _supportedMethods.length > 1;
    }).toList();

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
                  // Saved UPI VPA Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.verified_user_outlined, color: GBColors.primary, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isHi ? 'सहेजी गई UPI ID (VPA)' : 'Saved UPI ID (VPA)',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                              ),
                            ),
                            if (_savedUpiMasked != null)
                              TextButton(
                                onPressed: _isSaving ? null : () => _removeSavedUpi(isHi),
                                child: Text(isHi ? 'हटाएं' : 'Remove', style: const TextStyle(color: GBColors.error)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _savedUpiMasked != null
                              ? _savedUpiMasked!
                              : (isHi ? 'कोई UPI ID सहेजी नहीं गई है' : 'No UPI ID saved yet'),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: _savedUpiMasked != null ? GBColors.primary : Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _isSaving ? null : () => _openEditUpiDialog(isHi),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: Text(
                            _savedUpiMasked != null
                                ? (isHi ? 'UPI ID बदलें' : 'Update UPI ID')
                                : (isHi ? 'UPI ID जोड़ें' : 'Add UPI ID'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    isHi ? 'पसंदीदा डिफ़ॉल्ट भुगतान तरीका' : 'Preferred Default Checkout Method',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isHi
                        ? 'यह विकल्प चेकआउट पर पहले से चुना रहेगा। आप ऑर्डर करते समय कभी भी दूसरा तरीका चुन सकते हैं।'
                        : 'Pre-selected automatically at checkout. You can still pick another method on any order.',
                    style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
                  ),
                  const SizedBox(height: 12),
                  ...visibleOptions.map((opt) {
                    final id = opt['id'] as String;
                    final selected = _selectedMethod == id;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: selected ? GBColors.primary : (isDark ? GBColors.borderDark : GBColors.borderLight),
                          width: selected ? 1.6 : 1.0,
                        ),
                      ),
                      child: ListTile(
                        leading: Icon(opt['icon'] as IconData, color: selected ? GBColors.primary : Colors.grey),
                        title: Text(opt['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        subtitle: Text(opt['subtitle'] as String, style: const TextStyle(fontSize: 12)),
                        trailing: Radio<String>(
                          value: id,
                          groupValue: _selectedMethod,
                          activeColor: GBColors.primary,
                          onChanged: _isSaving ? null : (val) => val != null ? _selectPreferredMethod(val) : null,
                        ),
                        onTap: _isSaving ? null : () => _selectPreferredMethod(id),
                      ),
                    );
                  }),
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(_statusMessage!, style: const TextStyle(fontSize: 12, color: GBColors.error)),
                  ],
                  const SizedBox(height: 12),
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
                                ? 'सुरक्षा नोट: हम कभी भी आपका कार्ड नंबर, CVV, बैंक खाता नंबर या UPI पिन सेव नहीं करते। ऑनलाइन भुगतान सीधे Razorpay द्वारा संसाधित होता है।'
                                : 'Security notice: Apna GaonBazaar never stores raw card numbers, CVVs, bank account numbers, or UPI PINs. Online checkout is handled securely via Razorpay.',
                            style: TextStyle(fontSize: 11, color: isDark ? Colors.white70 : Colors.black87),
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
