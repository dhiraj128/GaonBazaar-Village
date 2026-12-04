import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'order_chat_screen.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/razorpay_checkout_helper.dart';
import '../state/app_state.dart';

class OrderTrackingScreen extends StatefulWidget {
  final GBOrder order;

  const OrderTrackingScreen({super.key, required this.order});

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  late GBOrder _order;
  int _secondsRemaining = 0;
  Timer? _timer;
  Timer? _orderRefreshTimer;
  Timer? _liveLocationTimer;
  Timer? _liveExpiryTimer;
  bool _isCancelling = false;
  bool _isProcessingPayment = false;
  bool _isBuyingAgain = false;
  bool _isSharingLiveLocation = false;
  bool _isStartingLiveLocation = false;
  final RazorpayCheckoutHelper _razorpayHelper = RazorpayCheckoutHelper();

  bool get _isOrderClosed =>
      const {'DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'}.contains(_order.status.toUpperCase());

  bool get _hasAssignedRunner => (_order.runnerId ?? '').trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _order = widget.order;
    _secondsRemaining = _order.cancelSecondsRemaining;
    if (_secondsRemaining > 0 && _order.status == 'PLACED') {
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (_secondsRemaining > 0) {
          setState(() => _secondsRemaining--);
        } else {
          t.cancel();
          setState(() {});
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refreshOrderDetails();
      if (!_isOrderClosed) {
        _orderRefreshTimer = Timer.periodic(const Duration(seconds: 12), (_) {
          if (mounted) _refreshOrderDetails();
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _orderRefreshTimer?.cancel();
    _liveLocationTimer?.cancel();
    _liveExpiryTimer?.cancel();
    _liveLocationTimer = null;
    _liveExpiryTimer = null;
    _isSharingLiveLocation = false;
    _razorpayHelper.dispose();
    super.dispose();
  }

  Future<void> _refreshOrderDetails() async {
    if (!mounted) return;
    final state = AppStateProvider.of(context);
    if (state.authToken == null) return;
    final res = await state.apiClient.getOrderDetails(_order.id);
    if (!mounted) return;
    if (res.isSuccess && res.data != null) {
      setState(() {
        _order = res.data!;
      });
      state.upsertOrder(_order);
      if (_isOrderClosed && _isSharingLiveLocation) {
        await _stopLiveLocationInternal(notifyBackend: true);
      }
      if (_isOrderClosed) {
        _orderRefreshTimer?.cancel();
      }
    }
  }

  Future<void> _retryOnlinePayment() async {
    if (_isProcessingPayment) return;
    setState(() => _isProcessingPayment = true);
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    final outcome = await _razorpayHelper.payForOrder(
      apiClient: state.apiClient,
      order: _order,
      customerName: state.currentUser?.name ?? _order.customerName ?? 'Customer',
      customerPhone: state.currentUser?.phone ?? _order.customerPhone ?? '',
    );

    final refreshed = await state.apiClient.getOrderDetails(_order.id);
    if (!mounted) return;
    setState(() {
      _isProcessingPayment = false;
      if (refreshed.isSuccess && refreshed.data != null) {
        _order = refreshed.data!;
        state.upsertOrder(_order);
      } else if (outcome.updatedOrder != null) {
        _order = outcome.updatedOrder!;
        state.upsertOrder(_order);
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          outcome.paid
              ? (isHi ? 'ऑनलाइन भुगतान सफल हो गया!' : 'Payment verified and confirmed!')
              : (outcome.message ?? (isHi ? 'भुगतान पूरा नहीं हुआ' : 'Payment not completed yet.')),
        ),
        backgroundColor: outcome.paid ? GBColors.success : GBColors.warning,
      ),
    );
  }

  Future<void> _refreshPaymentStatus() async {
    if (_isProcessingPayment) return;
    setState(() => _isProcessingPayment = true);
    final state = AppStateProvider.of(context);
    final poll = await state.apiClient.getUpiStatus(_order.id);
    final details = await state.apiClient.getOrderDetails(_order.id);
    if (!mounted) return;
    setState(() {
      _isProcessingPayment = false;
      if (details.isSuccess && details.data != null) {
        _order = details.data!;
        state.upsertOrder(_order);
      }
    });
    final pStat = (poll.data?['payment_status'] as String?) ?? _order.paymentStatus;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Payment status: $pStat')),
    );
  }

  Future<void> _switchOrderToCod() async {
    if (_isProcessingPayment) return;
    setState(() => _isProcessingPayment = true);
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    final res = await state.apiClient.switchToCod(_order.id);
    final details = await state.apiClient.getOrderDetails(_order.id);
    if (!mounted) return;
    setState(() {
      _isProcessingPayment = false;
      if (details.isSuccess && details.data != null) {
        _order = details.data!;
        state.upsertOrder(_order);
      } else if (res.isSuccess) {
        _order = _order.copyWith(paymentMethod: 'COD', paymentStatus: 'PENDING');
        state.upsertOrder(_order);
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? (isHi ? 'ऑर्डर कैश ऑन डिलीवरी (COD) में बदल दिया गया' : 'Switched to Cash on Delivery (COD)')
              : (res.errorMessage ?? 'Unable to switch to COD'),
        ),
        backgroundColor: res.isSuccess ? GBColors.success : GBColors.warning,
      ),
    );
  }

  Future<void> _handleCancel() async {
    final loc = GBLocalizations.of(context);
    setState(() => _isCancelling = true);
    final state = AppStateProvider.of(context);
    final response = await state.apiClient.cancelOrder(
      _order.id,
      'Customer cancelled within 180s',
    );
    setState(() => _isCancelling = false);

    if (response.isSuccess && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(loc.tr('order_cancelled_success'))),
      );
      state.fetchOrders();
      Navigator.of(context).pop();
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(response.errorMessage ?? loc.tr('cancel_window_closed')),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  Future<void> _callRunner() async {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    if (!_hasAssignedRunner) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi ? 'अभी कोई डिलीवरी पार्टनर असाइन नहीं हुआ है।' : 'Assigned runner not available yet.',
            ),
          ),
        );
      }
      return;
    }
    final phone = (_order.runnerPhone ?? '').trim();
    if (phone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi ? 'डिलीवरी पार्टनर का फ़ोन नंबर उपलब्ध नहीं है।' : 'Delivery partner phone number is unavailable.',
            ),
          ),
        );
      }
      return;
    }
    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Calling delivery partner ($phone)...')),
      );
    }
  }

  void _openChatWithPartner() {
    final state = AppStateProvider.of(context);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OrderChatScreen(
          apiClient: state.apiClient,
          orderId: _order.id,
          currentRole: 'customer',
          partnerName: _order.runnerName ?? 'Delivery Partner',
          partnerPhone: _order.runnerPhone,
          allowLocationSharing: _hasAssignedRunner,
          isOrderActive: !_isOrderClosed,
        ),
      ),
    ).then((_) => _refreshOrderDetails());
  }

  Future<void> _stopLiveLocationInternal({required bool notifyBackend}) async {
    _liveLocationTimer?.cancel();
    _liveExpiryTimer?.cancel();
    _liveLocationTimer = null;
    _liveExpiryTimer = null;
    final wasSharing = _isSharingLiveLocation;
    if (mounted) {
      setState(() => _isSharingLiveLocation = false);
    } else {
      _isSharingLiveLocation = false;
    }
    if (notifyBackend && wasSharing && mounted) {
      final state = AppStateProvider.of(context);
      final isHi = GBLocalizations.of(context).isHindi;
      await state.apiClient.sendOrderMessage(
        _order.id,
        messageType: 'LIVE_LOCATION_STOP',
        content: isHi ? 'लाइव लोकेशन साझा करना बंद किया गया' : 'Live location sharing stopped',
      );
    }
  }

  Future<void> _sendLiveLocationPulse() async {
    if (!mounted || _isOrderClosed || !_hasAssignedRunner) {
      await _stopLiveLocationInternal(notifyBackend: true);
      return;
    }
    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 6),
      );
      if (!mounted) return;
      final state = AppStateProvider.of(context);
      final res = await state.apiClient.sendOrderMessage(
        _order.id,
        messageType: 'LIVE_LOCATION',
        content: 'Customer live location update',
        latitude: pos.latitude,
        longitude: pos.longitude,
        locationTitle: 'Live Customer Location',
      );
      if (!res.isSuccess && (res.statusCode == 400 || res.statusCode == 403)) {
        await _stopLiveLocationInternal(notifyBackend: false);
      }
    } catch (_) {}
  }

  Future<void> _toggleLiveLocationSharing() async {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    if (_isSharingLiveLocation) {
      await _stopLiveLocationInternal(notifyBackend: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isHi ? 'लाइव लोकेशन बंद कर दी गई' : 'Live location sharing stopped')),
      );
      return;
    }

    if (_isOrderClosed || !_hasAssignedRunner) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isOrderClosed
                ? (isHi ? 'ऑर्डर पूर्ण होने के बाद लाइव लोकेशन शेयर नहीं की जा सकती।' : 'Live location sharing ends once the order completes.')
                : (isHi ? 'डिलीवरी पार्टनर असाइन होने के बाद ही लाइव लोकेशन शेयर कर सकते हैं।' : 'Live location sharing becomes active once a delivery partner is assigned.'),
          ),
        ),
      );
      return;
    }

    setState(() => _isStartingLiveLocation = true);
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() => _isStartingLiveLocation = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'लाइव लोकेशन के लिए लोकेशन अनुमति आवश्यक है।' : 'Location permission is required to share live location.'),
            backgroundColor: GBColors.warning,
          ),
        );
        return;
      }

      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(loc.tr('share_live_location'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          content: Text(
            isHi
                ? 'क्या आप इस सक्रिय ऑर्डर के असाइन किए गए डिलीवरी पार्टनर (${_order.runnerName ?? "रनर"}) के साथ अपनी लाइव लोकेशन साझा करना चाहते हैं? डिलीवरी पूरी होते ही यह अपने आप बंद हो जाएगी।'
                : 'Share your live location strictly with the assigned runner (${_order.runnerName ?? "Partner"}) for this active order? It stops automatically on delivery or when you tap Stop.',
            style: const TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(isHi ? 'रद्द करें' : 'Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(loc.tr('share_live_location')),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) {
        if (mounted) setState(() => _isStartingLiveLocation = false);
        return;
      }

      setState(() {
        _isStartingLiveLocation = false;
        _isSharingLiveLocation = true;
      });
      await _sendLiveLocationPulse();
      _liveLocationTimer?.cancel();
      _liveLocationTimer = Timer.periodic(const Duration(seconds: 15), (_) => _sendLiveLocationPulse());
      _liveExpiryTimer?.cancel();
      _liveExpiryTimer = Timer(const Duration(minutes: 30), () {
        _stopLiveLocationInternal(notifyBackend: true);
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(loc.tr('live_location_active')),
          backgroundColor: GBColors.success,
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _isStartingLiveLocation = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'GPS लोकेशन प्राप्त करने में असमर्थ।' : 'Unable to obtain GPS location.'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    }
  }

  String _getMonthName(int month, bool isHi) {
    const en = ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const hi = ['', 'जनवरी', 'फ़रवरी', 'मार्च', 'अप्रैल', 'मई', 'जून', 'जुलाई', 'अगस्त', 'सितंबर', 'अक्टूबर', 'नवंबर', 'दिसंबर'];
    return isHi ? hi[month] : en[month];
  }

  String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final hr = local.hour > 12 ? local.hour - 12 : (local.hour == 0 ? 12 : local.hour);
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    return '$hr:${local.minute.toString().padLeft(2, '0')} $ampm';
  }

  String _formatLocalDateTime(DateTime dt, bool isHi, {bool includeYear = true}) {
    final local = dt.toLocal();
    final month = _getMonthName(local.month, isHi);
    final time = _formatTime(local);
    if (!includeYear) {
      return '${local.day} $month, $time';
    }
    return '${local.day} $month ${local.year}, $time';
  }


  void _showCommercialReceiptModal() {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pm = _order.paymentMethod.trim().toUpperCase();
    final ps = _order.paymentStatus.trim().toUpperCase();

    if (pm != 'COD' && ps != 'PAID' && ps != 'REFUNDED' && ps != 'PARTIALLY_REFUNDED') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.isHindi
                ? 'ऑनलाइन भुगतान पूर्ण होने के बाद ही रसीद उपलब्ध होती है।'
                : 'A paid receipt is available only once online payment is confirmed.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    final isPaidReceipt = ps == 'PAID' || ps == 'REFUNDED' || ps == 'PARTIALLY_REFUNDED';
    final receiptBadgeText = isPaidReceipt
        ? (loc.isHindi ? 'आधिकारिक भुगतान रसीद' : 'OFFICIAL PAID RECEIPT')
        : (loc.isHindi
            ? 'कैश ऑन डिलीवरी सारांश — भुगतान शेष'
            : 'CASH ON DELIVERY — PAYMENT PENDING UPON DELIVERY');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.85,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withAlpha(80),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              // Receipt Actions Header
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      loc.isHindi ? 'वाणिज्यिक रसीद' : 'Commercial Receipt',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.share, size: 20, color: GBColors.primary),
                          tooltip: 'Share Receipt',
                          onPressed: () {
                            final summary =
                                'Apna GaonBazaar Receipt\nOrder: #${_order.id}\nStore: ${_order.storeName}\nTotal: ₹${_order.totalAmount.toStringAsFixed(2)} (${_order.paymentMethod} • ${_order.paymentStatus})';
                            Clipboard.setData(ClipboardData(text: summary));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(loc.isHindi ? 'रसीद विवरण क्लिपबोर्ड पर कॉपी किया गया!' : 'Receipt summary copied to clipboard!'),
                                backgroundColor: GBColors.success,
                              ),
                            );
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy_all_outlined, size: 20, color: GBColors.primary),
                          tooltip: 'Copy Receipt Details',
                          onPressed: () {
                            final summary =
                                'Apna GaonBazaar Invoice\nOrder ID: #${_order.id}\nStore: ${_order.storeName}\nSubtotal: ₹${_order.subtotal.toStringAsFixed(2)}\nDelivery: ₹${_order.deliveryFee.toStringAsFixed(2)}\nPlatform Fee: ₹${_order.platformFee.toStringAsFixed(2)}${_order.codFee > 0 ? '\nCOD Handling Fee: ₹${_order.codFee.toStringAsFixed(2)}' : ''}\nTotal: ₹${_order.totalAmount.toStringAsFixed(2)} (${_order.paymentMethod} • ${_order.paymentStatus})';
                            Clipboard.setData(ClipboardData(text: summary));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(loc.isHindi ? 'पूर्ण बिल विवरण कॉपी हो गया!' : 'Full invoice copied to clipboard!'),
                                backgroundColor: GBColors.primary,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 16),
              // Printable Commercial Receipt Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Hub / Platform Brand
                        Center(
                          child: Column(
                            children: [
                              Text(
                                loc.isHindi ? 'अपना गाँव बाज़ार' : 'Apna GaonBazaar',
                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: GBColors.primary),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                loc.isHindi
                                    ? 'स्थानीय त्वरित वाणिज्य एवं ग्राम डिलीवरी'
                                    : 'Hyperlocal Quick Commerce & Village Delivery',
                                style: TextStyle(fontSize: 11, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(
                                  color: (isPaidReceipt ? Colors.green : Colors.orange).withAlpha(25),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  receiptBadgeText,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: isPaidReceipt ? const Color(0xFF2E7D32) : Colors.orange.shade900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 24),
                        // Order & Seller Metadata
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Receipt No.', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                Text('GB-REC-${_order.id}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                const Text('Date & Time', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                Text(
                                  _formatLocalDateTime(_order.placedAt, loc.isHindi),
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11),
                                ),
                              ],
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
                                  const Text('Seller / Store', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                  Text(_order.storeName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                  const Text('Rural Delivery Hub', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  const Text('Delivery Address', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                  Text(_order.deliveryAddress, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 24),
                        // Itemized Table
                        const Row(
                          children: [
                            Expanded(flex: 3, child: Text('Item Description', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                            Expanded(flex: 1, child: Text('Qty', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                            Expanded(flex: 1, child: Text('Price', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                            Expanded(flex: 1, child: Text('Total', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                          ],
                        ),
                        const Divider(height: 12),
                        ..._order.items.map((item) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(loc.isHindi ? item.nameHi : item.nameEn, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                      Text(item.unit, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                    ],
                                  ),
                                ),
                                Expanded(flex: 1, child: Text('${item.quantity}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12))),
                                Expanded(flex: 1, child: Text('₹${item.unitPrice.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
                                Expanded(flex: 1, child: Text('₹${item.totalPrice.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                              ],
                            ),
                          );
                        }),
                        const Divider(height: 20),
                        // Billing Breakdown
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Items Subtotal', style: TextStyle(fontSize: 12)),
                            Text('₹${_order.subtotal.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Delivery Fee (Distance-tiered)', style: TextStyle(fontSize: 12)),
                            Text('₹${_order.deliveryFee.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Platform Fee (Strict Rural Rate)', style: TextStyle(fontSize: 12)),
                            Text('₹${_order.platformFee.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                          ],
                        ),
                        if (_order.codFee > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Cash on Delivery Handling Fee', style: TextStyle(fontSize: 12)),
                              Text('₹${_order.codFee.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                            ],
                          ),
                        ],
                        const Divider(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Grand Total Paid/Due', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                            Text('₹${_order.totalAmount.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: GBColors.primary)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.grey.withAlpha(20),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Payment: ${_order.paymentMethod == "COD" ? "Cash on Delivery (COD)" : _order.paymentMethod}',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                              Flexible(
                                child: Text(
                                  isPaidReceipt
                                      ? loc.tr('payment_status_paid')
                                      : loc.tr('payment_status_cod_pending'),
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: isPaidReceipt ? GBColors.success : GBColors.warning,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _buyAgain() async {
    if (_isBuyingAgain) return;
    final loc = GBLocalizations.of(context);
    final state = AppStateProvider.of(context);
    if (_order.items.isEmpty) return;

    setState(() => _isBuyingAgain = true);
    final res = await state.apiClient.getStoreProducts(_order.storeId);
    if (!mounted) return;
    setState(() => _isBuyingAgain = false);

    if (!res.isSuccess || res.data == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.isHindi
                ? 'वर्तमान स्टोर स्टॉक जांचने में त्रुटि। कृपया पुनः प्रयास करें।'
                : 'Unable to verify current store availability. Please try again.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    final liveCatalog = <String, GBProduct>{};
    for (final p in res.data!) {
      liveCatalog[p.id] = p;
    }

    final eligibleToAdd = <Map<String, dynamic>>[];
    int skippedCount = 0;
    for (final item in _order.items) {
      final liveProd = liveCatalog[item.productId];
      if (liveProd == null || !liveProd.inStock || liveProd.stockQuantity <= 0) {
        skippedCount++;
        continue;
      }
      final desiredQty = item.quantity.clamp(1, liveProd.stockQuantity);
      eligibleToAdd.add({'product': liveProd, 'qty': desiredQty});
    }

    if (eligibleToAdd.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.isHindi
                ? 'इस ऑर्डर का कोई भी सामान अभी स्टोर में उपलब्ध नहीं है।'
                : 'None of the items from this order are currently in stock at this store.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    state.clearCart();
    int addedItems = 0;
    for (final entry in eligibleToAdd) {
      final prod = entry['product'] as GBProduct;
      final qty = entry['qty'] as int;
      for (int q = 0; q < qty; q++) {
        state.addToCart(prod, _order.storeName);
      }
      addedItems++;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          skippedCount > 0
              ? (loc.isHindi
                  ? '$addedItems उपलब्ध सामग्री कार्ट में जोड़ी गई ($skippedCount स्टॉक में नहीं)'
                  : 'Added $addedItems available items to cart ($skippedCount unavailable). Check cart before checkout.')
              : (loc.isHindi
                  ? 'उपलब्ध सामग्री वर्तमान मूल्य पर कार्ट में जोड़ दी गई है।'
                  : 'Added $addedItems available items at current store prices to your cart.'),
        ),
        backgroundColor: GBColors.success,
      ),
    );
  }

  DateTime? _timelineTimestampForStage(String stageStatus) {
    final normalizedTarget = stageStatus.toUpperCase();
    for (final entry in _order.timeline) {
      final s = entry.status.trim().toUpperCase();
      if (normalizedTarget == 'PLACED' && (s == 'PLACED' || s == 'PENDING')) {
        return entry.timestamp;
      }
      if (normalizedTarget == 'PACKED' && (s == 'PACKED' || s == 'READY_FOR_PICKUP')) {
        return entry.timestamp;
      }
      if (normalizedTarget == 'RUNNER_ASSIGNED' && (s == 'RUNNER_ASSIGNED' || s == 'ASSIGNED')) {
        return entry.timestamp;
      }
      if (s == normalizedTarget) {
        return entry.timestamp;
      }
    }
    if (normalizedTarget == 'PLACED') return _order.placedAt;
    return null;
  }

  int _resolvedStageIndex(String status) {
    switch (status.trim().toUpperCase()) {
      case 'PLACED':
      case 'PENDING':
      case 'CONFIRMED':
        return 0;
      case 'ACCEPTED':
      case 'PREPARING':
        return 1;
      case 'PACKED':
      case 'READY_FOR_PICKUP':
        return 2;
      case 'RUNNER_ASSIGNED':
      case 'ASSIGNED':
        return 3;
      case 'PICKED_UP':
        return 4;
      case 'OUT_FOR_DELIVERY':
        return 5;
      case 'DELIVERED':
        return 6;
      default:
        return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final normStatus = _order.status.trim().toUpperCase();
    final isExceptionalStatus =
        normStatus == 'CANCELLED' || normStatus == 'REJECTED' || normStatus == 'RETURNED';

    final stages = [
      {'status': 'PLACED', 'label': loc.tr('stage_order_placed'), 'icon': Icons.shopping_bag_outlined},
      {'status': 'ACCEPTED', 'label': loc.tr('stage_store_accepted'), 'icon': Icons.storefront_outlined},
      {'status': 'PACKED', 'label': loc.tr('stage_package_ready'), 'icon': Icons.inventory_2_outlined},
      {'status': 'RUNNER_ASSIGNED', 'label': loc.tr('stage_runner_assigned'), 'icon': Icons.person_pin_circle_outlined},
      {'status': 'PICKED_UP', 'label': loc.tr('stage_picked_up'), 'icon': Icons.local_shipping_outlined},
      {'status': 'OUT_FOR_DELIVERY', 'label': loc.tr('stage_out_for_delivery'), 'icon': Icons.delivery_dining},
      {'status': 'DELIVERED', 'label': loc.tr('stage_delivered'), 'icon': Icons.check_circle_outline},
    ];

    final currentStageIndex = _resolvedStageIndex(_order.status);

    final isOutForDelivery = _order.status == 'OUT_FOR_DELIVERY' ||
        _order.status == 'RUNNER_ASSIGNED' ||
        _order.status == 'PICKED_UP';
    final canShowDeliveryPin = !_isOrderClosed &&
        (_order.paymentMethod.trim().toUpperCase() == 'COD' ||
            _order.paymentStatus.trim().toUpperCase() == 'PAID');

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: loc.isHindi ? 'पीछे जाएं' : 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(loc.tr('order_tracking'), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Order ID & Status Header Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${loc.tr('order_id')}${_order.id.length > 8 ? _order.id.substring(0, 8) : _order.id}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withAlpha(25),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _order.status,
                          style: const TextStyle(
                            color: GBColors.primary,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${_order.storeName} • ${_order.deliveryAddress}',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Section 1: 4-Digit Delivery Verification PIN Card
            if (canShowDeliveryPin)
              Container(
                key: const Key('section_delivery_verification_pin'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: GBColors.primary.withAlpha(20),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: GBColors.primary.withAlpha(80)),
                ),
                child: Column(
                  children: [
                    Text(
                      loc.tr('delivery_verification_pin'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GBColors.primary),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _order.deliveryOtp,
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 8,
                        color: GBColors.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      loc.tr('show_otp_to_runner'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87),
                    ),
                  ],
                ),
              ),

            if (canShowDeliveryPin) const SizedBox(height: 16),

            // Section 2: Contact Runner with two divided tabs ([Chat] | [Call])
            if (!_isOrderClosed)
              Container(
                key: const Key('section_contact_runner'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? GBColors.borderDark : GBColors.borderLight,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.support_agent_outlined, color: GBColors.primary, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            loc.tr('contact_runner'),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _hasAssignedRunner
                          ? (_order.runnerName?.isNotEmpty == true
                              ? _order.runnerName!
                              : (loc.isHindi ? 'डिलीवरी पार्टनर असाइन किया गया' : 'Assigned Delivery Partner'))
                          : (loc.isHindi
                              ? 'डिलीवरी पार्टनर असाइन होने के बाद कॉल उपलब्ध होगा'
                              : 'Direct Call unlocks once a runner is assigned'),
                      style: TextStyle(fontSize: 12, color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: GBColors.primary.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              key: const Key('tab_contact_runner_chat'),
                              onTap: _openChatWithPartner,
                              borderRadius: const BorderRadius.horizontal(left: Radius.circular(9)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.chat_bubble_outline, size: 17, color: GBColors.primary),
                                    const SizedBox(width: 6),
                                    Text(
                                      loc.tr('chat'),
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GBColors.primary),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Container(width: 1, height: 38, color: GBColors.primary.withValues(alpha: 0.25)),
                          Expanded(
                            child: InkWell(
                              key: const Key('tab_contact_runner_call'),
                              onTap: _hasAssignedRunner ? _callRunner : null,
                              borderRadius: const BorderRadius.horizontal(right: Radius.circular(9)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.phone_in_talk,
                                      size: 17,
                                      color: _hasAssignedRunner ? GBColors.primary : Colors.grey,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      loc.tr('call'),
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                        color: _hasAssignedRunner ? GBColors.primary : Colors.grey,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

            if (!_isOrderClosed) ...[
              const SizedBox(height: 16),
              // Section 3: Share Live Location (Standalone section underneath Contact Runner)
              Container(
                key: const Key('section_share_live_location'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: _isSharingLiveLocation
                      ? GBColors.success.withValues(alpha: 0.08)
                      : (isDark ? GBColors.cardDark : Colors.white),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _isSharingLiveLocation
                        ? GBColors.success
                        : (isDark ? GBColors.borderDark : GBColors.borderLight),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.share_location,
                          size: 20,
                          color: _isSharingLiveLocation ? GBColors.success : GBColors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _isSharingLiveLocation ? loc.tr('live_location_active') : loc.tr('share_live_location'),
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                              color: _isSharingLiveLocation ? GBColors.success : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _isSharingLiveLocation
                          ? (loc.isHindi
                              ? 'केवल इस सक्रिय ऑर्डर के डिलीवरी पार्टनर के साथ साझा किया जा रहा है। डिलीवरी पूर्ण होने पर यह स्वतः बंद हो जाएगा।'
                              : 'Shared strictly with the assigned runner for this order. Automatically ends on delivery.')
                          : (_hasAssignedRunner
                              ? (loc.isHindi
                                  ? 'सटीक ग्रामीण डिलीवरी के लिए असाइन किए गए डिलीवरी पार्टनर को लाइव लोकेशन साझा करें।'
                                  : 'Share your live location only with your assigned runner for accurate doorstep delivery.')
                              : (loc.isHindi
                                  ? 'डिलीवरी पार्टनर असाइन होने के बाद लाइव लोकेशन शेयर विकल्प सक्रिय होगा।'
                                  : 'Becomes available once a delivery partner is assigned to this order.')),
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        key: const Key('btn_share_live_location_toggle'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isSharingLiveLocation ? GBColors.error : GBColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _isStartingLiveLocation
                            ? null
                            : (_isSharingLiveLocation || _hasAssignedRunner ? _toggleLiveLocationSharing : null),
                        icon: _isStartingLiveLocation
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : Icon(_isSharingLiveLocation ? Icons.stop_circle_outlined : Icons.share_location, size: 18),
                        label: Text(
                          _isSharingLiveLocation ? loc.tr('stop_live_location') : loc.tr('share_live_location'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (isOutForDelivery) ...[
              const SizedBox(height: 16),
              // Assigned Runner Partner Info Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      GBColors.primary.withValues(alpha: 0.08),
                      GBColors.primary.withValues(alpha: 0.03),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: GBColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.two_wheeler, color: Colors.white, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _order.runnerName != null && _order.runnerName!.trim().isNotEmpty
                                ? (loc.isHindi ? 'डिलीवरी साथी: ${_order.runnerName}' : 'Delivery Partner: ${_order.runnerName}')
                                : (loc.isHindi ? 'डिलीवरी साथी असाइन किया गया' : 'Delivery Partner Assigned'),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _order.runnerPhone != null && _order.runnerPhone!.trim().isNotEmpty
                                ? (loc.isHindi
                                    ? 'मोबाइल: ${_order.runnerPhone} • सत्यापित साथी'
                                    : 'Phone: ${_order.runnerPhone} • Verified Partner')
                                : (loc.isHindi ? 'सत्यापित गाँव मित्र डिलीवरी साथी' : 'Verified Gaon Mitra Partner'),
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            loc.isHindi ? 'अनुमानित आगमन: 15-20 मिनट' : 'Estimated arrival: 15-20 mins',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GBColors.primary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),

            // Live Order Timeline — Exact 7 Standard Operational Stages Only (No Payment Confirmed stage)
            Container(
              key: const Key('section_live_order_timeline'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    loc.tr('live_order_timeline'),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  const SizedBox(height: 14),
                  if (isExceptionalStatus) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: GBColors.error.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: GBColors.error.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, color: GBColors.error, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  normStatus == 'CANCELLED'
                                      ? (loc.isHindi ? 'ऑर्डर रद्द किया गया' : 'Order Cancelled')
                                      : (normStatus == 'REJECTED'
                                          ? (loc.isHindi ? 'ऑर्डर अस्वीकार किया गया' : 'Order Rejected')
                                          : (loc.isHindi ? 'ऑर्डर वापस किया गया' : 'Order Returned')),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: GBColors.error),
                                ),
                                if ((_order.cancellationReason ?? '').trim().isNotEmpty)
                                  Text(
                                    _order.cancellationReason!,
                                    style: const TextStyle(fontSize: 12, color: GBColors.error),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  ...List.generate(stages.length, (index) {
                    final stage = stages[index];
                    final stageStatus = stage['status'] as String;
                    final label = stage['label'] as String;
                    final icon = stage['icon'] as IconData;
                    final ts = _timelineTimestampForStage(stageStatus);
                    final isCompleted = !isExceptionalStatus && (index <= currentStageIndex || ts != null);
                    final isCurrent = !isExceptionalStatus && index == currentStageIndex;

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Column(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isCompleted
                                    ? GBColors.primary
                                    : (isDark ? Colors.white10 : Colors.grey.shade200),
                                border: isCurrent
                                    ? Border.all(color: GBColors.primary.withValues(alpha: 0.45), width: 3)
                                    : null,
                              ),
                              child: Icon(
                                isCompleted ? Icons.check : icon,
                                size: 15,
                                color: isCompleted ? Colors.white : Colors.grey,
                              ),
                            ),
                            if (index < stages.length - 1)
                              Container(
                                width: 2,
                                height: 32,
                                color: !isExceptionalStatus && index < currentStageIndex
                                    ? GBColors.primary
                                    : Colors.grey.withAlpha(60),
                              ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: isCurrent ? FontWeight.w800 : (isCompleted ? FontWeight.w600 : FontWeight.w500),
                                      color: isCompleted
                                          ? (isDark ? Colors.white : Colors.black87)
                                          : Colors.grey,
                                    ),
                                  ),
                                ),
                                if (ts != null)
                                  Text(
                                    _formatLocalDateTime(ts, loc.isHindi, includeYear: false),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: isCompleted ? GBColors.primary : Colors.grey,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Complete Itemized Order Details & Bill Summary Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    loc.isHindi ? 'ऑर्डर सामग्री एवं बिल विवरण' : 'Order Items & Bill Details',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: _order.paymentStatus == 'PAID'
                          ? GBColors.success.withAlpha(25)
                          : (_order.paymentStatus == 'FAILED'
                              ? GBColors.error.withAlpha(25)
                              : GBColors.warning.withAlpha(25)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _order.paymentStatus == 'PAID'
                          ? loc.tr('payment_status_paid')
                          : (_order.paymentMethod == 'COD'
                              ? loc.tr('payment_status_cod_pending')
                              : (_order.paymentStatus == 'FAILED'
                                  ? loc.tr('payment_incomplete')
                                  : loc.tr('payment_verification_pending'))),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _order.paymentStatus == 'PAID'
                            ? GBColors.success
                            : (_order.paymentStatus == 'FAILED' ? GBColors.error : GBColors.warning),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${loc.isHindi ? "ऑर्डर का समय" : "Order Placed"}: ${_formatLocalDateTime(_order.placedAt, loc.isHindi)}',
                    style: TextStyle(fontSize: 12, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                  ),
                  const Divider(height: 18),
                  if (_order.items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        loc.isHindi ? 'किराना सामग्री पैक हो रही है' : 'Items being packed',
                        style: const TextStyle(fontSize: 13, color: Colors.grey),
                      ),
                    )
                  else
                    ..._order.items.map((item) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            GBProductImage(
                              imageUrl: item.imageUrl,
                              width: 38,
                              height: 38,
                              borderRadius: 6,
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: GBColors.primary.withAlpha(25),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '${item.quantity}x',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: GBColors.primary),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    loc.isHindi ? item.nameHi : item.nameEn,
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                  Text(
                                    '${item.unit} • ₹${item.unitPrice.toStringAsFixed(0)}',
                                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '₹${item.totalPrice.toStringAsFixed(0)}',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ],
                        ),
                      );
                    }),
                  const Divider(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(loc.isHindi ? 'सामग्री उप-योग' : 'Item Subtotal', style: const TextStyle(fontSize: 12)),
                      Text('₹${_order.subtotal.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(loc.isHindi ? 'डिलीवरी शुल्क' : 'Delivery Fee', style: const TextStyle(fontSize: 12)),
                      Text('₹${_order.deliveryFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(loc.isHindi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee', style: const TextStyle(fontSize: 12)),
                      Text('₹${_order.platformFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  if (_order.codFee > 0) ...[
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(loc.tr('cod_handling_fee'), style: const TextStyle(fontSize: 12)),
                        Text('₹${_order.codFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ],
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        loc.isHindi ? 'कुल राशि' : 'Grand Total',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        '₹${_order.totalAmount.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: GBColors.primary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        _order.paymentMethod == 'COD' ? Icons.payments_outlined : Icons.account_balance_wallet_outlined,
                        size: 16,
                        color: Colors.grey,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${loc.isHindi ? "भुगतान विधि" : "Payment"}: ${_order.paymentMethod == "COD" ? (loc.isHindi ? "कैश ऑन डिलीवरी (COD)" : "Cash on Delivery (COD)") : "Razorpay Online UPI"}',
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                    ],
                  ),
                  if (_order.paymentMethod != 'COD' &&
                      _order.paymentStatus != 'PAID' &&
                      _order.paymentStatus != 'REFUNDED' &&
                      _order.status != 'CANCELLED' &&
                      _order.status != 'DELIVERED') ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            loc.isHindi
                                ? 'ऑनलाइन भुगतान पूरा नहीं हुआ (${_order.paymentStatus})'
                                : 'Online Payment Incomplete (${_order.paymentStatus})',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Colors.amber.shade900),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: GBColors.primary,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                  ),
                                  onPressed: _isProcessingPayment ? null : _retryOnlinePayment,
                                  child: Text(
                                    loc.isHindi ? 'UPI भुगतान करें' : 'Retry UPI',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _isProcessingPayment ? null : _switchOrderToCod,
                                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 8)),
                                  child: Text(
                                    loc.isHindi ? 'COD चुनें' : 'Switch to COD',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _isProcessingPayment ? null : _refreshPaymentStatus,
                              child: Text(
                                loc.isHindi ? 'भुगतान स्थिति रीफ़्रेश करें' : 'Refresh Payment Status',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_order.status == 'CANCELLED') ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.red.withAlpha(20),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.cancel, color: Colors.red, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _order.paymentStatus == 'REFUNDED'
                                  ? (loc.isHindi ? 'ऑर्डर रद्द: रिफ़ंड प्रक्रिया शुरू कर दी गई है।' : 'Order Cancelled: Refund initiated to original source.')
                                  : (loc.isHindi ? 'ऑर्डर रद्द कर दिया गया है।' : 'Order has been cancelled.'),
                              style: const TextStyle(fontSize: 12, color: Colors.red, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 16),

            // 180s Cancellation Section
            if (_order.status == 'PLACED' && _secondsRemaining > 0)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: GBColors.warning.withAlpha(25),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: GBColors.warning.withAlpha(120)),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.timer_outlined, color: GBColors.warning, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            loc.isHindi
                                ? 'ऑर्डर रद्द करने के लिए शेष समय: ${_secondsRemaining} सेकंड'
                                : 'Time remaining to cancel: ${_secondsRemaining}s',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: _isCancelling ? null : _handleCancel,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GBColors.error,
                        side: const BorderSide(color: GBColors.error),
                        minimumSize: const Size.fromHeight(40),
                      ),
                      child: _isCancelling
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: GBColors.error),
                            )
                          : Text(loc.tr('cancel_order')),
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 24),

            // Bottom Actions: Strictly View Receipt and Buy Again stacked vertically full-width
            Column(
              key: const Key('section_order_bottom_actions'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('btn_order_view_receipt'),
                    onPressed: _showCommercialReceiptModal,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GBColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.receipt_long, size: 19),
                    label: Text(
                      loc.isHindi ? 'रसीद देखें' : 'View Receipt',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('btn_order_buy_again'),
                    onPressed: _isBuyingAgain ? null : _buyAgain,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: GBColors.primary,
                      side: const BorderSide(color: GBColors.primary, width: 1.4),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: _isBuyingAgain
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.replay, size: 19),
                    label: Text(
                      loc.isHindi ? 'पुनः ऑर्डर करें' : 'Buy Again',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
