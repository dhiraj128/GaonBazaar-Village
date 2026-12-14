import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import '../state/vendor_state.dart';
import '../theme/vendor_theme.dart';
import '../widgets/vendor_branding.dart';

class VendorSettlementsScreen extends StatefulWidget {
  final bool isTab;
  const VendorSettlementsScreen({super.key, this.isTab = false});

  @override
  State<VendorSettlementsScreen> createState() => _VendorSettlementsScreenState();
}

class _VendorSettlementsScreenState extends State<VendorSettlementsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      VendorStateProvider.of(context).fetchFinances();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final isHi = state.isHindi;
    final finances = state.finances;

    final grossSales = (finances?['gross_sales'] as num?)?.toDouble() ??
        (finances?['total_eligible_earnings'] as num?)?.toDouble() ??
        (finances?['total_sales'] as num?)?.toDouble() ??
        0.0;
    final onlineDeduction = (finances?['online_processing_deduction'] as num?)?.toDouble() ?? 0.0;
    final onlineGst = (finances?['online_processing_gst'] as num?)?.toDouble() ?? 0.0;
    final totalEligible = (finances?['total_eligible_earnings'] as num?)?.toDouble() ??
        (finances?['total_sales'] as num?)?.toDouble() ??
        0.0;
    final totalPaid = (finances?['total_paid'] as num?)?.toDouble() ?? 0.0;
    final heldAmount = (finances?['held_amount'] as num?)?.toDouble() ??
        (finances?['held_vendor_amount'] as num?)?.toDouble() ??
        0.0;
    final recoveryPendingAmount = (finances?['recovery_pending_amount'] as num?)?.toDouble() ?? 0.0;
    final adjustmentsNet = (finances?['adjustments_net'] as num?)?.toDouble() ?? 0.0;
    final maturingAmount = (finances?['maturing_amount'] as num?)?.toDouble() ?? 0.0;
    final unpaidBalance = (finances?['unpaid_balance'] as num?)?.toDouble() ??
        (finances?['net_payout_due'] as num?)?.toDouble() ??
        totalEligible;
    final availableForPayout = (finances?['available_for_payout'] as num?)?.toDouble() ??
        (unpaidBalance - heldAmount - maturingAmount).clamp(0.0, double.infinity);
    final payoutStatus = (finances?['payout_status'] as String?) ??
        (unpaidBalance == 0.0 && totalPaid > 0.0
            ? 'FULLY_PAID'
            : totalPaid > 0.0
                ? 'PARTIALLY_PAID'
                : 'UNPAID');

    final hasConfiguredPayout = state.hasPayoutConfigured ||
        (finances?['upi_id'] != null &&
            finances!['upi_id'].toString().trim().isNotEmpty &&
            finances['upi_id'].toString().trim() != 'Not configured' &&
            finances['upi_id'].toString().trim() != 'NOT_CONFIGURED');
    final payoutDestination = hasConfiguredPayout
        ? (state.payoutSummaryText != (isHi ? 'कोई पेआउट विवरण दर्ज नहीं' : 'No payout method configured')
            ? state.payoutSummaryText
            : (finances?['upi_id']?.toString() ?? state.myStore?.upiId ?? ''))
        : (isHi ? 'कोई पेआउट विवरण दर्ज नहीं' : 'Not Configured');
    final honestPayoutBadge = hasConfiguredPayout
        ? PartnerPayoutMethodSection.formatHonestStatus(state.payoutVerificationStatus, isHindi: isHi)
        : (isHi ? 'सेटअप शेष' : 'Not Configured');
    final isPayoutVerified = state.payoutVerificationStatus.toUpperCase() == 'VERIFIED';
    final completedOrdersCount = (finances?['total_delivered_orders'] as int?) ?? 0;
    final payoutHistory = (finances?['payout_history'] as List<dynamic>?) ?? [];
    final recentSettlements = (finances?['recent_settlements'] as List<dynamic>?) ?? [];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: VendorPalette.forestHeader,
        foregroundColor: Colors.white,
        flexibleSpace: const VendorRuralHeaderBackdrop(),
        automaticallyImplyLeading: !widget.isTab,
        leading: widget.isTab
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: isHi ? 'पीछे जाएं' : 'Back',
                onPressed: () => Navigator.of(context).pop(),
              ),
        title: Text(
          isHi ? 'कमाई व बहीखाता निपटान' : 'Earnings & Ledger Settlements',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
      ),
      body: VendorLedgerBackground(
        child: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => state.fetchFinances(),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Top Total Earnings & Unpaid Balance Hero Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [VendorPalette.forestDeep, VendorPalette.forestMid],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: GBColors.primary.withOpacity(0.3),
                      blurRadius: 12,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            isHi ? 'कुल अर्जित बिक्री' : 'Total Eligible Sales',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            isHi
                                ? '0% प्लेटफॉर्म कमीशन'
                                : '0% Platform Commission',
                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '₹${totalEligible.toStringAsFixed(2)}',
                      style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 14),
                    const Divider(color: Colors.white24, height: 1),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isHi ? 'एडमिन द्वारा भुगतान' : 'Paid to Date',
                                style: const TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '₹${totalPaid.toStringAsFixed(2)}',
                                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                        Container(width: 1, height: 32, color: Colors.white24),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isHi ? 'उपलब्ध पेआउट' : 'Available Payout',
                                style: const TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '₹${availableForPayout.toStringAsFixed(2)}',
                                style: TextStyle(
                                  color: availableForPayout > 0 ? Colors.amberAccent : Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              if (heldAmount > 0)
                                Text(
                                  isHi ? 'होल्ड (रिटर्न जाँच): ₹${heldAmount.toStringAsFixed(0)}' : 'Held (Under Review): ₹${heldAmount.toStringAsFixed(0)}',
                                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 10.5, fontWeight: FontWeight.w700),
                                ),
                              if (recoveryPendingAmount > 0)
                                Text(
                                  isHi ? 'बाकी रिफंड एडजस्टमेंट: ₹${recoveryPendingAmount.toStringAsFixed(2)}' : 'Recovery Offset Due: ₹${recoveryPendingAmount.toStringAsFixed(2)}',
                                  style: const TextStyle(color: Colors.redAccent, fontSize: 10.5, fontWeight: FontWeight.w800),
                                ),
                              if (adjustmentsNet != 0)
                                Text(
                                  '${isHi ? "अन्य समायोजन" : "Ledger Adjustments"}: ${adjustmentsNet >= 0 ? "+" : ""}₹${adjustmentsNet.toStringAsFixed(2)}',
                                  style: const TextStyle(color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w700),
                                ),
                              if (maturingAmount > 0)
                                Text(
                                  isHi ? '48 घंटे में तैयार: ₹${maturingAmount.toStringAsFixed(0)}' : 'Clearing (<48h): ₹${maturingAmount.toStringAsFixed(0)}',
                                  style: const TextStyle(color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w600),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isHi
                                ? 'डिलीवर: $completedOrdersCount ऑर्डर'
                                : 'Fulfilled: $completedOrdersCount orders',
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ),
                        _buildStatusBadge(payoutStatus, isHi),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Razorpay Online Processing Breakdown Card (2% + 18% GST on Online Orders Only; ₹0 on COD)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            isHi ? 'बिक्री और ऑनलाइन फीस का हिसाब' : 'Earnings & Online Processing Breakdown',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: GBColors.primary.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isHi ? 'COD पर ₹0 फीस' : '₹0 Fee on COD',
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: GBColors.primary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _breakdownRow(
                      isHi ? 'कुल सामान बिक्री (दुकान का दाम)' : 'Gross Item Sales (Original Vendor Price)',
                      '₹${grossSales.toStringAsFixed(2)}',
                    ),
                    const SizedBox(height: 4),
                    _breakdownRow(
                      isHi ? 'पेमेंट गेटवे फीस (सिर्फ़ सफल ऑनलाइन)' : 'Gateway Processing Fee (Online Only)',
                      onlineDeduction > 0 ? '- ₹${onlineDeduction.toStringAsFixed(2)}' : '₹0.00',
                      valueColor: onlineDeduction > 0 ? Colors.orange.shade800 : null,
                    ),
                    const SizedBox(height: 4),
                    _breakdownRow(
                      isHi ? 'गेटवे फीस पर 18% GST' : 'GST on Processing Fee (18%)',
                      onlineGst > 0 ? '- ₹${onlineGst.toStringAsFixed(2)}' : '₹0.00',
                      valueColor: onlineGst > 0 ? Colors.orange.shade800 : null,
                    ),
                    const Divider(height: 14),
                    _breakdownRow(
                      isHi ? 'शुद्ध पक्की कमाई (Net Eligible)' : 'Net Eligible Earnings',
                      '₹${totalEligible.toStringAsFixed(2)}',
                      bold: true,
                      valueColor: GBColors.primary,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Account & Payout Process Info Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.account_balance, color: GBColors.primary, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${isHi ? "पेआउट:" : "Payout:"} $payoutDestination',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: (isPayoutVerified ? GBColors.success : Colors.amber.shade700).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            honestPayoutBadge,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isPayoutVerified ? GBColors.success : Colors.amber.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      isHi
                          ? 'गाँवबाज़ार 0% प्लेटफॉर्म कमीशन लेता है। डिलीवरी के 2 दिन (48 घंटे) बाद एडमिन आपके बैंक या UPI में पैसे भेजते हैं। COD ऑर्डर पर ₹0 ऑनलाइन कटौती होती है; UPI पर 2% + 18% GST तथा कार्ड/नेट बैंकिंग/EMI पर वास्तविक Razorpay शुल्क + 18% GST लागू होता है। रनर या प्लेटफ़ॉर्म की गलती से हुए रिफंड पर दुकानदार की कमाई सुरक्षित रहती है।'
                          : 'GaonBazaar charges 0% platform commission and settles payouts to your bank / UPI 2 days (48h) after delivery. COD carries ₹0 online deduction; successful online orders incur 2% + 18% GST on UPI or actual Razorpay gateway fee + 18% GST on Cards/NetBanking/EMI. Vendor earnings remain protected when refund fault is Runner/Platform.',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Tab Switcher for Admin Payouts vs Delivered Orders
              Container(
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicator: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: Colors.white,
                    boxShadow: [
                      BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 4, offset: const Offset(0, 2)),
                    ],
                  ),
                  labelColor: GBColors.primaryDark,
                  unselectedLabelColor: Colors.grey.shade600,
                  labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                  unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                  tabs: [
                    Tab(
                      text: isHi
                          ? 'भुगतान इतिहास (${payoutHistory.length})'
                          : 'Payment History (${payoutHistory.length})',
                    ),
                    Tab(
                      text: isHi
                          ? 'ऑर्डर-वार कमाई (${recentSettlements.length})'
                          : 'Order-wise Earnings (${recentSettlements.length})',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Tab View Content (Height constrained or animated)
              SizedBox(
                height: 380,
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    // Tab 1: Admin Disbursements Received
                    payoutHistory.isEmpty
                        ? _buildEmptyState(
                            isHi
                                ? 'एडमिन द्वारा अभी तक कोई भुगतान दर्ज नहीं हुआ है। आपका बकाया ऊपर सुरक्षित ट्रैक हो रहा है।'
                                : 'No disbursements recorded by Admin yet. Your unpaid balance is tracked in the authoritative ledger above.',
                          )
                        : ListView.separated(
                            itemCount: payoutHistory.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, idx) {
                              final p = payoutHistory[idx] as Map<String, dynamic>;
                              final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
                              final date = (p['payment_date'] as String?)?.split('T').first ?? 'Recent';
                              final method = (p['payment_method'] as String?) ?? 'UPI';
                              final ref = (p['transaction_reference'] as String?) ?? 'UTR';
                              final notes = (p['notes'] as String?) ?? '';

                              return Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).cardColor,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.grey.shade200),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: GBColors.success.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(Icons.check_circle_outline, color: GBColors.success, size: 20),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                '₹${amt.toStringAsFixed(2)}',
                                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: GBColors.success),
                                              ),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: Colors.grey.shade100,
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  method,
                                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 10, color: Colors.grey.shade800),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'Ref: $ref',
                                            style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600, fontSize: 11),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            date,
                                            style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                                          ),
                                          if (notes.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              notes,
                                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),

                    // Tab 2: Fulfilled Orders & Customer Payment Breakdown
                    recentSettlements.isEmpty
                        ? _buildEmptyState(
                            isHi
                                ? 'अभी कोई पूर्ण ऑर्डर नहीं है। ऑर्डर डिलीवर होने पर बिक्री राशि यहाँ दिखेगी।'
                                : 'No delivered orders recorded yet. Completed orders will appear here automatically.',
                          )
                        : ListView.separated(
                            itemCount: recentSettlements.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, idx) {
                              final s = recentSettlements[idx] as Map<String, dynamic>;
                              final amt = s['amount'] as String? ?? '₹0.00';
                              final date = s['date'] as String? ?? 'Today';
                              final payMethod = (s['payment_method'] as String? ?? 'COD').toUpperCase();
                              final isOnline = payMethod != 'COD';
                              final customerPayStatus = s['customer_payment_status'] as String? ??
                                  (isOnline ? 'Paid Online' : 'Cash on Delivery (COD)');
                              final payoutStage = s['status'] as String? ?? 'Awaiting Admin Payout';
                              final isMatured = s['matured'] == true;
                              final adminStatus = (!isMatured && payoutStage == 'Awaiting Admin Payout')
                                  ? (isHi ? '2-दिन (48h) क्लियरेंस जारी' : 'Clearing (48h T+2 window)')
                                  : payoutStage;

                              return Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).cardColor,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.3)),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 4,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              Text(date, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: isOnline ? Colors.blue.shade50 : Colors.amber.shade50,
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  isOnline ? (s['payment_submethod']?.toString() ?? 'Online') : 'COD',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    color: isOnline ? Colors.blue.shade800 : Colors.amber.shade900,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            customerPayStatus,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: Colors.grey.shade700, fontSize: 11, fontWeight: FontWeight.w600),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            adminStatus,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: payoutStage.contains('Settled by Admin')
                                                  ? Colors.green.shade800
                                                  : Colors.amber.shade900,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(amt, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                                        if ((s['total_deduction'] as num? ?? 0) > 0)
                                          Text(
                                            '-${s['deduction_amount']} + ${s['gst_amount']} GST',
                                            style: TextStyle(fontSize: 10, color: Colors.orange.shade800, fontWeight: FontWeight.w600),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _breakdownRow(String label, String value, {bool bold = false, Color? valueColor}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
              color: Colors.grey.shade700,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 14 : 12,
            fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(String status, bool isHi) {
    Color bg;
    Color fg;
    String label;

    switch (status) {
      case 'FULLY_PAID':
        bg = Colors.white;
        fg = GBColors.success;
        label = isHi ? 'पूर्ण भुगतान' : 'FULLY PAID';
        break;
      case 'PARTIALLY_PAID':
        bg = Colors.white;
        fg = Colors.amber.shade900;
        label = isHi ? 'आंशिक भुगतान' : 'PARTIAL';
        break;
      default:
        bg = Colors.white;
        fg = const Color(0xFF9F1239);
        label = isHi ? 'बकाया' : 'UNPAID';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(color: fg, fontSize: 10, fontWeight: FontWeight.w900),
      ),
    );
  }

  Widget _buildEmptyState(String message) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.receipt_long_outlined, size: 36, color: Colors.grey.shade400),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}
