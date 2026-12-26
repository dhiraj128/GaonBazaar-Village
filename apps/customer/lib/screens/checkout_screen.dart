import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/razorpay_checkout_helper.dart';
import '../state/app_state.dart';
import '../widgets/customer_catalog_helpers.dart';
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

class _CheckoutScreenState extends State<CheckoutScreen> with WidgetsBindingObserver {
  // Accordion Sections: 'UPI', 'CARD', 'NETBANKING', 'EMI', 'COD'
  // Selected Payment Option: 'UPI_GPAY', 'UPI_PHONEPE', 'UPI_PAYTM', 'UPI_OTHER', 'CARD', 'NETBANKING', 'EMI', 'CARDLESS_EMI', 'COD'
  String _expandedSection = 'UPI';
  String _selectedUpiSubOption = 'UPI_GPAY';
  String _selectedPaymentOption = 'UPI_GPAY';
  String? _selectedNetbankingBank;
  String _bankSearchQuery = '';
  final TextEditingController _bankSearchCtrl = TextEditingController();
  final TextEditingController _cardNumberCtrl = TextEditingController();
  final TextEditingController _cardExpiryCtrl = TextEditingController();
  final TextEditingController _cardCvvCtrl = TextEditingController();
  final TextEditingController _cardNameCtrl = TextEditingController();
  List<GBSavedCard> _savedCards = [];
  String? _selectedSavedCardTokenId;
  bool _prefLoaded = false;
  bool _loadingUpiApps = true;
  bool _pendingVerificationFlag = false;
  bool _awaitingExternalPaymentReturn = false;
  Timer? _pendingStatusTimer;
  List<DetectedUpiApp> _detectedUpiApps = const [];
  String? _selectedOtherPackage;
  bool _isSubmitting = false;
  bool _isCheckingStatus = false;
  bool _isSwitchingToCod = false;
  String? _errorMessage;
  GBOrder? _pendingOnlineOrder;
  String _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
  final RazorpayCheckoutHelper _razorpayHelper = RazorpayCheckoutHelper();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        _pendingOnlineOrder != null &&
        (_awaitingExternalPaymentReturn || _pendingVerificationFlag) &&
        !_isCheckingStatus) {
      unawaited(_refreshPendingPaymentStatus(silent: true));
    }
  }

  void _startPendingStatusPolling() {
    _pendingStatusTimer?.cancel();
    _pendingStatusTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_pendingVerificationFlag || _pendingOnlineOrder == null) {
        _pendingStatusTimer?.cancel();
        _pendingStatusTimer = null;
        return;
      }
      if (!_isCheckingStatus) {
        unawaited(_refreshPendingPaymentStatus(silent: true));
      }
    });
  }

  void _stopPendingStatusPolling() {
    _pendingStatusTimer?.cancel();
    _pendingStatusTimer = null;
  }

  String _buildIdempotencyKey(CustomerAppState state, String storeId) {
    final sortedItems = List<GBCartItem>.from(state.activeCheckoutItems)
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
      final sid = state.activeCheckoutStoreId;
      if (sid != null && sid.isNotEmpty && state.hasConfirmedAddress) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            state.syncCartQuoteForStore(sid);
          }
        });
      }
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

  void _clearTransientCardInputs() {
    _cardNumberCtrl.clear();
    _cardExpiryCtrl.clear();
    _cardCvvCtrl.clear();
    _cardNameCtrl.clear();
  }

  Map<String, String>? _buildEphemeralCardPayloadIfValid(bool isHi) {
    final pan = _cardNumberCtrl.text.replaceAll(RegExp(r'\D'), '');
    final expRaw = _cardExpiryCtrl.text.replaceAll(RegExp(r'\s+'), '');
    final cvv = _cardCvvCtrl.text.replaceAll(RegExp(r'\D'), '');
    final holder = _cardNameCtrl.text.trim();
    if (pan.length < 13 || pan.length > 19) {
      setState(() {
        _expandedSection = 'CARD';
        _errorMessage = isHi ? 'कृपया मान्य 13–19 अंकों का कार्ड नंबर लिखें।' : 'Please enter a valid 13–19 digit Card Number.';
      });
      return null;
    }
    final expMatch = RegExp(r'^(\d{2})/(\d{2}|\d{4})$').firstMatch(expRaw);
    if (expMatch == null) {
      setState(() {
        _expandedSection = 'CARD';
        _errorMessage = isHi ? 'कृपया समाप्ति तिथि MM/YY प्रारूप में लिखें।' : 'Please enter Expiry Date in MM/YY format.';
      });
      return null;
    }
    final mm = int.tryParse(expMatch.group(1)!) ?? 0;
    final yyRaw = expMatch.group(2)!;
    final yy = yyRaw.length == 4 ? int.parse(yyRaw.substring(2)) : int.parse(yyRaw);
    if (mm < 1 || mm > 12) {
      setState(() {
        _expandedSection = 'CARD';
        _errorMessage = isHi ? 'समाप्ति माह 01 से 12 के बीच होना चाहिए।' : 'Expiry month must be between 01 and 12.';
      });
      return null;
    }
    final now = DateTime.now();
    final fullYear = 2000 + yy;
    if (fullYear < now.year || (fullYear == now.year && mm < now.month)) {
      setState(() {
        _expandedSection = 'CARD';
        _errorMessage = isHi ? 'कार्ड की समाप्ति तिथि बीत चुकी है।' : 'This card has expired.';
      });
      return null;
    }
    if (cvv.length < 3 || cvv.length > 4) {
      setState(() {
        _expandedSection = 'CARD';
        _errorMessage = isHi ? 'कृपया मान्य 3 या 4 अंकों का CVV लिखें।' : 'Please enter a valid 3 or 4 digit CVV.';
      });
      return null;
    }
    if (holder.length < 2) {
      setState(() {
        _expandedSection = 'CARD';
        _errorMessage = isHi ? 'कृपया कार्डधारक का नाम लिखें।' : 'Please enter the Cardholder Name.';
      });
      return null;
    }
    return {
      'number': pan,
      'expiry_month': mm.toString().padLeft(2, '0'),
      'expiry_year': yy.toString().padLeft(2, '0'),
      'cvv': cvv,
      'name': holder,
    };
  }

  double _computeMonthlyEmi(double principal, double? annualRatePct, int months) {
    if (months <= 0) return principal;
    final r = ((annualRatePct ?? 0) / 12.0) / 100.0;
    if (r <= 0) return principal / months;
    var factor = 1.0;
    for (var i = 0; i < months; i++) {
      factor *= (1 + r);
    }
    return (principal * r * factor) / (factor - 1);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopPendingStatusPolling();
    _clearTransientCardInputs();
    _bankSearchCtrl.dispose();
    _cardNumberCtrl.dispose();
    _cardExpiryCtrl.dispose();
    _cardCvvCtrl.dispose();
    _cardNameCtrl.dispose();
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
  }) {
    return RazorpayCheckoutHelper.runReviewerDemoPaymentDialog(
      context: context,
      apiClient: state.apiClient,
      order: order,
      paymentOption: _selectedPaymentOption,
      methodLabel: _reviewerPaymentLabel(isHi),
      isHi: isHi,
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

    Map<String, String>? ephemeralCardPayload;
    if (_selectedPaymentOption == 'CARD') {
      final hasEnteredCard = _cardNumberCtrl.text.trim().isNotEmpty ||
          _cardExpiryCtrl.text.trim().isNotEmpty ||
          _cardCvvCtrl.text.trim().isNotEmpty ||
          _cardNameCtrl.text.trim().isNotEmpty;
      if (hasEnteredCard || state.currentUser?.isReviewer != true) {
        ephemeralCardPayload = _buildEphemeralCardPayloadIfValid(isHi);
        if (ephemeralCardPayload == null) return;
      }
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
    });

    GBOrder? targetOrder = _pendingOnlineOrder;

    if (targetOrder == null) {
      final itemsPayload = state.activeCheckoutItems.map((i) => i.toJson()).toList();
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
      state.clearStoreCart(storeId);
      _showOrderSuccessSheet(targetOrder);
      return;
    }

    // Direct UPI App Intent via Razorpay Custom UI (or direct UPI Intent chooser without QR / intermediate prompts)
    setState(() {
      _pendingOnlineOrder = targetOrder;
      _awaitingExternalPaymentReturn = true;
    });

    late RazorpayFlowOutcome outcome;
    try {
      if (state.currentUser?.isReviewer == true && targetOrder.id.startsWith('rev_ord_')) {
        outcome = await _runReviewerDemoPaymentFlow(
          state: state,
          order: targetOrder,
          isHi: isHi,
        );
        if (!mounted) return;
        if (!outcome.paid && outcome.message?.contains('CANCELLED_ORDER') == true) {
          _stopPendingStatusPolling();
          _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
          setState(() {
            _isSubmitting = false;
            _pendingOnlineOrder = null;
            _pendingVerificationFlag = false;
            _errorMessage = isHi
                ? 'डेमो ऑनलाइन भुगतान रद्द किया गया (कोई शुल्क नहीं कटा)। आप दूसरा भुगतान विकल्प चुन सकते हैं।'
                : 'Demo online payment cancelled (no real charge). Select any payment method to try again.';
          });
          return;
        }
      } else {
        final resolvedTargetPkg = _resolvedTargetPackage();
        final useStandardIntentOnly = (_selectedPaymentOption != 'CARD' &&
                !_selectedPaymentOption.startsWith('UPI_')) ||
            (_selectedPaymentOption.startsWith('UPI_') &&
                (resolvedTargetPkg == null || resolvedTargetPkg.isEmpty)) ||
            (_selectedPaymentOption == 'CARD' &&
                (ephemeralCardPayload == null || ephemeralCardPayload.isEmpty));

        outcome = await _razorpayHelper.payForOrder(
          apiClient: state.apiClient,
          order: targetOrder,
          customerName: state.currentUser?.name ?? state.selectedAddress.recipientName,
          customerPhone: state.currentUser?.phone ?? state.selectedAddress.phone,
          customerEmail: state.currentUser?.email,
          preferredMethod: _selectedPaymentOption,
          preferredBankCode: _selectedNetbankingBank ?? state.preferredNetbankingBank,
          targetUpiPackageName: resolvedTargetPkg,
          ephemeralCard: ephemeralCardPayload,
          forceStandardFallback: useStandardIntentOnly,
        );
        _clearTransientCardInputs();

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
    } finally {
      _awaitingExternalPaymentReturn = false;
    }

    if (outcome.paid) {
      final verifiedStatus = await state.apiClient.getUpiStatus(targetOrder.id);
      if (!mounted) return;
      final serverPaid = verifiedStatus.isSuccess &&
          verifiedStatus.data?['payment_status'] == 'PAID';
      final isDemoPaid = state.currentUser?.isReviewer == true &&
          targetOrder.id.startsWith('rev_ord_') &&
          outcome.updatedOrder?.paymentStatus == 'PAID';
      if (serverPaid || isDemoPaid || outcome.updatedOrder?.paymentStatus == 'PAID') {
        final finalOrder = outcome.updatedOrder ??
            (await state.apiClient.getOrderDetails(targetOrder.id)).data ??
            targetOrder.copyWith(
              paymentMethod: 'ONLINE',
              paymentStatus: 'PAID',
              status: targetOrder.status == 'PLACED' ? 'CONFIRMED' : targetOrder.status,
              transactionId: outcome.paymentId,
            );
        if (!mounted) return;
        _stopPendingStatusPolling();
        state.upsertOrder(finalOrder);
        state.clearStoreCart(targetOrder.storeId);
        _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
        setState(() {
          _isSubmitting = false;
          _pendingOnlineOrder = null;
          _pendingVerificationFlag = false;
        });
        _showOrderSuccessSheet(finalOrder);
        return;
      }
    }
    // Verify the same payment through backend before deciding Pending vs Failed/Cancelled.
    {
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
        _stopPendingStatusPolling();
        state.upsertOrder(confirmedOrder);
        state.clearStoreCart(targetOrder.storeId);
        _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
        setState(() {
          _isSubmitting = false;
          _pendingOnlineOrder = null;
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
      final isPendingState = outcome.pendingConfirmation ||
          updatedPayStatus == 'PENDING_VERIFICATION' ||
          updatedPayStatus == 'PENDING';
      if (isPendingState) {
        _startPendingStatusPolling();
      } else {
        _stopPendingStatusPolling();
      }
      setState(() {
        _isSubmitting = false;
        _pendingOnlineOrder = targetOrder;
        _pendingVerificationFlag = isPendingState;
      });
    }
  }

  Future<void> _refreshPendingPaymentStatus({bool silent = false}) async {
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

    final status = ((pollRes.data?['payment_status'] as String?) ??
            detailsRes.data?.paymentStatus ??
            pending.paymentStatus)
        .toUpperCase();
    if (status == 'PAID') {
      _stopPendingStatusPolling();
      final paidOrder = (detailsRes.isSuccess && detailsRes.data != null)
          ? detailsRes.data!
          : pending.copyWith(
              paymentStatus: 'PAID',
              paymentMethod: 'ONLINE',
              status: pending.status == 'PLACED' ? 'CONFIRMED' : pending.status,
            );
      state.upsertOrder(paidOrder);
      state.clearStoreCart(pending.storeId);
      _attemptSalt = DateTime.now().microsecondsSinceEpoch.toString();
      setState(() {
        _pendingOnlineOrder = null;
        _pendingVerificationFlag = false;
      });
      _showOrderSuccessSheet(paidOrder);
    } else if (status == 'FAILED' || status == 'CANCELLED') {
      _stopPendingStatusPolling();
      setState(() {
        _pendingOnlineOrder = pending.copyWith(paymentStatus: status);
        _pendingVerificationFlag = false;
      });
    } else {
      setState(() {
        _pendingOnlineOrder = pending.copyWith(paymentStatus: status);
        _pendingVerificationFlag = true;
      });
      _startPendingStatusPolling();
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi
                  ? 'भुगतान अभी लंबित है ($status) — कृपया दोबारा भुगतान न करें।'
                  : 'Payment still pending ($status) — please do not pay again.',
            ),
          ),
        );
      }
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
      state.clearStoreCart(pending.storeId);
      setState(() {
        _isSwitchingToCod = false;
        _pendingOnlineOrder = null;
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
      state.clearStoreCart(pending.storeId);
      setState(() {
        _pendingOnlineOrder = null;
      });
      _showOrderSuccessSheet(refreshed.data!);
      return;
    }

    setState(() {
      _errorMessage = res.errorMessage ?? 'Unable to switch order to COD';
    });
  }

  void _showOrderSuccessSheet(GBOrder order) {
    _stopPendingStatusPolling();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => OrderConfirmedScreen(order: order),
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
                          await state.resolveCartStoreCoordinates(forceRefresh: true);
                          if (!mounted) return;
                          final oldPending = _pendingOnlineOrder;
                          if (oldPending != null && state.selectedAddress.id != prevAddrId) {
                            _stopPendingStatusPolling();
                            setState(() {
                              _pendingOnlineOrder = null;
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
                    if (state.selectedAddress.displayHeadline.isNotEmpty) ...[
                      Text(
                        state.selectedAddress.displayHeadline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      if (state.selectedAddress.displaySubline.isNotEmpty)
                        Text(
                          state.selectedAddress.displaySubline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                          ),
                        ),
                      const SizedBox(height: 2),
                    ] else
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
                final bool deliveryPricingLoading =
                    state.hasConfirmedAddress && state.isResolvingStoreLocation;
                final bool hasReadyPricing = state.hasConfirmedAddress &&
                    state.hasValidCartDistance &&
                    !state.isResolvingStoreLocation;
                final onlineTotal = state.cartTotalForPayment(isCod: false);
                final codFee = state.cartCodFee(isCod: true);
                final codTotal = state.cartTotalForPayment(isCod: true);
                final activeTotal = state.cartTotalForPayment(isCod: !_isOnlinePayment);
                final String totalDisplayText = deliveryPricingLoading
                    ? (isHi ? 'गणना हो रही है…' : 'Calculating...')
                    : (hasReadyPricing ? '₹${activeTotal.toStringAsFixed(0)}' : '--');
                final caps = state.paymentCapabilities;
                final isReviewerSandbox = state.currentUser?.isReviewer == true;
                final onlineAvailable = caps.onlineEnabled || isReviewerSandbox;
                final showCards = onlineAvailable && caps.cardsEnabled;
                final showNetbanking = onlineAvailable && caps.netbankingEnabled;
                final bool emiAmountOk =
                    isReviewerSandbox || !hasReadyPricing || onlineTotal >= caps.emiMinAmountInr;
                final showEmi = onlineAvailable &&
                    emiAmountOk &&
                    (caps.emiEnabled ||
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
                const preferredPopularOrder = ['SBIN', 'HDFC', 'ICIC', 'UTIB', 'PUNB_R', 'PUNB', 'BARB_R', 'BARB', 'CNRB'];
                final popularBanks = <Map<String, String>>[];
                for (final code in preferredPopularOrder) {
                  final found = netbankingBanks.where((b) => (b['code'] ?? '').toUpperCase() == code);
                  if (found.isNotEmpty && popularBanks.length < 6) {
                    popularBanks.add(found.first);
                  }
                }
                for (final b in netbankingBanks) {
                  if (popularBanks.length >= 6) break;
                  if (!popularBanks.any((p) => p['code'] == b['code'])) {
                    popularBanks.add(b);
                  }
                }
                final activeBankCode = (_selectedNetbankingBank ?? state.preferredNetbankingBank ?? '').toUpperCase();
                var nextSectionNum = 2;
                final cardNum = showCards ? nextSectionNum++ : 0;
                final nbNum = showNetbanking ? nextSectionNum++ : 0;
                final emiNum = showEmi ? nextSectionNum++ : 0;
                final codNum = nextSectionNum++;

                String payActionLabel({required bool isRetry}) {
                  if (!state.hasConfirmedAddress) {
                    return isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address';
                  }
                  if (deliveryPricingLoading) {
                    return isHi ? 'डिलीवरी शुल्क गणना…' : 'Calculating delivery...';
                  }
                  if (!hasReadyPricing) {
                    return isHi ? 'डिलीवरी शुल्क अप्राप्त' : 'Delivery Fee Unavailable';
                  }
                  final amt = onlineTotal.toStringAsFixed(0);
                  return isRetry ? 'Retry Pay ₹$amt' : 'Pay ₹$amt';
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Top Total Amount pill (never displays final total while delivery pricing is loading)
                    Container(
                      key: const Key('checkout_total_amount_card'),
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      decoration: BoxDecoration(
                        color: isDark
                            ? CustomerPalette.primaryGreen.withValues(alpha: 0.18)
                            : CustomerPalette.softGreenSurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              isHi ? 'कुल राशि' : 'Total Amount',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreenDeep,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              totalDisplayText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: deliveryPricingLoading ? 13.5 : 18,
                                fontWeight: FontWeight.w900,
                                color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreenDeep,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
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

                    // ACCORDION 1: UPI (expand in place; Pay ₹[amount] strictly inside selected app row)
                    _buildAccordionSectionCard(
                      sectionKey: 'UPI',
                      cardKey: const Key('accordion_upi'),
                      icon: Icons.account_balance_wallet_outlined,
                      leadingWidget: const UpiBrandLogo(optionKey: 'UPI', size: 36),
                      title: isHi ? '1. UPI भुगतान' : '1. UPI',
                      subtitle: isHi ? 'Google Pay, Paytm, PhonePe व अन्य UPI ऐप्स' : 'Google Pay, Paytm, PhonePe & Other UPI Apps',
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
                          _buildUpiSelectableRow(
                            rowKey: const Key('upi_row_gpay'),
                            selected: _selectedUpiSubOption == 'UPI_GPAY',
                            logo: UpiAppLogoBadge(
                              optionKey: 'UPI_GPAY',
                              iconBytes: _findAppByOption('UPI_GPAY')?.iconBytes,
                              size: 32,
                            ),
                            title: 'Google Pay',
                            subtitle: (!_loadingUpiApps && !_hasInstalledOption('UPI_GPAY'))
                                ? (isHi ? 'इस फ़ोन पर इंस्टॉल नहीं मिला' : 'Not detected on this device')
                                : null,
                            payLabel: payActionLabel(isRetry: _pendingOnlineOrder != null),
                            canShowPay: !_pendingVerificationFlag,
                            isLoadingPay: _isSubmitting && _expandedSection == 'UPI',
                            onPay: _isSubmitting || deliveryPricingLoading || (!hasReadyPricing && state.hasConfirmedAddress)
                                ? null
                                : () => _handlePlaceOrder(),
                            isDark: isDark,
                            onTap: _pendingVerificationFlag
                                ? null
                                : () => setState(() {
                                      _selectedUpiSubOption = 'UPI_GPAY';
                                      _selectedPaymentOption = 'UPI_GPAY';
                                    }),
                          ),
                          _buildUpiSelectableRow(
                            rowKey: const Key('upi_row_paytm'),
                            selected: _selectedUpiSubOption == 'UPI_PAYTM',
                            logo: UpiAppLogoBadge(
                              optionKey: 'UPI_PAYTM',
                              iconBytes: _findAppByOption('UPI_PAYTM')?.iconBytes,
                              size: 32,
                            ),
                            title: 'Paytm',
                            subtitle: (!_loadingUpiApps && !_hasInstalledOption('UPI_PAYTM'))
                                ? (isHi ? 'इस फ़ोन पर इंस्टॉल नहीं मिला' : 'Not detected on this device')
                                : null,
                            payLabel: payActionLabel(isRetry: _pendingOnlineOrder != null),
                            canShowPay: !_pendingVerificationFlag,
                            isLoadingPay: _isSubmitting && _expandedSection == 'UPI',
                            onPay: _isSubmitting || deliveryPricingLoading || (!hasReadyPricing && state.hasConfirmedAddress)
                                ? null
                                : () => _handlePlaceOrder(),
                            isDark: isDark,
                            onTap: _pendingVerificationFlag
                                ? null
                                : () => setState(() {
                                      _selectedUpiSubOption = 'UPI_PAYTM';
                                      _selectedPaymentOption = 'UPI_PAYTM';
                                    }),
                          ),
                          _buildUpiSelectableRow(
                            rowKey: const Key('upi_row_phonepe'),
                            selected: _selectedUpiSubOption == 'UPI_PHONEPE',
                            logo: UpiAppLogoBadge(
                              optionKey: 'UPI_PHONEPE',
                              iconBytes: _findAppByOption('UPI_PHONEPE')?.iconBytes,
                              size: 32,
                            ),
                            title: 'PhonePe',
                            subtitle: (!_loadingUpiApps && !_hasInstalledOption('UPI_PHONEPE'))
                                ? (isHi ? 'इस फ़ोन पर इंस्टॉल नहीं मिला' : 'Not detected on this device')
                                : null,
                            payLabel: payActionLabel(isRetry: _pendingOnlineOrder != null),
                            canShowPay: !_pendingVerificationFlag,
                            isLoadingPay: _isSubmitting && _expandedSection == 'UPI',
                            onPay: _isSubmitting || deliveryPricingLoading || (!hasReadyPricing && state.hasConfirmedAddress)
                                ? null
                                : () => _handlePlaceOrder(),
                            isDark: isDark,
                            onTap: _pendingVerificationFlag
                                ? null
                                : () => setState(() {
                                      _selectedUpiSubOption = 'UPI_PHONEPE';
                                      _selectedPaymentOption = 'UPI_PHONEPE';
                                    }),
                          ),
                          const SizedBox(height: 2),
                          InkWell(
                            key: const Key('upi_row_other'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: _pendingVerificationFlag
                                ? null
                                : () => setState(() {
                                      final others = _otherInstalledApps();
                                      if (others.isNotEmpty) {
                                        _selectedOtherPackage ??= others.first.packageName;
                                      }
                                      _selectedUpiSubOption = 'UPI_OTHER';
                                      _selectedPaymentOption = 'UPI_OTHER';
                                    }),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                              decoration: _selectedUpiSubOption == 'UPI_OTHER'
                                  ? BoxDecoration(
                                      color: GBColors.primary.withValues(alpha: isDark ? 0.12 : 0.05),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: GBColors.primary, width: 1.5),
                                    )
                                  : null,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          isHi ? 'अन्य UPI ऐप्स से भुगतान करें' : 'Pay with other UPI apps',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen,
                                          ),
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right,
                                        size: 18,
                                        color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen,
                                      ),
                                    ],
                                  ),
                                  if (_selectedUpiSubOption == 'UPI_OTHER') ...[
                                    if (_otherInstalledApps().isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      Wrap(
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
                                    ],
                                    if (!_pendingVerificationFlag) ...[
                                      const SizedBox(height: 10),
                                      GBPrimaryButton(
                                        key: const Key('btn_checkout_upi_pay'),
                                        backgroundColor: CustomerPalette.primaryGreen,
                                        label: payActionLabel(isRetry: _pendingOnlineOrder != null),
                                        isLoading: _isSubmitting && _expandedSection == 'UPI',
                                        onPressed: _isSubmitting || deliveryPricingLoading || (!hasReadyPricing && state.hasConfirmedAddress)
                                            ? null
                                            : () => _handlePlaceOrder(),
                                      ),
                                    ],
                                  ],
                                ],
                              ),
                            ),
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
                              const SizedBox(height: 8),
                            ],
                            TextField(
                              key: const Key('input_checkout_card_number'),
                              controller: _cardNumberCtrl,
                              keyboardType: TextInputType.number,
                              autofillHints: const [],
                              maxLength: 23,
                              decoration: InputDecoration(
                                labelText: isHi ? 'कार्ड नंबर' : 'Card Number',
                                hintText: '1234 5678 9012 3456',
                                prefixIcon: const Icon(Icons.credit_card_outlined, size: 18),
                                counterText: '',
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: const Key('input_checkout_card_expiry'),
                                    controller: _cardExpiryCtrl,
                                    keyboardType: TextInputType.datetime,
                                    autofillHints: const [],
                                    maxLength: 5,
                                    decoration: InputDecoration(
                                      labelText: isHi ? 'समाप्ति (MM/YY)' : 'Expiry Date',
                                      hintText: 'MM/YY',
                                      counterText: '',
                                      isDense: true,
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    key: const Key('input_checkout_card_cvv'),
                                    controller: _cardCvvCtrl,
                                    keyboardType: TextInputType.number,
                                    obscureText: true,
                                    autofillHints: const [],
                                    maxLength: 4,
                                    decoration: InputDecoration(
                                      labelText: 'CVV',
                                      hintText: '•••',
                                      counterText: '',
                                      isDense: true,
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('input_checkout_card_name'),
                              controller: _cardNameCtrl,
                              textCapitalization: TextCapitalization.words,
                              autofillHints: const [],
                              decoration: InputDecoration(
                                labelText: isHi ? 'कार्डधारक का नाम' : 'Cardholder Name',
                                hintText: isHi ? 'कार्ड पर लिखा नाम' : 'Name on card',
                                prefixIcon: const Icon(Icons.person_outline, size: 18),
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              isHi
                                  ? 'Razorpay द्वारा 100% सुरक्षित एन्क्रिप्टेड भुगतान। कार्ड नंबर या CVV कहीं भी सेव नहीं होता।'
                                  : 'Secured by Razorpay encrypted processing. Card numbers & CVV are never stored anywhere.',
                              style: TextStyle(fontSize: 11.5, color: isDark ? Colors.white70 : Colors.grey.shade700),
                            ),
                            const SizedBox(height: 12),
                            GBPrimaryButton(
                              key: const Key('btn_checkout_card_pay'),
                              backgroundColor: CustomerPalette.primaryGreen,
                              label: !state.hasConfirmedAddress
                                  ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                  : deliveryPricingLoading
                                      ? (isHi ? 'डिलीवरी शुल्क गणना…' : 'Calculating Delivery...')
                                      : !hasReadyPricing
                                          ? (isHi ? 'डिलीवरी शुल्क अप्राप्त' : 'Delivery Fee Unavailable')
                                          : (isHi ? 'सुरक्षित भुगतान करें' : 'Pay Securely'),
                              isLoading: _isSubmitting && _expandedSection == 'CARD',
                              onPressed: _isSubmitting ||
                                      _pendingVerificationFlag ||
                                      deliveryPricingLoading ||
                                      (!hasReadyPricing && state.hasConfirmedAddress)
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
                            : (isHi ? 'SBI, HDFC, ICICI, Axis व सभी प्रमुख बैंक' : 'All major Indian banks'),
                        isDark: isDark,
                        body: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              key: const Key('input_checkout_search_bank'),
                              controller: _bankSearchCtrl,
                              onChanged: (v) => setState(() => _bankSearchQuery = v),
                              decoration: InputDecoration(
                                hintText: isHi ? 'बैंक का नाम खोजें...' : 'Search Bank',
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
                            const SizedBox(height: 12),
                            Text(
                              isHi ? 'लोकप्रिय बैंक' : 'Popular Banks',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 8),
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: popularBanks.length,
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 8,
                                mainAxisSpacing: 8,
                                mainAxisExtent: 74,
                              ),
                              itemBuilder: (_, idx) {
                                final b = popularBanks[idx];
                                final code = b['code'] ?? '';
                                final name = b['name'] ?? code;
                                final picked = activeBankCode == code.toUpperCase();
                                final shortLabel = code == 'SBIN'
                                    ? 'SBI'
                                    : code == 'HDFC'
                                        ? 'HDFC'
                                        : code == 'ICIC'
                                            ? 'ICICI'
                                            : code == 'UTIB'
                                                ? 'Axis Bank'
                                                : code == 'CNRB'
                                                    ? 'Canara'
                                                    : (code == 'BARB_R' || code == 'BARB')
                                                        ? 'Bank of Baroda'
                                                        : (code == 'PUNB_R' || code == 'PUNB')
                                                            ? 'PNB'
                                                            : name;
                                return InkWell(
                                  key: Key('chip_nb_popular_$code'),
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setState(() => _selectedNetbankingBank = code),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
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
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        BankLogoBadge(bankCode: code, bankName: name, size: 24),
                                        const SizedBox(height: 4),
                                        Text(
                                          shortLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
                                            color: picked ? GBColors.primary : null,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            Text(
                              isHi ? 'सभी बैंक (${filteredBanks.length})' : 'All Banks (${filteredBanks.length})',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 6),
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
                                        final picked = activeBankCode == code.toUpperCase();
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
                              backgroundColor: CustomerPalette.primaryGreen,
                              label: !state.hasConfirmedAddress
                                  ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                  : deliveryPricingLoading
                                      ? (isHi ? 'डिलीवरी शुल्क गणना…' : 'Calculating Delivery...')
                                      : !hasReadyPricing
                                          ? (isHi ? 'डिलीवरी शुल्क अप्राप्त' : 'Delivery Fee Unavailable')
                                          : (isHi ? 'जारी रखें' : 'Continue'),
                              isLoading: _isSubmitting && _expandedSection == 'NETBANKING',
                              onPressed: _isSubmitting ||
                                      _pendingVerificationFlag ||
                                      deliveryPricingLoading ||
                                      (!hasReadyPricing && state.hasConfirmedAddress)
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
                            const SizedBox(height: 8),
                            if (caps.emiPlans.isNotEmpty) ...[
                              for (final plan in caps.emiPlans.take(4)) ...[
                                Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: isDark ? GBColors.surfaceDark : Colors.grey.shade50,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          BankLogoBadge(bankCode: (plan['issuer'] ?? '').toString(), size: 22),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              bankDisplayName((plan['issuer'] ?? '').toString(), netbankingBanks),
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      for (final tenure in ((plan['tenures'] as List?) ?? const []).take(3))
                                        if (tenure is Map && hasReadyPricing) ...[
                                          Builder(builder: (_) {
                                            final months = (tenure['months'] as num?)?.toInt() ?? 3;
                                            final rate = (tenure['interest_rate_pct'] as num?)?.toDouble();
                                            final monthly = _computeMonthlyEmi(onlineTotal, rate, months);
                                            final totalPayable = monthly * months;
                                            return Padding(
                                              padding: const EdgeInsets.only(top: 3),
                                              child: Text(
                                                '$months mo • ₹${monthly.toStringAsFixed(0)}/mo'
                                                '${rate != null ? " (${rate.toStringAsFixed(1)}% p.a.)" : ""}'
                                                ' • Total ₹${totalPayable.toStringAsFixed(0)}',
                                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                              ),
                                            );
                                          }),
                                        ],
                                    ],
                                  ),
                                ),
                              ],
                            ] else ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  hasReadyPricing
                                      ? (isHi
                                          ? 'कुल देय राशि ₹${onlineTotal.toStringAsFixed(0)} पर उपलब्ध बैंक EMI अवधि, मासिक किस्त और ब्याज दरें अगले Razorpay चरण में आपके पात्र कार्ड के अनुसार दिखेंगी।'
                                          : 'Order payable ₹${onlineTotal.toStringAsFixed(0)}. Live issuing-bank EMI durations, monthly instalments, interest & total payable load per your eligible card inside Razorpay Checkout.')
                                      : (isHi
                                          ? 'उपलब्ध बैंक EMI अवधि और मासिक किस्त अगले सुरक्षित Razorpay चरण में दिखेंगी।'
                                          : 'Available bank EMI durations, monthly instalments & interest load per your eligible card inside Razorpay Checkout.'),
                                  style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.grey.shade700),
                                ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            GBPrimaryButton(
                              key: const Key('btn_checkout_emi_pay'),
                              backgroundColor: CustomerPalette.primaryGreen,
                              label: !state.hasConfirmedAddress
                                  ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                  : deliveryPricingLoading
                                      ? (isHi ? 'डिलीवरी शुल्क गणना…' : 'Calculating Delivery...')
                                      : !hasReadyPricing
                                          ? (isHi ? 'डिलीवरी शुल्क अप्राप्त' : 'Delivery Fee Unavailable')
                                          : (isHi ? 'EMI से ₹${onlineTotal.toStringAsFixed(0)} भुगतान करें' : 'Continue with EMI (₹${onlineTotal.toStringAsFixed(0)})'),
                              isLoading: _isSubmitting && _expandedSection == 'EMI',
                              onPressed: _isSubmitting ||
                                      _pendingVerificationFlag ||
                                      deliveryPricingLoading ||
                                      (!hasReadyPricing && state.hasConfirmedAddress)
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
                            deliveryPricingLoading
                                ? (isHi ? 'गणना हो रही है…' : 'Calculating...')
                                : (hasReadyPricing
                                    ? (state.cartDeliveryFee == 0 && state.cartOriginalDeliveryFee > 0
                                        ? 'FREE (Launch Offer)'
                                        : '₹${state.cartDeliveryFee.toStringAsFixed(0)}')
                                    : '--'),
                            strikeValue: (!deliveryPricingLoading &&
                                    hasReadyPricing &&
                                    state.cartDeliveryFee == 0 &&
                                    state.cartOriginalDeliveryFee > 0)
                                ? '₹${state.cartOriginalDeliveryFee.toStringAsFixed(0)}'
                                : null,
                            valueColor: (!deliveryPricingLoading &&
                                    hasReadyPricing &&
                                    state.cartDeliveryFee == 0 &&
                                    state.cartOriginalDeliveryFee > 0)
                                ? const Color(0xFF0C8346)
                                : null,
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
                                deliveryPricingLoading
                                    ? (isHi ? 'गणना हो रही है…' : 'Calculating...')
                                    : (hasReadyPricing ? '₹${codTotal.toStringAsFixed(0)}' : '--'),
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: GBColors.primary),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GBPrimaryButton(
                            key: const Key('btn_checkout_cod_confirm'),
                            label: (state.currentUser?.codDisabled ?? false)
                                ? (isHi ? 'COD बंद है (ऑनलाइन चुनें)' : 'COD Disabled (Use Online Pay)')
                                : !state.hasConfirmedAddress
                                    ? (isHi ? 'डिलीवरी पता चुनें' : 'Select Delivery Address')
                                    : deliveryPricingLoading
                                        ? (isHi ? 'डिलीवरी शुल्क गणना…' : 'Calculating Delivery...')
                                        : !hasReadyPricing
                                            ? (isHi ? 'डिलीवरी शुल्क अप्राप्त' : 'Delivery Fee Unavailable')
                                            : (isHi ? 'COD ऑर्डर पुष्ट करें (₹${codTotal.toStringAsFixed(0)})' : 'Confirm COD Order (₹${codTotal.toStringAsFixed(0)})'),
                            isLoading: _isSubmitting && _expandedSection == 'COD',
                            onPressed: _isSubmitting ||
                                    _pendingVerificationFlag ||
                                    deliveryPricingLoading ||
                                    (state.currentUser?.codDisabled ?? false) ||
                                    (!hasReadyPricing && state.hasConfirmedAddress)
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
                          Builder(
                            builder: (context) {
                              final checkoutItems = state.activeCheckoutItems;
                              final itemCount = checkoutItems.fold<int>(0, (s, i) => s + i.quantity);
                              return Text(
                                isHi
                                    ? 'सामान सूची ($itemCount सामग्री)'
                                    : 'Item Summary ($itemCount items)',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                              );
                            },
                          ),
                          const SizedBox(height: 10),
                          ...state.activeCheckoutItems.map((item) => Padding(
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
                            deliveryPricingLoading
                                ? (isHi ? 'गणना हो रही है…' : 'Calculating...')
                                : (hasReadyPricing
                                    ? (state.cartDeliveryFee == 0 && state.cartOriginalDeliveryFee > 0
                                        ? 'FREE (Launch Offer)'
                                        : '₹${state.cartDeliveryFee.toStringAsFixed(0)}')
                                    : '--'),
                            strikeValue: (!deliveryPricingLoading &&
                                    hasReadyPricing &&
                                    state.cartDeliveryFee == 0 &&
                                    state.cartOriginalDeliveryFee > 0)
                                ? '₹${state.cartOriginalDeliveryFee.toStringAsFixed(0)}'
                                : null,
                            valueColor: (!deliveryPricingLoading &&
                                    hasReadyPricing &&
                                    state.cartDeliveryFee == 0 &&
                                    state.cartOriginalDeliveryFee > 0)
                                ? const Color(0xFF0C8346)
                                : null,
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
                                totalDisplayText,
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
              Builder(
                builder: (context) {
                  final ord = _pendingOnlineOrder!;
                  final amtText = '₹${ord.totalAmount.toStringAsFixed(0)}';
                  if (_pendingVerificationFlag) {
                    return Container(
                      key: const Key('card_payment_pending'),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.amber.shade400),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'PENDING',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.amber.shade900,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  isHi ? 'भुगतान लंबित है' : 'Payment Pending',
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isHi ? '$amtText · स्थिति अभी अंतिम नहीं है' : '$amtText · Status not final',
                                  style: TextStyle(fontSize: 12.5, color: Colors.amber.shade900),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            isHi ? 'कृपया दोबारा भुगतान न करें।' : 'Please do not pay again.',
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark ? Colors.white70 : CustomerPalette.mutedText,
                            ),
                          ),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            key: const Key('btn_check_payment_status'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF8A540E),
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(44),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: _isCheckingStatus ? null : () => _refreshPendingPaymentStatus(),
                            child: Text(
                              _isCheckingStatus
                                  ? (isHi ? 'जांच...' : 'Checking...')
                                  : (isHi ? 'स्थिति जांचें' : 'Check Status'),
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return Container(
                    key: const Key('card_payment_failed'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.red.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'FAILED OR CANCELLED',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.red.shade800,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                isHi ? 'भुगतान असफल रहा' : 'Payment Failed',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isHi ? '$amtText · भुगतान पूरा नहीं हुआ' : '$amtText · Payment not completed',
                                style: TextStyle(fontSize: 12.5, color: Colors.red.shade900),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          isHi ? 'आपका कार्ट अभी भी सुरक्षित है।' : 'Your cart is still there.',
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white70 : CustomerPalette.mutedText,
                          ),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          key: const Key('btn_retry_payment'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF9F4231),
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(44),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _isSubmitting ? null : () => _handlePlaceOrder(),
                          child: Text(
                            _isSubmitting
                                ? (isHi ? 'प्रतीक्षा करें...' : 'Retrying...')
                                : (isHi ? 'पुनः भुगतान करें' : 'Retry Payment'),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                        if (!(state.currentUser?.codDisabled ?? false)) ...[
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _isSwitchingToCod ? null : _switchPendingOrderToCod,
                            child: Text(
                              _isSwitchingToCod
                                  ? (isHi ? 'बदल रहा...' : 'Switching...')
                                  : (isHi ? 'कैश ऑन डिलीवरी (COD) में बदलें' : 'Switch to Cash on Delivery (COD)'),
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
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

  Widget _buildUpiSelectableRow({
    required Key rowKey,
    required bool selected,
    required Widget logo,
    required String title,
    String? subtitle,
    required String payLabel,
    required bool canShowPay,
    required bool isLoadingPay,
    required VoidCallback? onPay,
    required bool isDark,
    required VoidCallback? onTap,
  }) {
    return Container(
      key: rowKey,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: selected
            ? CustomerPalette.primaryGreen.withValues(alpha: isDark ? 0.14 : 0.04)
            : (isDark ? GBColors.surfaceDark : Colors.white),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected
              ? CustomerPalette.primaryGreen
              : (isDark ? GBColors.borderDark : GBColors.borderLight),
          width: selected ? 1.6 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? CustomerPalette.primaryGreen : Colors.grey.shade500,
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
                                color: CustomerPalette.primaryGreen,
                              ),
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                          ),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  logo,
                ],
              ),
            ),
          ),
          if (selected && canShowPay)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
              child: GBPrimaryButton(
                key: const Key('btn_checkout_upi_pay'),
                backgroundColor: CustomerPalette.primaryGreen,
                label: payLabel,
                isLoading: isLoadingPay,
                onPressed: onPay,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCodFeeRow(
    String label,
    String value, {
    bool highlight = false,
    String? strikeValue,
    Color? valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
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
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (strikeValue != null) ...[
              Text(
                strikeValue,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Colors.grey,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: highlight ? FontWeight.w800 : FontWeight.w700,
                color: valueColor ?? (highlight ? Colors.orange.shade800 : null),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class OrderConfirmedScreen extends StatelessWidget {
  final GBOrder order;

  const OrderConfirmedScreen({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shortId = order.id.length > 8 ? order.id.substring(0, 8) : order.id;
    final isPaid = order.paymentStatus.trim().toUpperCase() == 'PAID';
    final amountText = '₹${order.totalAmount.toStringAsFixed(0)}';

    return Scaffold(
      backgroundColor: isDark ? GBColors.backgroundDark : CustomerPalette.warmPageBg,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          isHi ? 'ऑर्डर कन्फर्म हो गया' : 'Order Confirmed',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                key: const Key('card_order_confirmed'),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: CustomerPalette.primaryGreen.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: CustomerPalette.softGreenSurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'SUCCESS',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: CustomerPalette.primaryGreen,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            isHi ? 'ऑर्डर कन्फर्म हो गया' : 'Order Confirmed',
                            style: const TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w900,
                              color: CustomerPalette.sectionHeadingText,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            isPaid
                                ? (isHi ? 'भुगतान सफल $amountText' : 'Paid $amountText')
                                : (isHi ? 'डिलीवरी पर देय $amountText (COD)' : 'Pay on Delivery $amountText (COD)'),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: CustomerPalette.primaryGreenDeep,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Order #$shortId',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    if (order.deliveryOtp.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: CustomerPalette.primaryGreen.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          isHi
                              ? 'डिलीवरी पिन: ${order.deliveryOtp}'
                              : 'Delivery PIN: ${order.deliveryOtp}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: CustomerPalette.primaryGreen,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    GBPrimaryButton(
                      key: const Key('btn_order_confirmed_track'),
                      backgroundColor: CustomerPalette.primaryGreen,
                      label: isHi ? 'ऑर्डर ट्रैक करें' : 'Track Order',
                      onPressed: () {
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
            ],
          ),
        ),
      ),
    );
  }
}
