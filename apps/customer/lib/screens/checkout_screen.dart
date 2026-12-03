import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/razorpay_checkout_helper.dart';
import '../state/app_state.dart';
import 'map_picker_screen.dart';
import 'order_tracking_screen.dart';

class CheckoutScreen extends StatefulWidget {
  final String? initialSection;
  final bool openAddCardImmediately;

  const CheckoutScreen({
    super.key,
    this.initialSection,
    this.openAddCardImmediately = false,
  });

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // Accordion Sections: 'UPI', 'CARD', 'COD'
  // Selected Payment Option: 'UPI_GPAY', 'UPI_PHONEPE', 'UPI_PAYTM', 'UPI_OTHER', 'UPI_STANDARD', 'CARD', 'COD'
  String _expandedSection = 'UPI';
  String _selectedUpiSubOption = 'UPI_GPAY';
  String _selectedPaymentOption = 'UPI_GPAY';
  bool _prefLoaded = false;
  bool _openedInitialCardFlow = false;
  bool _loadingUpiApps = true;
  bool _loadingCards = false;
  bool _tokenizedCardsSupported = true;
  bool _saveNewCardConsent = true;
  bool _pendingVerificationFlag = false;
  String? _cardsNote;
  List<Map<String, dynamic>> _savedCards = [];
  String? _selectedCardTokenId; // null => Add New Card via Razorpay
  List<DetectedUpiApp> _detectedUpiApps = const [];
  String? _selectedOtherPackage;
  bool _isSubmitting = false;
  bool _isCheckingStatus = false;
  bool _isSwitchingToCod = false;
  String? _errorMessage;
  GBOrder? _pendingOnlineOrder;
  String? _pendingStatusNote;
  String _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
  final RazorpayCheckoutHelper _razorpayHelper = RazorpayCheckoutHelper();

  String _buildIdempotencyKey(CustomerAppState state, String storeId) {
    final sortedItems = List<GBCartItem>.from(state.cartItems)
      ..sort((a, b) => a.product.id.compareTo(b.product.id));
    final itemsSig = sortedItems.map((i) => '${i.product.id}:${i.quantity}').join(',');
    return 'gb_${storeId}_${state.selectedAddress.id}_${itemsSig}_$_attemptSalt';
  }

  bool get _isOnlinePayment => _expandedSection != 'COD' && _selectedPaymentOption != 'COD';

  bool _hasInstalledOption(String optionKey) {
    return _detectedUpiApps.any((a) => a.optionKey == optionKey);
  }

  DetectedUpiApp? _findAppByOption(String optionKey) {
    for (final a in _detectedUpiApps) {
      if (a.optionKey == optionKey) return a;
    }
    return null;
  }

  List<DetectedUpiApp> _otherInstalledApps() {
    return _detectedUpiApps.where((a) => a.optionKey == null).toList();
  }

  String? _resolvedTargetPackage() {
    if (!_selectedPaymentOption.startsWith('UPI_')) return null;
    if (_selectedPaymentOption == 'UPI_OTHER') {
      final others = _otherInstalledApps();
      if (_selectedOtherPackage != null && others.any((a) => a.packageName == _selectedOtherPackage)) {
        return _selectedOtherPackage;
      }
      return others.isNotEmpty ? others.first.packageName : null;
    }
    for (final app in _detectedUpiApps) {
      if (app.optionKey == _selectedPaymentOption) {
        return app.packageName;
      }
    }
    return UpiAppAvailability.knownPackages[_selectedPaymentOption];
  }

  Future<void> _detectUpiApps(CustomerAppState state) async {
    final apps = await UpiAppAvailability.getInstalledUpiApps();
    if (!mounted) return;
    final preferred = state.preferredPaymentMethod;
    setState(() {
      _detectedUpiApps = apps;
      _loadingUpiApps = false;
      final others = _otherInstalledApps();
      if (_selectedOtherPackage == null && others.isNotEmpty) {
        _selectedOtherPackage = others.first.packageName;
      }

      if (apps.isNotEmpty) {
        _selectedUpiSubOption = apps.first.optionKey ?? 'UPI_OTHER';
      } else {
        _selectedUpiSubOption = 'UPI_STANDARD';
      }

      if (preferred != null && preferred.isNotEmpty) {
        if (preferred == 'COD') {
          _expandedSection = 'COD';
          _selectedPaymentOption = 'COD';
          return;
        }
        if (preferred == 'CARD') {
          _expandedSection = 'CARD';
          _selectedPaymentOption = 'CARD';
          return;
        }
        if (preferred.startsWith('UPI_') &&
            (_hasInstalledOption(preferred) || (preferred == 'UPI_OTHER' && others.isNotEmpty))) {
          _expandedSection = 'UPI';
          _selectedUpiSubOption = preferred;
          _selectedPaymentOption = preferred;
          return;
        }
      }
      _expandedSection = 'UPI';
      _selectedPaymentOption = _selectedUpiSubOption;
    });
  }

