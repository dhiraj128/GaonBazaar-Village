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
    _tabController = TabController(length: 4, vsync: this);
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

  bool _isDeliveredOrder(String status) => status.trim().toUpperCase() == 'DELIVERED';

  bool _isCancelledOrder(String status) {
    final norm = status.trim().toUpperCase();
    return norm == 'CANCELLED' || norm == 'REJECTED' || norm == 'RETURNED';
  }

  bool _isReturnEligible(GBOrder order) {
    if (!_isDeliveredOrder(order.status) || order.items.isEmpty) return false;
    final deliveredAt = order.deliveredAt;
    if (deliveredAt == null) return false;
    final maxHours = order.items.fold<int>(2, (m, it) => it.returnWindowHours > m ? it.returnWindowHours : m);
    return DateTime.now().difference(deliveredAt).inMinutes <= maxHours * 60;
  }

  bool _hasRefundInfo(GBOrder order) {
    final ps = order.paymentStatus.trim().toUpperCase();
    final rs = (order.activeReturnStatus ?? '').trim().toUpperCase();
    if (ps == 'REFUNDED' || ps == 'PARTIALLY_REFUNDED' || rs.isNotEmpty) return true;
    if (_isCancelledOrder(order.status) && order.paymentMethod.trim().toUpperCase() == 'ONLINE') {
      return (order.refundMethod ?? '').isNotEmpty || (order.refundTimeline ?? '').isNotEmpty || ps == 'PAID';
    }
    return false;
  }

  String _paymentStatusLabel(GBOrder order, bool isHi) {
    final ps = order.paymentStatus.trim().toUpperCase();
    final pm = order.paymentMethod.trim().toUpperCase();
    if (ps == 'REFUNDED') return isHi ? 'रिफंड हो गया' : 'Refunded';
    if (ps == 'PARTIALLY_REFUNDED') return isHi ? 'आंशिक रिफंड' : 'Partially Refunded';
    if (ps == 'PAID') return isHi ? 'भुगतान सफल' : 'Paid';
    if (ps == 'FAILED') return isHi ? 'भुगतान विफल' : 'Payment Failed';
    if (pm == 'COD') return isHi ? 'डिलीवरी पर नकद' : 'Pay on Delivery';
    return isHi ? 'भुगतान लंबित' : 'Payment Pending';
  }

  Color _paymentStatusColor(GBOrder order) {
    final ps = order.paymentStatus.trim().toUpperCase();
    if (ps == 'PAID' || ps == 'REFUNDED') return GBColors.success;
    if (ps == 'PARTIALLY_REFUNDED' || ps == 'PENDING') return Colors.amber.shade800;
    if (ps == 'FAILED') return GBColors.error;
    return GBColors.primary;
  }

  Future<void> _confirmAndCancelOrder(GBOrder order, CustomerAppState state, GBLocalizations loc) async {
    final isHi = loc.isHindi;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'ऑर्डर रद्द करें?' : 'Cancel Order?'),
        content: Text(
          isHi
              ? 'आप 120 सेकंड की मुफ्त रद्दीकरण अवधि के भीतर हैं। क्या आप वाकई यह ऑर्डर रद्द करना चाहते हैं?'
              : 'You are within the 120-second free cancellation window. Do you want to cancel this order?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isHi ? 'नहीं' : 'Keep Order'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isHi ? 'हाँ, रद्द करें' : 'Cancel Order'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await state.apiClient.cancelOrder(order.id, 'Customer cancelled within 120s window');
    if (!mounted) return;
    if (res.isSuccess) {
      await state.fetchOrders();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(loc.tr('order_cancelled_success')), backgroundColor: GBColors.success),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? loc.tr('cancel_window_closed')),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  Future<void> _buyAgainOrder(GBOrder order, CustomerAppState state, GBLocalizations loc) async {
    if (order.items.isEmpty) return;
    final isHi = loc.isHindi;
    final res = await state.apiClient.getStoreProducts(order.storeId);
    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'वर्तमान स्टोर स्टॉक जांचने में त्रुटि। कृपया पुनः प्रयास करें।'
                : 'Unable to verify live store stock and prices. Please try again.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    final liveCatalog = <String, GBProduct>{
      for (final p in res.data!) p.id: p,
    };

    final eligible = <Map<String, dynamic>>[];
    int skipped = 0;
    for (final item in order.items) {
      final liveProd = liveCatalog[item.productId];
      if (liveProd == null) {
        skipped++;
        continue;
      }
      GBProductVariant? matchedVar;
      if (item.selectedVariantId != null && item.selectedVariantId!.isNotEmpty) {
        for (final v in liveProd.variants) {
          if (v.id == item.selectedVariantId) {
            matchedVar = v;
            break;
          }
        }
      }
      final inStock = matchedVar != null ? matchedVar.inStock : liveProd.inStock;
      final stockQty = matchedVar != null ? matchedVar.stockQuantity : liveProd.stockQuantity;
      if (!inStock || stockQty <= 0) {
        skipped++;
        continue;
      }
      eligible.add({
        'product': liveProd,
        'variant': matchedVar,
        'addons': item.selectedAddons,
        'qty': item.quantity.clamp(1, stockQty),
      });
    }

    if (eligible.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'इस ऑर्डर का कोई भी सामान अभी स्टोर में उपलब्ध नहीं है।'
                : 'None of the items from this order are currently in stock at this store.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    if (state.hasCartStoreConflict(order.storeId)) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isHi ? 'कार्ट में दूसरी दुकान का सामान है' : 'Replace Cart Items?'),
          content: Text(
            isHi
                ? 'कार्ट में अभी दूसरी दुकान का सामान है। क्या आप इसे बदलकर "${order.storeName}" का यह ऑर्डर जोड़ना चाहते हैं?'
                : 'Your cart currently has items from another store. Replace it with available items from "${order.storeName}"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(isHi ? 'रद्द करें' : 'Keep Existing'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isHi ? 'बदलें व जोड़ें' : 'Replace & Add'),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
      state.clearCart();
    }

    int addedCount = 0;
    for (final entry in eligible) {
      final prod = entry['product'] as GBProduct;
      final variant = entry['variant'] as GBProductVariant?;
      final addons = entry['addons'] as List<Map<String, dynamic>>;
      final qty = entry['qty'] as int;
      for (int q = 0; q < qty; q++) {
        state.addToCart(
          prod,
          order.storeName,
          storeLatitude: order.storeLatitude,
          storeLongitude: order.storeLongitude,
          variant: variant,
          addons: addons,
        );
      }
      addedCount++;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          skipped > 0
              ? (isHi
                  ? '$addedCount उपलब्ध सामान वर्तमान मूल्य पर कार्ट में जोड़े गए ($skipped अनुपलब्ध)।'
                  : 'Added $addedCount available items at current prices ($skipped unavailable).')
              : (isHi
                  ? 'उपलब्ध सामान वर्तमान मूल्य पर कार्ट में जोड़ दिए गए।'
                  : 'Added $addedCount items at current store prices to Cart.'),
        ),
        backgroundColor: GBColors.success,
        action: SnackBarAction(
          label: isHi ? 'कार्ट देखें' : 'View Cart',
          textColor: Colors.white,
          onPressed: () => widget.onTabChange(3),
        ),
      ),
    );
  }

  void _openOrderScreen(GBOrder order, CustomerAppState state) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OrderTrackingScreen(order: order),
      ),
    ).then((_) => state.fetchOrders());
  }

  void _showReceiptQuickSheet(GBOrder order, GBLocalizations loc, bool isDark) {
    final isHi = loc.isHindi;
    final shortId = order.id.length > 8 ? order.id.substring(0, 8) : order.id;
    final itemSubtotal = order.subtotal > 0
        ? order.subtotal
        : order.items.fold<double>(0.0, (sum, i) => sum + i.totalPrice);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? GBColors.cardDark : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isHi ? 'ऑर्डर रसीद #$shortId' : 'Order Receipt #$shortId',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: _paymentStatusColor(order).withAlpha(25),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _paymentStatusLabel(order, isHi),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _paymentStatusColor(order)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${order.storeName} • ${_formatOrderDateTime(order.placedAt, isHi)}',
                style: TextStyle(fontSize: 12, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
              ),
              const Divider(height: 20),
              ...order.items.take(8).map(
                (it) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${it.quantity}× ${isHi ? it.nameHi : it.nameEn}${it.selectedVariantLabel != null ? " (${it.selectedVariantLabel})" : ""}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('₹${it.totalPrice.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
              const Divider(height: 18),
              _receiptRow(isHi ? 'सामान कुल' : 'Item Total', '₹${itemSubtotal.toStringAsFixed(0)}'),
              _receiptRow(isHi ? 'डिलीवरी शुल्क' : 'Delivery Fee', '₹${order.deliveryFee.toStringAsFixed(0)}'),
              _receiptRow(isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee', '₹${order.platformFee.toStringAsFixed(0)}'),
              if (order.codFee > 0) _receiptRow(isHi ? 'COD हैंडलिंग शुल्क' : 'COD Fee', '₹${order.codFee.toStringAsFixed(0)}'),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'कुल भुगतान' : 'Grand Total', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  Text(
                    '₹${order.totalAmount.toStringAsFixed(0)}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: GBColors.primary),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _receiptRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ),
    );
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
    final deliveredOrders = allOrders.where((o) => _isDeliveredOrder(o.status)).toList();
    final cancelledOrders = allOrders.where((o) => _isCancelledOrder(o.status)).toList();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: loc.isHindi ? 'होम पर वापस जाएं' : 'Back to Home',
          onPressed: () => widget.onTabChange(0),
        ),
        title: Text(loc.tr('tab_orders'), style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            key: const Key('btn_open_monthly_ration'),
            icon: const Icon(Icons.playlist_add_check_rounded),
            tooltip: loc.isHindi ? 'मासिक राशन सूची' : 'Monthly Ration List',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => MonthlyRationScreen(onNavigateTab: widget.onTabChange, embedded: false),
                ),
              );
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: GBColors.primary,
          labelColor: GBColors.primary,
          unselectedLabelColor: isDark ? Colors.grey.shade400 : Colors.grey.shade700,
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
          tabs: [
            Tab(
              key: const Key('orders_filter_all'),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${loc.isHindi ? "सभी" : "All"} (${allOrders.length})'),
              ),
            ),
            Tab(
              key: const Key('orders_filter_active'),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${loc.isHindi ? "चालू" : "Active"} (${activeOrders.length})'),
              ),
            ),
            Tab(
              key: const Key('orders_filter_delivered'),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${loc.isHindi ? "डिलीवर" : "Delivered"} (${deliveredOrders.length})'),
              ),
            ),
            Tab(
              key: const Key('orders_filter_cancelled'),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${loc.isHindi ? "रद्द" : "Cancelled"} (${cancelledOrders.length})'),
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
                    : _buildOrderList(allOrders, filterType: 'all', loc: loc, isDark: isDark, state: state),
                state.isLoadingOrders
                    ? const Center(child: GBLoadingState())
                    : _buildOrderList(activeOrders, filterType: 'active', loc: loc, isDark: isDark, state: state),
                state.isLoadingOrders
                    ? const Center(child: GBLoadingState())
                    : _buildOrderList(deliveredOrders, filterType: 'delivered', loc: loc, isDark: isDark, state: state),
                state.isLoadingOrders
                    ? const Center(child: GBLoadingState())
                    : _buildOrderList(cancelledOrders, filterType: 'cancelled', loc: loc, isDark: isDark, state: state),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderList(
    List<GBOrder> orders, {
    required String filterType,
    required GBLocalizations loc,
    required bool isDark,
    required CustomerAppState state,
  }) {
    final pendingList = (filterType == 'all' || filterType == 'active')
        ? state.pendingVerificationOrders
        : const <Map<String, dynamic>>[];

    if (orders.isEmpty && pendingList.isEmpty) {
      final emptyTitle = switch (filterType) {
        'active' => loc.isHindi ? 'अभी कोई चालू ऑर्डर नहीं है' : 'No Active Orders',
        'delivered' => loc.isHindi ? 'कोई डिलीवर हुआ ऑर्डर नहीं है' : 'No Delivered Orders',
        'cancelled' => loc.isHindi ? 'कोई रद्द ऑर्डर नहीं है' : 'No Cancelled Orders',
        _ => loc.isHindi ? 'अभी कोई ऑर्डर नहीं है' : 'No Orders Yet',
      };
      final emptyMsg = switch (filterType) {
        'active' => loc.isHindi ? 'आपके चालू ऑर्डर यहाँ दिखाई देंगे।' : 'In-progress orders and live tracking appear here.',
        'delivered' => loc.isHindi ? 'डिलीवर हुए ऑर्डर, रसीद और पुनः खरीदें यहाँ दिखेंगे।' : 'Completed deliveries, receipts, and Buy Again options appear here.',
        'cancelled' => loc.isHindi ? 'रद्द किए गए ऑर्डर और रिफंड स्थिति यहाँ दिखती है।' : 'Cancelled orders and refund updates appear here.',
        _ => loc.isHindi ? 'आसपास की दुकानों से अपना पहला ऑर्डर दें।' : 'Place your first order from nearby stores.',
      };
      return GBEmptyState(
        title: emptyTitle,
        message: emptyMsg,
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
          final isOrderActive = _isActiveOrder(order.status);
          final isOrderDelivered = _isDeliveredOrder(order.status);
          final canSelfCancel = isOrderActive && order.canCancel && order.cancelSecondsRemaining > 0;
          final showReturnBtn = _isReturnEligible(order);
          final showRefundBtn = _hasRefundInfo(order);
          final totalUnits = order.items.fold<int>(0, (sum, i) => sum + i.quantity);
          final itemCountDisplay = totalUnits > 0 ? totalUnits : order.items.length;

          final itemsSummary = order.items.isNotEmpty
              ? order.items.map((i) => '${i.quantity}x ${loc.isHindi ? i.nameHi : i.nameEn}').join(', ')
              : (loc.isHindi ? '${order.items.length} सामान' : '${order.items.length} items');

          return Container(
            key: Key('order_card_${order.id}'),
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
              onTap: () => _openOrderScreen(order, state),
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
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                order.storeName,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${loc.tr('order_id')}$shortId • ${_formatOrderDateTime(order.placedAt, loc.isHindi)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              GBOrderStatusBadge(status: order.status),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: _paymentStatusColor(order).withAlpha(22),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  _paymentStatusLabel(order, loc.isHindi),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: _paymentStatusColor(order),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (order.items.isNotEmpty) ...[
                      Row(
                        children: [
                          ...order.items.take(4).map(
                            (it) => Container(
                              width: 44,
                              height: 44,
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: isDark ? GBColors.surfaceDark : const Color(0xFFF7F5EF),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: isDark ? GBColors.borderDark : const Color(0xFFEAE4D6)),
                              ),
                              child: GBProductImage(
                                imageUrl: it.imageUrl,
                                width: 38,
                                height: 38,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          if (order.items.length > 4)
                            Container(
                              width: 40,
                              height: 44,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: GBColors.primary.withAlpha(20),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '+${order.items.length - 4}',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: GBColors.primary),
                              ),
                            ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$itemCountDisplay ${itemCountDisplay == 1 ? (loc.isHindi ? 'सामान' : 'item') : (loc.isHindi ? 'सामान' : 'items')}',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                ),
                                Text(
                                  itemsSummary,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: isDark ? Colors.grey.shade300 : Colors.grey.shade800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      '₹${order.totalAmount.toStringAsFixed(0)} • ${_orderPaymentLabel(order, loc.isHindi)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: GBColors.primary,
                      ),
                    ),
                    const Divider(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (isOrderActive)
                          ElevatedButton.icon(
                            onPressed: () => _openOrderScreen(order, state),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: GBColors.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                            ),
                            icon: const Icon(Icons.location_on_outlined, size: 14),
                            label: Text(loc.isHindi ? 'ट्रैक ऑर्डर' : 'Track Order'),
                          )
                        else
                          OutlinedButton(
                            onPressed: () => _openOrderScreen(order, state),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: GBColors.primary,
                              side: const BorderSide(color: GBColors.primary),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                            ),
                            child: Text(loc.isHindi ? 'विवरण देखें' : 'View Details'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => _showReceiptQuickSheet(order, loc, isDark),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? Colors.white : Colors.black87,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                          icon: const Icon(Icons.receipt_long_outlined, size: 14),
                          label: Text(loc.isHindi ? 'रसीद देखें' : 'View Receipt'),
                        ),
                        if ((isOrderDelivered || _isCancelledOrder(order.status)) && order.items.isNotEmpty)
                          ElevatedButton.icon(
                            onPressed: () => _buyAgainOrder(order, state, loc),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: GBColors.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                            ),
                            icon: const Icon(Icons.replay_rounded, size: 14),
                            label: Text(loc.isHindi ? 'फिर से खरीदें' : 'Buy Again'),
                          ),
                        if (canSelfCancel)
                          OutlinedButton.icon(
                            onPressed: () => _confirmAndCancelOrder(order, state, loc),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: GBColors.error,
                              side: const BorderSide(color: GBColors.error),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                            ),
                            icon: const Icon(Icons.close_rounded, size: 14),
                            label: Text(loc.isHindi ? 'ऑर्डर रद्द करें' : 'Cancel Order'),
                          ),
                        if (showReturnBtn)
                          OutlinedButton.icon(
                            onPressed: () => _openOrderScreen(order, state),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.orange.shade800,
                              side: BorderSide(color: Colors.orange.shade700),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                            icon: const Icon(Icons.assignment_return_outlined, size: 14),
                            label: Text(loc.isHindi ? 'रिटर्न / बदलें' : 'Return / Exchange'),
                          ),
                        if (showRefundBtn)
                          OutlinedButton.icon(
                            onPressed: () => _openOrderScreen(order, state),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.teal.shade800,
                              side: BorderSide(color: Colors.teal.shade700),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                            icon: const Icon(Icons.currency_rupee_rounded, size: 14),
                            label: Text(loc.isHindi ? 'रिफंड स्थिति' : 'View Refund Status'),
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
