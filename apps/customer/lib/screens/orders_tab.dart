import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';
import 'monthly_ration_screen.dart';
import 'order_tracking_screen.dart';

class OrdersTab extends StatefulWidget {
  final Function(int) onTabChange;

  const OrdersTab({super.key, required this.onTabChange});

  @override
  State<OrdersTab> createState() => _OrdersTabState();
}

class _OrdersTabState extends State<OrdersTab> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = AppStateProvider.of(context);
      state.fetchOrders();
      state.fetchPendingPaymentVerifications();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  bool _isActiveOrder(String status) {
    final norm = status.trim().toUpperCase();
    return norm != 'DELIVERED' && norm != 'CANCELLED' && norm != 'REJECTED' && norm != 'RETURNED';
  }

  String _orderPaymentLabel(GBOrder order, bool isHi) {
    final pm = order.paymentMethod.trim().toUpperCase();
    final sub = (order.paymentSubmethod ?? '').trim().toUpperCase();
    if (pm == 'COD') {
      return isHi ? 'कैश ऑन डिलीवरी' : 'Cash on Delivery';
    }
    if (sub == 'CARD' || sub == 'DEBIT_CARD' || sub == 'CREDIT_CARD') {
      return isHi ? 'ऑनलाइन कार्ड (Card)' : 'Online Card';
    }
    if (sub == 'NETBANKING') {
      return isHi ? 'नेट बैंकिंग' : 'Net Banking';
    }
    if (sub == 'EMI' || sub == 'CARDLESS_EMI') {
      return isHi ? 'आसान EMI' : 'EMI';
    }
    if (sub.startsWith('UPI_')) {
      return isHi ? 'ऑनलाइन UPI' : 'Online UPI';
    }
    return isHi ? 'ऑनलाइन पेमेंट' : 'Online Payment';
  }

  String _formatOrderDateTime(DateTime dt, bool isHi) {
    final local = dt.toLocal();
    const enMonths = ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const hiMonths = ['', 'जनवरी', 'फ़रवरी', 'मार्च', 'अप्रैल', 'मई', 'जून', 'जुलाई', 'अगस्त', 'सितंबर', 'अक्टूबर', 'नवंबर', 'दिसंबर'];
    final month = isHi ? hiMonths[local.month] : enMonths[local.month];
    final hr = local.hour > 12 ? local.hour - 12 : (local.hour == 0 ? 12 : local.hour);
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    return '${local.day} $month ${local.year}, $hr:${local.minute.toString().padLeft(2, '0')} $ampm';
  }

  Future<void> _reconcilePendingOrder(BuildContext context, String orderId) async {
    final state = AppStateProvider.of(context);
    final isHi = GBLocalizations.of(context).isHindi;
    final res = await state.apiClient.getUpiStatus(orderId);
    await state.fetchPendingPaymentVerifications();
    await state.fetchOrders();
    if (!context.mounted) return;
    final status = (res.data?['payment_status'] ?? 'PENDING').toString();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          status == 'PAID'
              ? (isHi ? 'भुगतान पुष्ट हो गया! ऑर्डर सूची अपडेट हो गई।' : 'Payment confirmed! Your order is now in Current Orders.')
              : (isHi ? 'भुगतान स्थिति: $status' : 'Current payment status: $status'),
        ),
        backgroundColor: status == 'PAID' ? GBColors.success : Colors.amber.shade800,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final allOrders = state.myOrders.where(state.isOrderConfirmedForDisplay).toList();
    final activeOrders = allOrders.where((o) => _isActiveOrder(o.status)).toList();
    final pastOrders = allOrders.where((o) => !_isActiveOrder(o.status)).toList();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: loc.isHindi ? 'होम पर वापस जाएं' : 'Back to Home',
          onPressed: () => widget.onTabChange(0),
        ),
        title: Text(loc.tr('tab_orders'), style: const TextStyle(fontWeight: FontWeight.w800)),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: GBColors.primary,
          labelColor: GBColors.primary,
          unselectedLabelColor: isDark ? Colors.grey.shade400 : Colors.grey.shade700,
          labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
          tabs: [
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${loc.isHindi ? "वर्तमान ऑर्डर" : "Current Orders"} (${activeOrders.length})'),
              ),
            ),
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${loc.isHindi ? "पुराने ऑर्डर" : "Past Orders"} (${pastOrders.length})'),
              ),
            ),
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(loc.isHindi ? 'मासिक राशन' : 'Monthly Ration List'),
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (state.currentUser?.orderingRestricted == true ||
              state.currentUser?.codDisabled == true ||
              (state.currentUser?.consecutiveAbusiveCancels ?? 0) > 0)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: state.currentUser?.orderingRestricted == true
                    ? GBColors.error.withValues(alpha: 0.08)
                    : Colors.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: state.currentUser?.orderingRestricted == true
                      ? GBColors.error.withValues(alpha: 0.35)
                      : Colors.amber.shade400,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.currentUser?.orderingRestricted == true
                        ? loc.tr('ordering_restricted_title')
                        : state.currentUser?.codDisabled == true
                            ? loc.tr('cod_disabled_title')
                            : (loc.isHindi
                                ? 'ऑर्डर कैंसिलेशन चेतावनी (${state.currentUser?.consecutiveAbusiveCancels ?? 0}/3)'
                                : 'Cancellation Warning (${state.currentUser?.consecutiveAbusiveCancels ?? 0}/3)'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: state.currentUser?.orderingRestricted == true
                          ? GBColors.error
                          : Colors.amber.shade900,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    state.currentUser?.orderingRestricted == true
                        ? loc.tr('ordering_restricted_desc')
                        : state.currentUser?.codDisabled == true
                            ? loc.tr('cod_disabled_desc')
                            : (loc.isHindi
                                ? '120 सेकंड के बाद बार-बार ऑर्डर कैंसिल करने से COD बंद हो सकती है।'
                                : 'Avoid repeated cancellations after the 120s window to keep COD enabled.'),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                state.isLoadingOrders
                    ? const Center(child: GBLoadingState())
                    : _buildOrderList(activeOrders, isActive: true, loc: loc, isDark: isDark, state: state),
                state.isLoadingOrders
                    ? const Center(child: GBLoadingState())
                    : _buildOrderList(pastOrders, isActive: false, loc: loc, isDark: isDark, state: state),
                MonthlyRationScreen(onNavigateTab: widget.onTabChange, embedded: true),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderList(
    List<GBOrder> orders, {
    required bool isActive,
    required GBLocalizations loc,
    required bool isDark,
    required CustomerAppState state,
  }) {
    final pendingList = isActive ? state.pendingVerificationOrders : const <Map<String, dynamic>>[];

    if (orders.isEmpty && pendingList.isEmpty) {
      return GBEmptyState(
        title: isActive
            ? (loc.isHindi ? 'अभी कोई चालू ऑर्डर नहीं है' : 'No Active Orders')
            : (loc.isHindi ? 'कोई पुराना ऑर्डर नहीं है' : 'No Past Orders'),
        message: isActive
            ? (loc.isHindi ? 'आपके नए ऑर्डर यहाँ दिखाई देंगे।' : 'New orders will appear here while in progress.')
            : (loc.isHindi ? 'डिलीवर हुए और पुराने ऑर्डर यहाँ दिखते हैं।' : 'Completed and past delivery records appear here.'),
        actionLabel: loc.isHindi ? 'खरीदारी शुरू करें' : 'Start Shopping',
        onAction: () => widget.onTabChange(0),
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        await state.fetchOrders();
        await state.fetchPendingPaymentVerifications();
      },
      color: GBColors.primary,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: orders.length + pendingList.length,
        itemBuilder: (context, index) {
          if (index < pendingList.length) {
            final pending = pendingList[index];
            final oid = (pending['order_id'] ?? '').toString();
            final shortPendingId = oid.length > 8 ? oid.substring(0, 8) : oid;
            final amt = (pending['amount'] as num?)?.toDouble() ?? 0.0;
            return Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.amber.shade400),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.hourglass_top_rounded, color: Colors.amber.shade900, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          loc.tr('payment_verification_pending'),
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Colors.amber.shade900),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    loc.isHindi
                        ? 'कोशिश #$shortPendingId • ₹${amt.toStringAsFixed(0)} — बैंक/पेमेंट पक्का होने का इंतज़ार है। पेमेंट पूरा होने पर ही ऑर्डर चालू होगा।'
                        : 'Attempt #$shortPendingId • ₹${amt.toStringAsFixed(0)} — awaiting bank/Razorpay confirmation. Order activates only after verified payment.',
                    style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: oid.isEmpty ? null : () => _reconcilePendingOrder(context, oid),
                    child: Text(loc.isHindi ? 'भुगतान स्थिति जांचें' : 'Check Payment Status'),
                  ),
                ],
              ),
            );
          }
          final order = orders[index - pendingList.length];
          final shortId = order.id.length > 8 ? order.id.substring(0, 8) : order.id;

          final itemsSummary = order.items.isNotEmpty
              ? order.items.map((i) => '${i.quantity}x ${loc.isHindi ? i.nameHi : i.nameEn}').join(', ')
              : (loc.isHindi ? '${order.items.length} सामान' : '${order.items.length} items');

          return Container(
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: isDark ? GBColors.cardDark : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? GBColors.borderDark : GBColors.borderLight,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(10),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: InkWell(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => OrderTrackingScreen(order: order),
                  ),
                ).then((_) => state.fetchOrders());
              },
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            order.storeName,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: GBOrderStatusBadge(status: order.status),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '₹${order.totalAmount.toStringAsFixed(0)} • ${_orderPaymentLabel(order, loc.isHindi)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: GBColors.primary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _formatOrderDateTime(order.placedAt, loc.isHindi),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                      ),
                    ),
                    if (itemsSummary.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        itemsSummary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.grey.shade300 : Colors.grey.shade800,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      order.deliveryAddress,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                      ),
                    ),
                    const Divider(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${loc.tr('order_id')}$shortId',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Row(
                          children: [
                            Text(
                              isActive ? loc.tr('order_tracking') : (loc.isHindi ? 'विवरण देखें' : 'View Details'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: GBColors.primary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 12,
                              color: GBColors.primary,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
