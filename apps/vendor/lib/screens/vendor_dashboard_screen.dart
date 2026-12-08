import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/vendor_state.dart';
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

  // Sub-tabs for Tab 1: Orders (Home)
  late TabController _ordersTabController;

  // Tab 2: Inventory Search & Filters
  final _inventorySearchCtrl = TextEditingController();
  String _inventorySearchQuery = '';
  String _inventoryFilter = 'all';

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
      state.fetchNotifications();
    });
  }

  @override
  void dispose() {
    _ordersTabController.dispose();
    _inventorySearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _handlePackWithOptionalSerials(VendorAppState state, GBOrder order, bool isHi) async {
    const serialCats = {
      'mobiles',
      'laptops',
      'electronics',
      'appliances',
      'home_appliances',
      'homeappliances',
      'electrical',
    };
    final serialItems = order.items
        .where((it) => serialCats.contains((it.category ?? '').trim().toLowerCase()))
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
    setState(() => _isActing = true);
    final success = await state.handleOrderAction(
      order.id,
      'PACKED',
      itemSerials: result.isNotEmpty ? result : null,
    );
    if (!mounted) return;
    setState(() => _isActing = false);
    final loc = GBLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(success
            ? (loc.isHindi ? 'ऑर्डर पिकअप हेतु तैयार चिह्नित हो गया' : 'Order marked Ready for Pickup')
            : (loc.isHindi ? 'कार्रवाई विफल रही' : 'Action failed')),
        backgroundColor: success ? GBColors.success : GBColors.error,
      ),
    );
  }

  Future<void> _handleAction(VendorAppState state, String orderId, String action) async {
    setState(() => _isActing = true);
    final success = await state.handleOrderAction(orderId, action);
    if (!mounted) return;
    setState(() => _isActing = false);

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

  void _showBankUpdateModal(VendorAppState state, bool isHi) {
    final otpCtrl = TextEditingController();
    final holderCtrl = TextEditingController(text: state.currentUser?.name ?? state.myStore?.ownerName ?? '');
    final acctCtrl = TextEditingController();
    final ifscCtrl = TextEditingController();
    int modalStep = 1; // 1: OTP gate, 2: Bank details + Penny drop, 3: Success with 48h cooldown
    bool isLoading = false;
    String? errorMsg;
    String? cooldownMessage;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isHi ? 'बैंक विवरण अपडेट' : 'Update Bank Details',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(ctx).pop()),
                  ],
                ),
                const Divider(),
                if (errorMsg != null) ...[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(8)),
                    child: Text(errorMsg!, style: TextStyle(color: Colors.red.shade900, fontSize: 12)),
                  ),
                  const SizedBox(height: 10),
                ],

                if (modalStep == 1) ...[
                  Text(
                    isHi ? 'सुरक्षा हेतु पंजीकृत मोबाइल पर भेजे गए 6-अंकीय ओटीपी को दर्ज करें:' : 'Send and enter the 6-digit OTP on your registered mobile:',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.sms_outlined, size: 18),
                      label: Text(isHi ? 'एसएमएस ओटीपी भेजें' : 'Send Security OTP'),
                      onPressed: isLoading || (state.currentUser?.phone ?? '').trim().isEmpty
                          ? null
                          : () async {
                              setModalState(() {
                                isLoading = true;
                                errorMsg = null;
                              });
                              final res = await state.apiClient.sendOtp(
                                phone: state.currentUser!.phone.trim(),
                                role: 'vendor',
                              );
                              if (!mounted) return;
                              setModalState(() {
                                isLoading = false;
                                if (!res.isSuccess) {
                                  errorMsg = res.errorMessage ?? (isHi ? 'ओटीपी भेजने में विफल' : 'Failed to send OTP');
                                }
                              });
                            },
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: otpCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: InputDecoration(
                      labelText: isHi ? 'सुरक्षा ओटीपी' : 'Security OTP',
                      hintText: '------',
                      prefixIcon: const Icon(Icons.lock_clock_outlined),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                      onPressed: () {
                        final enteredOtp = otpCtrl.text.trim();
                        if (enteredOtp.length != 6 || !RegExp(r'^\d{6}$').hasMatch(enteredOtp)) {
                          setModalState(() => errorMsg = isHi ? 'मान्य 6-अंकीय ओटीपी दर्ज करें' : 'Enter valid 6-digit OTP');
                          return;
                        }
                        setModalState(() {
                          errorMsg = null;
                          modalStep = 2;
                        });
                      },
                      child: Text(isHi ? 'ओटीपी सत्यापित करें' : 'Verify OTP & Proceed'),
                    ),
                  ),
                ] else if (modalStep == 2) ...[
                  TextField(
                    controller: holderCtrl,
                    decoration: InputDecoration(
                      labelText: isHi ? 'खाताधारक का नाम' : 'Account Holder Name',
                      prefixIcon: const Icon(Icons.person_outline),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: acctCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: isHi ? 'नया बैंक खाता संख्या' : 'New Bank Account Number',
                      prefixIcon: const Icon(Icons.account_balance_outlined),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ifscCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'IFSC Code',
                      hintText: 'e.g. SBIN0001234',
                      prefixIcon: const Icon(Icons.domain_outlined),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                      onPressed: isLoading
                          ? null
                          : () async {
                              final acct = acctCtrl.text.trim();
                              final ifsc = ifscCtrl.text.trim().toUpperCase();
                              if (acct.length < 9) {
                                setModalState(() => errorMsg = isHi ? 'गलत बैंक खाता नंबर' : 'Invalid account number');
                                return;
                              }
                              if (ifsc.length != 11) {
                                setModalState(() => errorMsg = isHi ? 'गलत IFSC कोड' : 'Invalid IFSC code');
                                return;
                              }
                              setModalState(() {
                                isLoading = true;
                                errorMsg = null;
                              });

                              // Update bank details (pending Admin verification + 48h cooldown)
                              final updateRes = await state.updateBankDetails(
                                accountHolderName: holderCtrl.text.trim(),
                                accountNumber: acct,
                                ifscCode: ifsc,
                                otp: otpCtrl.text.trim(),
                              );
                              if (!mounted) return;
                              setModalState(() => isLoading = false);
                              if (updateRes['success'] == true) {
                                setModalState(() {
                                  cooldownMessage = updateRes['message'] as String? ??
                                      'Bank details updated. 48-hour security cooldown active before payouts resume.';
                                  modalStep = 3;
                                });
                              } else {
                                setModalState(() => errorMsg = updateRes['error'] as String?);
                              }
                            },
                      child: isLoading
                          ? const CircularProgressIndicator(color: Colors.white)
                          : Text(isHi
                              ? 'बैंक खाता सेव करें (जाँच बाकी)'
                              : 'Save Bank Details (Pending Verification)'),
                    ),
                  ),
                ] else if (modalStep == 3) ...[
                  const Icon(Icons.security_update_good, color: GBColors.primary, size: 48),
                  const SizedBox(height: 10),
                  Text(
                    isHi ? 'सुरक्षा के लिए 48 घंटे की रोक चालू है' : '48-Hour Security Cooldown Active',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    cooldownMessage ?? (isHi ? 'बैंक खाता सेव हो गया है। सुरक्षा के लिए 48 घंटे बाद पैसे निकल सकेंगे।' : 'Updated. 48hr cooldown applied.'),
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(isHi ? 'ठीक है' : 'Done'),
                    ),
                  ),
                ],
              ],
            ),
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
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                state.myStore?.shopName ?? (isHi ? 'गाँव दुकान — विक्रेता' : 'Gaon Dukaan Vendor'),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              Text(
                '${state.myStore?.village ?? ""}${state.myStore?.block != null ? ", ${state.myStore!.block}" : ""}',
                style: TextStyle(fontSize: 11, color: isDark ? Colors.white60 : Colors.black54),
              ),
            ],
          ),
          actions: [
            // Notification Bell & Store Open/Closed toggle visible ONLY on Home/Orders tab
            if (_navIndex == 0) ...[
              GBNotificationBell(
                unreadCount: state.unreadNotificationCount,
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
                child: Row(
                  children: [
                    Text(
                      state.isStoreOnline ? (isHi ? 'दुकान खुली' : 'Open') : (isHi ? 'दुकान बंद' : 'Closed'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: state.isStoreOnline ? GBColors.success : GBColors.error,
                      ),
                    ),
                    Switch(
                      value: state.isStoreOnline,
                      activeThumbColor: GBColors.success,
                      onChanged: (v) async {
                        final err = await state.toggleStoreOnline();
                        if (err != null && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(err), backgroundColor: GBColors.error),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),

        // EXACTLY 4 TABS AS SPECIFIED IN PDF PAGE 2
        body: IndexedStack(
          index: _navIndex,
          children: [
            _buildTab1Orders(state, isHi, isDark),
            _buildTab2Inventory(state, isHi, isDark),
            _buildTab3Ledger(state, isHi, isDark),
            _buildTab4ProfileSettings(state, isHi, isDark),
          ],
        ),

        // EXACTLY 4 BOTTOM NAVIGATION TABS AS SPECIFIED IN PDF PAGE 2
        bottomNavigationBar: NavigationBar(
          selectedIndex: _navIndex,
          onDestinationSelected: (idx) => setState(() => _navIndex = idx),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.receipt_long_outlined),
              selectedIcon: const Icon(Icons.receipt_long),
              label: isHi ? 'ऑर्डर' : 'Orders',
            ),
            NavigationDestination(
              icon: const Icon(Icons.inventory_2_outlined),
              selectedIcon: const Icon(Icons.inventory_2),
              label: isHi ? 'इन्वेंट्री' : 'Inventory',
            ),
            NavigationDestination(
              icon: const Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: const Icon(Icons.account_balance_wallet),
              label: isHi ? 'बहीखाता' : 'Ledger',
            ),
            NavigationDestination(
              icon: const Icon(Icons.person_outline),
              selectedIcon: const Icon(Icons.person),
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

    return Column(
      children: [
        // Sub-tabs: New Orders, Preparing, Ready for Pickup, Returns
        Container(
          color: Theme.of(context).cardColor,
          child: TabBar(
            controller: _ordersTabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: GBColors.primary,
            unselectedLabelColor: Colors.grey,
            indicatorColor: GBColors.primary,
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
      padding: const EdgeInsets.all(16),
      itemCount: orders.length,
      itemBuilder: (ctx, i) {
        final order = orders[i];
        final displayId = order.id.length > 8 ? order.id.substring(0, 8) : order.id;
        final isFoodOrder = (order.foodPrepStatus ?? '').isNotEmpty ||
            order.items.any((it) => (it.category ?? '').toLowerCase() == 'food');

        return Card(
          margin: const EdgeInsets.only(bottom: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('#$displayId', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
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
                    Text(
                      '₹${order.totalAmount.toStringAsFixed(0)}',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: GBColors.primary),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${isHi ? "ग्राहक पता" : "Customer Address"}: ${order.deliveryAddress.isNotEmpty ? order.deliveryAddress : "Gram Panchayat Area"}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const Divider(height: 20),

                // Order Items Checklist
                Text(
                  isHi ? 'सामान की सूची:' : 'Order Items:',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 6),
                ...order.items.map((item) {
                      final varText = (item.selectedVariantLabel ?? '').isNotEmpty
                          ? ' [${item.selectedVariantLabel}]'
                          : '';
                      final addonsText = item.selectedAddons.isNotEmpty
                          ? ' + ${item.selectedAddons.map((a) => (a['name'] ?? '').toString()).where((s) => s.isNotEmpty).join(", ")}'
                          : '';
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '• ${item.nameHi.isNotEmpty ? (isHi ? item.nameHi : item.nameEn) : item.nameEn}$varText$addonsText x${item.quantity}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text('₹${item.totalPrice.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          ],
                        ),
                      );
                    }),
                const SizedBox(height: 16),

                // Action Buttons per PDF Flow:
                // Accept order -> Check items -> Mark as Ready -> Enter Runner's 4-digit code to Handover
                if (type == 'NEW') ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _isActing ? null : () => _handleAction(state, order.id, 'REJECT'),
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
                          style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                          onPressed: _isActing ? null : () => _handleAction(state, order.id, 'ACCEPT'),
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
                        onPressed: _isActing
                            ? null
                            : () async {
                                setState(() => _isActing = true);
                                await state.handleOrderAction(
                                  order.id,
                                  'FOOD_READY',
                                  foodPrepStatus: 'READY_FOR_PICKUP',
                                );
                                if (mounted) setState(() => _isActing = false);
                              },
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700),
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(isHi ? 'पिकअप हेतु तैयार चिह्नित करें' : 'Mark Ready for Pickup'),
                      onPressed: _isActing ? null : () => _handlePackWithOptionalSerials(state, order, isHi),
                    ),
                  ),
                ] else if (type == 'READY') ...[
                  if ((order.runnerId ?? '').trim().isNotEmpty)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: GBColors.primaryDark),
                        icon: const Icon(Icons.handshake_outlined),
                        label: Text(isHi ? 'रनर को हैंडओवर करें' : 'Handover to Runner'),
                        onPressed: () => _showHandoverDialog(state, order, isHi),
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
                  backgroundColor: GBColors.primary,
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
                    final lowStock = p.inStock && p.stockQuantity > 0 && p.stockQuantity <= 5;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                                            '₹${p.price.toStringAsFixed(0)}',
                                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: GBColors.primary),
                                          ),
                                          if (p.mrp != null && p.mrp! > p.price) ...[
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
                                          Text('• ${p.unit}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${isHi ? "स्टॉक" : "Stock"}: ${p.stockQuantity}${lowStock ? (isHi ? " (कम स्टॉक)" : " (Low)") : ""}',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: lowStock ? Colors.orange.shade800 : Colors.grey.shade700,
                                        ),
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
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const VendorSettlementsScreen()),
                ),
                icon: const Icon(Icons.open_in_new, size: 15),
                label: Text(isHi ? 'पूरा हिसाब' : 'Full View', style: const TextStyle(fontSize: 11.5)),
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
                              isHi ? '0% कमीशन नियम • ग्राहक चार्ज ₹3/ऑर्डर' : '0% Vendor Commission • ₹3 Customer Platform Fee',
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
              color: isDark ? GBColors.cardDark : Colors.amber.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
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
                if (heldAmount > 0)
                  _ledgerRow(
                    isHi ? 'रिटर्न / शिकायत जाँच में रुका पैसा:' : 'Held under Open Return/Dispute Review:',
                    '₹${heldAmount.toStringAsFixed(2)}',
                    valueColor: Colors.deepOrange.shade700,
                  ),
                const Divider(height: 12),
                _ledgerRow(isHi ? 'शुद्ध पक्की कमाई:' : 'Net Eligible Earnings:', '₹${totalEligible.toStringAsFixed(2)}', bold: true),
                _ledgerRow(isHi ? 'बैंक में मिला (Settled):' : 'Settled Amount:', '₹${settledAmount.toStringAsFixed(2)}', valueColor: Colors.green.shade800),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Net Pending Bank Payout Hero
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)]),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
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
                      if (heldAmount > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            isHi
                                ? 'कुल बकाया: ₹${pendingPayout.toStringAsFixed(0)} • होल्ड: ₹${heldAmount.toStringAsFixed(0)}'
                                : 'Total Pending: ₹${pendingPayout.toStringAsFixed(0)} • Held: ₹${heldAmount.toStringAsFixed(0)}',
                            style: const TextStyle(color: Colors.amberAccent, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: GBColors.primary),
                  onPressed: () => _showBankUpdateModal(state, isHi),
                  child: Text(isHi ? 'बैंक खाता बदलें' : 'Bank OTP'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          Text(
            isHi ? 'बैंक में भेजे गए पेआउट' : 'Manual Settlement Transfers',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),

          if (payoutHistory.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  isHi
                      ? 'अभी तक एडमिन द्वारा कोई मैनुअल बैंक पेआउट दर्ज नहीं किया गया है।'
                      : 'No manual admin payouts recorded yet.',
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
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFE8F5E9),
                    child: Icon(Icons.account_balance, color: GBColors.primary, size: 20),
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
            isHi ? 'ऑर्डर-वार हिसाब-किताब' : 'Per-Order Settlement Status',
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
  // TAB 4: PROFILE & SETTINGS — 13 Clean Organized Sections
  // (Logout & Delete live inside Account Settings; contact@apnagaonbazaar.in everywhere)
  // =========================================================================
  Widget _buildTab4ProfileSettings(VendorAppState state, bool isHi, bool isDark) {
    final hasPayout = state.hasPayoutConfigured;
    final payoutStatusUpper = state.payoutVerificationStatus.toUpperCase();
    final isPayoutApproved = (state.myStore?.isPayoutVerified ?? false) ||
        payoutStatusUpper == 'VERIFIED' ||
        payoutStatusUpper == 'APPROVED';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Store & Owner Header
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                if ((state.myStore?.bannerUrl ?? '').isNotEmpty)
                  GBProductImage(imageUrl: state.myStore!.bannerUrl!, width: 56, height: 56, borderRadius: 28)
                else
                  const CircleAvatar(
                    radius: 28,
                    backgroundColor: GBColors.primary,
                    child: Icon(Icons.storefront, color: Colors.white, size: 30),
                  ),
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
                        style: const TextStyle(color: Colors.grey, fontSize: 13),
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
                    color: state.isStoreApproved ? Colors.green.shade50 : Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: state.isStoreApproved ? Colors.green : Colors.amber.shade700,
                    ),
                  ),
                  child: Text(
                    state.isStoreApproved
                        ? (isHi ? 'मंज़ूर (Approved)' : 'Approved')
                        : (isHi ? 'जाँच बाकी' : 'Pending Review'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: state.isStoreApproved ? Colors.green.shade800 : Colors.amber.shade900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 1-3: Profile, Store & Business Group
        _settingsSectionHeader(isHi ? 'मेरी प्रोफ़ाइल और दुकान' : 'Profile & Business'),
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline, color: GBColors.primary),
                title: Text(isHi ? '1. मेरी प्रोफ़ाइल' : '1. My Profile', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(state.currentUser?.name ?? (isHi ? 'नाम और नंबर बदलें' : 'Owner name & contact'), style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorPersonalProfileScreen())),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.store_outlined, color: GBColors.primary),
                title: Text(isHi ? '2. दुकान की जानकारी' : '2. Store Details', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(
                  '${state.myStore?.shopName ?? ""} • ${state.myStore?.village ?? ""}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorMyStoreScreen())),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.schedule_outlined, color: GBColors.primary),
                title: Text(isHi ? '3. दुकान खुलने का समय और नियम' : '3. Business Settings', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(
                  '${state.myStore?.openTime ?? "07:00 AM"} – ${state.myStore?.closeTime ?? "09:00 PM"}${(state.myStore?.temporaryClosed ?? false) ? (isHi ? " • अभी बंद है" : " • Temp Closed") : ""}',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorOperatingHoursScreen())),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 4-6: Verification & Payouts Group
        _settingsSectionHeader(isHi ? 'KYC, बैंक और पेआउट' : 'KYC, Bank & Settlements'),
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.account_balance_outlined, color: GBColors.primary),
                title: Text(isHi ? '4. बैंक और UPI' : '4. Bank & UPI', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(
                  hasPayout
                      ? '${state.payoutSummaryText} • ${isPayoutApproved ? (isHi ? "मंज़ूर" : "Approved") : PartnerPayoutMethodSection.formatHonestStatus(state.payoutVerificationStatus, isHindi: isHi)}'
                      : (isHi ? 'बैंक या UPI जोड़ें' : 'Add Bank Account or UPI ID'),
                  style: TextStyle(fontSize: 12, color: isPayoutApproved ? Colors.green.shade700 : Colors.grey),
                ),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorBankPayoutScreen())),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.verified_user_outlined, color: GBColors.primary),
                title: Text(isHi ? '5. KYC और पहचान जाँच' : '5. KYC & Verification', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(
                  state.isAadhaarVerified && state.isStoreApproved
                      ? (isHi ? 'आधार और दुकान मंज़ूर (Approved)' : 'Aadhaar & Store Approved')
                      : (isHi ? 'आधार, बैंक और वैकल्पिक GST की स्थिति' : 'Aadhaar, Payout & optional GST status'),
                  style: TextStyle(fontSize: 12, color: (state.isAadhaarVerified && state.isStoreApproved) ? Colors.green.shade700 : Colors.grey),
                ),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorBusinessVerificationScreen())),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.payments_outlined, color: GBColors.primary),
                title: Text(isHi ? '6. कमाई और बैंक में पैसे' : '6. Payments & Settlements', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(isHi ? 'बिक्री की कमाई और बैंक ट्रांसफर का हिसाब' : 'Earnings breakdown & transfer history', style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorSettlementsScreen())),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 7-9: App Preferences Group (Modal Language Picker, Appearance, Notifications)
        _settingsSectionHeader(isHi ? 'ऐप और भाषा सेटिंग्स' : 'App Preferences'),
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.notifications_active_outlined, color: GBColors.primary),
                title: Text(isHi ? '7. नोटिफिकेशन सेटिंग्स' : '7. Notification Settings', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(isHi ? 'ऑर्डर, कम स्टॉक व पेआउट अलर्ट' : 'Order alerts, low stock & settlement reminders', style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorNotificationSettingsScreen())),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.language_outlined, color: GBColors.primary),
                title: Text(isHi ? '8. भाषा चुनें' : '8. Language Settings', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(isHi ? 'चुनी गई भाषा: हिंदी (आसान बोलचाल)' : 'Selected: English (Switch to Hindi / English)', style: const TextStyle(fontSize: 12)),
                trailing: Chip(
                  label: Text(isHi ? 'हिंदी' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11)),
                  backgroundColor: GBColors.primary.withValues(alpha: 0.12),
                ),
                onTap: () => showVendorLanguagePopup(context, state),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined, color: GBColors.primary),
                title: Text(isHi ? '9. दिखावट (Appearance)' : '9. Appearance', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(isDark ? (isHi ? 'डार्क मोड' : 'Dark Mode') : (isHi ? 'लाइट मोड' : 'Light Mode'), style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => _showAppearanceDialog(state, isHi),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 10-13: Help, Legal, Account Settings & About
        _settingsSectionHeader(isHi ? 'सहायता, नियम और खाता' : 'Support, Policies & Account'),
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.headset_mic_outlined, color: GBColors.primary),
                title: Text(isHi ? '10. मदद और हेल्पडेस्क' : '10. Help & Support', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: const Text('support@apnagaonbazaar.in', style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorSupportScreen())),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.policy_outlined, color: GBColors.primary),
                title: Text(isHi ? '11. नियम और प्राइवेसी' : '11. Legal & Policies', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(isHi ? 'प्राइवेसी पॉलिसी और नियम-शर्तें' : 'Privacy Policy & Terms of Service', style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  builder: (_) => SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: GBLegalLinksCard(
                        isHindi: isHi,
                        onOpenUrl: (url) async {
                          final uri = Uri.parse(url);
                          if (await canLaunchUrl(uri)) {
                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.manage_accounts_outlined, color: GBColors.primary),
                title: Text(isHi ? '12. खाता सेटिंग्स (Account Settings)' : '12. Account Settings', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text(isHi ? 'लॉगआउट व अकाउंट डिलीट विकल्प' : 'Logout & Delete Vendor Account options', style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorAccountSettingsScreen())),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.info_outline, color: GBColors.primary),
                title: Text(isHi ? '13. ऐप के बारे में (About Application)' : '13. About Application', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: const Text('Gaon Dukaan v1.0.4 • support@apnagaonbazaar.in', style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorAboutScreen())),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _settingsSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        title,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.grey),
      ),
    );
  }

  void _showAppearanceDialog(VendorAppState state, bool isHi) {
    ThemeMode chosen = state.themeMode;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlg) => AlertDialog(
          title: Text(isHi ? 'ऐप थीम चुनें' : 'Choose Appearance', style: const TextStyle(fontWeight: FontWeight.w800)),
          content: RadioGroup<ThemeMode>(
            groupValue: chosen,
            onChanged: (v) {
              if (v != null) setDlg(() => chosen = v);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<ThemeMode>(
                  value: ThemeMode.light,
                  title: Text(isHi ? 'लाइट मोड (साफ़ रोशनी)' : 'Light Mode'),
                  activeColor: GBColors.primary,
                ),
                RadioListTile<ThemeMode>(
                  value: ThemeMode.dark,
                  title: Text(isHi ? 'डार्क मोड' : 'Dark Mode'),
                  activeColor: GBColors.primary,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
            ElevatedButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                state.setTheme(chosen);
              },
              child: Text(isHi ? 'सहेजें' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }
}
