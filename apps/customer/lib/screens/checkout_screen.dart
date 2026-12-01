import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/razorpay_checkout_helper.dart';
import '../state/app_state.dart';
import 'map_picker_screen.dart';
import 'order_tracking_screen.dart';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // Payment Options: 'UPI_GPAY', 'UPI_PHONEPE', 'UPI_PAYTM', 'UPI_OTHER', 'CARD', 'NETBANKING', 'COD'
  String _selectedPaymentOption = 'UPI_GPAY';
  bool _saveAsPreferred = false;
  bool _prefLoaded = false;
  bool _isSubmitting = false;
  bool _isCheckingStatus = false;
  bool _isSwitchingToCod = false;
  String? _errorMessage;
  GBOrder? _pendingOnlineOrder;
  String? _pendingStatusNote;
  final RazorpayCheckoutHelper _razorpayHelper = RazorpayCheckoutHelper();

  bool get _isOnlinePayment => _selectedPaymentOption != 'COD';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_prefLoaded) {
      _prefLoaded = true;
      final state = AppStateProvider.of(context);
      final savedPref = state.preferredPaymentMethod;
      if (savedPref != null && savedPref.isNotEmpty) {
        _selectedPaymentOption = savedPref;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) state.fetchCustomerPaymentPreferences();
      });
    }
  }

  @override
  void dispose() {
    _razorpayHelper.dispose();
    super.dispose();
  }

  String _selectedAppDisplayName(bool isHi) {
    switch (_selectedPaymentOption) {
      case 'UPI_GPAY':
        return 'Google Pay';
      case 'UPI_PHONEPE':
        return 'PhonePe';
      case 'UPI_PAYTM':
        return 'Paytm';
      default:
        return isHi ? 'UPI ऐप' : 'UPI App';
    }
  }

  Future<bool> _ensureSelectedUpiAppOrAlternative(BuildContext context) async {
    if (!_selectedPaymentOption.startsWith('UPI_') || _selectedPaymentOption == 'UPI_OTHER') {
      return true;
    }
    final isInstalled = await UpiAppAvailability.isSelectedAppInstalled(_selectedPaymentOption);
    if (isInstalled || !mounted) {
      return true;
    }

    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final appName = _selectedAppDisplayName(isHi);

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.info_outline, color: GBColors.primary, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isHi ? '$appName उपलब्ध नहीं है' : '$appName Not Installed',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
          ],
        ),
        content: Text(
          isHi
              ? 'आपके फ़ोन में $appName ऐप इंस्टॉल नहीं है। आप Razorpay के माध्यम से अन्य UPI ऐप से भुगतान कर सकते हैं या कैश ऑन डिलीवरी (COD) चुन सकते हैं।'
              : '$appName is not installed on this device. You can pay using another installed UPI app via Razorpay or switch to Cash on Delivery (COD).',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('CANCEL'),
            child: Text(isHi ? 'रद्द करें' : 'Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('USE_COD'),
            child: Text(isHi ? 'COD चुनें' : 'Use COD'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop('USE_OTHER_UPI'),
            child: Text(isHi ? 'अन्य UPI ऐप' : 'Other UPI Apps'),
          ),
        ],
      ),
    );

    if (choice == 'USE_OTHER_UPI') {
      setState(() => _selectedPaymentOption = 'UPI_OTHER');
      return true;
    }
    if (choice == 'USE_COD') {
      setState(() => _selectedPaymentOption = 'COD');
      if (_pendingOnlineOrder != null) {
        await _switchPendingOrderToCod();
      }
      return false;
    }
    return false;
  }

  Future<void> _handlePlaceOrder() async {
    if (_isSubmitting) return;

    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final state = AppStateProvider.of(context);

    // Require a valid saved delivery address (first-time customers route cleanly to MapPickerScreen)
    if (!state.hasConfirmedAddress) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const MapPickerScreen()),
      );
      if (!mounted || !state.hasConfirmedAddress) return;
    }

    final storeId = state.currentCartStoreId;
    if (storeId == null || storeId.isEmpty) {
      setState(() {
        _errorMessage = isHi
            ? 'दुकान की जानकारी उपलब्ध नहीं है। कृपया होम से सामान पुनः जोड़ें।'
            : 'Store information missing. Please re-add items from the store.';
      });
      return;
    }

    // Prevent ordering again cleanly if an online order is already pending retry and user chose COD
    if (_pendingOnlineOrder != null && !_isOnlinePayment) {
      await _switchPendingOrderToCod();
      return;
    }

    if (_isOnlinePayment) {
      final proceed = await _ensureSelectedUpiAppOrAlternative(context);
      if (!proceed || !mounted) return;
      if (!_isOnlinePayment) return;
    }

    if (_saveAsPreferred) {
      state.updateCustomerPaymentPreferences(preferredMethod: _selectedPaymentOption);
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _pendingStatusNote = null;
    });

    GBOrder? targetOrder = _pendingOnlineOrder;

    if (targetOrder == null) {
      final itemsPayload = state.cartItems
          .map((i) => {'product_id': i.product.id, 'quantity': i.quantity})
          .toList();
      final backendMethod = _isOnlinePayment ? 'ONLINE' : 'COD';

      final response = await state.apiClient.createOrder(
        storeId: storeId,
        deliveryAddressId: state.selectedAddress.id,
        paymentMethod: backendMethod,
        items: itemsPayload,
        customerNotes: 'Apna GaonBazaar Delivery Order',
      );

      if (!response.isSuccess || response.data == null) {
        if (mounted) {
          setState(() {
            _isSubmitting = false;
            _errorMessage = response.errorMessage ?? loc.tr('order_failed');
          });
        }
        return;
      }
      targetOrder = response.data!;
      state.upsertOrder(targetOrder);
    }

    if (!_isOnlinePayment) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _pendingOnlineOrder = null;
      });
      state.clearCart();
      _showOrderSuccessSheet(targetOrder);
      return;
    }

    // Online payment path via official Razorpay UPI integration
    setState(() => _pendingOnlineOrder = targetOrder);

    final outcome = await _razorpayHelper.payForOrder(
      apiClient: state.apiClient,
      order: targetOrder,
      customerName: state.currentUser?.name ?? state.selectedAddress.recipientName,
      customerPhone: state.currentUser?.phone ?? state.selectedAddress.phone,
      preferredMethod: _selectedPaymentOption,
    );

    if (!mounted) return;

    if (outcome.paid) {
      final finalOrder = outcome.updatedOrder ??
          targetOrder.copyWith(
            paymentMethod: 'ONLINE',
            paymentStatus: 'PAID',
            status: targetOrder.status == 'PLACED' ? 'CONFIRMED' : targetOrder.status,
            transactionId: outcome.paymentId,
          );
      state.upsertOrder(finalOrder);
      state.clearCart();
      setState(() {
        _isSubmitting = false;
        _pendingOnlineOrder = null;
        _pendingStatusNote = null;
      });
      _showOrderSuccessSheet(finalOrder);
    } else {
      // Preserve unpaid order safely in backend & state so customer can retry or switch to COD without double-ordering
      final refreshed = await state.apiClient.getOrderDetails(targetOrder.id);
      if (refreshed.isSuccess && refreshed.data != null) {
        targetOrder = refreshed.data!;
        state.upsertOrder(targetOrder);
      }
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _pendingOnlineOrder = targetOrder;
        _pendingStatusNote = outcome.message ??
            (isHi
                ? 'भुगतान अभी पूरा नहीं हुआ है। आपका ऑर्डर सुरक्षित है — आप पुनः भुगतान कर सकते हैं या COD चुन सकते हैं।'
                : 'Payment not completed yet. Your order is saved safely — retry UPI payment or switch to Cash on Delivery.');
      });
    }
  }

  Future<void> _refreshPendingPaymentStatus() async {
    final pending = _pendingOnlineOrder;
    if (pending == null || _isCheckingStatus) return;

    setState(() => _isCheckingStatus = true);
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    final pollRes = await state.apiClient.getUpiStatus(pending.id);
    final detailsRes = await state.apiClient.getOrderDetails(pending.id);
    if (!mounted) return;

    setState(() => _isCheckingStatus = false);

    final status = (pollRes.data?['payment_status'] as String?) ?? detailsRes.data?.paymentStatus ?? pending.paymentStatus;
    if (status == 'PAID') {
      final paidOrder = detailsRes.data ??
          pending.copyWith(
            paymentStatus: 'PAID',
            paymentMethod: 'ONLINE',
            status: pending.status == 'PLACED' ? 'CONFIRMED' : pending.status,
          );
      state.upsertOrder(paidOrder);
      state.clearCart();
      setState(() {
        _pendingOnlineOrder = null;
        _pendingStatusNote = null;
      });
      _showOrderSuccessSheet(paidOrder);
    } else {
      if (detailsRes.isSuccess && detailsRes.data != null) {
        _pendingOnlineOrder = detailsRes.data!;
        state.upsertOrder(detailsRes.data!);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'वर्तमान भुगतान स्थिति: $status — कृपया भुगतान पूरा करें या COD चुनें।'
                : 'Current payment status: $status — retry UPI or switch to COD.',
          ),
        ),
      );
    }
  }

  Future<void> _switchPendingOrderToCod() async {
    final pending = _pendingOnlineOrder;
    if (pending == null || _isSwitchingToCod) return;

    setState(() {
      _isSwitchingToCod = true;
      _errorMessage = null;
    });

    final state = AppStateProvider.of(context);
    final res = await state.apiClient.switchToCod(pending.id);
    if (!mounted) return;

    if (res.isSuccess) {
      final refreshed = await state.apiClient.getOrderDetails(pending.id);
      final codOrder = refreshed.isSuccess && refreshed.data != null
          ? refreshed.data!
          : pending.copyWith(paymentMethod: 'COD', paymentStatus: 'PENDING');
      state.upsertOrder(codOrder);
      state.clearCart();
      setState(() {
        _isSwitchingToCod = false;
        _pendingOnlineOrder = null;
        _pendingStatusNote = null;
      });
      _showOrderSuccessSheet(codOrder);
      return;
    }

    // If 409 because payment already captured concurrently, refresh and confirm PAID
    final refreshed = await state.apiClient.getOrderDetails(pending.id);
    if (!mounted) return;
    setState(() => _isSwitchingToCod = false);

    if (refreshed.isSuccess && refreshed.data != null && refreshed.data!.paymentStatus == 'PAID') {
      state.upsertOrder(refreshed.data!);
      state.clearCart();
      setState(() {
        _pendingOnlineOrder = null;
        _pendingStatusNote = null;
      });
      _showOrderSuccessSheet(refreshed.data!);
      return;
    }

    setState(() {
      _errorMessage = res.errorMessage ?? 'Unable to switch order to COD';
    });
  }

  void _showOrderSuccessSheet(dynamic order) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: GBColors.primary,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.check, size: 40, color: Colors.white),
            ),
            const SizedBox(height: 16),
            Text(
              loc.tr('order_success'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 6),
            Text(
              isHi
                  ? 'आपका ऑर्डर दर्ज कर लिया गया है (30-60 मिनट में डिलीवरी)'
                  : 'Your order has been placed (30-60 min delivery target)',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: GBColors.primary.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                isHi
                    ? 'डिलीवरी पिन: ${order.deliveryOtp}'
                    : 'Delivery PIN: ${order.deliveryOtp}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: GBColors.primary,
                ),
              ),
            ),
            const SizedBox(height: 24),
            GBPrimaryButton(
              label: isHi ? 'लाइव ट्रैकिंग देखें' : 'Track Live Order',
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (_) => OrderTrackingScreen(order: order),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentOptionTile({
    required String value,
    required String title,
    required String subtitle,
    required Widget leadingIcon,
    required bool isDark,
  }) {
    final isSelected = _selectedPaymentOption == value;

    return InkWell(
      onTap: () => setState(() => _selectedPaymentOption = value),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? GBColors.primary.withOpacity(isDark ? 0.15 : 0.06)
              : (isDark ? GBColors.cardDark : Colors.white),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? GBColors.primary
                : (isDark ? GBColors.borderDark : GBColors.borderLight),
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          children: [
            // Circular Radio Selector
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? GBColors.primary : Colors.grey.shade400,
                  width: 2,
                ),
              ),
              child: isSelected
                  ? Center(
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: GBColors.primary,
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 12),

            // Payment App Icon
            leadingIcon,
            const SizedBox(width: 12),

            // Title & Subtitle
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w700,
                      fontSize: 14,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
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

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHi ? 'चेकआउट' : 'Checkout',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Delivery Address card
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
                    children: [
                      const Icon(Icons.location_on, color: GBColors.primary, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          loc.tr('delivery_address'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const MapPickerScreen()),
                          );
                        },
                        child: Text(
                          state.hasConfirmedAddress
                              ? (isHi ? 'बदलें' : 'Change')
                              : (isHi ? 'पता जोड़ें' : 'Add Address'),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (!state.hasConfirmedAddress)
                    Text(
                      isHi
                          ? 'ऑर्डर देने के लिए कृपया पहले अपना डिलीवरी पता चुनें या सहेजें।'
                          : 'No saved delivery address yet. Tap Add Address to continue checkout.',
                      style: const TextStyle(fontSize: 12, color: GBColors.warning, fontWeight: FontWeight.w600),
                    )
                  else ...[
                    if (state.selectedAddress.recipientName.trim().isNotEmpty ||
                        state.selectedAddress.phone.trim().isNotEmpty) ...[
                      Text(
                        [
                          if (state.selectedAddress.recipientName.trim().isNotEmpty)
                            state.selectedAddress.recipientName.trim(),
                          if (state.selectedAddress.phone.trim().isNotEmpty)
                            '+91 ${state.selectedAddress.phone.trim()}',
                        ].join(' • '),
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      state.selectedAddress.readableAddress,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Flipkart-Style Vertical Payment Options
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
                          isHi ? 'भुगतान विकल्प चुनें' : 'Select Payment Option',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: GBColors.primary.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isHi ? '100% सुरक्षित' : '100% Secure',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: GBColors.primary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 1. Google Pay
                  _buildPaymentOptionTile(
                    value: 'UPI_GPAY',
                    title: 'Google Pay',
                    subtitle: isHi ? 'GPay ऐप से तुरंत भुगतान करें' : 'Pay instantly via Google Pay UPI',
                    leadingIcon: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Center(
                        child: Text(
                          'G',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.blue),
                        ),
                      ),
                    ),
                    isDark: isDark,
                  ),

                  // 2. PhonePe
                  _buildPaymentOptionTile(
                    value: 'UPI_PHONEPE',
                    title: 'PhonePe',
                    subtitle: isHi ? 'PhonePe ऐप से UPI भुगतान' : 'Pay directly via PhonePe UPI',
                    leadingIcon: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.purple.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Center(
                        child: Text(
                          'पे',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.purple),
                        ),
                      ),
                    ),
                    isDark: isDark,
                  ),

                  // 3. Paytm
                  _buildPaymentOptionTile(
                    value: 'UPI_PAYTM',
                    title: 'Paytm UPI',
                    subtitle: isHi ? 'Paytm वॉलेट या बैंक UPI' : 'Pay via Paytm UPI or Wallet',
                    leadingIcon: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.cyan.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Center(
                        child: Text(
                          'Py',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.cyan),
                        ),
                      ),
                    ),
                    isDark: isDark,
                  ),

                  // 4. Other UPI Apps / Saved VPA
                  _buildPaymentOptionTile(
                    value: 'UPI_OTHER',
                    title: isHi ? 'अन्य UPI ऐप / UPI ID' : 'Other UPI Apps / UPI ID',
                    subtitle: state.savedUpiId != null
                        ? (isHi ? 'सहेजी गई ID: ${state.savedUpiId}' : 'Saved VPA: ${state.savedUpiId}')
                        : (isHi ? 'BHIM, Cred, Amazon Pay या VPA द्वारा' : 'BHIM, Cred, Amazon Pay or any bank UPI'),
                    leadingIcon: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.qr_code_2, size: 20, color: Colors.orange),
                    ),
                    isDark: isDark,
                  ),

                  // 5. Debit / Credit Cards
                  _buildPaymentOptionTile(
                    value: 'CARD',
                    title: isHi ? 'डेबिट / क्रेडिट कार्ड' : 'Debit / Credit Card',
                    subtitle: isHi ? 'Visa, Mastercard, RuPay (Razorpay सुरक्षित)' : 'Visa, Mastercard, RuPay via Razorpay',
                    leadingIcon: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.indigo.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.credit_card, size: 20, color: Colors.indigo),
                    ),
                    isDark: isDark,
                  ),

                  // 6. NetBanking
                  _buildPaymentOptionTile(
                    value: 'NETBANKING',
                    title: isHi ? 'नेटबैंकिंग' : 'NetBanking',
                    subtitle: isHi ? 'SBI, HDFC, ICICI व प्रमुख बैंक' : 'Major Indian banks supported via Razorpay',
                    leadingIcon: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.account_balance, size: 20, color: Colors.teal),
                    ),
                    isDark: isDark,
                  ),

                  // 7. Cash on Delivery (COD)
                  _buildPaymentOptionTile(
                    value: 'COD',
                    title: isHi ? 'कैश ऑन डिलीवरी (COD)' : 'Cash on Delivery (COD)',
                    subtitle: isHi ? 'सामान मिलने पर डिलीवरी साथी को नकद दें' : 'Pay cash to Runner upon home delivery',
                    leadingIcon: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.payments_outlined, size: 20, color: GBColors.primary),
                    ),
                    isDark: isDark,
                  ),

                  Material(
                    color: Colors.transparent,
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: _saveAsPreferred,
                      activeColor: GBColors.primary,
                      onChanged: (val) => setState(() => _saveAsPreferred = val ?? false),
                      title: Text(
                        isHi ? 'इसे मेरा पसंदीदा भुगतान तरीका बनाएं' : 'Save as my preferred payment method',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Order items summary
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
                    isHi
                        ? 'सामान सूची (${state.cartCount} सामग्री)'
                        : 'Item Summary (${state.cartCount} items)',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  const SizedBox(height: 10),
                  ...state.cartItems.map((item) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '${item.product.getLocalizedName(isHi)} x ${item.quantity}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '₹${item.totalPrice.toStringAsFixed(0)}',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ],
                        ),
                      )),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text(loc.tr('subtotal'), style: const TextStyle(fontSize: 13))),
                      Text('₹${state.cartSubtotal.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text(loc.tr('delivery_fee'), style: const TextStyle(fontSize: 13))),
                      Text('₹${state.cartDeliveryFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text(isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee', style: const TextStyle(fontSize: 13))),
                      Text('₹${state.cartPlatformFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13)), // Strict ₹3
                    ],
                  ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          loc.tr('total_to_pay'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '₹${state.cartTotal.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: GBColors.primary),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (_pendingOnlineOrder != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.pending_actions, color: Colors.amber.shade900, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isHi
                                ? 'ऑर्डर सुरक्षित है • भुगतान स्थिति: ${_pendingOnlineOrder!.paymentStatus}'
                                : 'Order Preserved • Payment Status: ${_pendingOnlineOrder!.paymentStatus}',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Colors.amber.shade900),
                          ),
                        ),
                      ],
                    ),
                    if (_pendingStatusNote != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _pendingStatusNote!,
                        style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isCheckingStatus ? null : _refreshPendingPaymentStatus,
                            child: Text(
                              _isCheckingStatus
                                  ? (isHi ? 'जांच...' : 'Checking...')
                                  : (isHi ? 'स्थिति जांचें' : 'Verify Status'),
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: GBColors.primary,
                              side: const BorderSide(color: GBColors.primary),
                            ),
                            onPressed: _isSwitchingToCod ? null : _switchPendingOrderToCod,
                            child: Text(
                              _isSwitchingToCod
                                  ? (isHi ? 'बदल रहा...' : 'Switching...')
                                  : (isHi ? 'COD में बदलें' : 'Switch to COD'),
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorMessage!,
                style: const TextStyle(color: GBColors.error, fontSize: 13),
              ),
            ],

            const SizedBox(height: 24),

            GBPrimaryButton(
              label: _isOnlinePayment
                  ? (_pendingOnlineOrder != null
                      ? (isHi
                          ? 'UPI भुगतान पुनः प्रयास करें (₹${state.cartTotal.toStringAsFixed(0)})'
                          : 'Retry UPI Payment (₹${state.cartTotal.toStringAsFixed(0)})')
                      : (isHi
                          ? 'अभी भुगतान करें (₹${state.cartTotal.toStringAsFixed(0)})'
                          : 'Pay Now (₹${state.cartTotal.toStringAsFixed(0)})'))
                  : (isHi ? 'ऑर्डर दर्ज करें (COD)' : 'Place Order (COD)'),
              isLoading: _isSubmitting,
              onPressed: _handlePlaceOrder,
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
