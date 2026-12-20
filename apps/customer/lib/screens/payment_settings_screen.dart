import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/razorpay_checkout_helper.dart';
import '../state/app_state.dart';
import '../widgets/payment_logos.dart';

/// Customer Profile → Payment Settings (Saved Cards only, strictly gated on Razorpay COFT approval).
/// Does not display Manage UPI, Preferred Banks, Default Checkout Preference, or COD preferences.
class PaymentSettingsScreen extends StatefulWidget {
  const PaymentSettingsScreen({super.key});

  @override
  State<PaymentSettingsScreen> createState() => _PaymentSettingsScreenState();
}

class _PaymentSettingsScreenState extends State<PaymentSettingsScreen> {
  final RazorpayCheckoutHelper _rzpHelper = RazorpayCheckoutHelper();
  bool _loading = true;
  bool _busy = false;
  List<GBSavedCard> _cards = [];
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  @override
  void dispose() {
    _rzpHelper.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final state = AppStateProvider.of(context);
    setState(() => _loading = true);

    if (state.authToken != null) {
      await state.fetchPaymentCapabilities();
      if (!mounted) return;

      if (state.paymentCapabilities.savedCardsEnabled && state.paymentCapabilities.onlineEnabled) {
        final cardsRes = await state.apiClient.getSavedCards();
        if (!mounted) return;
        if (cardsRes.isSuccess && cardsRes.data != null && cardsRes.data!['cards'] is List) {
          _cards = (cardsRes.data!['cards'] as List)
              .whereType<Map>()
              .map((c) => GBSavedCard.fromJson(Map<String, dynamic>.from(c)))
              .toList();
        }
      } else {
        _cards = [];
      }
    }

    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _addCardViaRazorpay(bool isHi) async {
    final state = AppStateProvider.of(context);
    if (_busy || !state.paymentCapabilities.savedCardsEnabled || !state.paymentCapabilities.onlineEnabled) {
      return;
    }
    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    final outcome = await _rzpHelper.enrollSavedCard(
      apiClient: state.apiClient,
      customerName: state.currentUser?.name ?? '',
      customerPhone: state.currentUser?.phone ?? '',
      customerEmail: state.currentUser?.email,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusMsg = outcome.message;
    });
    if (outcome.paid) {
      await _loadData();
    }
  }

  Future<void> _confirmRemoveCard(GBSavedCard card, bool isHi) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'सेव किया कार्ड हटाएं?' : 'Remove Saved Card?'),
        content: Text(
          isHi
              ? 'क्या आप ${card.network} कार्ड (•••• ${card.last4}) को हटाना चाहते हैं?'
              : 'Remove ${card.network} ending in ${card.last4}?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isHi ? 'हटाएं' : 'Remove'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;

    final state = AppStateProvider.of(context);
    setState(() => _busy = true);
    final res = await state.apiClient.deleteSavedCard(card.tokenId);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.isSuccess) {
        _cards.removeWhere((c) => c.tokenId == card.tokenId);
        _statusMsg = isHi ? 'कार्ड हटाया गया' : 'Saved card removed';
      } else {
        _statusMsg = res.errorMessage ?? (isHi ? 'कार्ड हटाने में समस्या' : 'Unable to remove card');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = AppStateProvider.of(context);
    final caps = state.paymentCapabilities;
    final tokenizationActive = caps.onlineEnabled && caps.savedCardsEnabled;

    return Scaffold(
      appBar: AppBar(
        title: Text(loc.tr('payment_settings_title')),
        centerTitle: false,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadData,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      loc.tr('saved_cards_title'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (!tokenizationActive) ...[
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
                              const Icon(Icons.credit_card_off_outlined, color: GBColors.primary, size: 22),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isHi ? 'सेव किए गए कार्ड अभी उपलब्ध नहीं हैं' : 'Saved Cards Not Available Yet',
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            loc.tr('saved_cards_pending'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                isHi ? 'समर्थित कार्ड नेटवर्क' : 'Supported Card Networks',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                              ),
                              const CardNetworksStrip(height: 20),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            isHi
                                ? 'कच्चे कार्ड नंबर या CVV कभी ऐप या सर्वर पर सेव नहीं होते — केवल आपकी अनुमति से Razorpay RBI-टोकन सुरक्षित रहता है।'
                                : 'Raw card numbers and CVVs are never collected or stored locally. Only Razorpay RBI-compliant COFT tokens are managed with your explicit consent.',
                            style: TextStyle(fontSize: 12, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_statusMsg != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(_statusMsg!, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_cards.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: isDark ? GBColors.cardDark : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                        ),
                        child: Column(
                          children: [
                            const CardNetworksStrip(height: 26),
                            const SizedBox(height: 10),
                            Text(
                              isHi ? 'अभी कोई कार्ड सेव नहीं है' : 'No saved cards yet',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isHi
                                  ? 'तेज़ चेकआउट के लिए अपना डेबिट या क्रेडिट कार्ड Razorpay टोकनाइज़ेशन से जोड़ें।'
                                  : 'Save a Visa, Mastercard, or RuPay card securely via Razorpay COFT tokenization.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      for (final card in _cards)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: isDark ? GBColors.cardDark : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                          ),
                          child: Row(
                            children: [
                              CardNetworkLogo(network: card.network, height: 26),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${card.network} ${card.maskedDisplay}',
                                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      [
                                        if (card.issuer != null && card.issuer!.isNotEmpty) card.issuer!,
                                        card.cardType.toUpperCase(),
                                        if (card.expiryLabel.isNotEmpty) 'Exp ${card.expiryLabel}',
                                      ].join(' • '),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                key: Key('btn_delete_card_${card.tokenId}'),
                                tooltip: isHi ? 'कार्ड हटाएं' : 'Remove Card',
                                icon: const Icon(Icons.delete_outline, color: GBColors.error),
                                onPressed: _busy ? null : () => _confirmRemoveCard(card, isHi),
                              ),
                            ],
                          ),
                        ),
                    ],
                    const SizedBox(height: 16),
                    GBPrimaryButton(
                      key: const Key('btn_add_tokenized_card'),
                      label: isHi ? 'Razorpay से नया कार्ड सेव करें' : 'Add Card via Razorpay Tokenization',
                      isLoading: _busy,
                      onPressed: _busy ? null : () => _addCardViaRazorpay(isHi),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