  Future<void> _loadSavedCards(CustomerAppState state) async {
    if (state.authToken == null) return;
    setState(() => _loadingCards = true);
    final cardsRes = await state.apiClient.getSavedCards();
    if (!mounted) return;
    setState(() {
      _loadingCards = false;
      if (cardsRes.isSuccess && cardsRes.data != null) {
        _tokenizedCardsSupported = cardsRes.data!['tokenized_cards_supported'] != false;
        _savedCards = ((cardsRes.data!['cards'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _cardsNote = cardsRes.data!['note']?.toString();
        if (_savedCards.isNotEmpty && _selectedCardTokenId == null) {
          _selectedCardTokenId = _savedCards.first['token_id']?.toString();
        }
      } else {
        _tokenizedCardsSupported = false;
        _savedCards = [];
        _cardsNote = cardsRes.errorMessage;
      }
    });
  }

  void _selectAccordionSection(String section) {
    setState(() {
      _expandedSection = section;
      if (section == 'UPI') {
        _selectedPaymentOption = _selectedUpiSubOption;
      } else if (section == 'CARD') {
        _selectedPaymentOption = 'CARD';
      } else {
        _selectedPaymentOption = 'COD';
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_prefLoaded) {
      _prefLoaded = true;
      final state = AppStateProvider.of(context);
      final savedPref = widget.initialSection ?? state.preferredPaymentMethod;
      if (savedPref == 'COD') {
        _expandedSection = 'COD';
        _selectedPaymentOption = 'COD';
      } else if (savedPref == 'CARD') {
        _expandedSection = 'CARD';
        _selectedPaymentOption = 'CARD';
      } else if (savedPref != null && savedPref.startsWith('UPI_')) {
        _expandedSection = 'UPI';
        _selectedUpiSubOption = savedPref;
        _selectedPaymentOption = savedPref;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          state.fetchCustomerPaymentPreferences();
          state.fetchPendingPaymentVerifications();
          _detectUpiApps(state);
          _loadSavedCards(state);
          if (widget.openAddCardImmediately && !_openedInitialCardFlow) {
            _openedInitialCardFlow = true;
            _handlePlaceOrder(forceNewCardFlow: true);
          }
        }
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
    if (!_selectedPaymentOption.startsWith('UPI_') ||
        _selectedPaymentOption == 'UPI_OTHER' ||
        _selectedPaymentOption == 'UPI_STANDARD') {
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

  Future<void> _handlePlaceOrder({bool forceNewCardFlow = false}) async {
    if (_isSubmitting) return;
    if (forceNewCardFlow) {
      setState(() {
        _expandedSection = 'CARD';
        _selectedPaymentOption = 'CARD';
        _selectedCardTokenId = null;
      });
    }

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

    // Enforce 8.0 km store delivery radius at checkout (while allowing saving any address)
    try {
      final servCheck = await state.apiClient.checkAddressServiceability(
        latitude: state.selectedAddress.latitude,
        longitude: state.selectedAddress.longitude,
        storeId: storeId,
      );
      if (!mounted) return;
      if (servCheck.isSuccess &&
          servCheck.data != null &&
          servCheck.data!.containsKey('is_serviceable') &&
          servCheck.data!['is_serviceable'] == false) {
        setState(() {
          _errorMessage = isHi
              ? 'इस पते पर डिलीवरी उपलब्ध नहीं है। कृपया दूसरा स्टोर या डिलीवरी पता चुनें।'
              : 'Delivery unavailable at this address. Please choose another store or delivery location.';
        });
        return;
      }
    } catch (_) {}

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
        idempotencyKey: _buildIdempotencyKey(state, storeId),
      );

      if (!response.isSuccess || response.data == null) {
        if (mounted) {
          final rawErr = response.errorMessage ?? '';
          final lowErr = rawErr.toLowerCase();
          final isGeoErr = lowErr.contains('8 km') ||
              lowErr.contains('8.0') ||
              lowErr.contains('radius') ||
              lowErr.contains('distance') ||
              lowErr.contains('outside') ||
              lowErr.contains('दायरे') ||
              lowErr.contains('किमी');
          setState(() {
            _isSubmitting = false;
            _errorMessage = isGeoErr
                ? (isHi
                    ? 'इस पते पर डिलीवरी उपलब्ध नहीं है। कृपया दूसरा स्टोर या डिलीवरी पता चुनें।'
                    : 'Delivery unavailable at this address. Please choose another store or delivery location.')
                : (rawErr.isNotEmpty ? rawErr : loc.tr('order_failed'));
          });
        }
        return;
      }
      targetOrder = response.data!;
      // CRITICAL (Part 1): Confirm into Customer My Orders ONLY for explicit COD.
      // Unpaid ONLINE payment intents MUST NOT enter My Orders until Razorpay verification succeeds.
      if (!_isOnlinePayment) {
        state.upsertOrder(targetOrder);
      }
    }

    if (!_isOnlinePayment) {
      if (!mounted) return;
      _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
      setState(() {
        _isSubmitting = false;
        _pendingOnlineOrder = null;
        _pendingVerificationFlag = false;
      });
      state.clearCart();
      _showOrderSuccessSheet(targetOrder);
      return;
    }

    // Direct UPI App Intent via Razorpay Custom UI (or Standard Checkout for Card / Other UPI)
    setState(() => _pendingOnlineOrder = targetOrder);

    final useStandardForOtherUpi = _selectedPaymentOption == 'UPI_STANDARD' ||
        (_selectedPaymentOption == 'UPI_OTHER' && _otherInstalledApps().isEmpty);

    var outcome = await _razorpayHelper.payForOrder(
      apiClient: state.apiClient,
      order: targetOrder,
      customerName: state.currentUser?.name ?? state.selectedAddress.recipientName,
      customerPhone: state.currentUser?.phone ?? state.selectedAddress.phone,
      customerEmail: state.currentUser?.email,
      preferredMethod: _selectedPaymentOption,
      targetUpiPackageName: _resolvedTargetPackage(),
      savedCardTokenId: _selectedPaymentOption == 'CARD' ? _selectedCardTokenId : null,
      saveCard: _selectedPaymentOption == 'CARD' && _selectedCardTokenId == null ? _saveNewCardConsent : false,
      forceStandardFallback: useStandardForOtherUpi || _selectedPaymentOption == 'CARD',
    );

    if (!mounted) return;

    if (!outcome.paid && outcome.customUiUnsupported) {
      final fallbackAction = await _showDirectUpiUnavailableDialog(context, outcome.message, isHi);
      if (!mounted) return;
      if (fallbackAction == 'USE_COD') {
        setState(() {
          _isSubmitting = false;
          _selectedPaymentOption = 'COD';
        });
        await _switchPendingOrderToCod();
        return;
      }
      if (fallbackAction == 'USE_STANDARD') {
        outcome = await _razorpayHelper.payForOrder(
          apiClient: state.apiClient,
          order: targetOrder,
          customerName: state.currentUser?.name ?? state.selectedAddress.recipientName,
          customerPhone: state.currentUser?.phone ?? state.selectedAddress.phone,
          customerEmail: state.currentUser?.email,
          preferredMethod: _selectedPaymentOption,
          saveCard: _selectedPaymentOption == 'CARD' && _selectedCardTokenId == null ? _saveNewCardConsent : false,
          forceStandardFallback: true,
        );
        if (!mounted) return;
      }
    }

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
      _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
      setState(() {
        _isSubmitting = false;
        _pendingOnlineOrder = null;
        _pendingStatusNote = null;
        _pendingVerificationFlag = false;
      });
      _showOrderSuccessSheet(finalOrder);
    } else {
      // NEVER add unpaid/failed/incomplete online attempt to Customer My Orders!
      // Preserve cart & selected address intact; allow safe retry or explicit COD switch on Checkout.
      final statusPoll = await state.apiClient.getUpiStatus(targetOrder.id);
      if (statusPoll.isSuccess && statusPoll.data?['payment_status'] == 'PAID') {
        final confirmedOrder = (await state.apiClient.getOrderDetails(targetOrder.id)).data ??
            targetOrder.copyWith(
              paymentMethod: 'ONLINE',
              paymentStatus: 'PAID',
              status: targetOrder.status == 'PLACED' ? 'CONFIRMED' : targetOrder.status,
              transactionId: statusPoll.data?['transaction_id'] as String?,
            );
        if (!mounted) return;
        state.upsertOrder(confirmedOrder);
        state.clearCart();
        _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
        setState(() {
          _isSubmitting = false;
          _pendingOnlineOrder = null;
          _pendingStatusNote = null;
          _pendingVerificationFlag = false;
        });
        _showOrderSuccessSheet(confirmedOrder);
        return;
      }
      final updatedPayStatus = (statusPoll.data?['payment_status']?.toString()) ??
          (outcome.pendingConfirmation ? 'PENDING_VERIFICATION' : 'FAILED');
      targetOrder = targetOrder.copyWith(paymentStatus: updatedPayStatus);
      state.fetchPendingPaymentVerifications();
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _pendingOnlineOrder = targetOrder;
        _pendingVerificationFlag = outcome.pendingConfirmation || updatedPayStatus == 'PENDING_VERIFICATION';
        _pendingStatusNote = outcome.message ??
            (_pendingVerificationFlag
                ? (isHi
                    ? 'भुगतान सत्यापन लंबित है। बैंक/Razorpay से पुष्टि मिलते ही ऑर्डर स्वतः सक्रिय होगा।'
                    : 'Payment verification pending. Once confirmed by your bank/Razorpay, your order activates automatically.')
                : (isHi
                    ? 'ऑनलाइन भुगतान पूरा नहीं हुआ और कोई ऑर्डर पुष्ट नहीं हुआ है। आपका कार्ट सुरक्षित है — पुनः प्रयास करें या COD चुनें।'
                    : 'Online payment did not complete and no order was confirmed. Your cart is preserved — retry payment or choose Cash on Delivery (COD).'));
      });
    }
  }

  Future<String?> _showDirectUpiUnavailableDialog(BuildContext context, String? providerMsg, bool isHi) {
    final appName = _selectedAppDisplayName(isHi);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          isHi ? '$appName डायरेक्ट पेमेंट उपलब्ध नहीं' : 'Direct $appName Launch Unavailable',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        content: Text(
          isHi
              ? 'इस खाते पर डायरेक्ट $appName हैंडऑफ़ पूरा नहीं हो सका (${providerMsg ?? "Razorpay Custom UI अस्वीकृत"})। आप सुरक्षित रूप से Cash on Delivery (COD) पर बदल सकते हैं या Razorpay स्टैंडर्ड चेकआउट खोल सकते हैं।'
              : 'Direct $appName launch could not be completed (${providerMsg ?? "Custom UI intent unsupported on merchant key"}). You can switch this order cleanly to Cash on Delivery (COD) or open Razorpay Standard Checkout.',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('CANCEL'),
            child: Text(isHi ? 'रद्द करें' : 'Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('USE_COD'),
            child: Text(isHi ? 'COD में बदलें' : 'Switch to COD'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop('USE_STANDARD'),
            child: Text(isHi ? 'Razorpay चेकआउट' : 'Razorpay Checkout'),
          ),
        ],
      ),
    );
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
      final refreshed = await state.apiClient.getOrderDetails(pending.id);
      final paidOrder = (refreshed.isSuccess && refreshed.data != null)
          ? refreshed.data!
          : pending.copyWith(
              paymentStatus: 'PAID',
              paymentMethod: 'ONLINE',
              status: pending.status == 'PLACED' ? 'CONFIRMED' : pending.status,
            );
      state.upsertOrder(paidOrder);
      state.clearCart();
      _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
      setState(() {
        _pendingOnlineOrder = null;
        _pendingStatusNote = null;
        _pendingVerificationFlag = false;
      });
      _showOrderSuccessSheet(paidOrder);
    } else {
      _pendingOnlineOrder = pending.copyWith(paymentStatus: status);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'वर्तमान भुगतान स्थिति: $status — कृपया भुगतान पूरा करें या COD चुनें।'
                : 'Current payment status: $status — retry payment or switch to COD.',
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

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _pendingOnlineOrder != null && !_isSubmitting && !_pendingVerificationFlag) {
          final oid = _pendingOnlineOrder!.id;
          state.apiClient.markRazorpayFailed(
            orderId: oid,
            reason: 'Customer exited checkout before completing payment',
            abandon: true,
          );
        }
      },
      child: Scaffold(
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

            // 3 Vertical Expandable Accordions: 1. UPI, 2. Debit / Credit Card, 3. Cash on Delivery (COD)
            Builder(
              builder: (context) {
                final onlineTotal = state.cartTotalForPayment(isCod: false);
                final codFee = state.cartCodFee(isCod: true);
                final codTotal = state.cartTotalForPayment(isCod: true);
                final activeTotal = state.cartTotalForPayment(isCod: !_isOnlinePayment);

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            isHi ? 'भुगतान विकल्प चुनें' : 'Select Payment Option',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: GBColors.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isHi ? '100% सुरक्षित' : '100% Secure',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: GBColors.primary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // ACCORDION 1: UPI
                    _buildAccordionSectionCard(
                      sectionKey: 'UPI',
                      cardKey: const Key('accordion_upi'),
                      icon: Icons.account_balance_wallet_outlined,
                      title: isHi ? '1. UPI भुगतान' : '1. UPI',
                      subtitle: isHi ? 'Google Pay, PhonePe, Paytm व अन्य UPI ऐप्स' : 'Google Pay, PhonePe, Paytm & Other UPI Apps',
                      isDark: isDark,
                      body: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_loadingUpiApps)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Row(
                                children: [
                                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      isHi ? 'इंस्टॉल किए गए UPI ऐप जांचें जा रहे हैं...' : 'Checking installed UPI apps...',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          _buildAccordionRadioRow(
                            selected: _selectedUpiSubOption == 'UPI_GPAY',
                            leading: UpiAppLogoBadge(optionKey: 'UPI_GPAY', iconBytes: _findAppByOption('UPI_GPAY')?.iconBytes),
                            title: 'Google Pay',
                            subtitle: (!_loadingUpiApps && !_hasInstalledOption('UPI_GPAY'))
                                ? (isHi ? 'इस फ़ोन पर इंस्टॉल नहीं मिला' : 'Not detected on this device')
                                : (isHi ? 'सीधे Google Pay ऐप से भुगतान करें' : 'Pay directly via Google Pay app'),
                            isDark: isDark,
                            onTap: () => setState(() {
                              _selectedUpiSubOption = 'UPI_GPAY';
                              _selectedPaymentOption = 'UPI_GPAY';
                            }),
                          ),
                          _buildAccordionRadioRow(
                            selected: _selectedUpiSubOption == 'UPI_PHONEPE',
                            leading: UpiAppLogoBadge(optionKey: 'UPI_PHONEPE', iconBytes: _findAppByOption('UPI_PHONEPE')?.iconBytes),
                            title: 'PhonePe',
                            subtitle: (!_loadingUpiApps && !_hasInstalledOption('UPI_PHONEPE'))
                                ? (isHi ? 'इस फ़ोन पर इंस्टॉल नहीं मिला' : 'Not detected on this device')
                                : (isHi ? 'सीधे PhonePe ऐप से भुगतान करें' : 'Pay directly via PhonePe app'),
                            isDark: isDark,
                            onTap: () => setState(() {
                              _selectedUpiSubOption = 'UPI_PHONEPE';
                              _selectedPaymentOption = 'UPI_PHONEPE';
                            }),
                          ),
                          _buildAccordionRadioRow(
                            selected: _selectedUpiSubOption == 'UPI_PAYTM',
                            leading: UpiAppLogoBadge(optionKey: 'UPI_PAYTM', iconBytes: _findAppByOption('UPI_PAYTM')?.iconBytes),
                            title: 'Paytm',
                            subtitle: (!_loadingUpiApps && !_hasInstalledOption('UPI_PAYTM'))
                                ? (isHi ? 'इस फ़ोन पर इंस्टॉल नहीं मिला' : 'Not detected on this device')
                                : (isHi ? 'सीधे Paytm ऐप से भुगतान करें' : 'Pay directly via Paytm app'),
                            isDark: isDark,
                            onTap: () => setState(() {
                              _selectedUpiSubOption = 'UPI_PAYTM';
                              _selectedPaymentOption = 'UPI_PAYTM';
                            }),
                          ),
                          _buildAccordionRadioRow(
                            selected: _selectedUpiSubOption == 'UPI_OTHER' || _selectedUpiSubOption == 'UPI_STANDARD',
                            leading: const UpiAppLogoBadge(optionKey: 'UPI_OTHER'),
                            title: isHi ? 'अन्य UPI ऐप्स' : 'Other UPI Apps',
                            subtitle: _otherInstalledApps().isNotEmpty
                                ? _otherInstalledApps().map((a) => a.appName).take(3).join(', ')
                                : (isHi ? 'BHIM, Amazon Pay या कोई अन्य UPI ऐप' : 'BHIM, Amazon Pay, or any installed UPI app'),
                            isDark: isDark,
                            onTap: () => setState(() {
                              final others = _otherInstalledApps();
                              if (others.isNotEmpty) {
                                _selectedOtherPackage ??= others.first.packageName;
                                _selectedUpiSubOption = 'UPI_OTHER';
                                _selectedPaymentOption = 'UPI_OTHER';
                              } else {
                                _selectedUpiSubOption = 'UPI_STANDARD';
                                _selectedPaymentOption = 'UPI_STANDARD';
                              }
                            }),
                          ),
                          if ((_selectedUpiSubOption == 'UPI_OTHER' || _selectedUpiSubOption == 'UPI_STANDARD') &&
                              _otherInstalledApps().length > 1)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8, left: 6, right: 6),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: _otherInstalledApps().map((app) {
                                  final picked = _selectedOtherPackage == app.packageName;
                                  return ChoiceChip(
                                    selected: picked,
                                    selectedColor: GBColors.primary.withValues(alpha: 0.14),
                                    label: Text(app.appName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                    onSelected: (_) => setState(() {
                                      _selectedOtherPackage = app.packageName;
                                      _selectedUpiSubOption = 'UPI_OTHER';
                                      _selectedPaymentOption = 'UPI_OTHER';
                                    }),
                                  );
                                }).toList(),
                              ),
                            ),
                          const Divider(height: 18),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  isHi ? 'देय कुल राशि (COD शुल्क ₹0)' : 'Payable Total (₹0 COD fee)',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '₹${onlineTotal.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: GBColors.primary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GBPrimaryButton(
                            key: const Key('btn_checkout_upi_pay'),
                            label: _pendingOnlineOrder != null
                                ? (isHi ? 'पुनः भुगतान करें ₹${onlineTotal.toStringAsFixed(0)}' : 'Retry Pay ₹${onlineTotal.toStringAsFixed(0)}')
                                : (isHi ? 'Pay ₹${onlineTotal.toStringAsFixed(0)}' : 'Pay ₹${onlineTotal.toStringAsFixed(0)}'),
                            isLoading: _isSubmitting && _expandedSection == 'UPI',
                            onPressed: _isSubmitting ? null : () => _handlePlaceOrder(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // ACCORDION 2: DEBIT / CREDIT CARD
                    _buildAccordionSectionCard(
                      sectionKey: 'CARD',
                      cardKey: const Key('accordion_card'),
                      icon: Icons.credit_card,
                      title: isHi ? '2. डेबिट / क्रेडिट कार्ड' : '2. Debit / Credit Card',
                      subtitle: isHi ? 'सहेजा गया कार्ड चुनें या नया कार्ड जोड़ें' : 'Select saved card or add new Visa / Mastercard / RuPay',
                      isDark: isDark,
                      body: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_loadingCards)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                            )
                          else if (_savedCards.isNotEmpty) ...[
                            Text(
                              isHi ? 'सहेजा गया कार्ड चुनें' : 'Select Saved Card',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                            ),
                            const SizedBox(height: 8),
                            for (final card in _savedCards)
                              _buildAccordionRadioRow(
                                selected: _selectedCardTokenId == card['token_id']?.toString(),
                                leading: const Icon(Icons.credit_card, color: Colors.indigo, size: 22),
                                title: '${card['network'] ?? 'Card'} •••• ${card['last4'] ?? '****'}',
                                subtitle: [
                                  if (card['issuer'] != null) card['issuer'],
                                  if (card['expiry_month'] != null && card['expiry_year'] != null)
                                    'Exp ${card['expiry_month']}/${card['expiry_year']}',
                                ].join(' • '),
                                isDark: isDark,
                                onTap: () => setState(() => _selectedCardTokenId = card['token_id']?.toString()),
                              ),
                          ] else if (!_tokenizedCardsSupported || _cardsNote != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                _cardsNote ??
                                    (isHi
                                        ? 'सहेजे गए कार्ड अभी उपलब्ध नहीं हैं। आप नया कार्ड जोड़कर सुरक्षित भुगतान कर सकते हैं।'
                                        : 'Saved card vault is unavailable on this account. Use Add New Card to enter card details securely via Razorpay.'),
                                style: TextStyle(fontSize: 11.5, color: isDark ? Colors.white70 : Colors.grey.shade700),
                              ),
                            ),

                          _buildAccordionRadioRow(
                            selected: _selectedCardTokenId == null,
                            leading: const Icon(Icons.add_card_outlined, color: GBColors.primary, size: 22),
                            title: isHi ? 'नया कार्ड जोड़ें' : 'Add New Card',
                            subtitle: isHi
                                ? 'कार्ड नंबर, एक्सपायरी व CVV दर्ज करने के लिए Razorpay खोलें'
                                : 'Tap to open Razorpay secure Card entry (Number, Expiry, CVV & consent)',
                            isDark: isDark,
                            onTap: _isSubmitting ? () {} : () => _handlePlaceOrder(forceNewCardFlow: true),
                          ),
                          if (_selectedCardTokenId == null)
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              dense: true,
                              activeColor: GBColors.primary,
                              value: _saveNewCardConsent,
                              onChanged: (v) => setState(() => _saveNewCardConsent = v ?? false),
                              title: Text(
                                isHi
                                    ? 'भविष्य के ऑर्डर के लिए कार्ड को Razorpay टोकनाइजेशन से सुरक्षित सहेजें'
                                    : 'Save card securely via Razorpay tokenization for future orders',
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                            ),
                          const Divider(height: 18),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  isHi ? 'देय कुल राशि (COD शुल्क ₹0)' : 'Payable Total (₹0 COD fee)',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '₹${onlineTotal.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: GBColors.primary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GBPrimaryButton(
                            key: const Key('btn_checkout_card_pay'),
                            label: isHi ? 'Pay ₹${onlineTotal.toStringAsFixed(0)}' : 'Pay ₹${onlineTotal.toStringAsFixed(0)}',
                            isLoading: _isSubmitting && _expandedSection == 'CARD',
                            onPressed: _isSubmitting ? null : () => _handlePlaceOrder(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // ACCORDION 3: CASH ON DELIVERY (COD)
                    _buildAccordionSectionCard(
                      sectionKey: 'COD',
                      cardKey: const Key('accordion_cod'),
                      icon: Icons.payments_outlined,
                      title: isHi ? '3. कैश ऑन डिलीवरी (COD)' : '3. Cash on Delivery (COD)',
                      subtitle: isHi ? 'नकद हैंडलिंग शुल्क: +₹10 लागू' : 'Includes ₹10 COD handling fee',
                      trailingBadgeText: '+₹${codFee.toStringAsFixed(0)}',
                      isDark: isDark,
                      body: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            isHi
                                ? 'नकद संग्रह और हैंडलिंग के लिए कैश ऑन डिलीवरी ऑर्डर पर ₹10 हैंडलिंग शुल्क लगता है (UPI और कार्ड पर ₹0)।'
                                : 'A flat ₹10.00 COD handling fee applies to Cash on Delivery orders (₹0 for UPI and Cards).',
                            style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.grey.shade700),
                          ),
                          const SizedBox(height: 10),
                          _buildCodFeeRow(loc.tr('subtotal'), '₹${state.cartSubtotal.toStringAsFixed(0)}'),
                          const SizedBox(height: 4),
                          _buildCodFeeRow(loc.tr('delivery_fee'), '₹${state.cartDeliveryFee.toStringAsFixed(0)}'),
                          const SizedBox(height: 4),
                          _buildCodFeeRow(isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee', '₹${state.cartPlatformFee.toStringAsFixed(0)}'),
                          const SizedBox(height: 4),
                          _buildCodFeeRow(
                            loc.tr('cod_handling_fee'),
                            '+₹${codFee.toStringAsFixed(0)}',
                            highlight: true,
                          ),
                          const Divider(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  isHi ? 'डिलीवरी पर कुल देय' : 'Total Payable on Delivery',
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '₹${codTotal.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: GBColors.primary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GBPrimaryButton(
                            key: const Key('btn_checkout_cod_confirm'),
                            label: isHi ? 'COD ऑर्डर पुष्ट करें (₹${codTotal.toStringAsFixed(0)})' : 'Confirm COD Order (₹${codTotal.toStringAsFixed(0)})',
                            isLoading: _isSubmitting && _expandedSection == 'COD',
                            onPressed: _isSubmitting ? null : _handlePlaceOrder,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Order items & final itemized breakdown (mirrors active accordion total cleanly)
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
                                padding: const EdgeInsets.symmetric(vertical: 5),
                                child: Row(
                                  children: [
                                    GBProductImage(
                                      imageUrl: item.product.imageUrl,
                                      width: 36,
                                      height: 36,
                                      borderRadius: 6,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${item.product.getLocalizedName(isHi)} x ${item.quantity}',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                          ),
                                          Text(
                                            item.product.unit,
                                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                                          ),
                                        ],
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
                          _buildCodFeeRow(loc.tr('subtotal'), '₹${state.cartSubtotal.toStringAsFixed(0)}'),
                          const SizedBox(height: 6),
                          _buildCodFeeRow(loc.tr('delivery_fee'), '₹${state.cartDeliveryFee.toStringAsFixed(0)}'),
                          const SizedBox(height: 6),
                          _buildCodFeeRow(isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee', '₹${state.cartPlatformFee.toStringAsFixed(0)}'),
                          if (!_isOnlinePayment) ...[
                            const SizedBox(height: 6),
                            _buildCodFeeRow(loc.tr('cod_handling_fee'), '+₹${codFee.toStringAsFixed(0)}', highlight: true),
                          ],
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
                                '₹${activeTotal.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: GBColors.primary),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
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
                            _pendingVerificationFlag
                                ? (isHi
                                    ? 'भुगतान सत्यापन लंबित (अस्थायी प्रयास • स्थिति: ${_pendingOnlineOrder!.paymentStatus})'
                                    : 'Payment Verification Pending (${_pendingOnlineOrder!.paymentStatus})')
                                : (isHi
                                    ? 'भुगतान अधूरा है • आपका कार्ट सुरक्षित है (${_pendingOnlineOrder!.paymentStatus})'
                                    : 'Payment Incomplete • Cart Preserved (${_pendingOnlineOrder!.paymentStatus})'),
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
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: _isCheckingStatus ? null : _refreshPendingPaymentStatus,
                        child: Text(
                          _isCheckingStatus
                              ? (isHi ? 'जांच...' : 'Checking...')
                              : (isHi ? 'भुगतान स्थिति जांचें' : 'Verify Payment Status'),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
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
                              : (isHi ? 'कैश ऑन डिलीवरी (COD) में बदलें' : 'Switch to Cash on Delivery (COD)'),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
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

            const SizedBox(height: 20),
          ],
        ),
      ),
    ),
    );
  }

  Widget _buildAccordionSectionCard({
    required String sectionKey,
    required Key cardKey,
    required IconData icon,
    required String title,
    required String subtitle,
    String? trailingBadgeText,
    required bool isDark,
    required Widget body,
  }) {
    final isExpanded = _expandedSection == sectionKey;
    return Container(
      key: cardKey,
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isExpanded
              ? GBColors.primary
              : (isDark ? GBColors.borderDark : GBColors.borderLight),
          width: isExpanded ? 1.8 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => _selectAccordionSection(sectionKey),
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isExpanded
                          ? GBColors.primary.withValues(alpha: 0.14)
                          : (isDark ? Colors.white10 : Colors.grey.shade100),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      icon,
                      size: 20,
                      color: isExpanded ? GBColors.primary : Colors.grey.shade600,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: isExpanded ? GBColors.primary : null,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (trailingBadgeText != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        trailingBadgeText,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Colors.orange.shade800,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  Icon(
                    isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                    color: isExpanded ? GBColors.primary : Colors.grey,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            Divider(height: 1, color: isDark ? GBColors.borderDark : GBColors.borderLight),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: body,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAccordionRadioRow({
    required bool selected,
    required Widget leading,
    required String title,
    required String subtitle,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? GBColors.primary.withValues(alpha: isDark ? 0.14 : 0.06)
              : (isDark ? GBColors.surfaceDark : Colors.grey.shade50),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? GBColors.primary
                : (isDark ? GBColors.borderDark : GBColors.borderLight),
            width: selected ? 1.4 : 1.0,
          ),
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? GBColors.primary : Colors.grey,
                  width: 2,
                ),
              ),
              child: selected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: GBColors.primary,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCodFeeRow(String label, String value, {bool highlight = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: highlight ? FontWeight.w700 : FontWeight.normal,
              color: highlight ? Colors.orange.shade800 : null,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
            color: highlight ? Colors.orange.shade800 : null,
          ),
        ),
      ],
    );
  }
}
