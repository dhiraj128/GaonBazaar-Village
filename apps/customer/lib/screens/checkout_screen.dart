import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/razorpay_checkout_helper.dart';
import '../state/app_state.dart';
import '../widgets/payment_logos.dart';
import 'map_picker_screen.dart';
import 'order_tracking_screen.dart';
import 'policies_screen.dart';

class CheckoutScreen extends StatefulWidget {
  final String? initialSection;

  const CheckoutScreen({
    super.key,
    this.initialSection,
  });

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // Accordion Sections: 'UPI', 'CARD', 'NETBANKING', 'EMI', 'COD'
  // Selected Payment Option: 'UPI_GPAY', 'UPI_PHONEPE', 'UPI_PAYTM', 'UPI_OTHER', 'CARD', 'NETBANKING', 'EMI', 'CARDLESS_EMI', 'COD'
  String _expandedSection = 'UPI';
  String _selectedUpiSubOption = 'UPI_GPAY';
  String _selectedPaymentOption = 'UPI_GPAY';
  String? _selectedNetbankingBank;
  String _bankSearchQuery = '';
  final TextEditingController _bankSearchCtrl = TextEditingController();
  List<GBSavedCard> _savedCards = [];
  String? _selectedSavedCardTokenId;
  bool _prefLoaded = false;
  bool _loadingUpiApps = true;
  bool _pendingVerificationFlag = false;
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
      ..sort((a, b) => a.uniqueKey.compareTo(b.uniqueKey));
    final itemsSig = sortedItems
        .map((i) => '${i.uniqueKey}:${i.quantity}')
        .join(',');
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
        _selectedUpiSubOption = 'UPI_OTHER';
      }

      if (preferred != null && preferred.isNotEmpty) {
        final caps = state.paymentCapabilities;
        final isCodAllowed = !(state.currentUser?.codDisabled ?? false);
        if (preferred == 'COD' && isCodAllowed) {
          _expandedSection = 'COD';
          _selectedPaymentOption = 'COD';
          return;
        }
        if ((preferred == 'CARD' || preferred == 'DEBIT_CARD' || preferred == 'CREDIT_CARD') &&
            caps.cardsEnabled) {
          _expandedSection = 'CARD';
          _selectedPaymentOption = preferred;
          return;
        }
        if (preferred == 'NETBANKING' && caps.netbankingEnabled) {
          _expandedSection = 'NETBANKING';
          _selectedPaymentOption = 'NETBANKING';
          _selectedNetbankingBank ??= state.preferredNetbankingBank;
          return;
        }
        if ((preferred == 'EMI' || preferred == 'CARDLESS_EMI') &&
            (caps.emiEnabled || caps.cardlessEmiEnabled)) {
          _expandedSection = 'EMI';
          _selectedPaymentOption = preferred;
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

  void _selectAccordionSection(String section) {
    final caps = AppStateProvider.of(context).paymentCapabilities;
    setState(() {
      _expandedSection = section;
      if (section == 'UPI') {
        _selectedPaymentOption = _selectedUpiSubOption;
      } else if (section == 'CARD') {
        _selectedPaymentOption = 'CARD';
      } else if (section == 'NETBANKING') {
        _selectedPaymentOption = 'NETBANKING';
      } else if (section == 'EMI') {
        _selectedPaymentOption = caps.emiEnabled ? 'EMI' : 'CARDLESS_EMI';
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
      _selectedNetbankingBank ??= state.preferredNetbankingBank;
      final isCodAllowed = !(state.currentUser?.codDisabled ?? false);
      if (savedPref == 'COD' && isCodAllowed) {
        _expandedSection = 'COD';
        _selectedPaymentOption = 'COD';
      } else if (savedPref == 'COD' && !isCodAllowed) {
        _expandedSection = 'UPI';
        _selectedPaymentOption = 'UPI_GPAY';
      } else if (savedPref == 'CARD' || savedPref == 'DEBIT_CARD' || savedPref == 'CREDIT_CARD') {
        _expandedSection = 'CARD';
        _selectedPaymentOption = savedPref!;
      } else if (savedPref == 'NETBANKING') {
        _expandedSection = 'NETBANKING';
        _selectedPaymentOption = 'NETBANKING';
      } else if (savedPref == 'EMI' || savedPref == 'CARDLESS_EMI') {
        _expandedSection = 'EMI';
        _selectedPaymentOption = savedPref!;
      } else if (savedPref != null && savedPref.startsWith('UPI_') && savedPref != 'UPI_STANDARD') {
        _expandedSection = 'UPI';
        _selectedUpiSubOption = savedPref;
        _selectedPaymentOption = savedPref;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          state.resolveCartStoreCoordinates();
          state.fetchCustomerPaymentPreferences();
          _loadCapabilitiesAndSavedCards(state);
          state.fetchPendingPaymentVerifications();
          _detectUpiApps(state);
        }
      });
    }
  }

  Future<void> _loadCapabilitiesAndSavedCards(CustomerAppState state) async {
    await state.fetchPaymentCapabilities();
    if (!mounted) return;
    if (state.paymentCapabilities.savedCardsEnabled && state.authToken != null) {
      final res = await state.apiClient.getSavedCards();
      if (!mounted) return;
      if (res.isSuccess && res.data != null && res.data!['cards'] is List) {
        final parsed = (res.data!['cards'] as List)
            .whereType<Map>()
            .map((e) => GBSavedCard.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        setState(() {
          _savedCards = parsed;
          if (_selectedSavedCardTokenId == null && parsed.isNotEmpty) {
            _selectedSavedCardTokenId = parsed.first.tokenId;
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _bankSearchCtrl.dispose();
    _razorpayHelper.dispose();
    super.dispose();
  }

  String _reviewerPaymentLabel(bool isHi) {
    switch (_selectedPaymentOption) {
      case 'UPI_GPAY':
        return 'UPI — Google Pay';
      case 'UPI_PHONEPE':
        return 'UPI — PhonePe';
      case 'UPI_PAYTM':
        return 'UPI — Paytm';
      case 'CARD':
        return isHi ? 'क्रेडिट / डेबिट कार्ड' : 'Credit / Debit Card';
      case 'NETBANKING':
        return isHi ? 'नेट बैंकिंग' : 'Net Banking';
      case 'EMI':
        return 'EMI';
      default:
        return isHi ? 'अन्य UPI ऐप' : 'UPI App';
    }
  }

  Future<RazorpayFlowOutcome> _runReviewerDemoPaymentFlow({
    required CustomerAppState state,
    required GBOrder order,
    required bool isHi,
  }) async {
    final chosen = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.verified_user_outlined, color: GBColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isHi ? 'समीक्षा डेमो ऑनलाइन भुगतान (Sandbox)' : 'Reviewer Demo Payment (Sandbox)',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
              ),
              child: Text(
                isHi
                    ? 'चयनित विधि: ${_reviewerPaymentLabel(true)}\nराशि: ₹${order.totalAmount.toStringAsFixed(0)}\nनोट: यह अलग डेमो भुगतान मोड है — कोई असली पैसा या Razorpay चार्ज नहीं कटेगा।'
                    : 'Method: ${_reviewerPaymentLabel(false)}\nAmount: ₹${order.totalAmount.toStringAsFixed(0)}\nIsolated demo mode — zero real money, Razorpay charge, or payout impact.',
                style: const TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: GBColors.success, foregroundColor: Colors.white),
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: Text(isHi ? 'सफल भुगतान (Success)' : 'Simulate Payment Success'),
                onPressed: () => Navigator.of(ctx).pop('SUCCESS'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.hourglass_top_outlined, size: 18),
                label: Text(isHi ? 'लंबित स्थिति (Pending)' : 'Simulate Pending Status'),
                onPressed: () => Navigator.of(ctx).pop('PENDING'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: GBColors.error),
                icon: const Icon(Icons.error_outline, size: 18),
                label: Text(isHi ? 'असफल भुगतान (Failed)' : 'Simulate Failed Payment'),
                onPressed: () => Navigator.of(ctx).pop('FAILED'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.grey.shade700),
                onPressed: () => Navigator.of(ctx).pop('CANCELLED'),
                child: Text(isHi ? 'भुगतान रद्द करें (Cancelled)' : 'Simulate Cancelled Checkout'),
              ),
            ),
          ],
        ),
      ),
    );

    final outcomeStr = chosen ?? 'CANCELLED';
    final submethod = _selectedPaymentOption.startsWith('UPI') ? 'UPI' : _selectedPaymentOption;
    final simRes = await state.apiClient.simulateReviewerDemoPayment(
      orderId: order.id,
      outcome: outcomeStr,
      paymentSubmethod: submethod,
      upiApp: _selectedPaymentOption.startsWith('UPI') ? _reviewerPaymentLabel(false) : null,
    );

    if (simRes.isSuccess && simRes.data != null) {
      final d = simRes.data!;
      if (d['payment_status'] == 'PAID') {
        final freshOrder = await state.apiClient.getOrderDetails(order.id);
        return RazorpayFlowOutcome(
          paid: true,
          paymentId: d['payment_id']?.toString(),
          updatedOrder: freshOrder.isSuccess ? freshOrder.data : null,
          message: d['message']?.toString(),
        );
      }
      if (outcomeStr == 'PENDING') {
        return RazorpayFlowOutcome(
          paid: false,
          pendingConfirmation: true,
          message: d['message']?.toString(),
        );
      }
      if (outcomeStr == 'CANCELLED') {
        return const RazorpayFlowOutcome(
          paid: false,
          message: 'CANCELLED_ORDER',
        );
      }
      return RazorpayFlowOutcome(
        paid: false,
        message: d['message']?.toString() ?? 'Simulated failed payment. Retry online or switch to COD.',
      );
    }

    return RazorpayFlowOutcome(
      paid: false,
      message: simRes.errorMessage ?? 'Unable to run reviewer demo payment simulation.',
    );
  }

  Future<void> _handlePlaceOrder() async {
    if (_isSubmitting) return;

    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final state = AppStateProvider.of(context);

    if (state.currentUser?.orderingRestricted == true) {
      setState(() {
        _errorMessage = state.currentUser?.orderingRestrictionReason?.trim().isNotEmpty == true
            ? state.currentUser!.orderingRestrictionReason
            : loc.tr('ordering_restricted_desc');
      });
      return;
    }

    if (!_isOnlinePayment && state.currentUser?.codDisabled == true) {
      setState(() {
        _expandedSection = 'UPI';
        _selectedUpiSubOption = 'UPI_OTHER';
        _selectedPaymentOption = 'UPI_OTHER';
        _errorMessage = loc.tr('cod_disabled_desc');
      });
      return;
    }

    if (_selectedPaymentOption == 'NETBANKING' &&
        ((_selectedNetbankingBank ?? state.preferredNetbankingBank ?? '').trim().isEmpty)) {
      setState(() {
        _expandedSection = 'NETBANKING';
        _errorMessage = isHi
            ? 'कृपया नेट बैंकिंग के लिए ऊपर से अपना बैंक चुनें।'
            : 'Please select your Net Banking bank from the list before continuing.';
      });
      return;
    }

    if (_isOnlinePayment && !state.paymentCapabilities.onlineEnabled && state.currentUser?.isReviewer != true) {
      setState(() {
        _errorMessage = isHi
            ? 'ऑनलाइन पेमेंट के लिए सक्रिय Razorpay कुंजी आवश्यक है। लोकल प्रीव्यू में कृपया कैश ऑन डिलीवरी (COD) चुनें।'
            : 'Online payment requires active Razorpay gateway credentials. Please select Cash on Delivery (COD) for local preview orders.';
      });
      return;
    }

    // Require a valid saved delivery address (first-time customers route cleanly to MapPickerScreen)
    if (!state.hasConfirmedAddress) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const MapPickerScreen()),
      );
      if (!mounted || !state.hasConfirmedAddress) return;
    }

    if (!state.hasValidCartDistance) {
      await state.resolveCartStoreCoordinates(forceRefresh: true);
      if (!mounted) return;
      if (!state.hasValidCartDistance) {
        setState(() {
          _errorMessage = isHi
              ? 'डिलीवरी शुल्क की गणना के लिए कृपया डिलीवरी स्थान चुनें या पुनः प्रयास करें।'
              : 'Delivery fee could not be calculated. Please verify your delivery address and retry.';
        });
        return;
      }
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
        final serverMsg = (servCheck.data!['message'] ?? '').toString().trim();
        setState(() {
          _errorMessage = serverMsg.isNotEmpty
              ? serverMsg
              : (isHi
                  ? 'इस पते पर डिलीवरी उपलब्ध नहीं है। कृपया दूसरा स्टोर या डिलीवरी पता चुनें।'
                  : 'Delivery unavailable at this address. Please choose another store or delivery location.');
        });
        return;
      }
    } catch (_) {}

    // Prevent ordering again cleanly if an online order is already pending retry and user chose COD
    if (_pendingOnlineOrder != null && !_isOnlinePayment) {
      await _switchPendingOrderToCod();
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _pendingStatusNote = null;
    });

    GBOrder? targetOrder = _pendingOnlineOrder;

    if (targetOrder == null) {
      final itemsPayload = state.cartItems.map((i) => i.toJson()).toList();
      final backendMethod = _isOnlinePayment ? _selectedPaymentOption : 'COD';

      final response = await state.apiClient.createOrder(
        storeId: storeId,
        deliveryAddressId: state.selectedAddress.id,
        paymentMethod: backendMethod,
        items: itemsPayload,
        customerNotes: 'Apna GaonBazaar Delivery Order',
        idempotencyKey: _buildIdempotencyKey(state, storeId),
        preferredNetbankingBank: _selectedPaymentOption == 'NETBANKING'
            ? (_selectedNetbankingBank ?? state.preferredNetbankingBank)
            : null,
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

    // Direct UPI App Intent via Razorpay Custom UI (or direct UPI Intent chooser without QR / intermediate prompts)
    setState(() => _pendingOnlineOrder = targetOrder);

    late RazorpayFlowOutcome outcome;
    if (state.currentUser?.isReviewer == true && targetOrder.id.startsWith('rev_ord_')) {
      outcome = await _runReviewerDemoPaymentFlow(
        state: state,
        order: targetOrder,
        isHi: isHi,
      );
      if (!mounted) return;
      if (!outcome.paid && outcome.message?.contains('CANCELLED_ORDER') == true) {
        _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
        setState(() {
          _isSubmitting = false;
          _pendingOnlineOrder = null;
          _pendingVerificationFlag = false;
          _pendingStatusNote = isHi
              ? 'डेमो ऑनलाइन भुगतान रद्द किया गया (कोई शुल्क नहीं कटा)। आप दूसरा भुगतान विकल्प चुन सकते हैं।'
              : 'Demo online payment cancelled (no real charge). Select any payment method to try again.';
        });
        return;
      }
    } else {
      final resolvedTargetPkg = _resolvedTargetPackage();
      final useStandardIntentOnly = !_selectedPaymentOption.startsWith('UPI_') ||
          resolvedTargetPkg == null ||
          resolvedTargetPkg.isEmpty;

      outcome = await _razorpayHelper.payForOrder(
        apiClient: state.apiClient,
        order: targetOrder,
        customerName: state.currentUser?.name ?? state.selectedAddress.recipientName,
        customerPhone: state.currentUser?.phone ?? state.selectedAddress.phone,
        customerEmail: state.currentUser?.email,
        preferredMethod: _selectedPaymentOption,
        preferredBankCode: _selectedNetbankingBank ?? state.preferredNetbankingBank,
        targetUpiPackageName: resolvedTargetPkg,
        forceStandardFallback: useStandardIntentOnly,
      );

      if (!mounted) return;

      if (!outcome.paid && outcome.customUiUnsupported) {
        outcome = await _razorpayHelper.payForOrder(
          apiClient: state.apiClient,
          order: targetOrder,
          customerName: state.currentUser?.name ?? state.selectedAddress.recipientName,
          customerPhone: state.currentUser?.phone ?? state.selectedAddress.phone,
          customerEmail: state.currentUser?.email,
          preferredMethod: _selectedPaymentOption,
          preferredBankCode: _selectedNetbankingBank ?? state.preferredNetbankingBank,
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
                    ? 'पेमेंट की जाँच बाकी है। बैंक/Razorpay से पुष्टि मिलते ही ऑर्डर अपने-आप चालू हो जाएगा।'
                    : 'Payment verification pending. Once confirmed by your bank/Razorpay, your order activates automatically.')
                : (isHi
                    ? 'ऑनलाइन भुगतान पूरा नहीं हुआ और कोई ऑर्डर पुष्ट नहीं हुआ है। आपका कार्ट सुरक्षित है — पुनः प्रयास करें या COD चुनें।'
                    : 'Online payment did not complete and no order was confirmed. Your cart is preserved — retry payment or choose Cash on Delivery (COD).'));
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
      setState(() {
        _pendingOnlineOrder = pending.copyWith(paymentStatus: status);
      });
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
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    if (state.currentUser?.codDisabled == true) {
      setState(() => _errorMessage = loc.tr('cod_disabled_desc'));
      return;
    }

    setState(() {
      _isSwitchingToCod = true;
      _errorMessage = null;
    });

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
        _pendingVerificationFlag = false;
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
            Builder(
              builder: (_) {
                final etaMins = estimateDeliveryMinutes(order.distanceKm, includePrepBuffer: true);
                final msg = etaMins != null
                    ? (isHi
                        ? 'आपका ऑर्डर दर्ज कर लिया गया है (अनुमानित डिलीवरी: ~$etaMins मिनट)'
                        : 'Your order has been placed (Estimated delivery: ~$etaMins mins)')
                    : (isHi
                        ? 'आपका ऑर्डर सफलतापूर्वक दर्ज कर लिया गया है।'
                        : 'Your order has been placed and sent to the store.');
                return Text(
                  msg,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.grey),
                );
              },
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
            if (state.currentUser?.orderingRestricted == true ||
                state.currentUser?.codDisabled == true) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 14),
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
                          : loc.tr('cod_disabled_title'),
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
                          : loc.tr('cod_disabled_desc'),
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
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
                        onPressed: () async {
                          final prevAddrId = state.selectedAddress.id;
                          await Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const MapPickerScreen()),
                          );
                          if (!mounted) return;
                          final oldPending = _pendingOnlineOrder;
                          if (oldPending != null && state.selectedAddress.id != prevAddrId) {
                            setState(() {
                              _pendingOnlineOrder = null;
                              _pendingStatusNote = null;
                              _pendingVerificationFlag = false;
                              _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
                            });
                            state.apiClient.markRazorpayFailed(
                              orderId: oldPending.id,
                              reason: 'Customer changed delivery address during checkout',
                              abandon: true,
                            );
                          }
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

            // Ordered Checkout Sections: 1. UPI -> 2. Credit/Debit Card -> 3. Net Banking -> 4. EMI -> 5. COD
            Builder(
              builder: (context) {
                final onlineTotal = state.cartTotalForPayment(isCod: false);
                final codFee = state.cartCodFee(isCod: true);
                final codTotal = state.cartTotalForPayment(isCod: true);
                final activeTotal = state.cartTotalForPayment(isCod: !_isOnlinePayment);
                final caps = state.paymentCapabilities;
                final isReviewerSandbox = state.currentUser?.isReviewer == true;
                final onlineAvailable = caps.onlineEnabled || isReviewerSandbox;
                final showCards = onlineAvailable && caps.cardsEnabled;
                final showNetbanking = onlineAvailable && caps.netbankingEnabled;
                final showEmi = onlineAvailable &&
                    ((caps.emiEnabled && (isReviewerSandbox || onlineTotal >= caps.emiMinAmountInr || caps.creditCardEmiEnabled)) ||
                        (caps.cardlessEmiEnabled && caps.cardlessEmiProviders.isNotEmpty));
                final netbankingBanks = mergeSupportedBanks(caps.netbankingBanks);
                final nbQuery = _bankSearchQuery.trim().toLowerCase();
                final filteredBanks = nbQuery.isEmpty
                    ? netbankingBanks
                    : netbankingBanks.where((b) {
                        final name = (b['name'] ?? '').toLowerCase();
                        final code = (b['code'] ?? '').toLowerCase();
                        final aliases = (b['aliases'] ?? '').toLowerCase();
                        return name.contains(nbQuery) || code.contains(nbQuery) || aliases.contains(nbQuery);
                      }).toList();
                final popularBanks = netbankingBanks.take(6).toList();
                final activeBankCode = (_selectedNetbankingBank ?? state.preferredNetbankingBank ?? '').toUpperCase();
                var nextSectionNum = 2;
                final cardNum = showCards ? nextSectionNum++ : 0;
                final nbNum = showNetbanking ? nextSectionNum++ : 0;
                final emiNum = showEmi ? nextSectionNum++ : 0;
                final codNum = nextSectionNum++;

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
                    if (!caps.onlineEnabled) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Text(
                          isHi
                              ? 'लोकल प्रीव्यू मोड: ऑनलाइन गेटवे कुंजी निष्क्रिय है। आप सभी पेमेंट विकल्प देख सकते हैं; ऑर्डर के लिए कैश ऑन डिलीवरी (COD) सक्रिय है।'
                              : 'Local preview mode: online gateway keys are inactive. All payment options are shown for preview; Cash on Delivery (COD) is active for placing orders.',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: isDark ? Colors.amber.shade200 : Colors.amber.shade900),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),

                    // ACCORDION 1: UPI
                    _buildAccordionSectionCard(
                      sectionKey: 'UPI',
                      cardKey: const Key('accordion_upi'),
                      icon: Icons.account_balance_wallet_outlined,
                      leadingWidget: const UpiBrandLogo(optionKey: 'UPI', size: 36),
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
                                      isHi ? 'फ़ोन में UPI ऐप देखे जा रहे हैं...' : 'Checking installed UPI apps...',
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
                            selected: _selectedUpiSubOption == 'UPI_OTHER',
                            leading: UpiAppLogoBadge(
                              optionKey: _otherInstalledApps().any((a) => a.packageName == 'in.org.npci.upiapp')
                                  ? 'UPI_BHIM'
                                  : 'UPI_OTHER',
                            ),
                            title: isHi ? 'अन्य UPI ऐप्स' : 'Other UPI Apps',
                            subtitle: _otherInstalledApps().isNotEmpty
                                ? _otherInstalledApps().map((a) => a.appName).take(3).join(', ')
                                : (isHi ? 'BHIM, Amazon Pay या कोई अन्य UPI ऐप' : 'BHIM, Amazon Pay, or any installed UPI app'),
                            isDark: isDark,
                            onTap: () => setState(() {
                              final others = _otherInstalledApps();
                              if (others.isNotEmpty) {
                                _selectedOtherPackage ??= others.first.packageName;
                              }
                              _selectedUpiSubOption = 'UPI_OTHER';
                              _selectedPaymentOption = 'UPI_OTHER';
                            }),
                          ),
                          if (_selectedUpiSubOption == 'UPI_OTHER' && _otherInstalledApps().isNotEmpty)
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
                                    avatar: UpiAppLogoBadge(
                                      optionKey: app.packageName == 'in.org.npci.upiapp' ? 'UPI_BHIM' : app.optionKey,
                                      iconBytes: app.iconBytes,
                                      size: 20,
                                    ),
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
                                state.hasValidCartDistance
                                    ? '₹${onlineTotal.toStringAsFixed(0)}'
                                    : '--',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: GBColors.primary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GBPrimaryButton(
                            key: const Key('btn_checkout_upi_pay'),
                            label: !state.hasValidCartDistance
                                ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                : (_pendingOnlineOrder != null
                                    ? (isHi ? 'पुनः भुगतान करें ₹${onlineTotal.toStringAsFixed(0)}' : 'Retry Pay ₹${onlineTotal.toStringAsFixed(0)}')
                                    : (isHi ? '₹${onlineTotal.toStringAsFixed(0)} का भुगतान करें' : 'Pay ₹${onlineTotal.toStringAsFixed(0)}')),
                            isLoading: _isSubmitting && _expandedSection == 'UPI',
                            onPressed: _isSubmitting || (!state.hasValidCartDistance && state.hasConfirmedAddress)
                                ? null
                                : () => _handlePlaceOrder(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // ACCORDION 2: CREDIT / DEBIT CARD
                    if (showCards) ...[
                      _buildAccordionSectionCard(
                        sectionKey: 'CARD',
                        cardKey: const Key('accordion_card'),
                        icon: Icons.credit_card_outlined,
                        title: isHi ? '$cardNum. क्रेडिट / डेबिट कार्ड' : '$cardNum. Credit / Debit Card',
                        subtitle: isHi ? 'Visa, Mastercard, RuPay • Razorpay सुरक्षित चेकआउट' : 'Visa, Mastercard, RuPay via Razorpay',
                        isDark: isDark,
                        body: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: const [
                                CardNetworkLogo(network: 'VISA', height: 22),
                                CardNetworkLogo(network: 'MASTERCARD', height: 22),
                                CardNetworkLogo(network: 'RUPAY', height: 22),
                                CardNetworkLogo(network: 'AMEX', height: 22),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (caps.savedCardsEnabled && _savedCards.isNotEmpty) ...[
                              Text(
                                isHi ? 'सेव किए गए कार्ड:' : 'Your Saved Cards:',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 6),
                              for (final card in _savedCards)
                                _buildAccordionRadioRow(
                                  selected: _selectedSavedCardTokenId == card.tokenId,
                                  leading: CardNetworkLogo(network: card.network, height: 22),
                                  title: '${card.network} ${card.maskedDisplay}',
                                  subtitle: [
                                    if (card.issuer != null && card.issuer!.isNotEmpty) card.issuer!,
                                    if (card.expiryLabel.isNotEmpty) '${isHi ? "वैधता" : "Exp"} ${card.expiryLabel}',
                                  ].join(' • '),
                                  isDark: isDark,
                                  onTap: () => setState(() => _selectedSavedCardTokenId = card.tokenId),
                                ),
                              const SizedBox(height: 4),
                            ],
                            Text(
                              isHi
                                  ? 'कार्ड विवरण सीधे Razorpay सुरक्षित चेकआउट में दर्ज होंगे। कार्ड नंबर या CVV हमारे सर्वर पर सहेजे नहीं जाते।'
                                  : 'Enter card details securely inside Razorpay Checkout. Card numbers & CVV are never stored on our servers.',
                              style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.grey.shade700),
                            ),
                            if (!caps.savedCardsEnabled) ...[
                              const SizedBox(height: 6),
                              Text(
                                loc.tr('saved_cards_pending'),
                                style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade600),
                              ),
                            ],
                            const SizedBox(height: 12),
                            GBPrimaryButton(
                              key: const Key('btn_checkout_card_pay'),
                              label: !state.hasValidCartDistance
                                  ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                  : (isHi ? 'कार्ड से ₹${onlineTotal.toStringAsFixed(0)} भुगतान करें' : 'Pay ₹${onlineTotal.toStringAsFixed(0)} via Card'),
                              isLoading: _isSubmitting && _expandedSection == 'CARD',
                              onPressed: _isSubmitting || (!state.hasValidCartDistance && state.hasConfirmedAddress)
                                  ? null
                                  : () => _handlePlaceOrder(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    // ACCORDION 3: NET BANKING (Searchable Supported Banks + Logos)
                    if (showNetbanking) ...[
                      _buildAccordionSectionCard(
                        sectionKey: 'NETBANKING',
                        cardKey: const Key('accordion_netbanking'),
                        icon: Icons.account_balance_outlined,
                        leadingWidget: activeBankCode.isNotEmpty
                            ? BankLogoBadge(
                                bankCode: activeBankCode,
                                bankName: bankDisplayName(activeBankCode, netbankingBanks),
                                size: 36,
                              )
                            : null,
                        title: isHi ? '$nbNum. नेट बैंकिंग (Net Banking)' : '$nbNum. Net Banking',
                        subtitle: activeBankCode.isNotEmpty
                            ? bankDisplayName(activeBankCode, netbankingBanks)
                            : (isHi ? 'SBI, HDFC, ICICI, Axis व सभी प्रमुख बैंक' : 'All major Indian banks (₹0 COD fee)'),
                        isDark: isDark,
                        body: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              isHi ? 'लोकप्रिय बैंक:' : 'Popular Banks:',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: popularBanks.map((b) {
                                final code = b['code'] ?? '';
                                final name = b['name'] ?? code;
                                final picked = activeBankCode == code;
                                return InkWell(
                                  key: Key('chip_nb_popular_$code'),
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setState(() => _selectedNetbankingBank = code),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: picked
                                          ? GBColors.primary.withValues(alpha: 0.12)
                                          : (isDark ? GBColors.surfaceDark : Colors.grey.shade50),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: picked ? GBColors.primary : (isDark ? GBColors.borderDark : GBColors.borderLight),
                                        width: picked ? 1.5 : 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        BankLogoBadge(bankCode: code, bankName: name, size: 22),
                                        const SizedBox(width: 6),
                                        Text(
                                          code == 'SBIN'
                                              ? 'SBI'
                                              : code == 'HDFC'
                                                  ? 'HDFC'
                                                  : code == 'ICIC'
                                                      ? 'ICICI'
                                                      : code == 'UTIB'
                                                          ? 'Axis'
                                                          : code == 'KKBK'
                                                              ? 'Kotak'
                                                              : (code == 'BARB_R' || code == 'BARB')
                                                                  ? 'BoB'
                                                                  : (code == 'PUNB_R' || code == 'PUNB')
                                                                      ? 'PNB'
                                                                      : name,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
                                            color: picked ? GBColors.primary : null,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const Key('input_checkout_search_bank'),
                              controller: _bankSearchCtrl,
                              onChanged: (v) => setState(() => _bankSearchQuery = v),
                              decoration: InputDecoration(
                                hintText: loc.tr('search_bank_hint'),
                                prefixIcon: const Icon(Icons.search, size: 18),
                                suffixIcon: _bankSearchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.close, size: 17),
                                        onPressed: () {
                                          _bankSearchCtrl.clear();
                                          setState(() => _bankSearchQuery = '');
                                        },
                                      )
                                    : null,
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              constraints: const BoxConstraints(maxHeight: 220),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                              ),
                              child: filteredBanks.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Text(
                                        isHi ? 'कोई बैंक नहीं मिला' : 'No matching bank found',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 12, color: isDark ? Colors.white60 : Colors.grey.shade600),
                                      ),
                                    )
                                  : ListView.separated(
                                      shrinkWrap: true,
                                      padding: const EdgeInsets.symmetric(vertical: 4),
                                      itemCount: filteredBanks.length,
                                      separatorBuilder: (_, __) => Divider(height: 1, color: isDark ? GBColors.borderDark : GBColors.borderLight),
                                      itemBuilder: (_, idx) {
                                        final bank = filteredBanks[idx];
                                        final code = bank['code'] ?? '';
                                        final name = bank['name'] ?? code;
                                        final picked = activeBankCode == code;
                                        return InkWell(
                                          key: Key('nb_bank_option_$code'),
                                          onTap: () => setState(() => _selectedNetbankingBank = code),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                            child: Row(
                                              children: [
                                                BankLogoBadge(bankCode: code, bankName: name, size: 28),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Text(
                                                    name,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
                                                      color: picked ? GBColors.primary : null,
                                                    ),
                                                  ),
                                                ),
                                                Icon(
                                                  picked ? Icons.check_circle : Icons.radio_button_unchecked,
                                                  size: 18,
                                                  color: picked ? GBColors.primary : Colors.grey.shade400,
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                            ),
                            const SizedBox(height: 12),
                            GBPrimaryButton(
                              key: const Key('btn_checkout_netbanking_pay'),
                              label: !state.hasValidCartDistance
                                  ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                  : (isHi ? 'नेट बैंकिंग से ₹${onlineTotal.toStringAsFixed(0)} दें' : 'Pay ₹${onlineTotal.toStringAsFixed(0)} via Net Banking'),
                              isLoading: _isSubmitting && _expandedSection == 'NETBANKING',
                              onPressed: _isSubmitting || (!state.hasValidCartDistance && state.hasConfirmedAddress)
                                  ? null
                                  : () => _handlePlaceOrder(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    // ACCORDION 4: EMI
                    if (showEmi) ...[
                      _buildAccordionSectionCard(
                        sectionKey: 'EMI',
                        cardKey: const Key('accordion_emi'),
                        icon: Icons.calendar_month_outlined,
                        title: isHi ? '$emiNum. आसान ईएमआई (EMI)' : '$emiNum. EMI',
                        subtitle: isHi ? 'पात्र कार्ड व प्रदाताओं पर मासिक किस्त' : 'Credit/Debit Card & approved EMI providers',
                        isDark: isDark,
                        body: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                const BankLogoBadge(bankCode: 'HDFC', size: 22),
                                const BankLogoBadge(bankCode: 'ICIC', size: 22),
                                const BankLogoBadge(bankCode: 'SBIN', size: 22),
                                const BankLogoBadge(bankCode: 'UTIB', size: 22),
                                const BankLogoBadge(bankCode: 'KKBK', size: 22),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (caps.creditCardEmiEnabled)
                                  Chip(
                                    label: Text(
                                      isHi ? 'क्रेडिट कार्ड EMI' : 'Credit Card EMI',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                if (caps.debitCardEmiEnabled)
                                  Chip(
                                    label: Text(
                                      isHi ? 'डेबिट कार्ड EMI' : 'Debit Card EMI',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                if (caps.cardlessEmiEnabled && caps.cardlessEmiProviders.isNotEmpty)
                                  Chip(
                                    label: Text(
                                      isHi ? 'कार्डलेस EMI' : 'Cardless EMI',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                if (caps.noCostEmiEnabled)
                                  const Chip(
                                    label: Text(
                                      'No Cost EMI',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.teal),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (onlineTotal < caps.emiMinAmountInr)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  isHi
                                      ? 'आमतौर पर अधिकांश बैंकों में EMI ₹${caps.emiMinAmountInr}+ की खरीदारी पर लागू होती है। उपलब्ध प्लान Razorpay चेकआउट में दिखेंगे।'
                                      : 'Most banks enable EMI installments on purchases of ₹${caps.emiMinAmountInr}+. Eligible plans show inside Razorpay Checkout.',
                                  style: TextStyle(fontSize: 11.5, color: Colors.orange.shade800, fontWeight: FontWeight.w600),
                                ),
                              )
                            else
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  isHi
                                      ? 'बैंक EMI विकल्प, ब्याज दर और मासिक किस्त Razorpay सुरक्षित चेकआउट में दिखेंगे।'
                                      : 'Approved bank EMI tenure options and interest schedules display securely inside Razorpay Checkout.',
                                  style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.grey.shade700),
                                ),
                              ),
                            const SizedBox(height: 6),
                            GBPrimaryButton(
                              key: const Key('btn_checkout_emi_pay'),
                              label: !state.hasValidCartDistance
                                  ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                  : (isHi ? 'EMI विकल्प के साथ ₹${onlineTotal.toStringAsFixed(0)} दें' : 'Continue with EMI (₹${onlineTotal.toStringAsFixed(0)})'),
                              isLoading: _isSubmitting && _expandedSection == 'EMI',
                              onPressed: _isSubmitting || (!state.hasValidCartDistance && state.hasConfirmedAddress)
                                  ? null
                                  : () => _handlePlaceOrder(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    // ACCORDION COD: CASH ON DELIVERY (COD)
                    _buildAccordionSectionCard(
                      sectionKey: 'COD',
                      cardKey: const Key('accordion_cod'),
                      icon: Icons.payments_outlined,
                      title: isHi ? '$codNum. कैश ऑन डिलीवरी (COD)' : '$codNum. Cash on Delivery (COD)',
                      subtitle: (state.currentUser?.codDisabled ?? false)
                          ? (isHi ? 'COD अस्थायी रूप से बंद है — ऑनलाइन पेमेंट चुनें' : 'COD temporarily disabled — use online payment')
                          : (isHi ? 'नकद हैंडलिंग शुल्क: +₹10 लागू' : 'Includes ₹10 COD handling fee'),
                      trailingBadgeText: (state.currentUser?.codDisabled ?? false)
                          ? (isHi ? 'बंद' : 'Disabled')
                          : '+₹${codFee.toStringAsFixed(0)}',
                      isDark: isDark,
                      body: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (state.currentUser?.codDisabled == true) ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              margin: const EdgeInsets.only(bottom: 10),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: Colors.amber.shade400),
                              ),
                              child: Text(
                                loc.tr('cod_disabled_desc'),
                                style: TextStyle(fontSize: 12, color: Colors.amber.shade900, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ] else ...[
                            Text(
                              isHi
                                  ? 'नकद संग्रह और हैंडलिंग के लिए कैश ऑन डिलीवरी ऑर्डर पर ₹10 हैंडलिंग शुल्क लगता है (UPI पर ₹0)।'
                                  : 'A flat ₹10.00 COD handling fee applies to Cash on Delivery orders (₹0 for UPI).',
                              style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.grey.shade700),
                            ),
                          ],
                          const SizedBox(height: 10),
                          _buildCodFeeRow(loc.tr('subtotal'), '₹${state.cartSubtotal.toStringAsFixed(0)}'),
                          const SizedBox(height: 4),
                          _buildCodFeeRow(
                            loc.tr('delivery_fee'),
                            state.hasValidCartDistance
                                ? '₹${state.cartDeliveryFee.toStringAsFixed(0)}'
                                : '--',
                          ),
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
                                state.hasValidCartDistance ? '₹${codTotal.toStringAsFixed(0)}' : '--',
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: GBColors.primary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GBPrimaryButton(
                            key: const Key('btn_checkout_cod_confirm'),
                            label: (state.currentUser?.codDisabled ?? false)
                                ? (isHi ? 'COD बंद है (ऑनलाइन चुनें)' : 'COD Disabled (Use Online Pay)')
                                : !state.hasValidCartDistance
                                    ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                    : (isHi ? 'COD ऑर्डर पुष्ट करें (₹${codTotal.toStringAsFixed(0)})' : 'Confirm COD Order (₹${codTotal.toStringAsFixed(0)})'),
                            isLoading: _isSubmitting && _expandedSection == 'COD',
                            onPressed: _isSubmitting ||
                                    (state.currentUser?.codDisabled ?? false) ||
                                    (!state.hasValidCartDistance && state.hasConfirmedAddress)
                                ? null
                                : _handlePlaceOrder,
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
                          _buildCodFeeRow(
                            loc.tr('delivery_fee'),
                            state.hasValidCartDistance
                                ? '₹${state.cartDeliveryFee.toStringAsFixed(0)}'
                                : '--',
                          ),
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
                                state.hasValidCartDistance ? '₹${activeTotal.toStringAsFixed(0)}' : '--',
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
                    if (!(state.currentUser?.codDisabled ?? false)) ...[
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

            const SizedBox(height: 12),
            Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                    ),
                    child: Text(
                      isHi ? '120s कैंसिल नियम' : '120s Cancel Policy',
                      style: const TextStyle(fontSize: 11.5, decoration: TextDecoration.underline),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                    ),
                    child: Text(
                      isHi ? 'वापसी नियम' : 'Return Rules',
                      style: const TextStyle(fontSize: 11.5, decoration: TextDecoration.underline),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PoliciesScreen()),
                    ),
                    child: Text(
                      isHi ? 'पेमेंट नियम' : 'Payment Terms',
                      style: const TextStyle(fontSize: 11.5, decoration: TextDecoration.underline),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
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
    Widget? leadingWidget,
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
                  leadingWidget ??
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
      crossAxisAlignment: CrossAxisAlignment.start,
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
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
              color: highlight ? Colors.orange.shade800 : null,
            ),
          ),
        ),
      ],
    );
  }
}
