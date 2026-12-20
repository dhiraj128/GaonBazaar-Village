import 'package:geolocator/geolocator.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/runner_state.dart';
import '../theme/runner_theme.dart';
import '../widgets/runner_branding.dart';
import '../widgets/runner_dashboard_banner.dart';
import '../widgets/runner_route_map.dart';
import 'runner_account_subpages.dart';
import 'order_chat_screen.dart';

class RunnerDashboardScreen extends StatefulWidget {
  const RunnerDashboardScreen({super.key});

  @override
  State<RunnerDashboardScreen> createState() => _RunnerDashboardScreenState();
}

class _RunnerDashboardScreenState extends State<RunnerDashboardScreen> {
  int _navIndex = 0;
  bool _isActing = false;
  Timer? _gpsTimer;
  Timer? _jobsPollTimer;
  GBOrderTracking? _activeTracking;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final nav = prefs.getInt('gb_r_pdf_nav');
      if (nav != null && nav >= 0 && nav < 4 && mounted) {
        setState(() => _navIndex = nav);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = RunnerStateProvider.of(context);
      state.fetchProfile();
      state.fetchJobs().then((_) => _refreshActiveTracking(state));
      state.fetchRunnerReturns();
      state.fetchFinances();
      state.requestNotificationPermissionIfNeeded();
      state.fetchNotifications();
      _setupGpsTracking(state);
      _jobsPollTimer?.cancel();
      _jobsPollTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        if (!mounted) return;
        state.fetchJobs().then((_) => _refreshActiveTracking(state));
        state.fetchRunnerReturns();
        state.fetchNotifications();
      });
    });
  }

  String _shortOrderCode(String rawId) {
    final clean = rawId.trim();
    final lower = clean.toLowerCase();
    if (lower.startsWith('rev_ord_') && clean.length > 10) {
      return clean.substring(clean.length - 6).toUpperCase();
    }
    if (lower.startsWith('rev-') && clean.length > 8) {
      return clean.substring(clean.length - 6).toUpperCase();
    }
    return (clean.length > 8 ? clean.substring(0, 8) : clean).toUpperCase();
  }

  Future<void> _refreshActiveTracking(RunnerAppState state) async {
    final active = state.activeMission;
    if (active == null) {
      if (_activeTracking != null && mounted) {
        setState(() => _activeTracking = null);
      }
      return;
    }
    try {
      final res = await state.apiClient.getOrderTracking(active.id);
      if (mounted && res.isSuccess && res.data != null) {
        setState(() => _activeTracking = res.data);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _gpsTimer?.cancel();
    _jobsPollTimer?.cancel();
    super.dispose();
  }

  Future<void> _syncRunnerGpsOnce(RunnerAppState state) async {
    if (!state.isOnline && state.activeMission == null) return;
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (serviceEnabled) {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied && state.isOnline) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 5),
            ),
          );
          await state.sendLocationUpdate(
            pos.latitude,
            pos.longitude,
            heading: pos.heading.isFinite ? pos.heading : null,
            speed: pos.speed.isFinite ? pos.speed : null,
            updatedAt: pos.timestamp,
          );
        }
      }
    } catch (_) {}
    await _refreshActiveTracking(state);
  }

  void _setupGpsTracking(RunnerAppState state) {
    _gpsTimer?.cancel();
    _syncRunnerGpsOnce(state);
    _gpsTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      _syncRunnerGpsOnce(state);
    });
  }

  Future<void> _handleAction(
    RunnerAppState state,
    String orderId,
    String action, {
    String? otp,
  }) async {
    setState(() => _isActing = true);
    final res = await state.handleJobAction(orderId, action, deliveryOtp: otp);
    if (!mounted) return;
    setState(() => _isActing = false);

    final isHi = state.isHindi;
    final success = res['success'] == true;

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'कार्रवाई सफल रही: ${res['message'] ?? action}'
                : 'Action successful: ${res['message'] ?? action}',
          ),
          backgroundColor: GBColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? (isHi ? 'कार्रवाई विफल रही' : 'Action failed')),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  void _showDeliveryOtpDialog(RunnerAppState state, GBOrder order, bool isHi) {
    final otpCtrl = TextEditingController();
    final isCod = order.paymentMethod.toUpperCase() == 'COD';
    String collectionMode = 'CASH';
    bool isSubmitting = false;
    String? errorText;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Row(
              children: [
                const Icon(Icons.verified_outlined, color: RunnerPalette.royalBlue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isHi ? 'ग्राहक डिलीवरी OTP' : 'Customer Delivery OTP',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi
                      ? 'डिलीवरी पूरी करने के लिए ग्राहक से 4 अंकों का OTP पूछें और यहाँ लिखें:'
                      : 'Enter 4-digit OTP provided by the customer to finish delivery:',
                  style: const TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: otpCtrl,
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
                if (isCod) ...[
                  const SizedBox(height: 10),
                  Text(
                    isHi ? 'COD भुगतान का तरीका चुनें:' : 'Select COD collection mode:',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: isSubmitting ? null : () => setDlgState(() => collectionMode = 'CASH'),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: collectionMode == 'CASH' ? Colors.red.shade50 : Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: collectionMode == 'CASH' ? Colors.red.shade400 : Colors.grey.shade300,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            collectionMode == 'CASH' ? Icons.radio_button_checked : Icons.radio_button_off,
                            color: collectionMode == 'CASH' ? Colors.red : Colors.grey,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              isHi
                                  ? '₹${order.totalAmount.toStringAsFixed(0)} नकद (Cash) लिया'
                                  : 'Collected ₹${order.totalAmount.toStringAsFixed(0)} Cash (COD)',
                              style: TextStyle(
                                color: collectionMode == 'CASH' ? Colors.red.shade900 : Colors.black87,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: isSubmitting ? null : () => setDlgState(() => collectionMode = 'ADMIN_QR'),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: collectionMode == 'ADMIN_QR' ? Colors.green.shade50 : Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: collectionMode == 'ADMIN_QR' ? GBColors.primary : Colors.grey.shade300,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            collectionMode == 'ADMIN_QR' ? Icons.radio_button_checked : Icons.radio_button_off,
                            color: collectionMode == 'ADMIN_QR' ? GBColors.primary : Colors.grey,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              isHi
                                  ? 'ग्राहक ने Admin QR / UPI से भुगतान किया (₹${order.totalAmount.toStringAsFixed(0)})'
                                  : 'Customer Paid via Admin QR (₹${order.totalAmount.toStringAsFixed(0)})',
                              style: TextStyle(
                                color: collectionMode == 'ADMIN_QR' ? GBColors.primary : Colors.black87,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.of(ctx).pop(),
                child: Text(isHi ? 'रद्द करें' : 'Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: RunnerPalette.royalBlue,
                  foregroundColor: Colors.white,
                ),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final otp = otpCtrl.text.trim();
                        if (otp.length != 4) {
                          setDlgState(() => errorText = isHi ? '4 अंकों का OTP लिखें' : 'Enter 4-digit OTP');
                          return;
                        }
                        setDlgState(() {
                          isSubmitting = true;
                          errorText = null;
                        });
                        final res = await state.handleJobAction(
                          order.id,
                          'DELIVER',
                          deliveryOtp: otp,
                          cashCollected: isCod ? (collectionMode == 'CASH') : null,
                          collectionMode: isCod ? collectionMode : null,
                        );
                        if (!mounted) return;
                        if (res['success'] == true) {
                          Navigator.of(ctx).pop();
                          final payoutAmt = (order.runnerPayout ?? (order.deliveryFee * 0.80)).toStringAsFixed(0);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(isHi ? 'डिलीवरी पूरी हुई! ₹$payoutAmt कमाई जुड़ी।' : 'Delivery successfully finished! ₹$payoutAmt earned.'),
                              backgroundColor: GBColors.success,
                            ),
                          );
                        } else {
                          setDlgState(() {
                            isSubmitting = false;
                            errorText = res['error'] as String? ?? (isHi ? 'गलत OTP' : 'Invalid OTP');
                          });
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : Text(isHi ? 'डिलीवरी पूरी करें' : 'Finish Delivery'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _submitEmergencySosTicket({
    required BuildContext dialogCtx,
    required String subject,
    required String message,
    required String successText,
    required Color snackColor,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final state = RunnerStateProvider.of(context);
    Navigator.of(dialogCtx).pop();
    final res = await state.apiClient.createSupportTicket(
      orderId: state.activeMission?.id,
      category: 'EMERGENCY_SOS',
      subject: subject,
      message: message,
    );
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? successText
              : (res.errorMessage ?? 'Could not report emergency. Please call support.'),
        ),
        backgroundColor: res.isSuccess ? snackColor : Colors.red,
      ),
    );
  }

  void _showEmergencySupportDialog(bool isHi) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.emergency, color: Colors.red),
            const SizedBox(width: 8),
            Text(isHi ? 'आपातकालीन सहायता' : 'Emergency Partner Support'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isHi ? 'किसी भी आपात स्थिति में तत्काल सहायता प्राप्त करें:' : 'Get immediate roadside and delivery assistance:',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 14),
            ListTile(
              leading: const Icon(Icons.build_circle_outlined, color: Colors.orange),
              title: Text(isHi ? 'वाहन खराबी' : 'Bike / Vehicle Breakdown'),
              onTap: () => _submitEmergencySosTicket(
                dialogCtx: ctx,
                subject: 'Runner Vehicle Breakdown',
                message: 'Runner requested urgent assistance for a vehicle breakdown during duty.',
                successText: isHi ? 'वाहन खराबी टिकट दर्ज: सहायता टीम रवाना।' : 'Breakdown ticket created. Help dispatched.',
                snackColor: Colors.orange,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.local_hospital_outlined, color: Colors.red),
              title: Text(isHi ? 'दुर्घटना सहायता' : 'Accident Emergency Support'),
              onTap: () => _submitEmergencySosTicket(
                dialogCtx: ctx,
                subject: 'Runner Accident Emergency',
                message: 'URGENT: Runner reported a road accident / safety emergency during duty.',
                successText: isHi ? 'आपातकालीन अलर्ट सक्रिय: निकटतम टीम से संपर्क।' : 'Emergency alert submitted to support.',
                snackColor: Colors.red,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.mail_outline, color: RunnerPalette.royalBlue),
              title: Text(isHi ? 'पार्टनर सहायता ईमेल (contact@apnagaonbazaar.in)' : 'Email Partner Support (contact@apnagaonbazaar.in)'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final uri = Uri.parse('mailto:contact@apnagaonbazaar.in?subject=GaonMitra%20Runner%20Help');
                if (await canLaunchUrl(uri)) await launchUrl(uri);
              },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'बंद करें' : 'Close')),
        ],
      ),
    );
  }

  void _showExitDialog(bool isHi) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'ऐप से बाहर निकलें?' : 'Exit GaonBazaar Runner?'),
        content: Text(isHi ? 'क्या आप वाकई बाहर निकलना चाहते हैं?' : 'Are you sure you want to exit the application?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              Navigator.of(ctx).pop();
              SystemNavigator.pop();
            },
            child: Text(isHi ? 'बाहर निकलें' : 'Exit'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = RunnerStateProvider.of(context);
    final isHi = state.isHindi;

    // PDF Page 5: History API & Back Navigation enforcement
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_navIndex != 0) {
          setState(() => _navIndex = 0);
        } else {
          _showExitDialog(isHi);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: RunnerPalette.navyDeep,
          foregroundColor: Colors.white,
          elevation: 0,
          flexibleSpace: const RunnerHeaderBackdrop(),
          titleSpacing: 14,
          title: Row(
            children: [
              const RunnerEmblem(size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isHi ? 'गाँव मित्र' : 'Gaon Mitra',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 17,
                      ),
                    ),
                    Text(
                      state.locationDisplayLabel,
                      key: const Key('runner_header_location_text'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFFDBEAFE),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            // Notification Bell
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
          ],
        ),

        // EXACTLY 4 TABS AS SPECIFIED IN PDF PAGES 3 & 4
        body: IndexedStack(
          index: _navIndex,
          children: [
            _buildTab1Missions(state, isHi),
            _buildTab2ActiveRun(state, isHi),
            _buildTab3Ledger(state, isHi),
            _buildTab4ProfileSettings(state, isHi),
          ],
        ),

        // EXACTLY 4 BOTTOM NAVIGATION TABS AS SPECIFIED IN PDF PAGES 3 & 4
        bottomNavigationBar: NavigationBar(
          selectedIndex: _navIndex,
          onDestinationSelected: (idx) => setState(() => _navIndex = idx),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.explore_outlined),
              selectedIcon: const Icon(Icons.explore),
              label: isHi ? 'मिशन' : 'Missions',
            ),
            NavigationDestination(
              icon: const Icon(Icons.local_shipping_outlined),
              selectedIcon: const Icon(Icons.local_shipping),
              label: isHi ? 'सक्रिय डिलीवरी' : 'Active Run',
            ),
            NavigationDestination(
              icon: const Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: const Icon(Icons.account_balance_wallet),
              label: isHi ? 'हिसाब-किताब' : 'Ledger',
            ),
            NavigationDestination(
              icon: const Icon(Icons.person_outline),
              selectedIcon: const Icon(Icons.person),
              label: isHi ? 'प्रोफाइल' : 'Profile',
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 1: MISSIONS (HOME) — Bottom 1 (Left) per PDF Page 3
  // Header: Massive "Duty ON / OFF" Toggle. (Triggers background GPS tracking every 10s)
  // Metrics: Today's Earnings, Cash in Hand (COD).
  // Alerts: Loud ringing order pop-up with "Accept" button showing pickup/drop distances.
  // =========================================================================
  Widget _buildTab1Missions(RunnerAppState state, bool isHi) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final availableJobs = state.availableJobs;
    final finances = state.finances;
    final todayEarnings = (finances?['today_earnings'] as num?)?.toDouble() ?? 0.0;
    final codCashInHand = (finances?['cash_in_hand'] as num?)?.toDouble() ??
        (finances?['cod_collected'] as num?)?.toDouble() ??
        0.0;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([
          state.fetchProfile(),
          state.fetchJobs(),
          state.fetchRunnerReturns(),
          state.fetchFinances(),
        ]);
      },
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          // ONE continuous 4-scene horizontal animated banner directly below header
          RunnerDashboardBanner(
            isOnline: state.isOnline,
            isHindi: isHi,
            isVisible: _navIndex == 0,
            locationLabel: state.locationDisplayLabel,
            hasAuthorizedLocation: state.hasAuthorizedLocation,
            onToggleDuty: () async {
              final err = await state.toggleDutyOnline();
              if (err != null && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(err), backgroundColor: GBColors.error),
                );
              }
            },
            onTapLocation: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const RunnerDeliveryAreaScreen()),
              );
            },
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Incoming delivery alerts strip (if new jobs arrived while online)
                if (state.isOnline && state.newlyArrivedMissionsCount > 0)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: RunnerPalette.royalTint,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: RunnerPalette.royalBlue, width: 1.2),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.notifications_active_rounded, color: RunnerPalette.royalBlue, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isHi
                                ? '${state.newlyArrivedMissionsCount} नया डिलीवरी ऑर्डर उपलब्ध है!'
                                : '${state.newlyArrivedMissionsCount} new delivery mission alert!',
                            style: const TextStyle(
                              color: RunnerPalette.navyDeep,
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Metrics: Today's Earnings & Cash in Hand (COD)
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isDark ? RunnerPalette.darkCard : RunnerPalette.royalTint,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isDark ? RunnerPalette.darkBorder : RunnerPalette.royalTintBorder,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.currency_rupee_rounded,
                              color: isDark ? const Color(0xFF93C5FD) : RunnerPalette.royalBlue,
                              size: 22,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isHi ? 'आज की कमाई' : "Today's Earnings",
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '₹${todayEarnings.toStringAsFixed(0)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 21,
                                color: isDark ? Colors.white : RunnerPalette.navyHeader,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF2B2110) : RunnerPalette.codAmberBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isDark ? const Color(0xFF92400E) : RunnerPalette.codAmberBorder,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.payments_outlined,
                              color: isDark ? const Color(0xFFFCD34D) : RunnerPalette.codAmberText,
                              size: 22,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isHi ? 'पास में कैश' : 'Cash in Hand',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? const Color(0xFFFDE68A) : RunnerPalette.codAmberText,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '₹${codCashInHand.toStringAsFixed(0)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 21,
                                color: isDark ? const Color(0xFFFBBF24) : RunnerPalette.codAmberText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // Available Missions Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        isHi ? 'उपलब्ध डिलीवरी मिशन' : 'Available Delivery Missions',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: isDark ? RunnerPalette.darkSurfaceAlt : RunnerPalette.royalTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${availableJobs.length} ${isHi ? "ऑर्डर" : "Jobs"}',
                        style: TextStyle(
                          color: isDark ? const Color(0xFF93C5FD) : RunnerPalette.royalBlue,
                          fontWeight: FontWeight.w800,
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                if (!state.isOnline)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: isDark ? RunnerPalette.darkCard : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.power_off_rounded, size: 38, color: isDark ? Colors.white54 : RunnerPalette.textSecondary),
                        const SizedBox(height: 8),
                        Text(
                          isHi ? 'ड्यूटी बंद है' : 'You are currently Off Duty',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isHi
                              ? 'डिलीवरी ऑर्डर पाने के लिए ऊपर ड्यूटी चालू करें।'
                              : 'Switch On Duty above to receive nearby delivery alerts.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary),
                        ),
                      ],
                    ),
                  )
                else if (availableJobs.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: isDark ? RunnerPalette.darkCard : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                    ),
                    child: Column(
                      children: [
                        const Icon(Icons.radar_rounded, size: 46, color: RunnerPalette.royalBlue),
                        const SizedBox(height: 10),
                        Text(
                          isHi ? 'आस-पास के ऑर्डर खोजे जा रहे हैं...' : 'Scanning for nearby orders...',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isHi
                              ? 'जैसे ही दुकान ऑर्डर पैक करेगी, आपको नया अलर्ट मिलेगा।'
                              : 'You will get an alert as soon as a nearby store packs an order.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary),
                        ),
                      ],
                    ),
                  )
                else
                  ...availableJobs.map((order) => _buildMissionAlertCard(order, state, isHi)),

                if (state.runnerReturns.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          isHi ? 'रिटर्न पिकअप और एक्सचेंज' : 'Return Pickups & Exchanges',
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF2B2110) : RunnerPalette.codAmberBg,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${state.runnerReturns.length}',
                          style: TextStyle(
                            color: isDark ? const Color(0xFFFCD34D) : RunnerPalette.codAmberText,
                            fontWeight: FontWeight.w800,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...state.runnerReturns.map((ret) => _buildRunnerReturnCard(ret, state, isHi)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRunnerReturnCard(GBReturnRequest ret, RunnerAppState state, bool isHi) {
    final st = ret.status.toUpperCase();
    final isExchange = ret.requestType.toUpperCase() == 'EXCHANGE' || ret.requestType.toUpperCase() == 'REPLACEMENT';
    final needsAccept = st == 'PICKUP_ASSIGNED' && ret.runnerId == null;
    final canCompletePickup = st == 'PICKUP_ASSIGNED' && !ret.noPickupRequired;
    final canStartExchangeOut = isExchange && st == 'PICKED_UP';
    final canCompleteExchangeDelivery = isExchange && st == 'EXCHANGE_OUT_FOR_DELIVERY';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.amber.shade400),
      ),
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
                    '${ret.requestType} • Order #${_shortOrderCode(ret.orderId)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(ret.status, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                  backgroundColor: Colors.amber.shade50,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            if ((ret.storeName ?? '').isNotEmpty)
              Text('${isHi ? "स्टोर" : "Store"}: ${ret.storeName}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              '${isHi ? "कारण" : "Reason"}: ${ret.complaintSubtype ?? ret.reason} (x${ret.quantity})${ret.requestedSize != null ? " • Size: ${ret.requestedSize}" : ""}',
              style: const TextStyle(fontSize: 12, color: Colors.black87),
            ),
            if (ret.runnerCompensationAmount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${isHi ? "रिटर्न / एक्सचेंज शुल्क कमाई" : "Return / Exchange Trip Fee"}: +₹${ret.runnerCompensationAmount.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 11.5, color: GBColors.success, fontWeight: FontWeight.w800),
                ),
              ),
            if (ret.noPickupRequired)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  isHi ? 'पिकअप आवश्यक नहीं (रीडिलीवरी / रिफंड)' : 'No reverse pickup required',
                  style: const TextStyle(fontSize: 11, color: Colors.deepOrange, fontWeight: FontWeight.w700),
                ),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (needsAccept && !ret.noPickupRequired)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: RunnerPalette.royalBlue,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _isActing
                        ? null
                        : () async {
                            setState(() => _isActing = true);
                            final res = await state.performReturnAction(returnId: ret.id, action: 'ACCEPT_PICKUP');
                            if (!mounted) return;
                            setState(() => _isActing = false);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(res['success'] == true
                                    ? (isHi ? 'रिटर्न पिकअप स्वीकार किया गया' : 'Return pickup accepted')
                                    : (res['error']?.toString() ?? 'Action failed')),
                                backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                              ),
                            );
                          },
                    child: Text(isHi ? 'पिकअप स्वीकार करें' : 'Accept Return Pickup'),
                  ),
                if (canCompletePickup && !ret.noPickupRequired)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade800),
                    onPressed: _isActing
                        ? null
                        : () => _showReturnOtpDialog(
                              state: state,
                              returnId: ret.id,
                              action: 'PICKUP_COMPLETE',
                              title: isHi ? 'रिटर्न पिकअप OTP सत्यापित करें' : 'Verify Customer Return Pickup OTP',
                              isHi: isHi,
                            ),
                    child: Text(isHi ? 'रिटर्न पिकअप पूर्ण (OTP)' : 'Complete Pickup (OTP)'),
                  ),
                if (canStartExchangeOut)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo),
                    onPressed: _isActing
                        ? null
                        : () async {
                            setState(() => _isActing = true);
                            await state.performReturnAction(returnId: ret.id, action: 'EXCHANGE_OUT_FOR_DELIVERY');
                            if (mounted) setState(() => _isActing = false);
                          },
                    child: Text(isHi ? 'एक्सचेंज डिलीवरी हेतु निकलें' : 'Start Exchange Delivery'),
                  ),
                if (canCompleteExchangeDelivery)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: GBColors.success),
                    onPressed: _isActing
                        ? null
                        : () => _showReturnOtpDialog(
                              state: state,
                              returnId: ret.id,
                              action: 'EXCHANGE_DELIVERED',
                              title: isHi ? 'एक्सचेंज डिलीवरी OTP सत्यापित करें' : 'Verify Exchange Delivery OTP',
                              isHi: isHi,
                            ),
                    child: Text(isHi ? 'एक्सचेंज डिलीवर करें (OTP)' : 'Complete Exchange (OTP)'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showReturnOtpDialog({
    required RunnerAppState state,
    required String returnId,
    required String action,
    required String title,
    required bool isHi,
  }) {
    final otpCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: otpCtrl,
          keyboardType: TextInputType.number,
          maxLength: 4,
          textAlign: TextAlign.center,
          decoration: InputDecoration(
            hintText: isHi ? '4-अंकीय OTP' : '4-digit OTP',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: RunnerPalette.royalBlue,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final otp = otpCtrl.text.trim();
              if (otp.length != 4) return;
              Navigator.of(ctx).pop();
              setState(() => _isActing = true);
              final res = await state.performReturnAction(returnId: returnId, action: action, otp: otp);
              if (!mounted) return;
              setState(() => _isActing = false);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(res['success'] == true
                      ? (isHi ? 'स्थिति अपडेट हो गई' : 'Updated successfully')
                      : (res['error']?.toString() ?? 'OTP verification failed')),
                  backgroundColor: res['success'] == true ? GBColors.success : GBColors.error,
                ),
              );
            },
            child: Text(isHi ? 'सत्यापित करें' : 'Verify'),
          ),
        ],
      ),
    );
  }

  // Alerts: Loud ringing order pop-up with "Accept" button showing pickup/drop distances (PDF Page 3)
  Widget _buildMissionAlertCard(GBOrder order, RunnerAppState state, bool isHi) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final displayId = _shortOrderCode(order.id);
    final hasMaskedSerial = order.items.any((it) => (it.deviceSerialMasked ?? '').isNotEmpty);
    final isCod = order.paymentMethod.toUpperCase() == 'COD';
    final payout = (order.runnerPayout != null && order.runnerPayout! > 0)
        ? order.runnerPayout!
        : double.parse((order.deliveryFee * 0.80).toStringAsFixed(0));
    final storeName = order.storeName.isNotEmpty
        ? order.storeName
        : (isHi ? 'नज़दीकी दुकान' : 'Local Store');
    final customerAddress = order.deliveryAddress.isNotEmpty
        ? order.deliveryAddress
        : (isHi ? 'ग्राहक का पता' : 'Customer Address');
    final runnerLat = state.currentLatitude;
    final runnerLng = state.currentLongitude;
    final pickupKm = (hasValidCoordinates(runnerLat, runnerLng) &&
            hasValidCoordinates(order.storeLatitude, order.storeLongitude))
        ? calculateHaversineKm(runnerLat!, runnerLng!, order.storeLatitude!, order.storeLongitude!)
        : null;
    final pickupDistance = pickupKm != null
        ? formatDistanceKmLabel(pickupKm, isHindi: isHi)
        : (isHi ? 'GPS प्रतीक्षारत' : 'GPS pending');

    final double? computedDropKm = order.distanceKm ??
        ((hasValidCoordinates(order.storeLatitude, order.storeLongitude) &&
                hasValidCoordinates(order.deliveryLatitude, order.deliveryLongitude))
            ? calculateHaversineKm(
                order.storeLatitude!,
                order.storeLongitude!,
                order.deliveryLatitude!,
                order.deliveryLongitude!,
              )
            : null);
    final dropDistance = computedDropKm != null
        ? formatDistanceKmLabel(computedDropKm, isHindi: isHi)
        : (isHi ? 'उपलब्ध नहीं' : 'N/A');

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: isDark ? RunnerPalette.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? RunnerPalette.royalBlue.withValues(alpha: 0.7) : RunnerPalette.navyHeader.withValues(alpha: 0.35),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: RunnerPalette.navyDeep.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.notifications_active_rounded, color: RunnerPalette.royalBlue, size: 20),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '#$displayId',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark ? RunnerPalette.darkSurfaceAlt : RunnerPalette.royalTint,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark ? RunnerPalette.darkBorder : RunnerPalette.royalTintBorder,
                    ),
                  ),
                  child: Text(
                    isHi ? 'कमाई: ₹${payout.toStringAsFixed(0)}' : 'Earn: ₹${payout.toStringAsFixed(0)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: isDark ? const Color(0xFF93C5FD) : RunnerPalette.navyHeader,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isCod
                        ? (isDark ? const Color(0xFF2B2110) : RunnerPalette.codAmberBg)
                        : (isDark ? const Color(0xFF0F291E) : const Color(0xFFDCFCE7)),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isCod ? RunnerPalette.codAmberBorder : const Color(0xFF16A34A),
                    ),
                  ),
                  child: Text(
                    isCod
                        ? 'COD ₹${order.totalAmount.toStringAsFixed(0)}'
                        : (isHi ? 'ऑनलाइन पेड' : 'Prepaid'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: isCod
                          ? (isDark ? const Color(0xFFFCD34D) : RunnerPalette.codAmberText)
                          : (isDark ? const Color(0xFF86EFAC) : const Color(0xFF166534)),
                    ),
                  ),
                ),
                if ((order.foodPrepStatus ?? '').isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.deepOrange.shade50, borderRadius: BorderRadius.circular(6)),
                    child: Text(
                      '${isHi ? "रसोई" : "Kitchen"}: ${order.foodPrepStatus}${order.estimatedPrepMinutes != null ? " (~${order.estimatedPrepMinutes}m)" : ""}',
                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.deepOrange),
                    ),
                  ),
                if (hasMaskedSerial)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: RunnerPalette.royalTint, borderRadius: BorderRadius.circular(6)),
                    child: Text(
                      isHi ? 'सीरियल-ट्रैक्ड बॉक्स (सील जांचें)' : 'Serial-Tracked Package (Verify Seal)',
                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: RunnerPalette.navyHeader),
                    ),
                  ),
              ],
            ),
            const Divider(height: 16),

            // Pickup & Drop Distances
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.storefront_rounded, color: RunnerPalette.royalBlue, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isHi ? 'पिकअप दूरी' : 'Pickup Distance',
                              style: TextStyle(fontSize: 10.5, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary),
                            ),
                            Text(
                              '$pickupDistance • $storeName',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.location_on_rounded, color: RunnerPalette.navyHeader, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isHi ? 'डिलीवरी दूरी' : 'Delivery Distance',
                              style: TextStyle(fontSize: 10.5, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary),
                            ),
                            Text(
                              '$dropDistance • $customerAddress',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: RunnerPalette.royalBlue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.check_circle_outline_rounded, size: 19),
                label: Text(
                  isHi ? 'मिशन स्वीकार करें' : 'Accept Mission',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                onPressed: _isActing ? null : () => _handleAction(state, order.id, 'ACCEPT'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 2: ACTIVE RUN — Bottom 2 per PDF Page 4
  // Pickup Phase: "Navigate" to Vendor, "Order Picked Up" button + 4-digit Handover Code
  // Drop-off Phase: Customer Landmark details, "Navigate" to customer exact coordinates
  // Completion: Enter 4-digit OTP from customer to finish.
  // =========================================================================
  Widget _buildTab2ActiveRun(RunnerAppState state, bool isHi) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final order = state.activeMission;

    if (order == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.two_wheeler_rounded, size: 58, color: isDark ? Colors.white30 : Colors.grey.shade400),
              const SizedBox(height: 14),
              Text(
                isHi ? 'अभी कोई सक्रिय डिलीवरी नहीं है' : 'No Active Delivery in Progress',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                isHi
                    ? 'डिलीवरी शुरू करने के लिए मिशन टैब से ऑर्डर स्वीकार करें।'
                    : 'Accept an order from the Missions tab to begin active run.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    final isPickupPhase = order.status == 'RUNNER_ASSIGNED' || order.status == 'PACKED';
    final isCod = order.paymentMethod.toUpperCase() == 'COD';
    String computeDynamicHandover() {
      final explicit = (order.handoverCode ?? '').trim();
      if (explicit.length == 4) return explicit;
      final rid = (order.runnerId ?? state.runnerProfile?['id']?.toString() ?? '').trim();
      if (rid.isNotEmpty) {
        var acc = 0;
        for (var idx = 0; idx < rid.length; idx++) {
          acc += rid.codeUnitAt(idx) * (idx + 1);
        }
        return ((acc % 9000) + 1000).toString();
      }
      return order.deliveryOtp.length >= 4 ? order.deliveryOtp.substring(0, 4) : '----';
    }

    final handoverCode = computeDynamicHandover();

    final effectiveGpsStale = state.isGpsStale ||
        (_activeTracking != null && _activeTracking!.gpsStatus.toUpperCase() != 'LIVE');
    final liveRunnerLat = !effectiveGpsStale ? state.currentLatitude : _activeTracking?.runnerLatitude;
    final liveRunnerLng = !effectiveGpsStale ? state.currentLongitude : _activeTracking?.runnerLongitude;

    double? remainingKm = _activeTracking?.remainingDistanceKm;
    if (remainingKm == null) {
      final targetLat = isPickupPhase ? order.storeLatitude : order.deliveryLatitude;
      final targetLng = isPickupPhase ? order.storeLongitude : order.deliveryLongitude;
      if (!effectiveGpsStale &&
          hasValidCoordinates(liveRunnerLat, liveRunnerLng) &&
          hasValidCoordinates(targetLat, targetLng)) {
        remainingKm = calculateHaversineKm(liveRunnerLat!, liveRunnerLng!, targetLat!, targetLng!);
      } else if (!isPickupPhase &&
          order.distanceKm != null &&
          order.distanceKm! > 0) {
        remainingKm = order.distanceKm;
      }
    }
    final etaMins = _activeTracking?.estimatedArrivalMinutes ??
        (remainingKm != null ? (remainingKm / 0.35).ceil().clamp(2, 90) : null);
    final gpsStatus = (_activeTracking?.gpsStatus ??
            (hasValidCoordinates(liveRunnerLat, liveRunnerLng)
                ? (effectiveGpsStale ? 'STALE' : 'LIVE')
                : (state.isGpsStale && hasValidCoordinates(state.currentLatitude, state.currentLongitude)
                    ? 'STALE'
                    : 'UNAVAILABLE')))
        .toUpperCase();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Stage Banner + Direct SOS Button
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? RunnerPalette.darkCard : RunnerPalette.royalTint,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? RunnerPalette.darkBorder : RunnerPalette.royalTintBorder,
            ),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: RunnerPalette.navyHeader,
                child: Icon(
                  isPickupPhase ? Icons.storefront_rounded : Icons.location_on_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPickupPhase
                          ? (isHi ? 'चरण 1: दुकान से पिकअप' : 'Stage 1: Pickup from Store')
                          : (isHi ? 'चरण 2: ग्राहक डिलीवरी' : 'Stage 2: Customer Delivery'),
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        color: isDark ? Colors.white : RunnerPalette.navyDeep,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      isPickupPhase
                          ? (isHi
                              ? 'दुकान पर पहुँचकर 4-अंकीय हैंडओवर कोड बताएं'
                              : 'Reach store and share 4-digit handover PIN')
                          : (order.status == 'PICKED_UP'
                              ? (isHi
                                  ? 'डिलीवरी राइड शुरू करें पर टैप करें'
                                  : 'Tap Start Delivery Ride when leaving the store')
                              : (isHi
                                  ? 'ग्राहक पते पर पहुँचकर 4-अंकीय डिलीवरी पिन दर्ज करें'
                                  : 'Reach customer location and verify 4-digit delivery PIN')),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.red.shade700,
                  backgroundColor: Colors.red.shade50,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.emergency_rounded, size: 17),
                label: const Text('SOS', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11)),
                onPressed: () => _showEmergencySupportDialog(isHi),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Compact horizontal ETA & Distance strip
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: isDark ? RunnerPalette.darkCard : RunnerPalette.cardSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Icon(Icons.schedule_rounded, size: 16, color: RunnerPalette.royalBlue),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        etaMins != null
                            ? (isHi ? 'समय: ~$etaMins मिनट' : 'ETA: ~$etaMins min')
                            : (isHi ? 'समय: प्रतीक्षारत' : 'ETA: Pending'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    const Icon(Icons.route_rounded, size: 16, color: RunnerPalette.navyHeader),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        remainingKm != null
                            ? '${remainingKm.toStringAsFixed(1)} ${isHi ? "किमी शेष" : "km left"}'
                            : (isHi ? 'दूरी: --' : 'Dist: --'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: gpsStatus == 'LIVE'
                      ? Colors.green.shade50
                      : (gpsStatus == 'STALE' ? RunnerPalette.codAmberBg : Colors.grey.shade200),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  gpsStatus == 'LIVE'
                      ? 'GPS Live'
                      : (gpsStatus == 'STALE' ? (isHi ? 'पुराना GPS' : 'GPS Stale') : (isHi ? 'GPS बंद' : 'GPS Off')),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: gpsStatus == 'LIVE'
                        ? Colors.green.shade800
                        : (gpsStatus == 'STALE' ? RunnerPalette.codAmberText : Colors.grey.shade700),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        RunnerRouteOverviewMap(
          order: order,
          runnerLatitude: effectiveGpsStale ? null : liveRunnerLat,
          runnerLongitude: effectiveGpsStale ? null : liveRunnerLng,
          routePoints: _activeTracking?.routePoints ?? const [],
          isHindi: isHi,
          isGpsStale: effectiveGpsStale,
          height: 220,
        ),

        const SizedBox(height: 14),

        if (isPickupPhase) ...[
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isHi ? 'पिकअप स्टोर विवरण' : 'Pickup Store Details',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    order.storeName.isNotEmpty ? order.storeName : (isHi ? 'नज़दीकी दुकान' : 'Local Store'),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                  ),
                  if ((order.storeAddress ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(order.storeAddress!, style: const TextStyle(fontSize: 13)),
                    ),
                  if ((order.foodPrepStatus ?? '').isNotEmpty ||
                      order.items.any((it) => (it.deviceSerialMasked ?? '').isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 6,
                        children: [
                          if ((order.foodPrepStatus ?? '').isNotEmpty)
                            Chip(
                              label: Text(
                                '${isHi ? "रसोई" : "Kitchen"}: ${order.foodPrepStatus}${order.estimatedPrepMinutes != null ? " (~${order.estimatedPrepMinutes}m)" : ""}',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.deepOrange),
                              ),
                              backgroundColor: Colors.deepOrange.shade50,
                              visualDensity: VisualDensity.compact,
                            ),
                          for (final it in order.items.where((i) => (i.deviceSerialMasked ?? '').isNotEmpty))
                            Chip(
                              label: Text('SN: ${it.deviceSerialMasked}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: RunnerPalette.navyHeader)),
                              backgroundColor: RunnerPalette.royalTint,
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ),
                  const Divider(height: 20),

                  // Vendor Handover PIN box
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF2B2110) : RunnerPalette.codAmberBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: RunnerPalette.codAmberBorder),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            isHi ? 'दुकानदार हैंडओवर पिन:' : 'Vendor Handover PIN:',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: isDark ? const Color(0xFFFCD34D) : RunnerPalette.codAmberText,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                        Text(
                          handoverCode,
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 22,
                            color: isDark ? const Color(0xFFFBBF24) : RunnerPalette.codAmberText,
                            letterSpacing: 4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton.icon(
                      key: const Key('btn_navigate_store'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isDark ? const Color(0xFF93C5FD) : RunnerPalette.royalBlue,
                        side: BorderSide(color: isDark ? const Color(0xFF60A5FA) : RunnerPalette.royalBlue),
                      ),
                      icon: const Icon(Icons.navigation_rounded, size: 18),
                      label: Text(
                        isHi ? 'दुकान तक रास्ता देखें' : 'Navigate to Store',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                      onPressed: () => launchExternalGoogleMapsNavigation(
                        context,
                        lat: order.storeLatitude,
                        lng: order.storeLongitude,
                        destinationLabel: order.storeName.isNotEmpty
                            ? order.storeName
                            : (isHi ? 'दुकान' : 'Store'),
                        isHindi: isHi,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('btn_call_store'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? const Color(0xFF93C5FD) : RunnerPalette.navyHeader,
                            side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                          ),
                          icon: const Icon(Icons.phone_in_talk_rounded, size: 18),
                          label: Text(
                            isHi ? 'कॉल' : 'Call',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          onPressed: () async {
                            final phone = (order.storePhone ?? '').trim();
                            if (phone.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(isHi ? 'दुकानदार का नंबर उपलब्ध नहीं' : 'Store phone unavailable')),
                              );
                              return;
                            }
                            final uri = Uri.parse('tel:$phone');
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('btn_chat_store'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? const Color(0xFF93C5FD) : RunnerPalette.navyHeader,
                            side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                          ),
                          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                          label: Text(
                            isHi ? 'चैट' : 'Chat',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => OrderChatScreen(
                                  apiClient: state.apiClient,
                                  orderId: order.id,
                                  currentRole: 'runner',
                                  partnerName: order.storeName.isNotEmpty
                                      ? order.storeName
                                      : (isHi ? 'दुकान' : 'Store'),
                                  partnerPhone: order.storePhone,
                                  isVendorPartner: true,
                                  isHindi: isHi,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      key: const Key('btn_confirm_pickup'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RunnerPalette.royalBlue,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(
                        isHi ? 'पिकअप कन्फर्म करें' : 'Confirm Pickup',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                      onPressed: _isActing ? null : () => _handleAction(state, order.id, 'PICKUP'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ] else ...[
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isHi ? 'ग्राहक डिलीवरी पता' : 'Customer Delivery Address',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: isCod
                              ? (isDark ? const Color(0xFF2B2110) : RunnerPalette.codAmberBg)
                              : (isDark ? const Color(0xFF0F291E) : const Color(0xFFDCFCE7)),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isCod ? RunnerPalette.codAmberBorder : const Color(0xFF16A34A),
                          ),
                        ),
                        child: Text(
                          isCod
                              ? 'COD: ₹${order.totalAmount.toStringAsFixed(0)}'
                              : (isHi ? 'ऑनलाइन पेड' : 'Prepaid'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: isCod
                                ? (isDark ? const Color(0xFFFCD34D) : RunnerPalette.codAmberText)
                                : (isDark ? const Color(0xFF86EFAC) : const Color(0xFF166534)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    order.deliveryAddress.isNotEmpty
                        ? order.deliveryAddress
                        : (isHi ? 'ग्राहक का पता' : 'Customer Address'),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                  ),
                  if ((order.customerName ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${isHi ? "ग्राहक" : "Customer"}: ${order.customerName}',
                        style: TextStyle(fontSize: 12.5, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary),
                      ),
                    ),
                  const Divider(height: 20),

                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isDark ? const Color(0xFF93C5FD) : RunnerPalette.royalBlue,
                        side: BorderSide(color: isDark ? const Color(0xFF60A5FA) : RunnerPalette.royalBlue),
                      ),
                      icon: const Icon(Icons.navigation_rounded),
                      label: Text(
                        isHi ? 'ग्राहक तक रास्ता देखें' : 'Navigate to Customer',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                      onPressed: () => launchExternalGoogleMapsNavigation(
                        context,
                        lat: order.deliveryLatitude,
                        lng: order.deliveryLongitude,
                        destinationLabel: order.customerName?.isNotEmpty == true
                            ? order.customerName!
                            : (isHi ? 'ग्राहक' : 'Customer'),
                        isHindi: isHi,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? const Color(0xFF93C5FD) : RunnerPalette.navyHeader,
                            side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                          ),
                          icon: const Icon(Icons.phone_in_talk_rounded, size: 18),
                          label: Text(
                            isHi ? 'कॉल' : 'Call',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          onPressed: () async {
                            final phone = (order.customerPhone ?? '').trim();
                            if (phone.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(isHi ? 'ग्राहक का नंबर उपलब्ध नहीं' : 'Customer phone unavailable')),
                              );
                              return;
                            }
                            final uri = Uri.parse('tel:$phone');
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? const Color(0xFF93C5FD) : RunnerPalette.navyHeader,
                            side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                          ),
                          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                          label: Text(
                            isHi ? 'चैट' : 'Chat',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => OrderChatScreen(
                                  apiClient: state.apiClient,
                                  orderId: order.id,
                                  currentRole: 'runner',
                                  partnerName: order.customerName ?? (isHi ? 'ग्राहक' : 'Customer'),
                                  partnerPhone: order.customerPhone,
                                  isHindi: isHi,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  if (order.status == 'PICKED_UP')
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.amber.shade800,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.two_wheeler_rounded),
                        label: Text(
                          isHi ? 'डिलीवरी के लिए निकलें' : 'Start Delivery Ride',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                        ),
                        onPressed: _isActing ? null : () => _handleAction(state, order.id, 'OUT_FOR_DELIVERY'),
                      ),
                    )
                  else
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: RunnerPalette.royalBlue,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.verified_rounded),
                        label: Text(
                          isHi ? 'डिलीवरी पूर्ण करें' : 'Complete Delivery',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                        onPressed: () => _showDeliveryOtpDialog(state, order, isHi),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  // =========================================================================
  // TAB 3: LEDGER — Bottom 3 per PDF Page 4
  // Earning breakdown per delivery (80% split), Total Paid vs Unpaid Balance,
  // Authoritative Admin Disbursements, and Separate COD Cash In Hand tracking
  // =========================================================================
  Widget _buildTab3Ledger(RunnerAppState state, bool isHi) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final finances = state.finances;
    final todayEarnings = (finances?['today_earnings'] as num?)?.toDouble() ?? 0.0;
    final weeklyEarnings = (finances?['weekly_earnings'] as num?)?.toDouble() ?? 0.0;
    final totalEligible = (finances?['total_eligible_earnings'] as num?)?.toDouble() ??
        (finances?['total_delivery_earnings'] as num?)?.toDouble() ??
        todayEarnings;
    final baseDeliveryEarnings = (finances?['base_delivery_earnings'] as num?)?.toDouble() ?? totalEligible;
    final compensationEarnings = (finances?['compensation_earnings'] as num?)?.toDouble() ?? 0.0;
    final verifiedIncidents = (finances?['verified_responsibility_incidents'] as num?)?.toInt() ?? 0;
    final heldAmount = (finances?['held_amount'] as num?)?.toDouble() ?? 0.0;
    final totalPaid = (finances?['total_paid'] as num?)?.toDouble() ?? 0.0;
    final maturingAmount = (finances?['maturing_amount'] as num?)?.toDouble() ?? 0.0;
    final unpaidBalance = (finances?['unpaid_balance'] as num?)?.toDouble() ??
        (totalEligible - totalPaid > 0 ? totalEligible - totalPaid : 0.0);
    final availableForPayout = (finances?['available_for_payout'] as num?)?.toDouble() ??
        (unpaidBalance - heldAmount - maturingAmount).clamp(0.0, double.infinity);
    final payoutStatus = (finances?['payout_status'] as String?) ??
        (unpaidBalance == 0.0 && totalPaid > 0.0
            ? 'FULLY_PAID'
            : totalPaid > 0.0
                ? 'PARTIALLY_PAID'
                : 'UNPAID');

    final codCollectedTotal = (finances?['cod_collected_total'] as num?)?.toDouble() ?? 0.0;
    final codRemittedTotal = (finances?['cod_remitted_total'] as num?)?.toDouble() ?? 0.0;
    final cashInHand = (finances?['cash_collected_to_remit'] as num?)?.toDouble() ??
        (finances?['cash_in_hand'] as num?)?.toDouble() ??
        (finances?['cod_collected'] as num?)?.toDouble() ??
        0.0;

    final payoutHistory = (finances?['payout_history'] as List<dynamic>?) ?? [];
    final depositHistory = (finances?['deposit_history'] as List<dynamic>?) ?? [];
    final adjustments = (finances?['adjustments'] as List<dynamic>?) ?? [];
    final trips = state.trips;
    final hubName = (state.runnerProfile?['village'] != null && state.runnerProfile!['village'].toString().trim().isNotEmpty)
        ? '${state.runnerProfile!['village']} Hub'
        : (isHi ? 'नज़दीकी कैश हब' : 'Local Settlement Hub');

    return RefreshIndicator(
      onRefresh: () => state.fetchFinances(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            isHi ? 'हिसाब-किताब और कमाई' : 'Delivery Partner Ledger',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            isHi
                ? 'डिलीवरी कमाई (80% हिस्सा), बैंक पेमेंट और पास में कैश का पूरा हिसाब।'
                : '80% delivery fee share, bank payouts, and COD cash reconciliation.',
            style: TextStyle(fontSize: 12, color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary),
          ),
          const SizedBox(height: 14),

          // Today + Weekly quick earnings cards
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? RunnerPalette.darkCard : RunnerPalette.royalTint,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.royalTintBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHi ? 'आज की कमाई' : 'Today',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '₹${todayEarnings.toStringAsFixed(0)}',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                          color: isDark ? Colors.white : RunnerPalette.navyDeep,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? RunnerPalette.darkCard : RunnerPalette.cardSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHi ? 'इस सप्ताह' : 'This Week',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '₹${weeklyEarnings.toStringAsFixed(0)}',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                          color: isDark ? Colors.white : RunnerPalette.navyDeep,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 1. Delivery Fee Earnings & Admin Payout Hero Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [RunnerPalette.navyDeep, RunnerPalette.royalBlue],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: RunnerPalette.royalBlue.withValues(alpha: 0.28),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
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
                        isHi ? 'कुल डिलीवरी कमाई (80% हिस्सा)' : 'Total Earnings (80% Share)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        isHi ? '0% कटौती' : '0% Deduction',
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '₹${totalEligible.toStringAsFixed(2)}',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 30, color: Colors.white),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${isHi ? "डिलीवरी कमाई" : "Delivery Fees"}: ₹${baseDeliveryEarnings.toStringAsFixed(0)}',
                        style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (compensationEarnings > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.greenAccent.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '+₹${compensationEarnings.toStringAsFixed(0)} ${isHi ? "मुआवजा / रिटर्न" : "Cancel/Return Comp"}',
                          style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                    if (heldAmount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.orangeAccent.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${isHi ? "होल्ड" : "Held"}: ₹${heldAmount.toStringAsFixed(0)}',
                          style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    if (verifiedIncidents > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${isHi ? "सत्यापित मामले" : "Verified Faults"}: $verifiedIncidents',
                          style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(color: Colors.white24, height: 1),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'बैंक में मिला पैसा' : 'Paid to Date',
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
                    Container(width: 1, height: 30, color: Colors.white24),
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
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isHi
                          ? 'कुल पूर्ण डिलीवरी: ${trips.length}'
                          : 'Completed Trips: ${trips.length}',
                      style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        payoutStatus,
                        style: TextStyle(
                          color: payoutStatus == 'FULLY_PAID'
                              ? GBColors.success
                              : payoutStatus == 'PARTIALLY_PAID'
                                  ? Colors.amber.shade900
                                  : const Color(0xFF9F1239),
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 2. COD Cash in Hand & Hub Remittance Card (Separated from Delivery Earnings)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: cashInHand > 0 ? Colors.amber.shade300 : Colors.grey.shade200,
                width: cashInHand > 0 ? 1.5 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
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
                      child: Row(
                        children: [
                          Icon(
                            Icons.wallet,
                            color: cashInHand > 0 ? Colors.amber.shade800 : GBColors.success,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isHi ? 'सीओडी नकद समाधान' : 'COD Cash Reconciliation',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: cashInHand > 0 ? Colors.amber.shade100 : Colors.green.shade100,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        cashInHand > 0 ? (isHi ? 'नकद धारित' : 'HOLDING CASH') : (isHi ? 'निपटान पूर्ण' : 'CLEAR'),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: cashInHand > 0 ? Colors.amber.shade900 : Colors.green.shade900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'ग्राहक से प्राप्त कुल नकद' : 'Total Cash Collected',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${codCollectedTotal.toStringAsFixed(2)}',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'हब में जमा नकद' : 'Remitted to Hub',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${codRemittedTotal.toStringAsFixed(2)}',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: GBColors.success),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            isHi ? 'हाथ में शेष नकद' : 'Cash in Hand (Due)',
                            textAlign: TextAlign.end,
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${cashInHand.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: cashInHand > 0 ? Colors.red.shade700 : GBColors.success,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  isHi
                      ? 'स्थान: $hubName (शाम 7:00 बजे से पहले कैशियर को जमा करवाएं)'
                      : 'Settlement Hub: $hubName (Remit cash daily before 7:00 PM)',
                  style: const TextStyle(fontSize: 11, color: Colors.black87),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cashInHand > 0 ? Colors.red.shade700 : Colors.grey.shade700,
                    ),
                    icon: const Icon(Icons.account_balance_wallet, color: Colors.white, size: 18),
                    label: Text(
                      isHi ? 'हब में नकद जमा निर्देश' : 'Deposit Cash at Local Hub',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          title: Row(
                            children: [
                              const Icon(Icons.hub_outlined, color: RunnerPalette.royalBlue),
                              const SizedBox(width: 8),
                              Text(isHi ? 'हब पर नकद जमा करने का तरीका' : 'Local Hub Cash Remittance'),
                            ],
                          ),
                          content: Text(
                            isHi
                                ? 'कृपया ₹${cashInHand.toStringAsFixed(2)} नकद पैसे $hubName पर हब मैनेजर को जमा कर दें। हब मैनेजर के लिखते ही आपका बकाया कैश अपने-आप ₹0 हो जाएगा।'
                                : 'Please remit ₹${cashInHand.toStringAsFixed(2)} at $hubName to the hub coordinator. Once recorded in the admin clearinghouse, your cash liability clears automatically.',
                            style: const TextStyle(fontSize: 13, height: 1.4),
                          ),
                          actions: [
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: RunnerPalette.royalBlue,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () => Navigator.of(ctx).pop(),
                              child: Text(isHi ? 'समझ गया' : 'Understood'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // 3. Authoritative Admin Payout History
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isHi ? 'बैंक पेआउट का इतिहास' : 'Admin Disbursements History',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              Text(
                '${payoutHistory.length} ${isHi ? "पेमेंट" : "records"}',
                style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (payoutHistory.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Center(
                child: Text(
                  isHi
                      ? 'अभी बैंक में कोई पेमेंट नहीं भेजा गया है। डिलीवरी के 2 दिन (48 घंटे) बाद पैसे भेजने के लिए तैयार हो जाते हैं।'
                      : 'No payouts recorded by Admin yet. Earnings become ready 2 days (48h) after delivery.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
            )
          else
            ...payoutHistory.map((item) {
              final p = item as Map<String, dynamic>;
              final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
              final date = (p['payment_date'] as String?)?.split('T').first ?? 'Recent';
              final method = (p['payment_method'] as String?) ?? 'UPI';
              final ref = (p['transaction_reference'] as String?) ?? 'UTR';
              final notes = (p['notes'] as String?) ?? '';

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: GBColors.success.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.check_circle_outline, color: GBColors.success, size: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '₹${amt.toStringAsFixed(2)}',
                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: GBColors.success),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
                          const SizedBox(height: 2),
                          Text(
                            'Ref: $ref • $date',
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.black87),
                          ),
                          if (notes.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(notes, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          if (depositHistory.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              isHi ? 'हब पर नकद जमा का इतिहास' : 'Hub COD Deposit History',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            const SizedBox(height: 8),
            ...depositHistory.map((dep) {
              final d = dep as Map<String, dynamic>;
              final dAmt = (d['amount'] as num?)?.toDouble() ?? 0.0;
              final dDate = (d['deposited_at'] as String?)?.split('T').first ?? 'Recorded';
              final dRef = (d['receipt_reference'] as String?) ?? 'HUB-REC';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('₹${dAmt.toStringAsFixed(2)} ${isHi ? "हब में जमा" : "Remitted"}',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GBColors.success)),
                        Text('Ref: $dRef • $dDate', style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Colors.grey)),
                      ],
                    ),
                    const Icon(Icons.verified_outlined, color: GBColors.success, size: 20),
                  ],
                ),
              );
            }),
          ],
          if (adjustments.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              isHi ? 'मुआवजा व लेजर समायोजन' : 'Compensations & Responsibility Ledger',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            const SizedBox(height: 8),
            ...adjustments.map((adj) {
              final a = adj as Map<String, dynamic>;
              final aAmt = (a['amount'] as num?)?.toDouble() ?? 0.0;
              final aType = (a['adjustment_type'] ?? '').toString();
              final aReason = (a['reason'] ?? '').toString();
              final isCredit = aAmt >= 0;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: isCredit ? Colors.green.shade200 : Colors.red.shade200),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(aType.replaceAll('_', ' '), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                          if (aReason.isNotEmpty)
                            Text(aReason, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                    Text(
                      '${isCredit ? "+" : ""}₹${aAmt.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13.5,
                        color: isCredit ? GBColors.success : GBColors.error,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          const SizedBox(height: 20),

          // 4. Completed Trips & Earning Breakdown (PDF Page 4)
          Text(
            isHi ? 'हर डिलीवरी की कमाई' : 'Earning Breakdown per Delivery',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 8),

          if (trips.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(color: Theme.of(context).cardColor, borderRadius: BorderRadius.circular(12)),
              child: Center(
                child: Text(isHi ? 'अभी तक कोई डिलीवरी पूरी नहीं हुई है' : 'No completed deliveries yet'),
              ),
            )
          else
            ...trips.map((trip) {
              final orderId = (trip['order_id'] as String?) ?? '';
              final displayId = _shortOrderCode(orderId);
              final payout = (trip['runner_payout'] as num?)?.toDouble() ??
                  (trip['payout'] as num?)?.toDouble() ??
                  0.0;
              final distKm = (trip['distance_km'] as num?)?.toDouble();
              final storeName = (trip['store_name'] as String?) ?? (isHi ? 'स्टोर' : 'Store');
              final isCod = trip['payment_method']?.toString().toUpperCase() == 'COD';

              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: RunnerPalette.royalTint,
                    child: Icon(Icons.check_rounded, color: RunnerPalette.royalBlue, size: 20),
                  ),
                  title: Text('#$displayId • $storeName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text(
                    distKm != null
                        ? '${isHi ? "दूरी" : "Distance"}: ${distKm.toStringAsFixed(1)} km • ${isCod ? "COD" : (isHi ? "ऑनलाइन" : "PREPAID")}'
                        : (isCod ? 'COD' : (isHi ? 'ऑनलाइन' : 'PREPAID')),
                  ),
                  trailing: Text(
                    '+₹${payout.toStringAsFixed(0)}',
                    style: const TextStyle(fontWeight: FontWeight.w900, color: RunnerPalette.royalBlue, fontSize: 15),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 4: PROFILE — Clean header + 9 unnumbered dedicated option pages
  // =========================================================================
  Widget _buildTab4ProfileSettings(RunnerAppState state, bool isHi) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rawRating = (state.runnerProfile?['rating'] as num?)?.toDouble();
    final trustScore = (rawRating != null && rawRating > 0)
        ? '${rawRating.toStringAsFixed(1)} ★'
        : (isHi ? 'नया ★' : 'New ★');
    final avatarUrl = (state.currentUser?.avatarUrl ?? '').trim();
    final radiusVal = state.serviceAreaRadiusKm;
    final radiusText = radiusVal == radiusVal.roundToDouble()
        ? radiusVal.toInt().toString()
        : radiusVal.toStringAsFixed(1);
    final areaSubtitle = state.serviceAreaVillage.isNotEmpty
        ? (isHi
            ? '${state.serviceAreaVillage} के $radiusText किमी दायरे में'
            : '$radiusText km around ${state.serviceAreaVillage}')
        : (isHi ? 'अपना डिलीवरी क्षेत्र चुनें' : 'Select preferred delivery area');

    Widget buildProfileRow({
      required Key tileKey,
      required IconData icon,
      required Color iconBg,
      required Color iconColor,
      required String title,
      required String subtitle,
      required Widget page,
    }) {
      return Card(
        margin: const EdgeInsets.only(bottom: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
        ),
        child: ListTile(
          key: tileKey,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: CircleAvatar(
            radius: 20,
            backgroundColor: iconBg,
            child: Icon(icon, color: iconColor, size: 20),
          ),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
            ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded, color: Colors.grey),
          onTap: () {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
          },
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Rider Header Card
        Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.royalTintBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: RunnerPalette.navyHeader,
                  backgroundImage: avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null,
                  child: avatarUrl.isEmpty
                      ? const Icon(Icons.person_rounded, color: Colors.white, size: 30)
                      : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.runnerProfile?['full_name'] as String? ??
                            state.currentUser?.name ??
                            (isHi ? 'डिलीवरी साथी' : 'Delivery Partner'),
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        state.currentUser?.phone ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                      ),
                      Text(
                        '${isHi ? "वाहन" : "Vehicle"}: ${state.runnerProfile?["vehicle_type"] ?? "Motorcycle"}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF2B2110) : RunnerPalette.codAmberBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: RunnerPalette.codAmberBorder),
                  ),
                  child: Text(
                    trustScore,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                      color: isDark ? const Color(0xFFFCD34D) : RunnerPalette.codAmberText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        buildProfileRow(
          tileKey: const Key('profile_opt_my_profile'),
          icon: Icons.person_outline_rounded,
          iconBg: RunnerPalette.royalTint,
          iconColor: RunnerPalette.royalBlue,
          title: isHi ? 'मेरी प्रोफाइल' : 'My Profile',
          subtitle: isHi ? 'नाम, मोबाइल और प्रोफाइल फोटो देखें/बदलें' : 'View and update personal details',
          page: const RunnerPersonalProfileScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_vehicle_details'),
          icon: Icons.two_wheeler_rounded,
          iconBg: RunnerPalette.royalTint,
          iconColor: RunnerPalette.royalBlue,
          title: isHi ? 'वाहन विवरण' : 'Vehicle Details',
          subtitle: '${state.runnerProfile?["vehicle_type"] ?? "Motorcycle"}${(state.runnerProfile?["vehicle_number"] ?? "").toString().isNotEmpty ? " • ${state.runnerProfile!["vehicle_number"]}" : ""}',
          page: const RunnerVehicleDetailsScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_delivery_area'),
          icon: Icons.radar_rounded,
          iconBg: RunnerPalette.royalTint,
          iconColor: RunnerPalette.royalBlue,
          title: isHi ? 'डिलीवरी क्षेत्र' : 'Delivery Area',
          subtitle: areaSubtitle,
          page: const RunnerDeliveryAreaScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_kyc_payouts'),
          icon: Icons.verified_user_outlined,
          iconBg: RunnerPalette.royalTint,
          iconColor: RunnerPalette.navyHeader,
          title: isHi ? 'केवाईसी और पेआउट' : 'KYC & Payouts',
          subtitle: '${state.payoutSummaryText} • ${PartnerPayoutMethodSection.formatHonestStatus(state.payoutVerificationStatus, isHindi: isHi)}',
          page: const RunnerKycPayoutsScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_app_preferences'),
          icon: Icons.tune_rounded,
          iconBg: RunnerPalette.royalTint,
          iconColor: RunnerPalette.royalBlue,
          title: isHi ? 'ऐप सेटिंग्स' : 'App Preferences',
          subtitle: isHi ? 'भाषा (हिंदी/EN), थीम और सूचनाएं' : 'Language (EN/HI), theme & alerts',
          page: const RunnerAppPreferencesScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_help_support'),
          icon: Icons.support_agent_rounded,
          iconBg: Colors.red.shade50,
          iconColor: Colors.red.shade700,
          title: isHi ? 'मदद और सहायता' : 'Help & Support',
          subtitle: 'contact@apnagaonbazaar.in',
          page: const RunnerHelpSupportScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_legal_policies'),
          icon: Icons.gavel_rounded,
          iconBg: RunnerPalette.cardSurface,
          iconColor: RunnerPalette.textSecondary,
          title: isHi ? 'नियम और नीतियां' : 'Legal & Policies',
          subtitle: isHi ? 'नियम, गोपनीयता और डिलीवरी नीतियां' : 'Terms, Privacy, Refund & Partner Policies',
          page: const RunnerLegalPoliciesScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_account_settings'),
          icon: Icons.manage_accounts_outlined,
          iconBg: RunnerPalette.cardSurface,
          iconColor: RunnerPalette.textPrimary,
          title: isHi ? 'अकाउंट सेटिंग्स' : 'Account Settings',
          subtitle: isHi ? 'लॉगआउट और खाता हटाने के विकल्प' : 'Logout & Delete Account options',
          page: const RunnerAccountSettingsScreen(),
        ),
        buildProfileRow(
          tileKey: const Key('profile_opt_about'),
          icon: Icons.info_outline_rounded,
          iconBg: RunnerPalette.royalTint,
          iconColor: RunnerPalette.navyHeader,
          title: isHi ? 'गाँव मित्र के बारे में' : 'About Gaon Mitra',
          subtitle: 'v${state.appVersion} • ${isHi ? "अक्सर पूछे जाने वाले विषय व परिचय" : "Platform guide & app version"}',
          page: const RunnerAboutScreen(),
        ),
      ],
    );
  }
}
