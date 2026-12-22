import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../state/vendor_state.dart';
import '../theme/vendor_theme.dart';
import '../widgets/vendor_branding.dart';
import '../widgets/vendor_dashboard_banner.dart';
import '../widgets/vendor_media_tools.dart';
import 'account_subpages.dart';
import 'add_product_sheet.dart';
import 'vendor_settlements_screen.dart';

class VendorDashboardScreen extends StatefulWidget {
  const VendorDashboardScreen({super.key});

  @override
  State<VendorDashboardScreen> createState() => _VendorDashboardScreenState();
}

class _VendorDashboardScreenState extends State<VendorDashboardScreen> with SingleTickerProviderStateMixin {
  int _navIndex = 0;
  bool _isActing = false;
  final Set<String> _actingOrderIds = <String>{};

  // Sub-tabs for Tab 1: Orders (Home)
  late TabController _ordersTabController;

  // Tab 2: Inventory Search & Filters
  final _inventorySearchCtrl = TextEditingController();
  String _inventorySearchQuery = '';
  String _inventoryFilter = 'all';
  Timer? _vendorPollTimer;

  @override
  void initState() {
    super.initState();
    _ordersTabController = TabController(length: 4, vsync: this);
    SharedPreferences.getInstance().then((prefs) {
      final nav = prefs.getInt('gb_v_pdf_nav');
      if (nav != null && nav >= 0 && nav < 4 && mounted) {
        setState(() => _navIndex = nav);
      }
      final sub = prefs.getInt('gb_v_pdf_orders_sub');
      if (sub != null && sub >= 0 && sub < 4 && mounted) {
        _ordersTabController.index = sub;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = VendorStateProvider.of(context);
      state.fetchStoreProfile();
      state.fetchOrders();
      state.fetchVendorReturns();
      state.fetchFinances();
      state.requestNotificationPermissionIfNeeded();
      state.fetchNotifications();
      _vendorPollTimer?.cancel();
      _vendorPollTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!mounted || state.authToken == null) return;
        state.fetchOrders();
        state.fetchNotifications();
      });
    });
  }

  @override
  void dispose() {
    _vendorPollTimer?.cancel();
    _ordersTabController.dispose();
    _inventorySearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _handlePackWithOptionalSerials(VendorAppState state, GBOrder order, bool isHi) async {
    if (_isActing || _actingOrderIds.contains(order.id)) return;
    const serialCats = {
      'mobiles',
      'laptops',
      'electronics',
      'appliances',
      'home_appliances',
      'homeappliances',
      'electrical',
    };
    final trackedProductIds = {
      for (final p in state.myProducts)
        if (p.requiresSerialTracking) p.id,
    };
    final serialItems = order.items
        .where((it) =>
            trackedProductIds.contains(it.productId) ||
            serialCats.contains((it.category ?? '').trim().toLowerCase()))
        .toList();
    if (serialItems.isEmpty) {
      await _handleAction(state, order.id, 'PACKED');
      return;
    }

    final controllers = {for (final it in serialItems) it.id: TextEditingController(text: it.deviceSerialOrImei ?? '')};
    final result = await showDialog<Map<String, String>?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isHi ? 'IMEI / सीरियल नंबर (वैकल्पिक)' : 'Device IMEI / Serial Number (Optional)',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isHi
                    ? 'इलेक्ट्रॉनिक / मोबाइल सामान की सुरक्षा के लिए पैकिंग से पहले सीरियल / IMEI लिखें (या छोड़ दें):'
                    : 'Optionally record the box IMEI / Serial number for warranty & dispute protection:',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 10),
              for (final it in serialItems) ...[
                Text(isHi ? it.nameHi : it.nameEn, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                const SizedBox(height: 4),
                TextField(
                  controller: controllers[it.id],
                  decoration: InputDecoration(
                    hintText: isHi ? 'IMEI / सीरियल नंबर' : 'Enter IMEI / Serial',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(const <String, String>{}),
            child: Text(isHi ? 'बिना नंबर के तैयार करें' : 'Skip & Mark Packed'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700, foregroundColor: Colors.white),
            onPressed: () {
              final map = <String, String>{};
              for (final entry in controllers.entries) {
                final v = entry.value.text.trim();
                if (v.isNotEmpty) map[entry.key] = v;
              }
              Navigator.of(ctx).pop(map);
            },
            child: Text(isHi ? 'सहेजें और पैक करें' : 'Save & Mark Packed'),
          ),
        ],
      ),
    );
    for (final c in controllers.values) {
      c.dispose();
    }
    if (result == null || !mounted) return;
    setState(() {
      _isActing = true;
      _actingOrderIds.add(order.id);
    });
    try {
      final success = await state.handleOrderAction(
        order.id,
        'PACKED',
        itemSerials: result.isNotEmpty ? result : null,
      );
      if (!mounted) return;
      final loc = GBLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(success
              ? (loc.isHindi ? 'ऑर्डर पिकअप हेतु तैयार चिह्नित हो गया' : 'Order marked Ready for Pickup')
              : (loc.isHindi ? 'कार्रवाई विफल रही' : 'Action failed')),
          backgroundColor: success ? GBColors.success : GBColors.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isActing = false;
          _actingOrderIds.remove(order.id);
        });
      }
    }
  }

  Future<void> _handleAction(VendorAppState state, String orderId, String action) async {
    if (_isActing || _actingOrderIds.contains(orderId)) return;
    setState(() {
      _isActing = true;
      _actingOrderIds.add(orderId);
    });
    try {
      final success = await state.handleOrderAction(orderId, action);
      if (!mounted) return;
      final loc = GBLocalizations.of(context);
      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.isHindi ? 'ऑर्डर की स्थिति सफलतापूर्वक अपडेट हो गई' : 'Order status updated successfully'),
            backgroundColor: GBColors.success,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.isHindi ? 'कार्रवाई विफल रही' : 'Action failed'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isActing = false;
          _actingOrderIds.remove(orderId);
        });
      }
    }
  }

  void _showHandoverDialog(VendorAppState state, GBOrder order, bool isHi) {
    final codeCtrl = TextEditingController();
    bool isVerifying = false;
    String? errorText;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Row(
              children: [
                const Icon(Icons.handshake_outlined, color: GBColors.primary),
                const SizedBox(width: 8),
                Text(
                  isHi ? 'रनर को सामान सौंपें' : 'Handover to Runner',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi
                      ? 'रनर द्वारा दिखाए गए 4-अंकीय हैंडओवर कोड को दर्ज करें:'
                      : 'Enter the 4-digit handover code displayed on the Runner\'s phone:',
                  style: const TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: codeCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, letterSpacing: 8),
                  decoration: InputDecoration(
                    hintText: '••••',
                    errorText: errorText,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: isVerifying ? null : () => Navigator.of(ctx).pop(),
                child: Text(isHi ? 'रद्द करें' : 'Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                onPressed: isVerifying
                    ? null
                    : () async {
                        final code = codeCtrl.text.trim();
                        if (code.length != 4) {
                          setDlgState(() => errorText = isHi ? '4 अंकों का कोड दर्ज करें' : 'Enter 4 digits');
                          return;
                        }
                        setDlgState(() {
                          isVerifying = true;
                          errorText = null;
                        });
                        final res = await state.handoffOrder(order.id, code);
                        if (!mounted) return;
                        if (res['success'] == true) {
                          Navigator.of(ctx).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(isHi ? 'हैंडओवर सफल! सामान रनर को सौंपा गया।' : 'Handover successful! Order handed over.'),
                              backgroundColor: GBColors.success,
                            ),
                          );
                        } else {
                          setDlgState(() {
                            isVerifying = false;
                            errorText = res['error'] as String? ?? (isHi ? 'अमान्य कोड' : 'Invalid code');
                          });
                        }
                      },
                child: isVerifying
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : Text(isHi ? 'सत्यापित करें' : 'Verify & Handover'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = VendorStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Native Android back behavior: sub-tabs return to Home (0), Home exits cleanly via system back.
    return PopScope(
      canPop: _navIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_navIndex != 0) {
          setState(() => _navIndex = 0);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: VendorPalette.forestHeader,
          foregroundColor: Colors.white,
          flexibleSpace: const VendorRuralHeaderBackdrop(),
          titleSpacing: 14,
          title: Row(
            children: [
              const VendorShopEmblem(size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.myStore?.shopName ?? (isHi ? 'गाँव दुकान — विक्रेता' : 'Gaon Dukaan Vendor'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: Colors.white),
                    ),
                    Text(
                      '${state.myStore?.village ?? ""}${state.myStore?.block != null && state.myStore!.block.isNotEmpty ? ", ${state.myStore!.block}" : ""}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            // Notification Bell & Store Open/Closed toggle permanently accessible on Orders tab
            if (_navIndex == 0) ...[
              GBNotificationBell(
                unreadCount: state.unreadNotificationCount,
                iconColor: Colors.white,
                onTap: () {
                  showGBNotificationSheet(
                    context,
                    isHindi: isHi,
                    notifications: state.notifications.map((n) {
                      final diff = DateTime.now().difference(n.timestamp);
                      final timeStr = diff.inMinutes < 60
                          ? (isHi ? '${diff.inMinutes} मिनट पहले' : '${diff.inMinutes}m ago')
                          : (isHi ? '${diff.inHours} घंटे पहले' : '${diff.inHours}h ago');
                      return GBNotificationItemData(
                        id: n.id,
                        title: n.title,
                        titleHi: n.titleHi,
                        body: n.body,
                        bodyHi: n.bodyHi,
                        time: timeStr,
                        isRead: n.isRead,
                        type: n.type,
                        referenceType: n.referenceType,
                        referenceId: n.referenceId,
                      );
                    }).toList(),
                    onMarkAllRead: () => state.markAllNotificationsRead(),
                    onTapNotification: (item) => state.markNotificationRead(item.id),
                  );
                },
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: state.isStoreOnline
                          ? const Color(0xFF86EFAC).withValues(alpha: 0.7)
                          : const Color(0xFFFCA5A5).withValues(alpha: 0.7),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        state.isStoreOnline ? (isHi ? 'खुली' : 'Open') : (isHi ? 'बंद' : 'Closed'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: state.isStoreOnline ? const Color(0xFF86EFAC) : const Color(0xFFFCA5A5),
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox(
                        height: 28,
                        child: Switch(
                          value: state.isStoreOnline,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          activeThumbColor: const Color(0xFF16A34A),
                          activeTrackColor: const Color(0xFF86EFAC),
                          inactiveThumbColor: const Color(0xFFDC2626),
                          inactiveTrackColor: const Color(0xFFFECACA),
                          onChanged: (v) async {
                            final err = await state.toggleStoreOnline();
                            if (err != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(err), backgroundColor: GBColors.error),
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),

        // 4 MAIN TABS: Orders | Inventory | Ledger | Profile
        body: VendorLedgerBackground(
          child: IndexedStack(
            index: _navIndex,
            children: [
              _buildTab1Orders(state, isHi, isDark),
              _buildTab2Inventory(state, isHi, isDark),
              _buildTab3Ledger(state, isHi, isDark),
              _buildTab4ProfileSettings(state, isHi, isDark),
            ],
          ),
        ),

        // BOTTOM NAVIGATION: Orders | Inventory | Ledger | Profile with golden selected accent
        bottomNavigationBar: NavigationBar(
          selectedIndex: _navIndex,
          backgroundColor: VendorPalette.panelBg(context),
          indicatorColor: VendorPalette.goldAccent.withValues(alpha: isDark ? 0.28 : 0.22),
          onDestinationSelected: (idx) => setState(() => _navIndex = idx),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long, color: isDark ? VendorPalette.goldAccent : VendorPalette.forestHeader),
              label: isHi ? 'ऑर्डर' : 'Orders',
            ),
            NavigationDestination(
              icon: const Icon(Icons.inventory_2_outlined),
              selectedIcon: Icon(Icons.inventory_2, color: isDark ? VendorPalette.goldAccent : VendorPalette.forestHeader),
              label: isHi ? 'इन्वेंट्री' : 'Inventory',
            ),
            NavigationDestination(
              icon: const Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: Icon(Icons.account_balance_wallet, color: isDark ? VendorPalette.goldAccent : VendorPalette.forestHeader),
              label: isHi ? 'बहीखाता' : 'Ledger',
            ),
            NavigationDestination(
              icon: const Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person, color: isDark ? VendorPalette.goldAccent : VendorPalette.forestHeader),
              label: isHi ? 'प्रोफ़ाइल' : 'Profile',
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 1: ORDERS (HOME) — Bottom 1 (Left) per PDF Page 2
  // Sub-tabs: New Orders, Preparing, Ready for Pickup
  // Flow: Accept order -> Check items -> Mark as Ready -> Enter Runner 4-digit code to Handover
  // =========================================================================
  Widget _buildTab1Orders(VendorAppState state, bool isHi, bool isDark) {
    final newOrders = state.storeOrders
        .where((o) => o.status == 'PLACED' || o.status == 'CONFIRMED')
        .toList();
    final preparingOrders = state.storeOrders.where((o) => o.status == 'ACCEPTED' || o.status == 'PREPARING').toList();
    final readyOrders = state.storeOrders
        .where((o) => o.status == 'PACKED' || o.status == 'READY_FOR_PICKUP' || o.status == 'RUNNER_ASSIGNED')
        .toList();
    final openReturns = state.vendorReturns;
    final todayEarnings = (state.finances?['today_sales'] as num?)?.toDouble() ?? 0.0;
    final completedOrdersCount = (state.finances?['completed_orders'] as num?)?.toInt() ??
        (state.finances?['total_delivered_orders'] as num?)?.toInt() ??
        0;

    return Column(
      children: [
        VendorDashboardBanner(
          isStoreOnline: state.isStoreOnline,
          isHindi: isHi,
          isVisible: _navIndex == 0,
        ),
        // Today's Shop Snapshot KPI bar (Orders dashboard)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: VendorPalette.mintBg(context),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: VendorPalette.border(context)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHi ? 'आज की शुद्ध कमाई' : 'Today\'s Net Earnings',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: VendorPalette.textSecondary(context)),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '₹${todayEarnings.toStringAsFixed(0)}',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: VendorPalette.primaryAction(context)),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 28, color: VendorPalette.border(context)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHi ? 'पूरे हुए ऑर्डर' : 'Completed Orders',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: VendorPalette.textSecondary(context)),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$completedOrdersCount',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: VendorPalette.textPrimary(context)),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 28, color: VendorPalette.border(context)),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      isHi ? 'दुकान स्थिति' : 'Store Status',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: VendorPalette.textSecondary(context)),
                    ),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: state.isStoreOnline ? VendorPalette.stockAvailableBg : VendorPalette.stockOutBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        state.isStoreOnline ? (isHi ? 'खुली है' : 'Open') : (isHi ? 'बंद है' : 'Closed'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: state.isStoreOnline ? VendorPalette.stockAvailable : VendorPalette.stockOut,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        // Sub-tabs: New, Preparing, Ready, Returns
        Container(
          color: VendorPalette.panelBg(context),
          child: TabBar(
            controller: _ordersTabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelPadding: const EdgeInsets.symmetric(horizontal: 10),
            labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            unselectedLabelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            labelColor: VendorPalette.primaryAction(context),
            unselectedLabelColor: VendorPalette.textSecondary(context),
            indicatorColor: VendorPalette.goldAccent,
            indicatorWeight: 3,
            tabs: [
              Tab(
                text: isHi ? 'नए ऑर्डर (${newOrders.length})' : 'New (${newOrders.length})',
              ),
              Tab(
                text: isHi ? 'पैकिंग (${preparingOrders.length})' : 'Preparing (${preparingOrders.length})',
              ),
              Tab(
                text: isHi ? 'तैयार (${readyOrders.length})' : 'Ready (${readyOrders.length})',
              ),
              Tab(
                text: isHi ? 'रिटर्न/बदलाव (${openReturns.length})' : 'Returns (${openReturns.length})',
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _ordersTabController,
            children: [
              _buildOrderList(newOrders, 'NEW', state, isHi, isDark),
              _buildOrderList(preparingOrders, 'PREPARING', state, isHi, isDark),
              _buildOrderList(readyOrders, 'READY', state, isHi, isDark),
              _buildVendorReturnsList(openReturns, state, isHi),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVendorReturnsList(List<GBReturnRequest> returns, VendorAppState state, bool isHi) {
    if (returns.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => state.fetchVendorReturns(),
        child: ListView(
          children: [
            const SizedBox(height: 80),
            Icon(Icons.assignment_return_outlined, size: 48, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            Center(
              child: Text(
                isHi ? 'कोई रिटर्न या बदलाव अनुरोध नहीं है' : 'No return or exchange requests',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => state.fetchVendorReturns(),
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: returns.length,
        itemBuilder: (ctx, i) {
          final ret = returns[i];
          final canReview = ret.vendorStatus.toUpperCase() == 'PENDING' || ret.status.toUpperCase() == 'REQUESTED';
          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                          '${ret.requestType} • Order #${ret.orderId.length > 8 ? ret.orderId.substring(0, 8) : ret.orderId}',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          ret.status,
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.amber.shade900),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${isHi ? "कारण" : "Reason"}: ${ret.complaintSubtype ?? ret.reason} (x${ret.quantity})${ret.requestedSize != null ? " • Size: ${ret.requestedSize}" : ""}${ret.requestedColour != null ? " • ${ret.requestedColour}" : ""}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  if ((ret.notes ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(ret.notes!, style: const TextStyle(fontSize: 11.5, color: Colors.grey)),
                    ),
                  if (ret.noPickupRequired)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        isHi ? 'रिवर्स पिकअप आवश्यक नहीं (खराब/कम सामान नियम)' : 'No reverse pickup required (perishable/missing policy)',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.teal),
                      ),
                    ),
                  if (ret.responsibility != null && ret.responsibility!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${isHi ? "जिम्मेदारी (Admin)" : "Responsibility"}: ${ret.responsibility}${ret.refundStatus != null ? " • ${ret.refundStatus}" : ""}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.indigo),
                      ),
                    ),
                  if (ret.evidenceUrls.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: ret.evidenceUrls.map((rawUrl) {
                        final resolved = GBProductImage.resolveUrl(rawUrl);
                        if (resolved.isEmpty) return const SizedBox.shrink();
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            resolved,
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                            headers: state.authToken != null
                                ? {'Authorization': 'Bearer ${state.authToken}'}
                                : null,
                            errorBuilder: (_, __, ___) => Container(
                              width: 64,
                              height: 64,
                              color: Colors.grey.shade200,
                              child: const Icon(Icons.broken_image_outlined, size: 22),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                  if (ret.heldVendorAmount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        isHi
                            ? 'रुका पैसा: ₹${ret.heldVendorAmount.toStringAsFixed(0)} (फैसले तक होल्ड — गलती न होने पर रिलीज़ होगा)'
                            : 'Payout Hold: ₹${ret.heldVendorAmount.toStringAsFixed(0)} (held during review; released if not vendor fault)',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.deepOrange),
                      ),
                    ),
                  if (canReview) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isActing
                                ? null
                                : () => _showReturnFlagDialog(state, ret, isHi),
                            child: Text(isHi ? 'शिकायत दर्ज करें (Flag)' : 'Flag Dispute'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                            onPressed: _isActing
                                ? null
                                : () async {
                                    setState(() => _isActing = true);
                                    final res = await state.reviewReturnRequest(returnId: ret.id, decision: 'APPROVE');
                                    if (!mounted) return;
                                    setState(() => _isActing = false);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(res['success'] == true
                                            ? (isHi ? 'रिटर्न मंज़ूर किया गया' : 'Return request approved')
                                            : (res['error']?.toString() ?? 'Failed')),
                                        backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                                      ),
                                    );
                                  },
                            child: Text(isHi ? 'मंज़ूर करें' : 'Approve Return'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showReturnFlagDialog(VendorAppState state, GBReturnRequest ret, bool isHi) {
    final noteCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'एडमिन जाँच के लिए शिकायत लिखें' : 'Flag Return for Admin Review'),
        content: TextField(
          controller: noteCtrl,
          maxLines: 3,
          decoration: InputDecoration(
            hintText: isHi ? 'कारण लिखें (जैसे: सामान उपयोग किया हुआ है / सील टूटी है)' : 'Reason (e.g., seal broken, item used)',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade800, foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _isActing = true);
              final res = await state.reviewReturnRequest(
                returnId: ret.id,
                decision: 'FLAG',
                notes: noteCtrl.text.trim().isNotEmpty ? noteCtrl.text.trim() : null,
              );
              if (!mounted) return;
              setState(() => _isActing = false);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(res['success'] == true
                      ? (isHi ? 'विवाद एडमिन को भेजा गया' : 'Flagged for Admin arbitration')
                      : (res['error']?.toString() ?? 'Failed')),
                  backgroundColor: res['success'] == true ? Colors.orange.shade800 : GBColors.error,
                ),
              );
            },
            child: Text(isHi ? 'भेजें' : 'Submit Flag'),
          ),
        ],
      ),
    );
  }

  String _formatOrderTime(DateTime dt, bool isHi) {
    final l = dt.toLocal();
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    final dd = l.day.toString().padLeft(2, '0');
    final mo = l.month.toString().padLeft(2, '0');
    return '$dd/$mo • $hh:$mm';
  }

  Widget _buildOrderList(List<GBOrder> orders, String type, VendorAppState state, bool isHi, bool isDark) {
    if (orders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.inventory_outlined, size: 48, color: Colors.grey.shade400),
              const SizedBox(height: 12),
              Text(
                isHi ? 'इस सूची में कोई ऑर्डर नहीं है' : 'No orders in this stage',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: orders.length,
      itemBuilder: (ctx, i) {
        final order = orders[i];
        final displayId = order.id.length > 8 ? order.id.substring(0, 8) : order.id;
        final isFoodOrder = (order.foodPrepStatus ?? '').isNotEmpty ||
            order.items.any((it) => (it.category ?? '').toLowerCase() == 'food');
        final isActingThis = _isActing || _actingOrderIds.contains(order.id);
        final isCod = order.paymentMethod.toUpperCase() == 'COD';
        final payStatusUpper = order.paymentStatus.toUpperCase();

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          color: VendorPalette.panelBg(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: VendorPalette.border(context)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('#$displayId', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: isCod ? VendorPalette.stockLowBg : VendorPalette.stockAvailableBg,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              isCod
                                  ? (isHi ? 'COD • $payStatusUpper' : 'COD • $payStatusUpper')
                                  : (isHi ? 'ऑनलाइन • $payStatusUpper' : 'ONLINE • $payStatusUpper'),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: isCod ? VendorPalette.stockLow : VendorPalette.stockAvailable,
                              ),
                            ),
                          ),
                          if ((order.foodPrepStatus ?? '').isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.deepOrange.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '${isHi ? "रसोई" : "Kitchen"}: ${order.foodPrepStatus}',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.deepOrange),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₹${order.totalAmount.toStringAsFixed(0)}',
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: VendorPalette.primaryAction(context)),
                        ),
                        Text(
                          _formatOrderTime(order.placedAt, isHi),
                          style: TextStyle(fontSize: 10.5, color: VendorPalette.textSecondary(context)),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${isHi ? "ग्राहक पता" : "Customer Address"}: ${order.deliveryAddress.isNotEmpty ? order.deliveryAddress : "Gram Panchayat Area"}',
                  style: TextStyle(fontSize: 12, color: VendorPalette.textSecondary(context)),
                ),
                const Divider(height: 18),

                // Order Items Checklist with Product Thumbnails, Variants & Unit Prices
                Text(
                  isHi ? 'सामान की सूची:' : 'Order Items:',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 8),
                ...order.items.map((item) {
                  final rawVariant = (item.selectedVariantLabel ?? '').trim().isNotEmpty
                      ? item.selectedVariantLabel!.trim()
                      : [
                          if ((item.selectedSize ?? '').trim().isNotEmpty) item.selectedSize!.trim(),
                          if ((item.selectedColour ?? '').trim().isNotEmpty) item.selectedColour!.trim(),
                        ].join(' • ');
                  final addonsText = item.selectedAddons.isNotEmpty
                      ? item.selectedAddons.map((a) => (a['name'] ?? '').toString()).where((s) => s.isNotEmpty).join(', ')
                      : '';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        GBProductImage(
                          imageUrl: item.imageUrl,
                          width: 40,
                          height: 40,
                          borderRadius: 8,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.nameHi.isNotEmpty ? (isHi ? item.nameHi : item.nameEn) : item.nameEn,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${item.unit}${rawVariant.isNotEmpty ? " • $rawVariant" : ""} • ₹${item.unitPrice.toStringAsFixed(0)} × ${item.quantity}',
                                style: TextStyle(fontSize: 11.5, color: VendorPalette.textSecondary(context)),
                              ),
                              if (addonsText.isNotEmpty)
                                Text(
                                  '+ $addonsText',
                                  style: const TextStyle(fontSize: 11, color: Colors.deepOrange, fontWeight: FontWeight.w600),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text('₹${item.totalPrice.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 12),

                // Action Buttons per Vendor Workflow with Double-Tap Guard
                if (type == 'NEW') ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: isActingThis ? null : () => _handleAction(state, order.id, 'REJECT'),
                          child: Text(
                            isHi ? 'अस्वीकार' : 'Reject',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: VendorPalette.primaryAction(context), foregroundColor: Colors.white),
                          onPressed: isActingThis ? null : () => _handleAction(state, order.id, 'ACCEPT'),
                          child: Text(
                            isHi ? 'स्वीकार करें' : 'Accept',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (type == 'PREPARING') ...[
                  if (isFoodOrder && order.foodPrepStatus != 'READY_FOR_PICKUP') ...[
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.deepOrange.shade800,
                          side: BorderSide(color: Colors.deepOrange.shade300),
                        ),
                        icon: const Icon(Icons.restaurant_outlined, size: 17),
                        label: Text(isHi ? 'खाना तैयार चिह्नित करें' : 'Mark Kitchen Food Ready'),
                        onPressed: isActingThis
                            ? null
                            : () async {
                                setState(() {
                                  _isActing = true;
                                  _actingOrderIds.add(order.id);
                                });
                                try {
                                  await state.handleOrderAction(
                                    order.id,
                                    'FOOD_READY',
                                    foodPrepStatus: 'READY_FOR_PICKUP',
                                  );
                                } finally {
                                  if (mounted) {
                                    setState(() {
                                      _isActing = false;
                                      _actingOrderIds.remove(order.id);
                                    });
                                  }
                                }
                              },
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: VendorPalette.primaryAction(context), foregroundColor: Colors.white),
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(isHi ? 'पिकअप हेतु तैयार चिह्नित करें' : 'Mark Ready for Pickup'),
                      onPressed: isActingThis ? null : () => _handlePackWithOptionalSerials(state, order, isHi),
                    ),
                  ),
                ] else if (type == 'READY') ...[
                  if ((order.runnerId ?? '').trim().isNotEmpty)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: VendorPalette.primaryAction(context), foregroundColor: Colors.white),
                        icon: const Icon(Icons.handshake_outlined),
                        label: Text(isHi ? 'रनर को हैंडओवर करें' : 'Handover to Runner'),
                        onPressed: isActingThis ? null : () => _showHandoverDialog(state, order, isHi),
                      ),
                    )
                  else
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade400),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.hourglass_top_rounded, size: 17, color: Colors.amber.shade900),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isHi
                                  ? 'डिलीवरी साथी के ऑर्डर लेने का इंतज़ार है (असाइन होने पर हैंडओवर करें)'
                                  : 'Waiting for a delivery Runner to claim this order before handover',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.amber.shade900),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  // =========================================================================
  // TAB 2: INVENTORY — Bottom 2 per PDF Page 2
  // Search bar to find items. List of all store products.
  // Action: Vendor toggles items "In Stock" or "Out of Stock".
  // =========================================================================
  Widget _buildTab2Inventory(VendorAppState state, bool isHi, bool isDark) {
    final baseList = state.myProducts.where((p) {
      if (_inventorySearchQuery.isNotEmpty) {
        final q = _inventorySearchQuery.toLowerCase();
        final matchName = p.nameEn.toLowerCase().contains(q) ||
            p.nameHi.toLowerCase().contains(q) ||
            p.category.toLowerCase().contains(q) ||
            (p.brand ?? '').toLowerCase().contains(q) ||
            (p.skuBarcode ?? '').toLowerCase().contains(q);
        if (!matchName) return false;
      }
      switch (_inventoryFilter) {
        case 'in_stock':
          return p.inStock && p.stockQuantity > 0;
        case 'low_stock':
          return p.inStock && p.stockQuantity > 0 && p.stockQuantity <= 5;
        case 'out_of_stock':
          return !p.inStock || p.stockQuantity <= 0;
        case 'pending':
          return p.isPendingApproval;
        default:
          return true;
      }
    }).toList();

    final filterOptions = <Map<String, String>>[
      {'id': 'all', 'en': 'All (${state.myProducts.length})', 'hi': 'सभी (${state.myProducts.length})'},
      {'id': 'in_stock', 'en': 'In Stock', 'hi': 'स्टॉक में'},
      {'id': 'low_stock', 'en': 'Low Stock', 'hi': 'कम स्टॉक'},
      {'id': 'out_of_stock', 'en': 'Out of Stock', 'hi': 'खत्म'},
      {'id': 'pending', 'en': 'Pending', 'hi': 'समीक्षा में'},
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isHi ? 'दुकान का स्टॉक व सामान' : 'Store Inventory',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                    ),
                    Text(
                      '${baseList.length} ${isHi ? "प्रोडक्ट दिख रहे हैं" : "products shown"}',
                      style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: VendorPalette.primaryAction(context),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                icon: const Icon(Icons.add, size: 18),
                label: Text(isHi ? '+ प्रोडक्ट जोड़ें' : 'Add Product', style: const TextStyle(fontWeight: FontWeight.w800)),
                onPressed: () => showVendorAddProductSheet(context, state),
              ),
            ],
          ),
        ),

        // Search Bar with Voice Search + Barcode Scanner + Camera quick launch
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _inventorySearchCtrl,
            decoration: InputDecoration(
              hintText: isHi ? 'नाम, ब्रांड या बारकोड से खोजें...' : 'Search item, brand, or barcode...',
              prefixIcon: const Icon(Icons.search, color: GBColors.primary),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_inventorySearchQuery.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        setState(() {
                          _inventorySearchCtrl.clear();
                          _inventorySearchQuery = '';
                        });
                      },
                    ),
                  IconButton(
                    tooltip: isHi ? 'बोलकर खोजें' : 'Voice Search',
                    icon: const Icon(Icons.mic_none_rounded, color: GBColors.primary),
                    onPressed: () async {
                      final spoken = await showVendorVoiceSearchSheet(context, isHindi: isHi);
                      if (!mounted || spoken == null) return;
                      setState(() {
                        _inventorySearchCtrl.text = spoken.productQuery;
                        _inventorySearchQuery = spoken.productQuery;
                      });
                    },
                  ),
                  IconButton(
                    tooltip: isHi ? 'बारकोड स्कैन करें' : 'Scan Barcode',
                    icon: const Icon(Icons.qr_code_scanner, color: GBColors.primary),
                    onPressed: () => showVendorAddProductSheet(context, state, openBarcodeOnStart: true),
                  ),
                  IconButton(
                    tooltip: isHi ? 'फोटो से जोड़ें' : 'Add via Photo',
                    icon: const Icon(Icons.camera_alt_outlined, color: GBColors.primary),
                    onPressed: () => showVendorAddProductSheet(context, state, openPhotoOnStart: ImageSource.camera),
                  ),
                ],
              ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            onChanged: (val) => setState(() => _inventorySearchQuery = val.trim()),
          ),
        ),

        // Filter Chips
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: filterOptions.map((opt) {
              final selected = _inventoryFilter == opt['id'];
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(isHi ? opt['hi']! : opt['en']!, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  selected: selected,
                  selectedColor: GBColors.primary.withValues(alpha: 0.16),
                  onSelected: (_) => setState(() => _inventoryFilter = opt['id']!),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 6),
        const Divider(height: 1),

        // Store Products List with Stock Stepper, Edit, Delete & In Stock toggle
        Expanded(
          child: baseList.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.inventory_2_outlined, size: 48, color: Colors.grey.shade400),
                        const SizedBox(height: 10),
                        Text(
                          isHi ? 'कोई प्रोडक्ट नहीं मिला' : 'No matching products found',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                          onPressed: () => showVendorAddProductSheet(
                            context,
                            state,
                            initialSearchQuery: _inventorySearchQuery.isNotEmpty ? _inventorySearchQuery : null,
                          ),
                          icon: const Icon(Icons.add),
                          label: Text(isHi ? 'नया प्रोडक्ट जोड़ें' : 'Add Product'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: baseList.length,
                  itemBuilder: (ctx, i) {
                    final p = baseList[i];
                    final isOutOfStock = !p.inStock || p.stockQuantity <= 0;
                    final lowStock = !isOutOfStock && p.stockQuantity <= 5;
                    final stockStatusLabel = isOutOfStock
                        ? (isHi ? 'स्टॉक खत्म' : 'Out of Stock')
                        : (lowStock ? (isHi ? 'कम स्टॉक' : 'Low Stock') : (isHi ? 'उपलब्ध' : 'Available'));
                    final stockStatusFg = isOutOfStock
                        ? VendorPalette.stockOut
                        : (lowStock ? VendorPalette.stockLow : VendorPalette.stockAvailable);
                    final stockStatusBg = isOutOfStock
                        ? VendorPalette.stockOutBg
                        : (lowStock ? VendorPalette.stockLowBg : VendorPalette.stockAvailableBg);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      color: VendorPalette.panelBg(context),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: VendorPalette.border(context)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                GBProductImage(
                                  imageUrl: (p.thumbnailUrl ?? '').isNotEmpty ? p.thumbnailUrl! : p.imageUrl,
                                  width: 56,
                                  height: 56,
                                  borderRadius: 8,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              isHi ? p.nameHi : p.nameEn,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                                            ),
                                          ),
                                          if (p.isPendingApproval)
                                            Container(
                                              margin: const EdgeInsets.only(left: 6),
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.amber.withValues(alpha: 0.16),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                isHi ? 'समीक्षाधीन' : 'Pending',
                                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.amber.shade900),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Row(
                                        children: [
                                          Text(
                                            '₹${(p.vendorPrice ?? p.price).toStringAsFixed(0)}',
                                            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: VendorPalette.primaryAction(context)),
                                          ),
                                          if (p.mrp != null && p.mrp! > 0) ...[
                                            const SizedBox(width: 6),
                                            Text(
                                              'MRP ₹${p.mrp!.toStringAsFixed(0)}',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.grey,
                                                decoration: TextDecoration.lineThrough,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              '• ${p.unit}${(p.brand ?? '').trim().isNotEmpty ? " • ${p.brand!.trim()}" : ""}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontSize: 12, color: Colors.grey),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 5),
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: stockStatusBg,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Container(
                                                  width: 7,
                                                  height: 7,
                                                  decoration: BoxDecoration(color: stockStatusFg, shape: BoxShape.circle),
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  '$stockStatusLabel (${p.stockQuantity})',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w800,
                                                    color: stockStatusFg,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: p.inStock,
                                  activeThumbColor: GBColors.success,
                                  onChanged: (_) async {
                                    await state.toggleProductStock(p.id);
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            const Divider(height: 1),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                // Quick Stock - / + buttons
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.grey.shade300),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      InkWell(
                                        onTap: () => state.adjustStockDelta(p, -1),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          child: Icon(Icons.remove, size: 16),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 6),
                                        child: Text(
                                          '${p.stockQuantity}',
                                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () => state.adjustStockDelta(p, 1),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          child: Icon(Icons.add, size: 16),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                TextButton.icon(
                                  onPressed: () => showVendorAddProductSheet(context, state, editingProduct: p),
                                  icon: const Icon(Icons.edit_outlined, size: 16),
                                  label: Text(isHi ? 'बदलें' : 'Edit', style: const TextStyle(fontSize: 12)),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (dCtx) => AlertDialog(
                                        title: Text(isHi ? 'प्रोडक्ट हटाएँ?' : 'Delete Product?'),
                                        content: Text(isHi ? '"${p.nameHi}" को दुकान से हटाएँ?' : 'Remove "${p.nameEn}" from inventory?'),
                                        actions: [
                                          TextButton(onPressed: () => Navigator.of(dCtx).pop(false), child: Text(isHi ? 'नहीं' : 'Cancel')),
                                          ElevatedButton(
                                            style: ElevatedButton.styleFrom(backgroundColor: GBColors.error, foregroundColor: Colors.white),
                                            onPressed: () => Navigator.of(dCtx).pop(true),
                                            child: Text(isHi ? 'हटाएँ' : 'Delete'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (ok == true) await state.deleteProduct(p.id);
                                  },
                                  icon: const Icon(Icons.delete_outline, size: 16, color: GBColors.error),
                                  label: Text(isHi ? 'हटाएँ' : 'Delete', style: const TextStyle(fontSize: 12, color: GBColors.error)),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // =========================================================================
  // TAB 3: LEDGER — Authoritative Reconciled Sales, Deductions, Refunds & Payouts
  // =========================================================================
  Widget _buildTab3Ledger(VendorAppState state, bool isHi, bool isDark) {
    final finances = state.finances;
    final todaySales = (finances?['today_sales'] as num?)?.toDouble() ?? 0.0;
    final weeklySales = (finances?['weekly_sales'] as num?)?.toDouble() ?? 0.0;
    final grossSales = (finances?['gross_sales'] as num?)?.toDouble() ?? 0.0;
    final codSales = (finances?['cod_gross_sales'] as num?)?.toDouble() ?? 0.0;
    final onlineSales = (finances?['online_gross_sales'] as num?)?.toDouble() ?? 0.0;
    final completedOrders = (finances?['completed_orders'] as num?)?.toInt() ??
        (finances?['total_delivered_orders'] as num?)?.toInt() ??
        0;
    final onlineDeduction = (finances?['online_processing_deduction'] as num?)?.toDouble() ?? 0.0;
    final onlineGst = (finances?['online_processing_gst'] as num?)?.toDouble() ?? 0.0;
    final totalOnlineDeductions = (finances?['total_online_deductions'] as num?)?.toDouble() ?? (onlineDeduction + onlineGst);
    final refundAdjustments = (finances?['refund_adjustments'] as num?)?.toDouble() ?? 0.0;
    final heldAmount = (finances?['held_amount'] as num?)?.toDouble() ??
        (finances?['held_vendor_amount'] as num?)?.toDouble() ??
        0.0;
    final maturingAmount = (finances?['maturing_amount'] as num?)?.toDouble() ?? 0.0;
    final recoveryPendingAmount = (finances?['recovery_pending_amount'] as num?)?.toDouble() ?? 0.0;
    final adjustmentsNet = (finances?['adjustments_net'] as num?)?.toDouble() ?? 0.0;
    final commissionDeductions = (finances?['commission_deducted'] as num?)?.toDouble() ?? 0.0;
    final totalEligible = (finances?['total_eligible_earnings'] as num?)?.toDouble() ?? 0.0;
    final settledAmount = (finances?['total_paid'] as num?)?.toDouble() ?? 0.0;
    final pendingPayout = (finances?['unpaid_balance'] as num?)?.toDouble() ?? totalEligible;
    final availableForPayout = (finances?['available_for_payout'] as num?)?.toDouble() ??
        (pendingPayout - heldAmount - maturingAmount).clamp(0.0, double.infinity);
    final payoutHistory = (finances?['payout_history'] as List<dynamic>?) ?? [];
    final recentSettlements = (finances?['recent_settlements'] as List<dynamic>?) ?? [];

    return RefreshIndicator(
      onRefresh: () => state.fetchFinances(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isHi ? 'दुकानदार बहीखाता व पेआउट' : 'Shopkeeper Ledger & Payouts',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isHi
                          ? 'बिक्री, ऑनलाइन फीस, रिफंड और बैंक पेआउट का साफ़ हिसाब'
                          : 'Reconciled sales, Razorpay online deductions, refunds & payouts',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: VendorPalette.primaryAction(context),
                  side: BorderSide(color: VendorPalette.primaryAction(context)),
                ),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const VendorSettlementsScreen()),
                ),
                icon: const Icon(Icons.open_in_new, size: 15),
                label: Text(isHi ? 'विवरण देखें' : 'View Details', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Summary Grid: Today, Weekly, Completed Orders
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  title: isHi ? 'आज की कमाई' : 'Today Net',
                  amount: '₹${todaySales.toStringAsFixed(0)}',
                  color: GBColors.primary,
                  icon: Icons.today_outlined,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildMetricTile(
                  title: isHi ? 'सप्ताह की कमाई' : 'Weekly Net',
                  amount: '₹${weeklySales.toStringAsFixed(0)}',
                  color: Colors.indigo,
                  icon: Icons.calendar_view_week_outlined,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildMetricTile(
                  title: isHi ? 'पूरे ऑर्डर' : 'Completed',
                  amount: '$completedOrders',
                  color: Colors.teal,
                  icon: Icons.check_circle_outline,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Commission Deduction Tile (0% rural rate)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.verified_outlined, color: Colors.green, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isHi ? 'प्लेटफ़ॉर्म कमीशन कटौती (0%)' : 'Vendor Commission (0%)',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            Text(
                              isHi ? '0% कमीशन नियम' : '0% Vendor Commission Policy',
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '₹${commissionDeductions.toStringAsFixed(0)}',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green, fontSize: 15),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Reconciled Breakdown Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: VendorPalette.panelBg(context),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: VendorPalette.border(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'बिक्री और कटौती का पूरा हिसाब (COD ₹0 कटौती)' : 'Sales & Deductions Breakdown (₹0 Deduction on COD)',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
                const SizedBox(height: 8),
                _ledgerRow(isHi ? 'कुल सामान बिक्री (Gross Sales):' : 'Gross Sales:', '₹${grossSales.toStringAsFixed(2)}'),
                _ledgerRow(isHi ? 'ऑनलाइन पेमेंट बिक्री:' : 'Online Sales (Razorpay):', '₹${onlineSales.toStringAsFixed(2)}'),
                _ledgerRow(isHi ? 'कैश ऑन डिलीवरी (COD) बिक्री:' : 'Cash on Delivery (COD) Sales:', '₹${codSales.toStringAsFixed(2)}'),
                const Divider(height: 12),
                _ledgerRow(
                  isHi ? 'ऑनलाइन गेटवे फीस (+ 18% GST):' : 'Online Gateway Fee Deductions (+ 18% GST):',
                  '- ₹${totalOnlineDeductions.toStringAsFixed(2)} (₹${onlineDeduction.toStringAsFixed(2)} + ₹${onlineGst.toStringAsFixed(2)})',
                  valueColor: Colors.orange.shade800,
                ),
                _ledgerRow(
                  isHi ? 'रिफंड कटौती:' : 'Refund Adjustments:',
                  '- ₹${refundAdjustments.toStringAsFixed(2)}',
                  valueColor: refundAdjustments > 0 ? Colors.red.shade700 : null,
                ),
                if (recoveryPendingAmount > 0)
                  _ledgerRow(
                    isHi ? 'बाकी रिफंड समायोजन:' : 'Recovery Offset Due:',
                    '₹${recoveryPendingAmount.toStringAsFixed(2)}',
                    valueColor: Colors.orange.shade800,
                  ),
                if (adjustmentsNet != 0)
                  _ledgerRow(
                    isHi ? 'अन्य बहीखाता समायोजन:' : 'Ledger Adjustments:',
                    '${adjustmentsNet >= 0 ? "+" : ""}₹${adjustmentsNet.toStringAsFixed(2)}',
                    valueColor: adjustmentsNet >= 0 ? VendorPalette.stockAvailable : Colors.red.shade700,
                  ),
                if (maturingAmount > 0)
                  _ledgerRow(
                    isHi ? '48 घंटे में तैयार (Clearing):' : 'Clearing (<48h Maturing):',
                    '₹${maturingAmount.toStringAsFixed(2)}',
                    valueColor: Colors.amber.shade800,
                  ),
                if (heldAmount > 0)
                  _ledgerRow(
                    isHi ? 'रिटर्न / शिकायत जाँच में रुका पैसा:' : 'Held under Open Return/Dispute Review:',
                    '₹${heldAmount.toStringAsFixed(2)}',
                    valueColor: Colors.deepOrange.shade700,
                  ),
                const Divider(height: 12),
                _ledgerRow(isHi ? 'शुद्ध पक्की कमाई:' : 'Net Eligible Earnings:', '₹${totalEligible.toStringAsFixed(2)}', bold: true),
                _ledgerRow(isHi ? 'बैंक में मिला (Settled):' : 'Settled Amount:', '₹${settledAmount.toStringAsFixed(2)}', valueColor: VendorPalette.stockAvailable),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Net Pending Bank Payout Hero (Bank/UPI management lives exclusively under Profile -> KYC & Payouts)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [VendorPalette.forestDeep, VendorPalette.forestMid]),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'बैंक में निकालने लायक पैसा:' : 'Available for Bank Payout:',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  '₹${availableForPayout.toStringAsFixed(2)}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 24),
                ),
                if (heldAmount > 0 || maturingAmount > 0 || pendingPayout != availableForPayout)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      isHi
                          ? 'कुल बकाया: ₹${pendingPayout.toStringAsFixed(2)}${maturingAmount > 0 ? " • 48h में: ₹${maturingAmount.toStringAsFixed(2)}" : ""}${heldAmount > 0 ? " • होल्ड: ₹${heldAmount.toStringAsFixed(2)}" : ""}'
                          : 'Total Pending: ₹${pendingPayout.toStringAsFixed(2)}${maturingAmount > 0 ? " • Clearing: ₹${maturingAmount.toStringAsFixed(2)}" : ""}${heldAmount > 0 ? " • Held: ₹${heldAmount.toStringAsFixed(2)}" : ""}',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          Text(
            isHi ? 'भुगतान इतिहास' : 'Payment History',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),

          if (payoutHistory.isEmpty)
            Card(
              color: VendorPalette.panelBg(context),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  isHi
                      ? 'अभी तक एडमिन द्वारा कोई भुगतान इतिहास दर्ज नहीं किया गया है।'
                      : 'No payment disbursements recorded yet.',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
            )
          else
            ...payoutHistory.map((raw) {
              final h = raw as Map<String, dynamic>;
              final amt = (h['amount'] as num?)?.toDouble() ?? 0.0;
              final date = (h['payment_date'] as String?)?.split('T').first ?? 'Recent';
              final ref = (h['transaction_reference'] as String?) ?? 'UTR';
              final method = (h['payment_method'] as String?) ?? 'UPI';
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                color: VendorPalette.panelBg(context),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: VendorPalette.mintBg(context),
                    child: Icon(Icons.account_balance, color: VendorPalette.primaryAction(context), size: 20),
                  ),
                  title: Text('₹${amt.toStringAsFixed(2)} ($method)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  subtitle: Text('$date • Ref: $ref'),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(6)),
                    child: Text(
                      isHi ? 'सफल पेआउट' : 'SETTLED',
                      style: TextStyle(color: Colors.green.shade800, fontWeight: FontWeight.bold, fontSize: 11),
                    ),
                  ),
                ),
              );
            }),

          const SizedBox(height: 18),
          Text(
            isHi ? 'ऑर्डर-वार कमाई' : 'Order-wise Earnings',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (recentSettlements.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  isHi ? 'डिलीवर किए गए ऑर्डर यहाँ दिखेंगे।' : 'Delivered orders will appear here with per-order settlement status.',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
            )
          else
            ...recentSettlements.take(15).map((raw) {
              final s = raw as Map<String, dynamic>;
              final status = (s['status'] ?? 'Awaiting Admin Payout').toString();
              final settled = status.contains('Settled by Admin');
              final partial = status.contains('Partially Settled');
              final refunded = status.contains('Refunded');
              final isMatured = s['matured'] == true;
              final displayStatus = (!isMatured && status == 'Awaiting Admin Payout')
                  ? (isHi ? '2 दिन (48h) में तैयार' : 'Clearing (<48h)')
                  : status;
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  title: Text(
                    '${s['order_id'] ?? ''} • ${s['net_amount'] ?? s['amount'] ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  subtitle: Text(
                    '${s['customer_payment_status'] ?? s['payment_method'] ?? ''} • ${s['date'] ?? ''}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: refunded
                          ? Colors.red.withValues(alpha: 0.1)
                          : (settled
                              ? Colors.green.withValues(alpha: 0.12)
                              : (partial ? Colors.blue.withValues(alpha: 0.12) : Colors.amber.withValues(alpha: 0.14))),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      displayStatus,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: refunded
                            ? Colors.red.shade800
                            : (settled
                                ? Colors.green.shade800
                                : (partial ? Colors.blue.shade800 : Colors.amber.shade900)),
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _ledgerRow(String label, String value, {Color? valueColor, bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.w800 : FontWeight.w500))),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricTile({
    required String title,
    required String amount,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 6),
          Text(title, style: const TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(amount, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: color)),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 4: PROFILE — Clean Unnumbered 8-Option Navigation
  // =========================================================================
  Widget _buildTab4ProfileSettings(VendorAppState state, bool isHi, bool isDark) {
    final hasPayout = state.hasPayoutConfigured;
    final payoutStatusUpper = state.payoutVerificationStatus.toUpperCase();
    final isPayoutApproved = (state.myStore?.isPayoutVerified ?? false) ||
        payoutStatusUpper == 'VERIFIED' ||
        payoutStatusUpper == 'APPROVED';

    final menuItems = <({
      IconData icon,
      String titleEn,
      String titleHi,
      String subtitle,
      VoidCallback onTap,
    })>[
      (
        icon: Icons.person_outline,
        titleEn: 'My Profile',
        titleHi: 'मेरी प्रोफ़ाइल',
        subtitle: state.currentUser?.name ?? (isHi ? 'नाम और संपर्क जानकारी' : 'Owner name & contact'),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorPersonalProfileScreen())),
      ),
      (
        icon: Icons.storefront_outlined,
        titleEn: 'Store Details',
        titleHi: 'दुकान का विवरण',
        subtitle: '${state.myStore?.shopName ?? ""} • ${state.myStore?.openTime ?? "07:00 AM"} – ${state.myStore?.closeTime ?? "09:00 PM"}',
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorMyStoreScreen())),
      ),
      (
        icon: Icons.verified_user_outlined,
        titleEn: 'KYC & Payouts',
        titleHi: 'केवाईसी और पेआउट',
        subtitle: hasPayout
            ? '${state.payoutSummaryText} • ${isPayoutApproved ? (isHi ? "सत्यापित" : "Verified") : PartnerPayoutMethodSection.formatHonestStatus(state.payoutVerificationStatus, isHindi: isHi)}'
            : (isHi ? 'आधार, GST व बैंक/UPI जोड़ें' : 'Aadhaar, GST & Bank/UPI payout settings'),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorKycPayoutsScreen())),
      ),
      (
        icon: Icons.tune_rounded,
        titleEn: 'App Preferences',
        titleHi: 'ऐप प्राथमिकताएँ',
        subtitle: isHi
            ? 'भाषा (${state.currentLocale == "hi" ? "हिंदी" : "EN"}), थीम व नोटिफिकेशन'
            : 'Language (${state.currentLocale == "hi" ? "HI" : "EN"}), Appearance & Notifications',
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorAppPreferencesScreen())),
      ),
      (
        icon: Icons.headset_mic_outlined,
        titleEn: 'Help & Support',
        titleHi: 'मदद और सहायता',
        subtitle: 'contact@apnagaonbazaar.in',
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorSupportScreen())),
      ),
      (
        icon: Icons.policy_outlined,
        titleEn: 'Legal & Policies',
        titleHi: 'नियम एवं नीतियाँ',
        subtitle: isHi ? 'प्राइवेसी पॉलिसी और विक्रेता शर्तें' : 'Privacy Policy & Seller Terms',
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorLegalPoliciesScreen())),
      ),
      (
        icon: Icons.manage_accounts_outlined,
        titleEn: 'Account Settings',
        titleHi: 'खाता सेटिंग्स',
        subtitle: isHi ? 'सुरक्षा, मोबाइल नंबर, लॉगआउट व डिलीट' : 'Security, phone info, Logout & Delete',
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorAccountSettingsScreen())),
      ),
      (
        icon: Icons.info_outline,
        titleEn: 'About Application',
        titleHi: 'ऐप के बारे में',
        subtitle: 'Gaon Dukaan v${state.appVersion} • contact@apnagaonbazaar.in',
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorAboutScreen())),
      ),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Store & Owner Header with Gaon Dukaan Rural Emblem
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: VendorPalette.panelBg(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: VendorPalette.border(context)),
          ),
          child: Row(
            children: [
              if ((state.myStore?.bannerUrl ?? '').isNotEmpty)
                GBProductImage(imageUrl: state.myStore!.bannerUrl!, width: 56, height: 56, borderRadius: 28)
              else
                const VendorShopEmblem(size: 56),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.myStore?.shopName ?? (isHi ? 'गाँव दुकान स्टोर' : 'Gaon Dukaan Store'),
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      state.currentUser?.name ?? state.myStore?.ownerName ?? (isHi ? 'दुकानदार' : 'Shopkeeper'),
                      style: TextStyle(color: VendorPalette.textSecondary(context), fontSize: 13),
                    ),
                    Text(
                      state.currentUser?.phone ?? '',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: state.isStoreApproved ? VendorPalette.stockAvailableBg : VendorPalette.stockLowBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: state.isStoreApproved ? VendorPalette.stockAvailable : VendorPalette.stockLow,
                  ),
                ),
                child: Text(
                  state.isStoreApproved
                      ? (isHi ? 'मंज़ूर (Approved)' : 'Approved')
                      : (isHi ? 'जाँच बाकी' : 'Pending Review'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: state.isStoreApproved ? VendorPalette.stockAvailable : VendorPalette.stockLow,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          color: VendorPalette.panelBg(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: VendorPalette.border(context)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < menuItems.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: VendorPalette.mintBg(context),
                    child: Icon(menuItems[i].icon, color: VendorPalette.primaryAction(context), size: 20),
                  ),
                  title: Text(
                    isHi ? menuItems[i].titleHi : menuItems[i].titleEn,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  subtitle: Text(
                    menuItems[i].subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: VendorPalette.textSecondary(context)),
                  ),
                  trailing: Icon(Icons.chevron_right, color: VendorPalette.textSecondary(context)),
                  onTap: menuItems[i].onTap,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}
