import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/app_state.dart';
import 'order_tracking_screen.dart';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // Payment Options: 'UPI_GPAY', 'UPI_PHONEPE', 'UPI_PAYTM', 'UPI_OTHER', 'COD'
  String _selectedPaymentOption = 'UPI_GPAY';
  bool _isSubmitting = false;
  String? _errorMessage;

  bool get _isOnlinePayment => _selectedPaymentOption.startsWith('UPI_');

  Future<void> _handlePlaceOrder() async {
    if (_isSubmitting) return;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);

    final itemsPayload = state.cartItems
        .map((i) => {'product_id': i.product.id, 'quantity': i.quantity})
        .toList();

    final backendMethod = _isOnlinePayment ? 'ONLINE' : 'COD';

    final response = await state.apiClient.createOrder(
      storeId: state.currentCartStoreId ?? 'str_01',
      deliveryAddressId: state.selectedAddress.id,
      paymentMethod: backendMethod,
      items: itemsPayload,
      customerNotes: 'Apna GaonBazaar Delivery Order',
    );

    if (response.isSuccess && response.data != null && mounted) {
      final order = response.data!;

      if (_isOnlinePayment) {
        final paid = await _processUpiPayment(context, order);
        if (!paid) {
          setState(() {
            _isSubmitting = false;
          });
          return;
        }
      }

      setState(() => _isSubmitting = false);
      state.addOrder(order);
      state.clearCart();

      if (!mounted) return;
      _showOrderSuccessSheet(order);
    } else if (mounted) {
      setState(() {
        _isSubmitting = false;
        _errorMessage = response.errorMessage ?? loc.tr('order_failed');
      });
    }
  }

  Future<bool> _processUpiPayment(BuildContext context, dynamic order) async {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    // 1. Fetch Razorpay order / transaction details from backend
    await state.apiClient.createRazorpayOrder(order.id);
    final orderIdShort = order.id.length >= 8 ? order.id.substring(0, 8) : order.id;

    // Confirmed Approved Merchant UPI Configuration
    const merchantUpi = 'gaonbazaar@icici';
    const merchantName = 'Apna GaonBazaar';
    final amountStr = order.totalAmount.toStringAsFixed(2);
    final txnNote = 'GB Order $orderIdShort';

    final upiQuery =
        'pa=$merchantUpi&pn=${Uri.encodeComponent(merchantName)}&tr=${order.id}&am=$amountStr&cu=INR&tn=${Uri.encodeComponent(txnNote)}';

    Uri targetUri;
    final fallbackUri = Uri.parse('upi://pay?$upiQuery');
    String selectedApp = 'upi';

    switch (_selectedPaymentOption) {
      case 'UPI_GPAY':
        targetUri = Uri.parse('tez://upi/pay?$upiQuery');
        selectedApp = 'gpay';
        break;
      case 'UPI_PHONEPE':
        targetUri = Uri.parse('phonepe://pay?$upiQuery');
        selectedApp = 'phonepe';
        break;
      case 'UPI_PAYTM':
        targetUri = Uri.parse('paytmmp://pay?$upiQuery');
        selectedApp = 'paytm';
        break;
      case 'UPI_OTHER':
      default:
        targetUri = fallbackUri;
        selectedApp = 'upi';
        break;
    }

    // 2. Launch targeted application with fallback to generic UPI intent
    bool launched = false;
    try {
      if (await canLaunchUrl(targetUri)) {
        launched = await launchUrl(targetUri, mode: LaunchMode.externalNonBrowserApplication);
      } else if (targetUri != fallbackUri && await canLaunchUrl(fallbackUri)) {
        launched = await launchUrl(fallbackUri, mode: LaunchMode.externalNonBrowserApplication);
      }
    } catch (_) {
      try {
        if (targetUri != fallbackUri && await canLaunchUrl(fallbackUri)) {
          launched = await launchUrl(fallbackUri, mode: LaunchMode.externalNonBrowserApplication);
        }
      } catch (_) {
        launched = false;
      }
    }

    // Inform backend of UPI intent initiation
    try {
      await state.apiClient.verifyUpiPayment(
        orderId: order.id,
        upiApp: selectedApp,
        amount: order.totalAmount,
      );
    } catch (_) {}

    if (!launched && mounted) {
      // If direct intent failed, show dialog offering switch to COD
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.info_outline, color: GBColors.primary, size: 22),
              const SizedBox(width: 8),
              Text(
                isHi ? 'UPI ऐप नहीं खुला' : 'UPI App Unavailable',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ],
          ),
          content: Text(
            isHi
                ? 'चयनित UPI ऐप शुरू नहीं हो सका। क्या आप कैश ऑन डिलीवरी (COD) चुनना चाहते हैं?'
                : 'Selected UPI application could not be launched. Would you like to switch to Cash on Delivery (COD)?',
            style: const TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('CANCEL'),
              child: Text(isHi ? 'रद्द करें' : 'Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GBColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop('SWITCH_COD'),
              child: Text(isHi ? 'COD में बदलें' : 'Switch to COD'),
            ),
          ],
        ),
      );

      if (choice == 'SWITCH_COD' && mounted) {
        final switchRes = await state.apiClient.switchToCod(order.id);
        if (switchRes.isSuccess) {
          order.paymentMethod = 'COD';
          order.paymentStatus = 'PENDING';
          return true;
        }
      }
      return false;
    }

    // 3. User returned from UPI App — Verification Gate
    if (!mounted) return false;

    final utrController = TextEditingController();
    final verifyChoice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.security, color: GBColors.primary, size: 22),
            const SizedBox(width: 8),
            Text(
              isHi ? 'भुगतान स्थिति सत्यापन' : 'Verify Payment Status',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isHi
                    ? 'क्या आपने अपने UPI ऐप में ₹${order.totalAmount.toStringAsFixed(0)} का भुगतान पूरा कर लिया है?'
                    : 'Did you complete the ₹${order.totalAmount.toStringAsFixed(0)} payment in your UPI app?',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: utrController,
                keyboardType: TextInputType.text,
                decoration: InputDecoration(
                  labelText: isHi ? '12-अंकीय UTR / बैंक संदर्भ (वैकल्पिक)' : '12-digit UTR / Bank Reference (Optional)',
                  hintText: isHi ? 'उदा. 431829103842' : 'e.g. 431829103842',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: Text(
                  isHi
                    ? 'सुरक्षा नोट: UTR दर्ज करने पर स्थिति बैंक सत्यापन प्रक्रियाधीन रहेगी।'
                    : 'Security Notice: Submitting UTR records payment pending merchant bank settlement.',
                  style: TextStyle(fontSize: 11, color: Colors.amber.shade900),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('SWITCH_COD'),
            child: Text(
              isHi ? 'COD में बदलें' : 'Switch to COD',
              style: const TextStyle(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GBColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.of(ctx).pop('CONFIRM_ONLINE'),
            child: Text(isHi ? 'आगे बढ़ें' : 'Confirm & Proceed'),
          ),
        ],
      ),
    );

    if (verifyChoice == 'SWITCH_COD' && mounted) {
      final switchRes = await state.apiClient.switchToCod(order.id);
      if (switchRes.isSuccess) {
        order.paymentMethod = 'COD';
        order.paymentStatus = 'PENDING';
        return true;
      }
    } else if (verifyChoice == 'CONFIRM_ONLINE' && mounted) {
      final utrEntered = utrController.text.trim();
      if (utrEntered.isNotEmpty) {
        await state.apiClient.verifyUpiPayment(
          orderId: order.id,
          utrNumber: utrEntered,
          upiApp: selectedApp,
          amount: order.totalAmount,
        );
      }
      order.paymentMethod = 'UPI';
      order.paymentStatus = 'PENDING_VERIFICATION';
      return true;
    }

    return false;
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
                      Text(
                        loc.tr('delivery_address'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${state.selectedAddress.recipientName} • +91 ${state.selectedAddress.phone}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${state.selectedAddress.village}, ${state.selectedAddress.landmark != null ? (isHi ? "निकट " : "Near ") + state.selectedAddress.landmark! + ", " : ""}${state.selectedAddress.block}, ${state.selectedAddress.district}',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                    ),
                  ),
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
                      Text(
                        isHi ? 'भुगतान विकल्प चुनें' : 'Select Payment Option',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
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

                  // 4. Other UPI Apps
                  _buildPaymentOptionTile(
                    value: 'UPI_OTHER',
                    title: isHi ? 'अन्य UPI ऐप' : 'Other UPI Apps',
                    subtitle: isHi ? 'BHIM, Cred, Amazon Pay या अन्य' : 'BHIM, Cred, Amazon Pay or any bank UPI',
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

                  // 5. Cash on Delivery (COD)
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
                            Text(
                              '${item.product.getLocalizedName(isHi)} x ${item.quantity}',
                              style: const TextStyle(fontSize: 13),
                            ),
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
                      Text(loc.tr('subtotal'), style: const TextStyle(fontSize: 13)),
                      Text('₹${state.cartSubtotal.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(loc.tr('delivery_fee'), style: const TextStyle(fontSize: 13)),
                      Text('₹${state.cartDeliveryFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee', style: const TextStyle(fontSize: 13)),
                      Text('₹${state.cartPlatformFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13)), // Strict ₹3
                    ],
                  ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        loc.tr('total_to_pay'),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                      ),
                      Text(
                        '₹${state.cartTotal.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: GBColors.primary),
                      ),
                    ],
                  ),
                ],
              ),
            ),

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
                  ? (isHi ? 'अभी भुगतान करें (₹${state.cartTotal.toStringAsFixed(0)})' : 'Pay Now (₹${state.cartTotal.toStringAsFixed(0)})')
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
