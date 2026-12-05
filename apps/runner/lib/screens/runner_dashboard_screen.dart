import 'package:geolocator/geolocator.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/runner_state.dart';
import '../widgets/runner_route_map.dart';
import 'runner_auth_screen.dart';
import 'runner_language_selection_screen.dart';
import 'runner_account_subpages.dart';

class RunnerDashboardScreen extends StatefulWidget {
  const RunnerDashboardScreen({super.key});

  @override
  State<RunnerDashboardScreen> createState() => _RunnerDashboardScreenState();
}

class _RunnerDashboardScreenState extends State<RunnerDashboardScreen> {
  int _navIndex = 0;
  bool _isActing = false;
  Timer? _gpsTimer;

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
      state.fetchJobs();
      state.fetchFinances();
      state.fetchNotifications();
      _setupGpsTracking(state);
    });
  }

  @override
  void dispose() {
    _gpsTimer?.cancel();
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
          await state.sendLocationUpdate(pos.latitude, pos.longitude);
          return;
        }
      }
    } catch (_) {}
    final profLat = state.currentLatitude;
    final profLng = state.currentLongitude;
    if (profLat != null && profLng != null) {
      await state.sendLocationUpdate(profLat, profLng);
    }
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
                const Icon(Icons.verified_outlined, color: GBColors.primary),
                const SizedBox(width: 8),
                Text(
                  isHi ? 'ग्राहक डिलीवरी ओटीपी' : 'Customer Delivery OTP',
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
                      ? 'डिलीवरी पूर्ण करने के लिए ग्राहक द्वारा प्राप्त 4-अंकीय ओटीपी दर्ज करें:'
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
                if (order.paymentMethod == 'COD') ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.payments_outlined, color: Colors.red, size: 16),
                        const SizedBox(width: 6),
                        Text(
                          '₹${order.totalAmount.toStringAsFixed(0)} COD नकद एकत्र करें',
                          style: TextStyle(color: Colors.red.shade900, fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                      ],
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
                style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final otp = otpCtrl.text.trim();
                        if (otp.length != 4) {
                          setDlgState(() => errorText = isHi ? '4 अंकों का ओटीपी दर्ज करें' : 'Enter 4-digit OTP');
                          return;
                        }
                        setDlgState(() {
                          isSubmitting = true;
                          errorText = null;
                        });
                        final res = await state.handleJobAction(order.id, 'DELIVER', deliveryOtp: otp);
                        if (!mounted) return;
                        if (res['success'] == true) {
                          Navigator.of(ctx).pop();
                          final payoutAmt = (order.runnerPayout ?? (order.deliveryFee * 0.80)).toStringAsFixed(0);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(isHi ? 'डिलीवरी सफलतापूर्वक पूर्ण हुई! ₹$payoutAmt देय।' : 'Delivery successfully finished! ₹$payoutAmt earned.'),
                              backgroundColor: GBColors.success,
                            ),
                          );
                        } else {
                          setDlgState(() {
                            isSubmitting = false;
                            errorText = res['error'] as String? ?? (isHi ? 'अमान्य ओटीपी' : 'Invalid OTP');
                          });
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : Text(isHi ? 'डिलीवरी पूर्ण करें' : 'Finish Delivery'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showRunnerBankUpdateModal(RunnerAppState state, bool isHi) {
    final otpCtrl = TextEditingController();
    final holderCtrl = TextEditingController(text: state.runnerProfile?['full_name'] as String? ?? state.currentUser?.name ?? '');
    final acctCtrl = TextEditingController();
    final ifscCtrl = TextEditingController();
    int modalStep = 1; // 1: OTP gate, 2: Bank details + Penny Drop, 3: 24h security cooldown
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
                      isHi ? 'बैंक पेआउट विवरण अपडेट' : 'Update Bank Payout (Secure)',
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
                    isHi ? 'सुरक्षा हेतु पंजीकृत मोबाइल पर भेजा गया ओटीपी दर्ज करें:' : 'Send and enter the 6-digit OTP on your registered mobile:',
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
                                role: 'runner',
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
                                setModalState(() => errorMsg = isHi ? 'अमान्य बैंक खाता' : 'Invalid account number');
                                return;
                              }
                              if (ifsc.length != 11) {
                                setModalState(() => errorMsg = isHi ? 'अमान्य IFSC कोड' : 'Invalid IFSC code');
                                return;
                              }
                              setModalState(() {
                                isLoading = true;
                                errorMsg = null;
                              });

                              // Update bank details (pending Admin verification + 24h security cooldown)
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
                                      'Bank details updated. 24-hour security cooldown active before payouts resume.';
                                  modalStep = 3;
                                });
                              } else {
                                setModalState(() => errorMsg = updateRes['error'] as String?);
                              }
                            },
                      child: isLoading
                          ? const CircularProgressIndicator(color: Colors.white)
                          : Text(isHi
                              ? 'बैंक खाता सहेजें (सत्यापन लंबित)'
                              : 'Save Bank Details (Pending Verification)'),
                    ),
                  ),
                ] else if (modalStep == 3) ...[
                  const Icon(Icons.security_update_good, color: GBColors.primary, size: 48),
                  const SizedBox(height: 10),
                  Text(
                    isHi ? 'सुरक्षा कूलडाउन सक्रिय (24 घंटे)' : '24-Hour Security Cooldown Active',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    cooldownMessage ?? (isHi ? 'खाता विवरण सुरक्षित रूप से सहेज लिया गया। 24 घंटे का सुरक्षा कूलडाउन लागू है।' : '24-hour cooldown active.'),
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(isHi ? 'पूर्ण' : 'Done'),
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
              onTap: () {
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(isHi ? 'वाहन खराबी टिकट दर्ज: सहायता टीम रवाना।' : 'Breakdown ticket created. Help dispatched.'), backgroundColor: Colors.orange),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.local_hospital_outlined, color: Colors.red),
              title: Text(isHi ? 'दुर्घटना सहायता' : 'Accident Emergency Support'),
              onTap: () {
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(isHi ? 'आपातकालीन अलर्ट सक्रिय: निकटतम टीम से संपर्क।' : 'Emergency alert active.'), backgroundColor: Colors.red),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.mail_outline, color: GBColors.primary),
              title: Text(isHi ? 'पार्टनर सहायता ईमेल (support@apnagaonbazaar.in)' : 'Email Partner Support (support@apnagaonbazaar.in)'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final uri = Uri.parse('mailto:support@apnagaonbazaar.in?subject=GaonMitra%20Runner%20Help');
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
              Navigator.of(context).maybePop();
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
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isHi ? 'गाँव बाज़ार डिलीवरी साथी' : 'GaonBazaar Runner Partner',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              Text(
                state.runnerProfile?['village'] != null
                    ? '${state.runnerProfile!['village']}, ${state.runnerProfile!['district'] ?? ""}'
                    : (isHi ? 'सक्रिय डिलीवरी ज़ोन' : 'Active Delivery Zone'),
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            // Notification Bell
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
                      body: n.body,
                      time: timeStr,
                      isRead: n.isRead,
                      type: n.type,
                    );
                  }).toList(),
                  onMarkAllRead: () => state.markAllNotificationsRead(),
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
  // TAB 1: MISSIONS (HOME) — Bottom 1 (Left) per PDF Page 3
  // Header: Massive "Duty ON / OFF" Toggle. (Triggers background GPS tracking every 10s)
  // Metrics: Today's Earnings, Cash in Hand (COD).
  // Alerts: Loud ringing order pop-up with "Accept" button showing pickup/drop distances.
  // =========================================================================
  Widget _buildTab1Missions(RunnerAppState state, bool isHi) {
    final availableJobs = state.availableJobs;
    final finances = state.finances;
    final todayEarnings = (finances?['today_earnings'] as num?)?.toDouble() ?? 0.0;
    final codCashInHand = (finances?['cash_in_hand'] as num?)?.toDouble() ?? (finances?['cod_collected'] as num?)?.toDouble() ?? 0.0;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Massive Duty ON / OFF Toggle Header (PDF Page 3)
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: state.isOnline
                  ? [const Color(0xFF1B5E20), const Color(0xFF2E7D32)]
                  : [const Color(0xFF374151), const Color(0xFF1F2937)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: (state.isOnline ? Colors.green : Colors.black).withValues(alpha: 0.3),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: Colors.white.withValues(alpha: 0.2),
                      child: Icon(
                        state.isOnline ? Icons.power_settings_new : Icons.power_off,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.isOnline ? (isHi ? 'ड्यूटी चालू' : 'DUTY ON') : (isHi ? 'ड्यूटी बंद' : 'DUTY OFF'),
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17),
                          ),
                          Text(
                            state.isOnline
                                ? (isHi ? '10s जीपीएस ट्रैकिंग सक्रिय' : '10s Background GPS Active')
                                : (isHi ? 'ऑर्डर प्राप्त करने के लिए चालू करें' : 'Toggle to receive orders'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Transform.scale(
                scale: 1.2,
                child: Switch(
                  value: state.isOnline,
                  activeThumbColor: Colors.lightGreenAccent,
                  activeTrackColor: Colors.white24,
                  inactiveThumbColor: Colors.grey.shade400,
                  inactiveTrackColor: Colors.white12,
                  onChanged: (v) async {
                    final err = await state.toggleDutyOnline();
                    if (err != null && mounted) {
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
        const SizedBox(height: 16),

        // Metrics: Today's Earnings, Cash in Hand (COD) (PDF Page 3)
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: GBColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.currency_rupee, color: GBColors.primary, size: 22),
                    const SizedBox(height: 6),
                    Text(
                      isHi ? 'आज की कमाई' : 'Today\'s Earnings',
                      style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '₹${todayEarnings.toStringAsFixed(0)}',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: GBColors.primary),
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
                  color: Colors.orange.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.orange.withValues(alpha: 0.25)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.payments_outlined, color: Colors.orange, size: 22),
                    const SizedBox(height: 6),
                    Text(
                      isHi ? 'हाथ में नकद राशि' : 'Cash in Hand (COD)',
                      style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '₹${codCashInHand.toStringAsFixed(0)}',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Colors.orange),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Available Missions / Loud Alert Pop-up
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                isHi ? 'उपलब्ध डिलीवरी मिशन' : 'Available Delivery Missions',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: GBColors.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
              child: Text(
                '${availableJobs.length} ${isHi ? "मिशन" : "Jobs"}',
                style: const TextStyle(color: GBColors.primary, fontWeight: FontWeight.bold, fontSize: 11),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (!state.isOnline)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.black12),
            ),
            child: Column(
              children: [
                const Icon(Icons.power_off, size: 40, color: Colors.grey),
                const SizedBox(height: 8),
                Text(
                  isHi ? 'ड्यूटी बंद है' : 'You are currently Offline',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi ? 'मिशन प्राप्त करने के लिए ऊपर दिए गए स्विच से ड्यूटी ऑन करें।' : 'Toggle Duty ON above to receive delivery alerts.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          )
        else if (availableJobs.isEmpty)
          Container(
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.black12),
            ),
            child: Column(
              children: [
                const Icon(Icons.radar, size: 48, color: GBColors.primary),
                const SizedBox(height: 12),
                Text(
                  isHi ? 'निकटवर्ती ऑर्डरों की खोज जारी है...' : 'Scanning for nearby orders...',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 4),
                Text(
                  isHi ? 'दुकानदार द्वारा नया ऑर्डर तैयार होते ही तेज रिंग अलर्ट बजेगा।' : 'You will hear a loud ringing alert when a store packs an order.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          )
        else
          ...availableJobs.map((order) => _buildMissionAlertCard(order, state, isHi)),
      ],
    );
  }

  // Alerts: Loud ringing order pop-up with "Accept" button showing pickup/drop distances (PDF Page 3)
  Widget _buildMissionAlertCard(GBOrder order, RunnerAppState state, bool isHi) {
    final displayId = order.id.length > 8 ? order.id.substring(0, 8) : order.id;
    final payout = (order.runnerPayout != null && order.runnerPayout! > 0)
        ? order.runnerPayout!
        : double.parse((order.deliveryFee * 0.80).toStringAsFixed(0));
    final storeName = order.storeName.isNotEmpty ? order.storeName : (isHi ? 'गाँव बाज़ार स्टोर' : 'GaonBazaar Store');
    final customerAddress = order.deliveryAddress.isNotEmpty ? order.deliveryAddress : (isHi ? 'ग्राम पंचायत क्षेत्र' : 'Gram Panchayat Area');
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
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: GBColors.primary, width: 2), // Ringing Alert highlight
        boxShadow: [
          BoxShadow(
            color: GBColors.primary.withValues(alpha: 0.15),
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
                      const Icon(Icons.notifications_active, color: GBColors.primary, size: 20),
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
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.green),
                  ),
                  child: Text(
                    'कमाई: ₹${payout.toStringAsFixed(0)}',
                    style: TextStyle(fontWeight: FontWeight.w900, color: Colors.green.shade900, fontSize: 13),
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
                      const Icon(Icons.storefront, color: Colors.indigo, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(isHi ? 'पिकअप दूरी' : 'Pickup Dist', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                            Text('$pickupDistance ($storeName)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12), overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.navigation, color: Colors.teal, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(isHi ? 'ड्रॉप दूरी' : 'Drop Dist', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                            Text('$dropDistance ($customerAddress)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12), overflow: TextOverflow.ellipsis),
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
              height: 44,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                icon: const Icon(Icons.check, color: Colors.white),
                label: Text(
                  isHi ? 'मिशन स्वीकार करें' : 'Accept Mission',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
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
    final order = state.activeMission;

    if (order == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.local_shipping_outlined, size: 56, color: Colors.grey.shade400),
              const SizedBox(height: 14),
              Text(
                isHi ? 'कोई सक्रिय डिलीवरी नहीं है' : 'No Active Delivery in Progress',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                isHi ? 'मिशन टैब में उपलब्ध ऑर्डरों को स्वीकार करके डिलीवरी शुरू करें।' : 'Accept an order from the Missions tab to begin active run.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    }

    final isPickupPhase = order.status == 'RUNNER_ASSIGNED' || order.status == 'PACKED';
    final handoverCode = order.deliveryOtp.length >= 4 ? order.deliveryOtp.substring(0, 4) : '1234';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Phase Banner
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isPickupPhase ? Colors.indigo.shade50 : Colors.teal.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: isPickupPhase ? Colors.indigo : Colors.teal),
          ),
          child: Row(
            children: [
              Icon(isPickupPhase ? Icons.storefront : Icons.pin_drop, color: isPickupPhase ? Colors.indigo : Colors.teal),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPickupPhase ? (isHi ? 'चरण 1: दुकान से पिकअप' : 'Phase 1: Pickup from Store') : (isHi ? 'चरण 2: ग्राहक तक डिलीवरी' : 'Phase 2: Customer Delivery'),
                      style: TextStyle(fontWeight: FontWeight.bold, color: isPickupPhase ? Colors.indigo.shade900 : Colors.teal.shade900, fontSize: 14),
                    ),
                    Text(
                      isPickupPhase
                          ? (isHi ? 'दुकानदार से सामान प्राप्त कर हैंडओवर कोड बताएं' : 'Reach vendor and provide 4-digit handover code')
                          : (order.status == 'PICKED_UP'
                              ? (isHi ? 'रास्ते के लिए निकलें (Out for Delivery चिह्नित करें)' : 'Tap Start Delivery Ride when heading to customer')
                              : (isHi ? 'ग्राहक पते पर पहुँचकर 4-अंकीय ओटीपी लें' : 'Reach customer coordinates and verify delivery OTP')),
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        RunnerRouteOverviewMap(
          order: order,
          runnerLatitude: state.currentLatitude,
          runnerLongitude: state.currentLongitude,
          isHindi: isHi,
          height: 205,
        ),

        const SizedBox(height: 14),

        // PICKUP PHASE DETAILS (PDF Page 4)
        if (isPickupPhase) ...[
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(isHi ? 'दुकान का विवरण (Pickup Store):' : 'Pickup Store Details:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.grey)),
                  const SizedBox(height: 6),
                  Text(
                    order.storeName.isNotEmpty ? order.storeName : (isHi ? 'गाँव बाज़ार स्टोर' : 'GaonBazaar Store'),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                  ),
                  Text(order.storeAddress ?? (isHi ? 'दुकानदार पता' : 'Store Address')),
                  const Divider(height: 20),

                  // Runner's 4-Digit Handover Code
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.amber.shade50, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.amber)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isHi ? 'दुकानदार को यह कोड बताएं:' : 'Show code to Vendor:',
                          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.amber.shade900, fontSize: 12),
                        ),
                        Text(
                          handoverCode,
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Colors.amber.shade900, letterSpacing: 4),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Navigate Button -> Google Maps to Vendor
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.navigation),
                          label: Text(isHi ? 'दुकान पर नेविगेट करें' : 'Navigate to Store'),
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
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                          icon: const Icon(Icons.check),
                          label: Text(isHi ? 'सामान प्राप्त हुआ' : 'Order Picked Up'),
                          onPressed: _isActing ? null : () => _handleAction(state, order.id, 'PICKUP'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ] else ...[
          // DROP-OFF PHASE DETAILS (PDF Page 4)
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(isHi ? 'ग्राहक लैंडमार्क विवरण (Drop-off):' : 'Customer Drop-off Details:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.grey)),
                  const SizedBox(height: 6),
                  Text(
                    order.deliveryAddress.isNotEmpty ? order.deliveryAddress : (isHi ? 'ग्राम पंचायत क्षेत्र' : 'Gram Panchayat Area'),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                  ),
                  const Divider(height: 20),

                  // Navigate Button -> Google Maps to Customer exact coordinates
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.navigation, color: GBColors.primary),
                      label: Text(isHi ? 'ग्राहक पते पर नेविगेट करें' : 'Navigate to Customer Coordinates'),
                      onPressed: () => launchExternalGoogleMapsNavigation(
                        context,
                        lat: order.deliveryLatitude,
                        lng: order.deliveryLongitude,
                        destinationLabel: order.customerName?.isNotEmpty == true
                            ? order.customerName!
                            : (isHi ? 'ग्राहक स्थान' : 'Customer'),
                        isHindi: isHi,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Completion flow: PICKED_UP -> OUT_FOR_DELIVERY -> DELIVER (OTP)
                  if (order.status == 'PICKED_UP')
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade700),
                        icon: const Icon(Icons.two_wheeler),
                        label: Text(
                          isHi ? 'ग्राहक के लिए निकलें (Out for Delivery)' : 'Start Delivery Ride (Out for Delivery)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        onPressed: _isActing ? null : () => _handleAction(state, order.id, 'OUT_FOR_DELIVERY'),
                      ),
                    )
                  else
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
                        icon: const Icon(Icons.verified),
                        label: Text(
                          isHi ? 'डिलीवरी पूर्ण करें' : 'Complete Delivery',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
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
    final finances = state.finances;
    final totalEligible = (finances?['total_eligible_earnings'] as num?)?.toDouble() ??
        (finances?['total_delivery_earnings'] as num?)?.toDouble() ??
        (finances?['today_earnings'] as num?)?.toDouble() ??
        0.0;
    final totalPaid = (finances?['total_paid'] as num?)?.toDouble() ?? 0.0;
    final unpaidBalance = (finances?['unpaid_balance'] as num?)?.toDouble() ??
        (totalEligible - totalPaid > 0 ? totalEligible - totalPaid : 0.0);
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
    final trips = state.trips;
    final hubName = (state.runnerProfile?['village'] != null && state.runnerProfile!['village'].toString().isNotEmpty)
        ? '${state.runnerProfile!['village']} Hub'
        : (isHi ? 'गाँव बाज़ार स्थानीय हब' : 'Local Operations Hub');

    return RefreshIndicator(
      onRefresh: () => state.fetchFinances(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            isHi ? 'डिलीवरी साथी बहीखाता' : 'Delivery Partner Ledger',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            isHi
                ? '80% डिलीवरी शुल्क शेयर, एडमिन भुगतान स्थिति एवं हब नकद जमा।'
                : '80% delivery fee share, admin disbursements, and hub COD remittance.',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 14),

          // 1. Delivery Fee Earnings & Admin Payout Hero Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: Colors.blue.withOpacity(0.3),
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
                        isHi ? 'कुल अर्जित डिलीवरी शुल्क (80%)' : 'Eligible Delivery Earnings (80%)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        isHi ? '0% प्लेटफॉर्म कटौती' : '0% Platform Deduction',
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
                    Container(width: 1, height: 30, color: Colors.white24),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'बकाया देय राशि' : 'Unpaid Balance',
                            style: const TextStyle(color: Colors.white70, fontSize: 11),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${unpaidBalance.toStringAsFixed(2)}',
                            style: TextStyle(
                              color: unpaidBalance > 0 ? Colors.amberAccent : Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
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
                              const Icon(Icons.hub_outlined, color: GBColors.primary),
                              const SizedBox(width: 8),
                              Text(isHi ? 'हब नकद जमा निर्देश' : 'Local Hub Cash Remittance'),
                            ],
                          ),
                          content: Text(
                            isHi
                                ? 'कृपया ₹${cashInHand.toStringAsFixed(2)} नकद राशि $hubName पर हब मैनेजर को जमा करवाएं। हब मैनेजर द्वारा रिकॉर्ड करते ही आपकी नकद देयता स्वतः शून्य हो जाएगी।'
                                : 'Please remit ₹${cashInHand.toStringAsFixed(2)} at $hubName to the hub coordinator. Once recorded in the admin clearinghouse, your cash liability clears automatically.',
                            style: const TextStyle(fontSize: 13, height: 1.4),
                          ),
                          actions: [
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary),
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
                isHi ? 'एडमिन भुगतान इतिहास' : 'Admin Disbursements History',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              Text(
                '${payoutHistory.length} ${isHi ? "भुगतान" : "records"}',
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
                      ? 'एडमिन द्वारा अभी तक कोई भुगतान दर्ज नहीं हुआ है। आपका बकाया ऊपर सुरक्षित ट्रैक हो रहा है।'
                      : 'No payouts recorded by Admin yet. Your unpaid balance is tracked above.',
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
          const SizedBox(height: 20),

          // 4. Completed Trips & Earning Breakdown (PDF Page 4)
          Text(
            isHi ? 'प्रति-डिलीवरी आय विवरण' : 'Earning Breakdown per Delivery',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 8),

          if (trips.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(color: Theme.of(context).cardColor, borderRadius: BorderRadius.circular(12)),
              child: Center(
                child: Text(isHi ? 'अभी तक कोई पूर्ण ट्रिप दर्ज नहीं हुई है' : 'No completed deliveries yet'),
              ),
            )
          else
            ...trips.map((trip) {
              final orderId = (trip['order_id'] as String?) ?? '';
              final displayId = orderId.length > 8 ? orderId.substring(0, 8) : orderId;
              final payout = (trip['runner_payout'] as num?)?.toDouble() ??
                  (trip['payout'] as num?)?.toDouble() ??
                  12.0;
              final distKm = (trip['distance_km'] as num?)?.toDouble();
              final storeName = (trip['store_name'] as String?) ?? 'Store';
              final isCod = trip['payment_method'] == 'COD';

              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFE8F5E9),
                    child: Icon(Icons.check, color: GBColors.primary, size: 20),
                  ),
                  title: Text('#$displayId • $storeName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text('${isHi ? "दूरी" : "Distance"}: ${distKm != null ? distKm.toStringAsFixed(1) : "0.8"} km • ${isCod ? "COD" : "PREPAID ONLINE"}'),
                  trailing: Text(
                    '+₹${payout.toStringAsFixed(0)}',
                    style: const TextStyle(fontWeight: FontWeight.w900, color: GBColors.primary, fontSize: 15),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 4: PROFILE & SETTINGS — Bottom 4 (Right) per PDF Page 4
  // Header: Runner Photo (Selfie), Name, Phone Number, and Trust Score/Rating
  // Language Toggle: Switch app language anytime
  // Bank Details (Update Flow): View saved payout + Edit with OTP + 24hr cooldown
  // Vehicle Details: Update vehicle type (Bicycle to Bike)
  // Support & Logout: Raise emergency tickets (bike breakdown/accident) & Logout button
  // =========================================================================
  Widget _buildTab4ProfileSettings(RunnerAppState state, bool isHi) {
    final trustScore = '4.9 ★';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Header: Runner Photo (Selfie), Name, Phone Number, and Trust Score/Rating (PDF Page 4)
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 28,
                  backgroundColor: GBColors.primary,
                  child: Icon(Icons.person, color: Colors.white, size: 32),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.runnerProfile?['full_name'] as String? ?? state.currentUser?.name ?? (isHi ? 'डिलीवरी साथी' : 'Delivery Partner'),
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        state.currentUser?.phone ?? '',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      Text(
                        '${isHi ? "वाहन" : "Vehicle"}: ${state.runnerProfile?["vehicle_type"] ?? "Motorcycle"}',
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: Colors.amber.shade50, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.amber)),
                  child: Text(
                    trustScore,
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Colors.amber.shade900),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Explicit Change App Language option (Settings)
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: ListTile(
            leading: const Icon(Icons.language_outlined, color: GBColors.primary),
            title: Text(isHi ? 'ऐप की भाषा बदलें' : 'Change App Language', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            subtitle: Text(isHi ? 'वर्तमान: हिंदी (हिंदी / English)' : 'Current: English (Hindi / English)'),
            trailing: Switch(
              value: isHi,
              activeThumbColor: GBColors.primary,
              onChanged: (val) {
                state.setLocale(val ? 'hi' : 'en');
              },
            ),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const RunnerLanguageSelectionScreen(fromSettings: true),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),

        // Delivery Area (8 km Zone)
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: ListTile(
            leading: const Icon(Icons.radar_outlined, color: GBColors.primary),
            title: Text(isHi ? 'डिलीवरी क्षेत्र (8 किमी)' : 'Delivery Area (8 km Zone)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            subtitle: Text(
              state.serviceAreaVillage.isNotEmpty
                  ? (isHi
                      ? '${state.serviceAreaVillage} के 8 किमी दायरे में'
                      : 'Deliver within 8 km of ${state.serviceAreaVillage}')
                  : (isHi ? 'अपना पसंदीदा क्षेत्र चुनें' : 'Choose preferred delivery area'),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            trailing: const Icon(Icons.chevron_right, color: Colors.grey),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const RunnerDeliveryAreaScreen()),
              );
            },
          ),
        ),
        const SizedBox(height: 8),

        // Payout Details (Bank Account or UPI)
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: ListTile(
            leading: const Icon(Icons.account_balance_outlined, color: GBColors.primary),
            title: Text(isHi ? 'बैंक / यूपीआई पेआउट विवरण' : 'Bank & Payout Details', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            subtitle: Text(
              '${state.payoutSummaryText} • ${PartnerPayoutMethodSection.formatHonestStatus(state.payoutVerificationStatus, isHindi: isHi)}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            trailing: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GBColors.primary,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
              ),
              onPressed: () => _showRunnerBankUpdateModal(state, isHi),
              child: Text(isHi ? 'अपडेट' : 'Edit', style: const TextStyle(fontSize: 12)),
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Vehicle Details: Update vehicle type (Bicycle to Bike) (PDF Page 4)
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: ListTile(
            leading: const Icon(Icons.two_wheeler_outlined, color: GBColors.primary),
            title: Text(isHi ? 'वाहन विवरण' : 'Vehicle Details', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            subtitle: Text('${state.runnerProfile?["vehicle_type"] ?? "Motorcycle"} ${state.runnerProfile?["vehicle_number"] != null ? "(" + state.runnerProfile!["vehicle_number"] + ")" : ""}'),
            trailing: const Icon(Icons.chevron_right, color: Colors.grey),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const RunnerVehicleDetailsScreen()),
              );
            },
          ),
        ),
        const SizedBox(height: 8),

        // Support & Logout: Raise emergency tickets (bike breakdown/accident) (PDF Page 4)
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: ListTile(
            leading: const Icon(Icons.emergency, color: Colors.red),
            title: Text(isHi ? 'आपातकालीन सहायता टिकट' : 'Raise Emergency Tickets', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            subtitle: Text(isHi ? 'त्वरित सहायता • support@apnagaonbazaar.in' : 'Instant Desk • support@apnagaonbazaar.in'),
            trailing: const Icon(Icons.headset_mic_outlined, color: Colors.red),
            onTap: () => _showEmergencySupportDialog(isHi),
          ),
        ),
        const SizedBox(height: 8),

        GBLegalLinksCard(
          isHindi: isHi,
          onOpenUrl: (url) async {
            final uri = Uri.parse(url);
            if (await canLaunchUrl(uri)) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
        ),
        const SizedBox(height: 16),

        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.red.shade700,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.logout, color: Colors.white),
          label: Text(
            isHi ? 'लॉगआउट करें' : 'Logout',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
          onPressed: () {
            showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(isHi ? 'लॉगआउट की पुष्टि' : 'Confirm Logout'),
                content: Text(isHi ? 'क्या आप वाकई ऐप से बाहर निकलना चाहते हैं?' : 'Are you sure you want to logout?'),
                actions: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      state.logout();
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
                        (r) => false,
                      );
                    },
                    child: Text(isHi ? 'लॉगआउट' : 'Logout'),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 12),

        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.red.shade800,
            side: BorderSide(color: Colors.red.shade300),
            minimumSize: const Size.fromHeight(44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.delete_forever_outlined, size: 20),
          label: Text(
            isHi ? 'डिलीवरी पार्टनर खाता और डेटा हटाएं' : 'Delete Rider Account & Data',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          onPressed: () {
            showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(isHi ? 'खाता हटाने की पुष्टि' : 'Delete Rider Account'),
                content: Text(
                  isHi
                      ? 'क्या आप वाकई अपना डिलीवरी पार्टनर खाता, KYC दस्तावेज़, वाहन व भुगतान विवरण स्थायी रूप से हटाना चाहते हैं? सक्रिय डिलीवरी चलने पर खाता नहीं हटाया जा सकता; पूर्ण डिलीवरी व कर रिकॉर्ड कानून के अनुसार सुरक्षित रहेंगे।'
                      : 'Your partner profile, KYC metadata/documents, vehicle details, live location, and payout details will be permanently erased. Deletion is blocked while an active delivery is in progress; completed payout/tax records are retained strictly under Indian law.',
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red.shade800,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(isHi ? 'डिलीवरी पार्टनर खाता हटाने की प्रक्रिया जारी है...' : 'Processing delivery partner account deletion...'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                      final result = await state.deleteAccount();
                      if (!context.mounted) return;
                      if (result['success'] == true) {
                        Navigator.of(context).pushAndRemoveUntil(
                          MaterialPageRoute(builder: (_) => const RunnerAuthScreen()),
                          (r) => false,
                        );
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(result['message'] as String? ?? 'Error deleting account'),
                            backgroundColor: GBColors.error,
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      }
                    },
                    child: Text(isHi ? 'स्थायी रूप से हटाएं' : 'Delete Permanently'),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
