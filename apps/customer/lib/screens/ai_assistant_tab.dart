import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../services/assistant_search.dart';
import '../services/verified_product_images.dart';
import '../services/voice_service.dart';
import '../state/app_state.dart';
import 'checkout_screen.dart';
import 'monthly_ration_screen.dart';
import 'order_tracking_screen.dart';
import 'product_details_screen.dart';
import 'store_details_screen.dart';
import 'support_chat_screen.dart';

const _assistantChannel = MethodChannel('com.gaonbazaar.customer/tts');
const _boloLiveChannel = MethodChannel('com.gaonbazaar.customer/bolo_live');
const _boloMicEventChannel = EventChannel('com.gaonbazaar.customer/bolo_mic');

enum _AssistantBusyState { idle, thinking, searchingStores, updatingCart }

typedef BoloVoiceSessionCallback = void Function({
  required bool active,
  required bool listening,
  required bool speaking,
  required bool busy,
  required String statusLabel,
  VoidCallback? onEnd,
});

class AiAssistantTab extends StatefulWidget {
  final void Function(int) onTabChange;
  final bool active;
  final BoloVoiceSessionCallback? onVoiceSessionChanged;
  const AiAssistantTab({
    super.key,
    this.active = true,
    required this.onTabChange,
    this.onVoiceSessionChanged,
  });

  @override
  State<AiAssistantTab> createState() => _AiAssistantTabState();
}

class _AiAssistantTabState extends State<AiAssistantTab>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _pulseController;

  bool _isListening = false;
  _AssistantBusyState _busyState = _AssistantBusyState.idle;
  bool get _isProcessing => _busyState != _AssistantBusyState.idle;
  bool _session = false;
  bool _isSpeaking = false;
  int _generation = 0;
  AssistantSearch _search = AssistantSearch();
  List<AssistantSearchMatch> _focusedMatches = const [];
  String? _lastCartTargetKey;
  bool _voiceOutputEnabled = true;
  String _voiceErrorHint = '';
  String _voiceUsageWarning = '';
  String? _previewingVoice;
  String _selectedLocaleId = 'hi_IN';
  String? _syncedAppLocale;
  Map<String, dynamic>? _voiceSpotlight;
  String _lastSpokenReply = '';
  DateTime _lastSpokenEndedAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Full-duplex Gemini Live WebSocket session state
  WebSocket? _liveWs;
  StreamSubscription? _liveWsSub;
  StreamSubscription? _micStreamSub;
  bool _usingLiveAudio = false;
  bool _liveAudioStarted = false;
  double _liveRms = 0.0;
  final StringBuffer _liveUserBuf = StringBuffer();
  final StringBuffer _liveAssistantBuf = StringBuffer();

  final List<Map<String, dynamic>> _messages = [];
  final List<Map<String, dynamic>> _voiceHistory = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = AppStateProvider.of(context);
      _selectedLocaleId = state.isHindi ? 'hi_IN' : 'en_IN';
      unawaited(state.refreshBoloUsage());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    if (_syncedAppLocale != state.preferredLanguage) {
      _syncedAppLocale = state.preferredLanguage;
      _selectedLocaleId = state.isHindi ? 'hi_IN' : 'en_IN';
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _session) _endVoice();
  }

  bool _isDisposing = false;

  @override
  void didUpdateWidget(AiAssistantTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep active voice session running seamlessly across Home, Categories, and Cart tabs.
  }

  void _emitVoiceSessionState() {
    final cb = widget.onVoiceSessionChanged;
    if (cb == null || _isDisposing || !mounted) return;
    final isHi = AppStateProvider.of(context).isHindi;
    final String statusLabel;
    if (_busyState == _AssistantBusyState.searchingStores) {
      statusLabel = isHi ? 'दुकानों में खोज रहे हैं...' : 'Searching stores...';
    } else if (_busyState == _AssistantBusyState.updatingCart) {
      statusLabel = isHi ? 'कार्ट अपडेट हो रहा है...' : 'Updating cart...';
    } else if (_busyState == _AssistantBusyState.thinking) {
      statusLabel = isHi ? 'सोच रहे हैं…' : 'Thinking...';
    } else if (_isSpeaking) {
      statusLabel = isHi ? 'बोलो • बोल रहे हैं' : 'Bolo • Speaking';
    } else if (_isListening) {
      statusLabel = isHi ? 'बोलो • सुन रहे हैं…' : 'Bolo • Listening';
    } else {
      statusLabel = isHi ? 'बोलो • सक्रिय' : 'Bolo • Active';
    }
    cb(
      active: _session,
      listening: _isListening,
      speaking: _isSpeaking,
      busy: _isProcessing,
      statusLabel: statusLabel,
      onEnd: _endVoice,
    );
  }

  void _startPulse() {
    if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  void _stopPulse() {
    if (_pulseController.isAnimating) {
      _pulseController.stop();
    }
    _pulseController.reset();
  }

  @override
  void dispose() {
    _isDisposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _stopPulse();
    _pulseController.dispose();
    _generation++;
    if (_session) {
      unawaited(_closeLiveVoiceResources());
      unawaited(_cancelNative());
    }
    VoiceService.instance.stopSpeaking();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 180,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
  }

  List<Map<String, dynamic>> _buildHistoryPayload() {
    return _messages
        .skip(_messages.length > 6 ? _messages.length - 6 : 0)
        .map((m) {
      return {
        'role': m['sender'] == 'user' ? 'user' : 'assistant',
        'text': m['text'] ?? '',
      };
    }).toList();
  }

  List<Map<String, dynamic>> _buildVoiceHistoryPayload() {
    return _voiceHistory
        .skip(_voiceHistory.length > 8 ? _voiceHistory.length - 8 : 0)
        .toList();
  }

  List<Map<String, dynamic>> _cartSnapshotPayload(
      CustomerAppState state, bool isHi) {
    return state.cartItems
        .map((c) => {
              'product_id': c.product.id,
              if (c.selectedVariant != null) 'variant_id': c.selectedVariant!.id,
              'name': isHi ? c.product.nameHi : c.product.nameEn,
              'name_en': c.product.nameEn,
              'name_hi': c.product.nameHi,
              'unit': c.selectedVariant?.size ?? c.product.unit,
              'quantity': c.quantity,
              'price': c.effectiveUnitPrice,
              'store_id': c.product.storeId,
              'stock_quantity':
                  c.selectedVariant?.stockQuantity ?? c.product.stockQuantity,
            })
        .toList();
  }

  Future<Map<String, dynamic>?> _syncAuthenticatedCartIfLoggedIn(
    CustomerAppState state, {
    required String storeId,
  }) async {
    if ((state.authToken ?? '').trim().isEmpty || storeId.trim().isEmpty) {
      return null;
    }
    try {
      final res = await state.apiClient.syncCart(
        storeId: storeId,
        deliveryLatitude:
            state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
        deliveryLongitude:
            state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
        items: state.cartItems.map((c) => c.toJson()).toList(),
      );
      if (res.isSuccess && res.data != null) {
        return res.data;
      }
    } catch (_) {
      // Fall back cleanly to local CustomerAppState calculation when offline or mocked.
    }
    return null;
  }

  String _localized(TurnLanguage lang, String en, String hi, String mixed) =>
      switch (lang) {
        TurnLanguage.english => en,
        TurnLanguage.hindi => hi,
        TurnLanguage.hinglish => mixed,
      };

  String _revisedCartTotalText(
    CustomerAppState state,
    TurnLanguage lang, {
    Map<String, dynamic>? syncData,
  }) {
    if (state.cartItems.isEmpty) {
      return _localized(
        lang,
        'Your cart is now empty. Cart total is ₹0.00.',
        'अब आपका कार्ट खाली है। कुल बिल: ₹0.00।',
        'Ab aapka cart khali hai. Cart total ₹0.00 hai.',
      );
    }
    final syncedTotal = (syncData?['total_amount'] as num?)?.toDouble();
    final hasFee = syncData != null
        ? (syncData['delivery_fee'] != null &&
            syncData['is_serviceable'] == true &&
            syncedTotal != null)
        : state.hasValidCartDistance;
    final total = hasFee
        ? (syncedTotal ?? state.cartTotal)
        : state.cartSubtotal;
    final count = state.cartCount;
    if (hasFee) {
      return _localized(
        lang,
        'Revised cart total ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
        'अपडेटेड कार्ट कुल बिल ($count सामान): ₹${total.toStringAsFixed(2)}।',
        'Revised cart total ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
      );
    }
    return _localized(
      lang,
      'Revised cart subtotal ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
      'अपडेटेड कार्ट उप-योग ($count सामान): ₹${total.toStringAsFixed(2)}।',
      'Revised cart subtotal ($count item${count == 1 ? '' : 's'}): ₹${total.toStringAsFixed(2)}.',
    );
  }

  Future<void> _addSingleProductMap(
      Map<String, dynamic> p, int reqQty, bool isHi) async {
    final state = AppStateProvider.of(context);
    final pStoreId = (p['store_id'] ?? '').toString().trim();
    final stockQty = (p['stock_quantity'] as num?)?.toInt() ?? 0;
    final inStock = p['in_stock'] != false && stockQty > 0;
    if (pStoreId.isEmpty || !inStock) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi
                  ? '${p['name_hi'] ?? p['name_en'] ?? 'सामान'} अभी नजदीकी दुकान में स्टॉक में नहीं है।'
                  : '${p['name_en'] ?? 'Item'} is currently out of stock.',
            ),
            backgroundColor: GBColors.warning,
          ),
        );
      }
      return;
    }

    final pStoreName = (p['store_name'] ?? 'Nearby Store').toString();

    final prod = GBProduct(
      id: p['id'].toString(),
      storeId: pStoreId,
      nameEn: p['name_en']?.toString() ?? 'Item',
      nameHi: p['name_hi']?.toString() ?? (p['name_en']?.toString() ?? 'सामान'),
      category: 'Grocery',
      unit: p['unit']?.toString() ?? '1 unit',
      price: (p['price'] as num?)?.toDouble() ?? 0.0,
      mrp: (p['mrp'] as num?)?.toDouble() ??
          ((p['price'] as num?)?.toDouble() ?? 0.0),
      imageUrl: p['image_url']?.toString() ?? '',
      inStock: true,
      stockQuantity: stockQty,
    );
    final rawVar = p['variant'];
    final GBProductVariant? variant = rawVar is Map
        ? GBProductVariant.fromJson(Map<String, dynamic>.from(rawVar))
        : null;
    final storeLat = (p['store_latitude'] as num?)?.toDouble();
    final storeLng = (p['store_longitude'] as num?)?.toDouble();
    final beforeQty = variant != null
        ? state.getVariantQuantity(prod.id, variant.id)
        : state.getItemQuantity(prod.id);
    final effStock = variant != null ? variant.stockQuantity : stockQty;
    final addTimes = reqQty.clamp(1, effStock > 0 ? effStock : 1);
    for (int i = 0; i < addTimes; i++) {
      if (!state.addToCart(prod, pStoreName,
          storeLatitude: storeLat, storeLongitude: storeLng, variant: variant)) {
        break;
      }
    }
    final afterQty = variant != null
        ? state.getVariantQuantity(prod.id, variant.id)
        : state.getItemQuantity(prod.id);
    final actualAdded = afterQty - beforeQty;
    final verified = actualAdded > 0 && state.currentCartStoreId == pStoreId;
    if (verified) {
      _lastCartTargetKey = '${prod.id}__${variant?.id ?? 'base'}__';
      unawaited(_syncAuthenticatedCartIfLoggedIn(state, storeId: pStoreId));
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            verified
                ? (isHi
                    ? '${prod.nameHi} ($actualAdded) कार्ट में जोड़ा गया'
                    : 'Added $actualAdded x ${prod.nameEn} to cart')
                : (isHi
                    ? '${prod.nameHi} की अधिकतम स्टॉक सीमा कार्ट में पहले से है।'
                    : 'Could not add more ${prod.nameEn} (stock limit reached).'),
          ),
          backgroundColor: verified ? GBColors.success : GBColors.warning,
        ),
      );
    }
  }

  _AssistantBusyState _inferTextBusyState(String cleanQuery) {
    final low = cleanQuery.toLowerCase();
    if (RegExp(r'\b(add|remove|delete|update|change|make it|clear cart|empty cart|hata|hatao|daal do|daalo)\b|जोड़|हटा|कर दो')
        .hasMatch(low)) {
      return _AssistantBusyState.updatingCart;
    }
    if (_isPureGreetingUtterance(cleanQuery) ||
        RegExp(r'^(hi|hello|hey|namaste|namaskar|hola|good morning|good evening|how are you|thanks|thank you|ok|okay|bye)[!.? ]*$|^(नमस्ते|नमस्कार|धन्यवाद|ठीक है)[!।? ]*$')
            .hasMatch(low) ||
        RegExp(r'\b(place( my| an)? order|confirm( my)? order|checkout|pay (now|via|with|by)|start payment)\b')
            .hasMatch(low)) {
      return _AssistantBusyState.thinking;
    }
    return _AssistantBusyState.searchingStores;
  }

  static const Set<String> _greetingTokens = {
    'hi', 'hii', 'hello', 'hey', 'helo', 'suno', 'suniye', 'sunno', 'sunna',
    'bolo', 'namaste', 'namaskar', 'pranam', 'good', 'morning', 'afternoon',
    'evening', 'thanks', 'thank', 'you', 'ok', 'okay', 'bye',
    'सुनो', 'सुनिए', 'बोलो', 'नमस्ते', 'नमस्कार', 'हेलो', 'हैलो', 'हाय',
    'प्रणाम', 'धन्यवाद', 'शुक्रिया', 'ठीक', 'है',
  };

  static const Set<String> _greetingFillers = {
    'ji', 'na', 'bhai', 'bhaiya', 'didi', 'sir', 'madam', 'haan', 'जी', 'ना', 'हाँ', 'हां',
  };

  bool _isPureGreetingUtterance(String text) {
    final clean = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) return false;
    final words = clean.split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || words.length > 3) return false;
    return words.any(_greetingTokens.contains) &&
        words.every((w) => _greetingTokens.contains(w) || _greetingFillers.contains(w));
  }

  bool _hasExplicitVoiceAddIntent(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(add|put|daal|dal do|daal do|cart mein)\b|जोड़|डाल',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isPlaceOrderRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(place( my| an)? order|confirm( my)? order|complete checkout|checkout|start checkout|proceed to checkout)\b|ऑर्डर (करो|दे|दें|बुक|कन्फर्म)|चेकआउट करो',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isDirectPaymentRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(pay now|start payment|make payment|complete payment|pay via|pay with|pay by)\b|पेमेंट करो|भुगतान करो',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isTrackOrderRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(track( my)? order|order status|where is my order|my orders?|delivery status)\b|ऑर्डर कहाँ|ऑर्डर ट्रैक|मेरा ऑर्डर',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isFindStoresRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(nearby stores?|stores? near|shops? near|find stores?)\b|पास की दुकान|नज़दीकी दुकान',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isMonthlyRationRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(monthly grocery|monthly ration|ration list|rashan)\b|मासिक राशन',
      caseSensitive: false,
    ).hasMatch(low);
  }

  bool _isRecommendRequest(String text) {
    final low = text.toLowerCase();
    return RegExp(
      r'\b(recommend|suggestions?|suggest|popular items?)\b|सुझाव|अच्छा सामान',
      caseSensitive: false,
    ).hasMatch(low) && !RegExp(r'\b(add|remove|update)\b', caseSensitive: false).hasMatch(low);
  }

  String _orderNotAllowedReply(TurnLanguage lang) => _localized(
        lang,
        'I can’t place an order.',
        'मैं ऑर्डर नहीं दे सकता।',
        'Main order place nahi kar sakta.',
      );

  Future<void> _handleUserMessage(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return;
    if (_session) _endVoice();
    if (_isProcessing) return;

    final state = AppStateProvider.of(context);
    final detectedLang = turnLanguage(cleanQuery, null);
    final isHi = detectedLang != TurnLanguage.english || state.isHindi;

    setState(() {
      _messages.add({
        'sender': 'user',
        'text': cleanQuery,
        'type': 'text',
        'time': DateTime.now(),
      });
      _voiceHistory.add({'role': 'user', 'text': cleanQuery});
      _textController.clear();
      _voiceErrorHint = '';
      _busyState = _inferTextBusyState(cleanQuery);
    });
    _scrollToBottom();

    if (_isDirectPaymentRequest(cleanQuery)) {
      final refusal = _orderNotAllowedReply(detectedLang);
      _voiceHistory.add({'role': 'assistant', 'text': refusal});
      setState(() {
        _busyState = _AssistantBusyState.idle;
        _messages.add({
          'sender': 'assistant',
          'text': refusal,
          'type': 'text',
          'intent': 'CANNOT_PLACE_ORDER',
          'time': DateTime.now(),
        });
      });
      _scrollToBottom();
      if (widget.active && _voiceOutputEnabled) {
        VoiceService.instance.speak(refusal, isHindi: detectedLang != TurnLanguage.english);
      }
      return;
    }

    if (_isPlaceOrderRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleNavigateCheckoutAction(0, detectedLang, spokenMode: false);
      return;
    }

    if (_isTrackOrderRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleTrackOrderAction(0, detectedLang, spokenMode: false);
      return;
    }

    if (_isFindStoresRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleFindStoresAction(0, detectedLang, spokenMode: false);
      return;
    }

    if (_isMonthlyRationRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleMonthlyRationAction(0, detectedLang, spokenMode: false);
      return;
    }

    if (_isRecommendRequest(cleanQuery)) {
      setState(() => _busyState = _AssistantBusyState.idle);
      await _handleRecommendProductsAction(0, detectedLang, spokenMode: false);
      return;
    }

    final cartSnapshot = _cartSnapshotPayload(state, isHi);

    final res = await state.apiClient.querySmartAssistant(
      query: cleanQuery,
      storeId: state.currentCartStoreId,
      preferredLanguage: detectedLang == TurnLanguage.hindi
          ? 'hi'
          : (detectedLang == TurnLanguage.english ? 'en' : 'auto'),
      latitude:
          state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude:
          state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: _buildVoiceHistoryPayload().isNotEmpty
          ? _buildVoiceHistoryPayload()
          : _buildHistoryPayload(),
      cartItems: cartSnapshot,
    );

    if (!mounted) return;

    if (res.isSuccess && res.data != null) {
      // handled below
    } else {
      await _handleTypedCatalogFallback(cleanQuery, detectedLang, state);
      return;
    }

    final loc = GBLocalizations.of(context);
    final data = res.data!;
    final intent = (data['intent']?.toString() ?? 'GENERAL_HELP').toUpperCase();
    final replyText = (data['reply']?.toString() ??
            (isHi
                ? data['reply_hi']?.toString()
                : data['reply_en']?.toString()) ??
            '')
        .trim();
    final rawItems =
        (data['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final candidates = (data['candidate_products'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final matchedProdMap = data['matched_product'] as Map<String, dynamic>?;
    final singleQty = (data['quantity'] as num?)?.toInt() ?? 1;

    final List<Map<String, dynamic>> addedItemsSummary = [];
    String displayMessage = replyText;
    String cardType = 'text';

    if (intent == 'ADD_TO_CART') {
      final List<Map<String, dynamic>> itemsToProcess = rawItems.isNotEmpty
          ? rawItems
          : (matchedProdMap != null
              ? [
                  {'product': matchedProdMap, 'quantity': singleQty}
                ]
              : <Map<String, dynamic>>[]);

      final List<String> skippedReasons = [];

      for (final entry in itemsToProcess) {
        final p = (entry['product'] as Map?)?.cast<String, dynamic>();
        if (p == null) continue;
        final pName =
            (isHi ? (p['name_hi'] ?? p['name_en']) : (p['name_en'] ?? 'Item'))
                .toString();
        final pStoreId = (p['store_id'] ?? '').toString().trim();
        final stockQty = (p['stock_quantity'] as num?)?.toInt() ?? 0;
        final inStock = p['in_stock'] != false && stockQty > 0;

        if (pStoreId.isEmpty || !inStock) {
          skippedReasons.add(
            isHi
                ? '$pName अभी स्टॉक में नहीं है'
                : '$pName is currently out of stock',
          );
          continue;
        }

        final pStoreName = (p['store_name'] ?? 'Nearby Store').toString();

        final reqQty =
            ((entry['quantity'] as num?)?.toInt() ?? 1).clamp(1, stockQty);
        final prod = GBProduct(
          id: p['id'].toString(),
          storeId: pStoreId,
          nameEn: p['name_en']?.toString() ?? 'Item',
          nameHi:
              p['name_hi']?.toString() ?? (p['name_en']?.toString() ?? 'सामान'),
          category: p['category']?.toString() ?? 'Grocery',
          subcategory: p['subcategory']?.toString(),
          brand: p['brand']?.toString(),
          unit: p['unit']?.toString() ?? '1 unit',
          price: (p['price'] as num?)?.toDouble() ?? 0.0,
          mrp: (p['mrp'] as num?)?.toDouble() ??
              ((p['price'] as num?)?.toDouble() ?? 0.0),
          imageUrl: p['image_url']?.toString() ?? '',
          inStock: true,
          stockQuantity: stockQty,
        );

        final storeLat = (p['store_latitude'] as num?)?.toDouble();
        final storeLng = (p['store_longitude'] as num?)?.toDouble();
        final int beforeQty = state.getItemQuantity(prod.id);
        for (int i = 0; i < reqQty; i++) {
          if (!state.addToCart(prod, pStoreName,
              storeLatitude: storeLat, storeLongitude: storeLng)) {
            break;
          }
        }
        final int afterQty = state.getItemQuantity(prod.id);
        final int actualAdded = afterQty - beforeQty;

        if (actualAdded > 0 && state.currentCartStoreId == pStoreId) {
          addedItemsSummary.add({
            'cart_key': '${prod.id}__base__',
            'name': isHi ? prod.nameHi : prod.nameEn,
            'qty': actualAdded,
            'total_in_cart': afterQty,
            'unit': prod.unit,
            'price': prod.price,
            'store_name': pStoreName,
          });
          if (actualAdded < reqQty) {
            skippedReasons.add(
              isHi
                  ? '$pName की केवल $stockQty इकाई स्टॉक में है (कुल कार्ट: $afterQty)'
                  : '$pName capped at available stock ($afterQty in cart)',
            );
          }
        } else {
          skippedReasons.add(
            isHi
                ? '$pName कार्ट में नहीं जुड़ पाया (स्टॉक खत्म या दूसरी दुकान का सामान)'
                : 'Could not add $pName (stock limit reached)',
          );
        }
      }

      if (addedItemsSummary.isNotEmpty) {
        cardType = 'added_items';
        final firstAddedKey = addedItemsSummary.first['cart_key']?.toString();
        if (firstAddedKey != null && firstAddedKey.isNotEmpty) {
          _lastCartTargetKey = firstAddedKey;
        }
        final synced = state.currentCartStoreId != null
            ? await _syncAuthenticatedCartIfLoggedIn(
                state,
                storeId: state.currentCartStoreId!,
              )
            : null;
        if (!mounted) return;
        final verifiedList = addedItemsSummary
            .map((a) => '${a['qty']} x ${a['name']} (${a['unit']})')
            .join(', ');
        final totalSuffix = _revisedCartTotalText(
          state,
          isHi ? TurnLanguage.hindi : TurnLanguage.english,
          syncData: synced,
        );
        displayMessage = isHi
            ? 'कार्ट में जोड़ा गया: $verifiedList। $totalSuffix'
            : 'Added to cart: $verifiedList. $totalSuffix';
        if (skippedReasons.isNotEmpty) {
          displayMessage = '$displayMessage\n${skippedReasons.join('. ')}';
        }
      } else {
        cardType = 'text';
        displayMessage = skippedReasons.isNotEmpty
            ? skippedReasons.join('. ')
            : (isHi
                ? 'कार्ट में कोई सामान नहीं जुड़ पाया। कृपया जो सामान स्टॉक में है वह चुनें।'
                : 'No items were added to your cart. Please choose an available item.');
      }
    } else if (intent == 'UPDATE_QUANTITY') {
      final firstEntry = rawItems.isNotEmpty
          ? rawItems.first
          : (matchedProdMap != null
              ? {'product': matchedProdMap, 'quantity': singleQty}
              : null);
      final targetMap = (firstEntry?['product'] as Map?)?.cast<String, dynamic>() ??
          matchedProdMap;
      final desiredQty =
          (firstEntry?['quantity'] as num?)?.toInt() ?? singleQty;
      final targetId = targetMap?['id']?.toString() ?? '';
      final targetName =
          (targetMap?['name_en'] ?? '').toString().toLowerCase();
      final matchInCart = state.cartItems.cast<GBCartItem?>().firstWhere(
            (c) =>
                (targetId.isNotEmpty && c?.product.id == targetId) ||
                (targetName.isNotEmpty &&
                    (c?.product.nameEn.toLowerCase().contains(targetName) ??
                        false)),
            orElse: () =>
                state.cartItems.length == 1 ? state.cartItems.first : null,
          );
      if (matchInCart != null && desiredQty >= 1) {
        final effStock = matchInCart.selectedVariant?.stockQuantity ??
            matchInCart.product.stockQuantity;
        final storeId = state.currentCartStoreId ?? matchInCart.product.storeId;
        final name = isHi ? matchInCart.product.nameHi : matchInCart.product.nameEn;
        if (desiredQty > effStock) {
          displayMessage = isHi
              ? '$name के केवल $effStock पैक स्टॉक में उपलब्ध हैं।'
              : 'Only $effStock pack(s) of $name are available in stock.';
        } else {
          final prevQty = matchInCart.quantity;
          while (matchInCart.quantity < desiredQty) {
            final before = matchInCart.quantity;
            state.incrementItem(matchInCart.uniqueKey);
            if (matchInCart.quantity == before) break;
          }
          while (matchInCart.quantity > desiredQty) {
            final before = matchInCart.quantity;
            state.decrementItem(matchInCart.uniqueKey);
            if (state.getItemQuantity(matchInCart.product.id) == 0 ||
                matchInCart.quantity == before) {
              break;
            }
          }
          _lastCartTargetKey = matchInCart.uniqueKey;
          final synced =
              await _syncAuthenticatedCartIfLoggedIn(state, storeId: storeId);
          if (!mounted) return;
          final totalSuffix = _revisedCartTotalText(
            state,
            isHi ? TurnLanguage.hindi : TurnLanguage.english,
            syncData: synced,
          );
          displayMessage = isHi
              ? '$name की मात्रा $prevQty से बदलकर ${matchInCart.quantity} कर दी गई है। $totalSuffix'
              : 'Updated $name from $prevQty to ${matchInCart.quantity} pack(s). $totalSuffix';
        }
      }
    } else if (intent == 'REMOVE_FROM_CART' &&
        (matchedProdMap != null || rawItems.isNotEmpty)) {
      final firstTarget = matchedProdMap ??
          (rawItems.first['product'] as Map?)?.cast<String, dynamic>();
      final targetId = firstTarget?['id']?.toString() ?? '';
      final targetName =
          (firstTarget?['name_en'] ?? '').toString().toLowerCase();
      final matchInCart = state.cartItems.cast<GBCartItem?>().firstWhere(
            (c) =>
                (targetId.isNotEmpty && c?.product.id == targetId) ||
                (targetName.isNotEmpty &&
                    (c?.product.nameEn.toLowerCase().contains(targetName) ??
                        false)),
            orElse: () => null,
          );
      if (matchInCart != null) {
        final prevStoreId =
            state.currentCartStoreId ?? matchInCart.product.storeId;
        final removedName =
            isHi ? matchInCart.product.nameHi : matchInCart.product.nameEn;
        final count = matchInCart.quantity;
        for (int i = 0; i < count; i++) {
          state.decrementItem(matchInCart.uniqueKey);
        }
        if (_lastCartTargetKey == matchInCart.uniqueKey) {
          _lastCartTargetKey = null;
        }
        final synced = await _syncAuthenticatedCartIfLoggedIn(
          state,
          storeId: prevStoreId,
        );
        if (!mounted) return;
        final totalSuffix = _revisedCartTotalText(
          state,
          isHi ? TurnLanguage.hindi : TurnLanguage.english,
          syncData: synced,
        );
        displayMessage = isHi
            ? '$removedName कार्ट से हटा दिया गया है। $totalSuffix'
            : 'Removed $removedName from your cart. $totalSuffix';
      }
    } else if (intent == 'CLEAR_CART') {
      final prevStoreId = state.currentCartStoreId;
      state.clearCart();
      _lastCartTargetKey = null;
      if (prevStoreId != null && prevStoreId.isNotEmpty) {
        await _syncAuthenticatedCartIfLoggedIn(state, storeId: prevStoreId);
        if (!mounted) return;
      }
    } else if (intent == 'SHOW_CART') {
      cardType = 'cart_summary';
    } else if (intent == 'UNAVAILABLE_ITEM') {
      cardType = candidates.isNotEmpty ? 'candidates' : 'text';
      displayMessage = replyText.isNotEmpty
          ? replyText
          : loc.tr('product_unavailable_exact');
    } else if ((intent == 'NEEDS_CLARIFICATION' || intent == 'SEARCH') &&
        candidates.isNotEmpty) {
      cardType = 'candidates';
    } else if (intent == 'CANNOT_PLACE_ORDER') {
      cardType = 'text';
      displayMessage = _orderNotAllowedReply(turnLanguage(cleanQuery, null));
    } else if (intent == 'REDIRECT_SUPPORT') {
      cardType = 'redirect_support';
    }

    setState(() {
      _busyState = _AssistantBusyState.idle;
      _voiceHistory.add({'role': 'assistant', 'text': displayMessage});
      _messages.add({
        'sender': 'assistant',
        'text': displayMessage,
        'type': cardType,
        'intent': intent,
        if (addedItemsSummary.isNotEmpty) 'added_items': addedItemsSummary,
        if (candidates.isNotEmpty) 'candidates': candidates,
        'time': DateTime.now(),
      });
    });
    _scrollToBottom();
    if (widget.active && _voiceOutputEnabled && displayMessage.isNotEmpty) {
      VoiceService.instance.speak(
        displayMessage,
        isHindi: isHi,
        voiceGender: state.preferredVoice,
      );
    }
  }

  bool _current(int id) => mounted && id == _generation && _session;

  Future<void> _closeLiveVoiceResources() async {
    _usingLiveAudio = false;
    _liveRms = 0.0;
    try {
      await _micStreamSub?.cancel();
    } catch (_) {}
    _micStreamSub = null;
    try {
      await _liveWsSub?.cancel();
    } catch (_) {}
    _liveWsSub = null;
    try {
      _liveWs?.add(jsonEncode({'type': 'end'}));
      await _liveWs?.close();
    } catch (_) {}
    _liveWs = null;
    if (_liveAudioStarted) {
      _liveAudioStarted = false;
      try {
        await _boloLiveChannel
            .invokeMethod<void>('stopLiveAudio')
            .timeout(const Duration(milliseconds: 500));
      } catch (_) {}
    }
  }

  void _endVoice({String hint = ''}) {
    ++_generation;
    if (_session) {
      unawaited(_closeLiveVoiceResources());
      unawaited(_cancelNative());
      unawaited(VoiceService.instance.stopSpeaking());
    }
    _liveUserBuf.clear();
    _liveAssistantBuf.clear();
    _voiceHistory.clear();
    _focusedMatches = const [];
    _stopPulse();
    setState(() {
      _busyState = _AssistantBusyState.idle;
      _session = _isSpeaking = _isListening = _usingLiveAudio = false;
      _liveRms = 0.0;
      _voiceErrorHint = hint;
    });
    _emitVoiceSessionState();
  }

  Future<void> _previewVoiceGender(String gender) async {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    final clean = gender == 'male' ? 'male' : 'female';
    await state.setPreferredVoice(clean);
    if (!mounted) return;
    setState(() => _previewingVoice = clean);

    final sampleText = isHi
        ? (clean == 'female'
            ? 'नमस्ते, मैं बोलो हूँ। आज मैं आपकी क्या मदद कर सकती हूँ?'
            : 'नमस्ते, मैं बोलो हूँ। बताइए आज मैं आपकी क्या मदद कर सकता हूँ?')
        : "Hi! I'm Bolo, and I'm ready to chat and help you shop.";

    try {
      await VoiceService.instance.stopSpeaking();
      final prev = await state.apiClient.fetchAssistantVoicePreview(
        voice: clean,
        lang: state.currentLocale,
      );
      if (!mounted) return;
      final wav = prev['wavBytes'];
      if (prev['available'] == true && wav is Uint8List && wav.isNotEmpty) {
        try {
          await _boloLiveChannel.invokeMethod<void>('playWavPreview', {'wav': wav});
          if (mounted) setState(() => _previewingVoice = null);
          return;
        } catch (_) {}
      }
      await _assistantChannel.invokeMethod<bool>('speak', {
        'text': sampleText,
        'isHindi': isHi,
        'voiceGender': clean,
      }).timeout(const Duration(seconds: 12));
    } catch (_) {
    } finally {
      if (mounted) setState(() => _previewingVoice = null);
    }
  }

  Future<void> _cancelNative() async {
    try {
      await _assistantChannel.invokeMethod<void>('assistantCancel');
    } on PlatformException {
      // Native cancellation is best-effort.
    } on MissingPluginException {
      // Native cancellation is unavailable in headless widget tests.
    }
  }

  Future<void> _toggleVoiceRecognition() async {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    if (_session && (_isSpeaking || _isProcessing)) {
      if (_usingLiveAudio) {
        try {
          await _boloLiveChannel.invokeMethod<void>('clearPlayback');
        } catch (_) {}
        setState(() {
          _isSpeaking = false;
          _isListening = true;
          _busyState = _AssistantBusyState.idle;
        });
        _emitVoiceSessionState();
        return;
      }
      // Support natural interruption during either speaking or thinking without ending call.
      final id = ++_generation;
      _lastSpokenEndedAt = DateTime.now();
      setState(() {
        _busyState = _AssistantBusyState.idle;
        _isSpeaking = false;
      });
      await VoiceService.instance.stopSpeaking();
      if (_current(id)) await _listen(id);
      return;
    }
    if (_session) {
      _endVoice();
      return;
    }
    _search = AssistantSearch();
    _focusedMatches = const [];
    _voiceHistory.clear();
    _liveUserBuf.clear();
    _liveAssistantBuf.clear();
    final id = ++_generation;
    setState(() {
      _session = true;
      _isListening = false;
      _busyState = _AssistantBusyState.thinking;
      _voiceErrorHint = '';
      _voiceUsageWarning = '';
    });
    _emitVoiceSessionState();
    await VoiceService.instance.cancelListening();
    await VoiceService.instance.stopSpeaking();
    if (!_current(id)) return;
    final available = await VoiceService.instance.initialize();
    if (!_current(id)) return;
    if (!available) {
      _endVoice(
        hint: VoiceService.formatFriendlySpeechError(
          'permission',
          isHi: isHi,
        ),
      );
      return;
    }

    // Attempt full-duplex Gemini Live Audio session first when authenticated & native engine available.
    if ((state.authToken ?? '').trim().isNotEmpty) {
      final liveStarted = await _startLiveVoiceSession(id);
      if (!_current(id)) return;
      if (liveStarted) return;
    }

    await _startVoiceGreeting(id);
  }

  Future<bool> _startLiveVoiceSession(int id) async {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    final probeTimeout = Platform.environment.containsKey('FLUTTER_TEST')
        ? const Duration(milliseconds: 60)
        : const Duration(seconds: 2);
    try {
      // Probe & initialize native full-duplex AEC audio FIRST so unsupported platforms/tests exit immediately.
      await _boloLiveChannel
          .invokeMapMethod<String, dynamic>('startLiveAudio')
          .timeout(probeTimeout);
      _liveAudioStarted = true;
      if (!_current(id)) {
        await _closeLiveVoiceResources();
        return false;
      }

      // Check allowance & single-session readiness
      final ticketRes = await state.apiClient.createAssistantLiveTicket();
      if (!_current(id)) {
        await _closeLiveVoiceResources();
        return false;
      }
      if (!ticketRes.isSuccess) {
        await _closeLiveVoiceResources();
        if (ticketRes.statusCode == 429) {
          _endVoice(hint: _voiceErrorFor(isHi ? TurnLanguage.hindi : TurnLanguage.english, statusCode: 429));
          return true;
        }
        return false;
      }
      final caps = ticketRes.data?['capabilities'] as Map?;
      if (caps != null && caps['gemini_live_configured'] == false) {
        await _closeLiveVoiceResources();
        return false;
      }
      final usage = ticketRes.data?['usage'] as Map?;
      if (usage != null && usage['warning_5min'] == true && mounted) {
        final minsLeft = ((usage['remaining_seconds'] as num?)?.toInt() ?? 300) ~/ 60;
        setState(() {
          _voiceUsageWarning = isHi
              ? 'आज की बोलो कॉल सीमा में लगभग $minsLeft मिनट शेष हैं।'
              : 'About $minsLeft min of your daily Bolo voice limit remaining today.';
        });
      }

      final ticket = ticketRes.data?['ticket']?.toString();
      final wsUri = state.apiClient.buildAssistantLiveWsUri(
        voice: state.preferredVoice,
        lang: state.currentLocale,
        ticket: ticket,
        latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
        longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      );
      final ws = await WebSocket.connect(
        wsUri.toString(),
        headers: {'Authorization': 'Bearer ${state.authToken}'},
      ).timeout(const Duration(seconds: 12));
      if (!_current(id)) {
        await ws.close();
        await _closeLiveVoiceResources();
        return false;
      }

      _liveWs = ws;
      _usingLiveAudio = true;

      // Push initial cart context into live relay
      final cartSnap = _cartSnapshotPayload(state, isHi);
      if (cartSnap.isNotEmpty) {
        ws.add(jsonEncode({
          'type': 'context',
          'cart_items': cartSnap,
          if (state.hasConfirmedAddress) 'latitude': state.selectedAddress.latitude,
          if (state.hasConfirmedAddress) 'longitude': state.selectedAddress.longitude,
        }));
      }

      // Continuous microphone PCM stream (no repeated restarts between turns)
      _micStreamSub = _boloMicEventChannel.receiveBroadcastStream().listen((raw) {
        if (!_current(id) || !_usingLiveAudio || _liveWs == null) return;
        if (raw is Map) {
          final pcm = raw['pcm'];
          final rms = (raw['rms'] as num?)?.toDouble() ?? 0.0;
          if (mounted) setState(() => _liveRms = rms);
          if (pcm is Uint8List && pcm.isNotEmpty) {
            try {
              _liveWs?.add(pcm);
            } catch (_) {}
          }
        }
      });

      final setupCompleter = Completer<bool>();
      _liveWsSub = ws.listen(
        (frame) {
          if (!_current(id)) return;
          _handleLiveServerMessage(id, frame, setupCompleter);
        },
        onError: (_) {
          if (!setupCompleter.isCompleted) setupCompleter.complete(false);
          if (_current(id) && _usingLiveAudio) {
            unawaited(_switchLiveToFallback(id));
          }
        },
        onDone: () {
          if (!setupCompleter.isCompleted) setupCompleter.complete(false);
          if (_current(id) && _usingLiveAudio) {
            unawaited(_switchLiveToFallback(id));
          }
        },
      );

      final ready = await setupCompleter.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => false,
      );
      if (!ready || !_current(id)) {
        await _closeLiveVoiceResources();
        return false;
      }
      _startPulse();
      return true;
    } on MissingPluginException {
      await _closeLiveVoiceResources();
      return false;
    } catch (_) {
      await _closeLiveVoiceResources();
      return false;
    }
  }

  Future<void> _switchLiveToFallback(int id) async {
    await _closeLiveVoiceResources();
    if (!_current(id)) return;
    if (mounted) {
      setState(() {
        _isSpeaking = false;
        _isListening = false;
        _busyState = _AssistantBusyState.idle;
      });
      _emitVoiceSessionState();
    }
    await _listen(id);
  }

  void _handleLiveServerMessage(
    int id,
    dynamic rawFrame,
    Completer<bool> setupCompleter,
  ) {
    if (rawFrame is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(rawFrame) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final mType = msg['type']?.toString() ?? '';
    if (mType == 'session_ready') {
      if (!setupCompleter.isCompleted) setupCompleter.complete(true);
      if (mounted) {
        setState(() {
          _busyState = _AssistantBusyState.idle;
          _isListening = true;
        });
        _emitVoiceSessionState();
      }
      return;
    }
    if (mType == 'mode_switch') {
      if (!setupCompleter.isCompleted) setupCompleter.complete(false);
      if (_current(id)) unawaited(_switchLiveToFallback(id));
      return;
    }
    if (mType == 'audio') {
      final b64 = msg['data']?.toString() ?? '';
      if (b64.isNotEmpty) {
        try {
          final bytes = base64Decode(b64);
          unawaited(_boloLiveChannel.invokeMethod<void>('playPcm24k', {'pcm': bytes}));
        } catch (_) {}
        if (!_isSpeaking && mounted) {
          setState(() => _isSpeaking = true);
          _emitVoiceSessionState();
        }
      }
      return;
    }
    if (mType == 'interrupted') {
      _liveAssistantBuf.clear();
      unawaited(_boloLiveChannel.invokeMethod<void>('clearPlayback'));
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isListening = true;
        });
        _emitVoiceSessionState();
      }
      return;
    }
    if (mType == 'transcript') {
      final role = msg['role']?.toString() ?? 'assistant';
      final t = msg['text']?.toString() ?? '';
      if (t.isNotEmpty) {
        if (role == 'user') {
          _liveUserBuf.write(t);
        } else {
          _liveAssistantBuf.write(t);
        }
      }
      return;
    }
    if (mType == 'turn_complete') {
      final uTxt = _liveUserBuf.toString().trim();
      final aTxt = _liveAssistantBuf.toString().trim();
      if (uTxt.isNotEmpty) _voiceHistory.add({'role': 'user', 'text': uTxt});
      if (aTxt.isNotEmpty) _voiceHistory.add({'role': 'assistant', 'text': aTxt});
      _liveUserBuf.clear();
      _liveAssistantBuf.clear();
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isListening = true;
          _busyState = _AssistantBusyState.idle;
        });
        _emitVoiceSessionState();
      }
      return;
    }
    if (mType == 'ui_event' && msg['event'] is Map) {
      unawaited(_applyLiveUiEvent(Map<String, dynamic>.from(msg['event'] as Map)));
      return;
    }
    if (mType == 'usage_warning') {
      final rem = ((msg['remaining_seconds'] as num?)?.toInt() ?? 300) ~/ 60;
      final isHi = AppStateProvider.of(context).isHindi;
      if (mounted) {
        setState(() {
          _voiceUsageWarning = isHi
              ? 'आज की बोलो कॉल सीमा में लगभग $rem मिनट शेष हैं।'
              : 'About $rem min remaining in your 30-min daily Bolo allowance.';
        });
      }
      return;
    }
    if (mType == 'error') {
      if (!setupCompleter.isCompleted) setupCompleter.complete(false);
      final code = msg['code']?.toString();
      final isHi = AppStateProvider.of(context).isHindi;
      _endVoice(
        hint: code == 'limit_reached'
            ? _voiceErrorFor(isHi ? TurnLanguage.hindi : TurnLanguage.english, statusCode: 429)
            : (msg['message']?.toString() ?? ''),
      );
    }
  }

  Future<void> _applyLiveUiEvent(Map<String, dynamic> ev) async {
    if (!mounted) return;
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    final evType = ev['type']?.toString() ?? '';

    if (evType == 'product_cards' && ev['products'] is List) {
      final list = (ev['products'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      if (list.isEmpty) return;
      setState(() {
        _voiceSpotlight = {
          'text': isHi
              ? 'आस-पास की दुकानों से चुने गए उत्पाद:'
              : 'Available products from nearby stores:',
          'type': 'candidates',
          'candidates': list,
        };
      });
    } else if (evType == 'cart_mutation') {
      final op = ev['operation']?.toString();
      if (op == 'add' && ev['product'] is Map) {
        final p = Map<String, dynamic>.from(ev['product'] as Map);
        final qty = (ev['quantity'] as num?)?.toInt() ?? 1;
        await _addSingleProductMap(p, qty, isHi);
      } else if (op == 'update') {
        final pid = ev['product_id']?.toString() ?? '';
        final qty = (ev['quantity'] as num?)?.toInt() ?? 1;
        final item = state.cartItems.cast<GBCartItem?>().firstWhere(
              (c) => c?.product.id == pid,
              orElse: () => null,
            );
        if (item != null) {
          while (item.quantity < qty) {
            final prev = item.quantity;
            state.incrementItem(item.uniqueKey);
            if (item.quantity == prev) break;
          }
          while (item.quantity > qty) {
            final prev = item.quantity;
            state.decrementItem(item.uniqueKey);
            if (state.getItemQuantity(pid) == 0 || item.quantity == prev) break;
          }
        }
      } else if (op == 'remove') {
        final pid = ev['product_id']?.toString() ?? '';
        final item = state.cartItems.cast<GBCartItem?>().firstWhere(
              (c) => c?.product.id == pid,
              orElse: () => null,
            );
        if (item != null) {
          final cnt = item.quantity;
          for (int i = 0; i < cnt; i++) {
            state.decrementItem(item.uniqueKey);
          }
        }
      }
      if (mounted) setState(() {});
    } else if (evType == 'cart_snapshot') {
      setState(() {
        _voiceSpotlight = {
          'text': isHi ? 'आपका मौजूदा कार्ट:' : 'Your current shopping cart:',
          'type': 'cart_summary',
        };
      });
    } else if (evType == 'store_cards' && ev['stores'] is List) {
      final stores = (ev['stores'] as List)
          .whereType<Map>()
          .map((m) => GBStore.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      setState(() {
        _voiceSpotlight = {
          'text': isHi ? 'आस-पास की दुकानें:' : 'Nearby approved stores:',
          'type': 'stores',
          'stores': stores,
        };
      });
    } else if (evType == 'order_cards' && ev['orders'] is List) {
      final rawOrders = (ev['orders'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      setState(() {
        _voiceSpotlight = {
          'text': isHi ? 'आपके ऑर्डर:' : 'Your recent orders:',
          'type': 'orders',
          'orders': rawOrders,
        };
      });
    } else if (evType == 'navigate') {
      final scr = ev['screen']?.toString() ?? '';
      if (scr == 'checkout') {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CheckoutScreen()));
      } else if (scr == 'cart') {
        widget.onTabChange(2);
      } else if (scr == 'monthly_ration') {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => MonthlyRationScreen(onNavigateTab: widget.onTabChange)));
      } else if (scr == 'support') {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SupportChatScreen()));
      }
    }
  }

  Future<void> _startVoiceGreeting(int id) async {
    final state = AppStateProvider.of(context);
    final language = state.isHindi ? TurnLanguage.hindi : TurnLanguage.english;
    Map<String, dynamic>? finalData;
    String? streamedErr;
    int? streamedErrCode;

    await for (final ev in state.apiClient.streamAssistantConversation(
      query: '',
      turnType: 'greeting',
      preferredLanguage: _conversationLanguage(language),
      preferredVoice: state.preferredVoice,
      latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: const [],
    )) {
      if (!_current(id)) return;
      if (ev['type'] == 'final') {
        finalData = ev;
      } else if (ev['type'] == 'error') {
        streamedErrCode = (ev['statusCode'] as num?)?.toInt();
        streamedErr = ev['errorMessage']?.toString();
      }
    }
    if (!_current(id)) return;
    if (finalData == null && streamedErrCode != null && streamedErrCode != 404 && streamedErrCode < 500) {
      _endVoice(
        hint: _voiceErrorFor(
          language,
          statusCode: streamedErrCode,
          errorMessage: streamedErr,
          isGreetingStart: true,
        ),
      );
      return;
    }
    final reply = (finalData?['reply']?.toString().trim().isNotEmpty == true)
        ? finalData!['reply'].toString().trim()
        : _localized(
            language,
            'Hello! How can I help you today?',
            'नमस्ते! बताइए आज मैं आपकी क्या मदद कर सकता हूँ?',
            'Hello! Bataiye aaj kya madad karoon?',
          );
    await _continueVoiceWithReply(id, reply, language, addBubble: false);
  }

  String _conversationLanguage(TurnLanguage language) => switch (language) {
        TurnLanguage.english => 'en',
        TurnLanguage.hindi => 'hi',
        TurnLanguage.hinglish => 'hinglish',
      };

  String _voiceErrorFor(
    TurnLanguage language, {
    int? statusCode,
    String? errorMessage,
    bool isGreetingStart = false,
  }) {
    if (statusCode == 401 || statusCode == 403) {
      return _localized(
        language,
        'Please sign in with your customer account to continue.',
        'जारी रखने के लिए कृपया अपने ग्राहक खाते से साइन इन करें।',
        'Continue karne ke liye customer account se sign in karein.',
      );
    }
    if (statusCode == 404) {
      return _localized(
        language,
        'The voice conversation route is not available on this backend.',
        'इस बैकएंड पर वॉइस बातचीत सेवा उपलब्ध नहीं है।',
        'Is backend par voice conversation route उपलब्ध नहीं है।',
      );
    }
    if (statusCode == 429) {
      return _localized(
        language,
        'Daily voice limit reached for today. Please try again later or type below.',
        'आज की वॉइस सीमा पूरी हो गई है। आप नीचे लिखकर भी पूछ सकते हैं।',
        'Aaj ki voice limit poori ho gayi hai. Neeche type karke puchh sakte hain.',
      );
    }
    if (statusCode == 503 || statusCode == 502 || statusCode == 504) {
      return _localized(
        language,
        'Assistant is momentarily busy. Please tap the mic to try again or type below.',
        'सहायक अभी व्यस्त है। कृपया माइक दबाकर फिर कोशिश करें या नीचे लिखें।',
        'Assistant abhi busy hai. Mic dabakar phir try karein ya type karein.',
      );
    }
    return isGreetingStart
        ? _localized(
            language,
            'Could not connect to the backend. Check your connection and try again.',
            'बैकएंड से संपर्क नहीं हो सका। कनेक्शन जाँचकर फिर कोशिश करें।',
            'Backend se connection nahi hua. Network check karke phir try karein.',
          )
        : _localized(
            language,
            'Request failed. Check your connection and try again.',
            'अनुरोध पूरा नहीं हो सका। कनेक्शन जाँचकर फिर कोशिश करें।',
            'Request fail ho gayi. Connection check karke try karein.',
          );
  }

  Future<void> _continueVoiceWithReply(
    int id,
    String reply,
    TurnLanguage language, {
    String type = 'text',
    String? intent,
    List<Map<String, dynamic>> addedItems = const [],
    List<Map<String, dynamic>> candidates = const [],
    bool addBubble = true,
  }) async {
    if (!_current(id)) return;
    setState(() {
      if (addBubble) {
        _messages.add({
          'sender': 'assistant',
          'text': reply,
          'type': type,
          if (intent != null) 'intent': intent,
          if (addedItems.isNotEmpty) 'added_items': addedItems,
          'candidates': candidates,
          'time': DateTime.now(),
        });
      } else if (candidates.isNotEmpty || addedItems.isNotEmpty || type == 'cart_summary' || type == 'orders' || type == 'stores') {
        _voiceSpotlight = {
          'text': reply,
          'type': type,
          'candidates': candidates,
          'added_items': addedItems,
        };
      }
      _voiceHistory.add({'role': 'assistant', 'text': reply});
      _busyState = _AssistantBusyState.idle;
      _isSpeaking = _voiceOutputEnabled;
    });
    _emitVoiceSessionState();
    if (addBubble) _scrollToBottom();
    await _speakAndListen(id, reply, language);
  }

  Future<void> _handleTypedCatalogFallback(
    String cleanQuery,
    TurnLanguage lang,
    CustomerAppState state,
  ) async {
    String reply;
    String cardType = 'text';
    List<Map<String, dynamic>> cards = [];

    if (_isPureGreetingUtterance(cleanQuery)) {
      reply = _localized(
        lang,
        'Hello! How can I help you find groceries or daily essentials today?',
        'नमस्ते! आज मैं आपके लिए कौन सा सामान खोजने में मदद करूँ?',
        'Hello! Aaj main aapke liye kaun sa samaan dhoondhne mein madad karoon?',
      );
    } else if (!state.hasConfirmedAddress) {
      reply = _localized(
        lang,
        'Please select your delivery address to search nearby stores.',
        'आस-पास का सामान खोजने के लिए डिलीवरी पता चुनें।',
        'Nearby stores देखने के लिए delivery address चुनें।',
      );
    } else {
      final incomplete = state.browseStores.any(
        (s) => !state.browseProductsByStore.containsKey(s.id),
      );
      try {
        await state
            .refreshBrowseCatalogIfNeeded(force: incomplete)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
      if (!mounted) return;

      final allProducts =
          state.browseProductsByStore.values.expand((p) => p).toList();
      if (allProducts.isEmpty) {
        reply = _localized(
          lang,
          'Unable to load nearby store items right now. Please check your internet and try again.',
          'अभी नज़दीकी दुकानों का सामान लोड नहीं हो पाया। कृपया नेटवर्क जाँचकर फिर प्रयास करें।',
          'Abhi nearby stores ka catalog load nahi ho paaya. Network check karke fir try karein.',
        );
      } else {
        final clauses = cleanQuery
            .split(RegExp(r'\s*(?:\band\b|\baur\b|\btatha\b|और|,)\s*', caseSensitive: false))
            .map((c) => c.trim())
            .where((c) => c.isNotEmpty)
            .toList();
        List<AssistantSearchMatch>? matches;
        if (clauses.length > 1) {
          final combined = <AssistantSearchMatch>[];
          final seenIds = <String>{};
          for (final cl in clauses) {
            final partSearch = AssistantSearch();
            final partMatches = partSearch.findMatches(cl, allProducts);
            if (partMatches != null && partMatches.isNotEmpty) {
              for (final pm in partMatches.take(2)) {
                if (seenIds.add(pm.product.id)) combined.add(pm);
              }
            }
          }
          if (combined.isNotEmpty) matches = combined;
        }
        matches ??= _search.findMatches(cleanQuery, allProducts);
        if (matches == null) {
          reply = _localized(
            lang,
            'Which product and quantity would you like?',
            'आपको कौन सा सामान और कितनी मात्रा चाहिए?',
            'Aapko kaun sa product aur kitni quantity chahiye?',
          );
        } else if (matches.isEmpty) {
          final alts = _search.alternatives(allProducts);
          if (alts.isEmpty) {
            reply = _localized(
              lang,
              'No matching product is available nearby.',
              'आस-पास ऐसा कोई सामान उपलब्ध नहीं मिला।',
              'Nearby कोई matching product उपलब्ध नहीं मिला।',
            );
          } else {
            _focusedMatches = alts;
            cards = _cardsFromMatches(alts, state);
            cardType = 'candidates';
            final altText =
                alts.take(2).map((m) => _matchSpeakSummary(m, state, lang)).join('; ');
            reply = _localized(
              lang,
              'No exact match found, but these nearby items are in stock: $altText.',
              'पूरा मैच नहीं मिला, लेकिन स्टॉक में ये विकल्प उपलब्ध हैं: $altText।',
              'Exact match nahi mila, lekin stock mein ye options hain: $altText.',
            );
          }
        } else {
          _focusedMatches = matches;
          cards = _cardsFromMatches(matches, state);
          cardType = 'candidates';
          final summary = matches
              .take(2)
              .map((m) => _matchSpeakSummary(m, state, lang))
              .join(' • ');
          reply = _localized(
            lang,
            'Here are the available products from nearby stores: $summary.',
            'नज़दीकी दुकानों में यह उपलब्ध है: $summary।',
            'Paas ki dukaanon mein ye mila: $summary.',
          );
        }
      }
    }

    if (!mounted) return;
    _voiceHistory.add({'role': 'assistant', 'text': reply});
    setState(() {
      _busyState = _AssistantBusyState.idle;
      _messages.add({
        'sender': 'assistant',
        'text': reply,
        'type': cardType,
        'candidates': cards,
        'time': DateTime.now(),
      });
    });
    _scrollToBottom();
  }

  static bool _isNoiseOrUnrecognizedUtterance(String text) {
    final cleaned = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length < 2) return true;
    const fillers = {
      'uh', 'uhh', 'um', 'umm', 'hmm', 'hm', 'mm', 'mmm', 'ah', 'ahh',
      'er', 'err', 'oh', 'ooh', 'blah', 'shh', 'wait', 'ruko', 'ek minute',
    };
    final words = cleaned.split(' ');
    return words.length <= 2 && words.every((w) => fillers.contains(w));
  }

  static const Set<String> _shortAffirmations = {
    'yes', 'yeah', 'yep', 'ok', 'okay', 'no', 'haan', 'han', 'ha', 'nahi',
    'add', 'remove', 'cancel', 'stop', 'hello', 'hi', 'hey', 'good', 'fine',
    'हाँ', 'नहीं', 'ठीक',
  };

  bool _isLikelySelfEcho(String candidate) {
    if (_lastSpokenReply.trim().isEmpty) return false;
    if (DateTime.now().difference(_lastSpokenEndedAt).inMilliseconds > 4200) {
      return false;
    }
    final candTokens = candidate
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (candTokens.isEmpty) return true;
    if (candTokens.length <= 2 && candTokens.any(_shortAffirmations.contains)) {
      return false;
    }
    final echoTokens = _lastSpokenReply
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toSet();
    if (echoTokens.isEmpty) return false;
    final matches = candTokens.where(echoTokens.contains).length;
    return candTokens.length >= 3 && (matches / candTokens.length) >= 0.72;
  }

  Future<void> _speakAndListen(
      int id, String reply, TurnLanguage language, {bool alreadySpokenPrefix = false}) async {
    if (!_current(id)) return;
    if (reply.trim().isNotEmpty) {
      _lastSpokenReply = reply;
    }
    _lastSpokenEndedAt = DateTime.now();
    if (!_voiceOutputEnabled) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_current(id)) unawaited(_listen(id));
      return;
    }

    // Pause recognition before TTS playback so device speaker never triggers self-recognition.
    await _cancelNative();
    await VoiceService.instance.cancelListening();
    if (!_current(id)) return;

    try {
      if (reply.trim().isNotEmpty) {
        final state = AppStateProvider.of(context);
        final voiceGender = state.preferredVoice;
        var playedNeural = false;
        if (!Platform.environment.containsKey('FLUTTER_TEST') &&
            state.isAuthenticated &&
            reply.trim().length <= 320) {
          final wavBytes = await state.apiClient.synthesizeAssistantSpeechBytes(
            text: reply.trim(),
            voice: voiceGender,
            lang: language == TurnLanguage.english ? 'en' : 'hi',
          );
          if (!_current(id)) return;
          if (wavBytes != null && wavBytes.length > 44) {
            await _boloLiveChannel.invokeMethod<void>(
              'playWavPreview',
              {'wav': Uint8List.fromList(wavBytes)},
            );
            playedNeural = true;
            final durationMs = ((wavBytes.length - 44) * 1000 ~/ 48000) + 250;
            final steps = (durationMs / 120).ceil().clamp(1, 220);
            for (int step = 0; step < steps; step++) {
              if (!_current(id) || !_voiceOutputEnabled) {
                unawaited(_boloLiveChannel.invokeMethod<void>('clearPlayback'));
                return;
              }
              await Future<void>.delayed(const Duration(milliseconds: 120));
            }
          }
        }
        if (!playedNeural) {
          final ok = await _assistantChannel.invokeMethod<bool>('speak', {
            'text': reply,
            'isHindi': language != TurnLanguage.english,
            'voiceGender': voiceGender,
            if (alreadySpokenPrefix) 'queue': true,
          }).timeout(const Duration(seconds: 40));
          if (!_current(id)) return;
          if (ok != true && ok != null) {
            debugPrint('Assistant TTS returned non-true ($ok); continuing conversation loop.');
          }
        }
      }
      _lastSpokenEndedAt = DateTime.now();
      await Future<void>.delayed(const Duration(milliseconds: 240));
      if (_current(id)) unawaited(_listen(id));
    } catch (error) {
      debugPrint('Assistant voice playback failed: $error');
      _lastSpokenEndedAt = DateTime.now();
      if (_current(id)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (_current(id)) unawaited(_listen(id));
      }
    }
  }

  Future<void> _listen(int id) async {
    if (!_current(id)) return;
    final isHi = AppStateProvider.of(context).isHindi;
    setState(() {
      _isSpeaking = false;
      _isListening = true;
    });
    _emitVoiceSessionState();
    _startPulse();
    try {
      final turn = await _assistantChannel
          .invokeMapMethod<String, dynamic>('assistantListen', {
        'locale': _selectedLocaleId.replaceAll('_', '-'),
      }).timeout(const Duration(seconds: 55));
      if (!_current(id)) return;
      _stopPulse();
      if (turn == null) {
        await Future<void>.delayed(const Duration(milliseconds: 360));
        if (_current(id)) unawaited(_listen(id));
        return;
      }
      await _acceptTurn(id, turn);
    } on PlatformException catch (e) {
      if (!_current(id)) return;
      _stopPulse();
      if (e.code == 'speech_9' || e.code == 'speech_3') {
        _endVoice(
          hint: VoiceService.formatFriendlySpeechError(
            e.code == 'speech_9' ? 'permission' : 'audio',
            isHi: isHi,
          ),
        );
        return;
      }
      await _listenViaVoiceServiceFallback(id, isHi);
    } on MissingPluginException {
      if (!_current(id)) return;
      _stopPulse();
      await _listenViaVoiceServiceFallback(id, isHi);
    } catch (_) {
      if (_current(id)) {
        _stopPulse();
        await _listenViaVoiceServiceFallback(id, isHi);
      }
    }
  }

  Future<void> _listenViaVoiceServiceFallback(int id, bool isHi) async {
    if (!_current(id)) return;
    final completer = Completer<String>();
    var latest = '';
    final ok = await VoiceService.instance.startListening(
      localeId: _selectedLocaleId,
      listenMode: stt.ListenMode.dictation,
      listenFor: const Duration(seconds: 15),
      pauseFor: const Duration(seconds: 3),
      onResult: (txt, isFinal) {
        if (txt.trim().isNotEmpty) latest = txt.trim();
        if (isFinal && !completer.isCompleted) {
          completer.complete(latest);
        }
      },
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && !completer.isCompleted) {
          completer.complete(latest);
        }
      },
      onError: (_) {
        if (!completer.isCompleted) completer.complete(latest);
      },
    );
    if (!ok) {
      if (_current(id)) {
        _endVoice(
          hint: VoiceService.formatFriendlySpeechError('unavailable', isHi: isHi),
        );
      }
      return;
    }
    final spokenText = await completer.future.timeout(
      const Duration(seconds: 18),
      onTimeout: () => latest,
    );
    if (!_current(id)) return;
    await _acceptTurn(id, {'text': spokenText});
  }

  Future<void> _acceptTurn(int id, Map<String, dynamic> turn) async {
    final text = (turn['text'] as String? ?? '').trim();
    if (text.isEmpty ||
        _isNoiseOrUnrecognizedUtterance(text) ||
        _isLikelySelfEcho(text)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (_current(id)) unawaited(_listen(id));
      return;
    }
    final lang = turnLanguage(
      text,
      turn['language'] as String?,
    );
    _selectedLocaleId = lang == TurnLanguage.english ? 'en_IN' : 'hi_IN';
    setState(() {
      _isListening = false;
      _isSpeaking = false;
      _busyState = _AssistantBusyState.thinking;
    });
    _emitVoiceSessionState();

    if (_isDirectPaymentRequest(text)) {
      _voiceHistory.add({'role': 'user', 'text': text});
      await _continueVoiceWithReply(
        id,
        _orderNotAllowedReply(lang),
        lang,
        intent: 'CANNOT_PLACE_ORDER',
        addBubble: false,
      );
      return;
    }

    if (_isPlaceOrderRequest(text)) {
      _voiceHistory.add({'role': 'user', 'text': text});
      await _handleNavigateCheckoutAction(id, lang, spokenMode: true);
      return;
    }

    final state = AppStateProvider.of(context);
    final history = _buildVoiceHistoryPayload();
    final cartSnapshot = _cartSnapshotPayload(state, state.isHindi);
    final searchSnapshot = _search.toContextJson(_focusedMatches);

    Map<String, dynamic>? data;
    int errStatus = 0;
    String? errMsg;
    var sentenceBuf = '';
    var streamedSentences = 0;
    var lastSpokenLen = 0;

    await for (final ev in state.apiClient.streamAssistantConversation(
      query: text,
      turnType: 'user',
      preferredLanguage: _conversationLanguage(lang),
      preferredVoice: state.preferredVoice,
      latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: history,
      cartItems: cartSnapshot.isNotEmpty ? cartSnapshot : null,
      activeSearch: searchSnapshot,
    )) {
      if (!_current(id)) return;
      final evType = ev['type']?.toString();
      if (evType == 'delta') {
        final chunk = ev['delta']?.toString() ?? '';
        if (chunk.isNotEmpty) {
          sentenceBuf += chunk;
          // Speak complete sentences progressively as they arrive over SSE.
          final splitMatch = RegExp(r'^(.{14,}?[.!?।])\s+(.*)$', dotAll: true).firstMatch(sentenceBuf);
          if (splitMatch != null && _voiceOutputEnabled) {
            final toSpeak = splitMatch.group(1)!.trim();
            sentenceBuf = splitMatch.group(2) ?? '';
            if (toSpeak.isNotEmpty) {
              if (streamedSentences == 0 && mounted) {
                setState(() {
                  _busyState = _AssistantBusyState.idle;
                  _isSpeaking = true;
                });
                _emitVoiceSessionState();
              }
              streamedSentences++;
              lastSpokenLen += toSpeak.length;
              unawaited(_assistantChannel.invokeMethod<bool>('speak', {
                'text': toSpeak,
                'isHindi': lang != TurnLanguage.english,
                'voiceGender': state.preferredVoice,
                if (streamedSentences > 1) 'queue': true,
              }).catchError((_) => false));
            }
          }
        }
      } else if (evType == 'final') {
        data = ev;
      } else if (evType == 'error') {
        errStatus = (ev['statusCode'] as num?)?.toInt() ?? 500;
        errMsg = ev['errorMessage']?.toString();
      }
    }
    if (!_current(id)) return;

    final isServerOrNetworkFallback =
        data == null && (errStatus == 0 || errStatus >= 500);
    if (isServerOrNetworkFallback) {
      _voiceHistory.add({'role': 'user', 'text': text});
      if (_isPureGreetingUtterance(text)) {
        final greetReply = _localized(
          lang,
          'Hello! What would you like to order today?',
          'नमस्ते! आज आपको कौन सा सामान चाहिए?',
          'Namaste! Aaj aapko kaun sa samaan chahiye?',
        );
        await _continueVoiceWithReply(id, greetReply, lang, addBubble: false);
        return;
      }
      if (mounted) {
        setState(() => _busyState = _AssistantBusyState.searchingStores);
        _emitVoiceSessionState();
      }
      await _searchAndReply(id, text, lang);
      return;
    }
    if (data == null) {
      _endVoice(
        hint: _voiceErrorFor(
          lang,
          statusCode: errStatus > 0 ? errStatus : 500,
          errorMessage: errMsg,
        ),
      );
      return;
    }
    _voiceHistory.add({'role': 'user', 'text': text});

    if (data['ui_events'] is List) {
      for (final rawEv in (data['ui_events'] as List)) {
        if (rawEv is Map) {
          await _applyLiveUiEvent(Map<String, dynamic>.from(rawEv));
        }
      }
      if (!_current(id)) return;
    }

    final action = data['action']?.toString();
    final backendLangStr = data['detected_language']?.toString();
    final effLang = switch (backendLangStr) {
      'hi' => TurnLanguage.hindi,
      'hinglish' => TurnLanguage.hinglish,
      'en' => TurnLanguage.english,
      _ => lang,
    };
    _selectedLocaleId = effLang == TurnLanguage.english ? 'en_IN' : 'hi_IN';
    final targetQuery = data['target_query']?.toString().trim();
    final rawQty = data['quantity'];
    final quantity = rawQty is num ? rawQty.toInt() : int.tryParse('$rawQty');
    final packSize = data['pack_size']?.toString().trim();

    if (action == 'track_order') {
      await _handleTrackOrderAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'find_stores') {
      await _handleFindStoresAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'monthly_ration') {
      await _handleMonthlyRationAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'recommend_products') {
      await _handleRecommendProductsAction(id, effLang, spokenMode: true);
      return;
    }
    if (action == 'navigate_checkout') {
      await _handleNavigateCheckoutAction(id, effLang, spokenMode: true);
      return;
    }

    if (action == 'catalog_search' ||
        (action == 'cart_add' && !_hasExplicitVoiceAddIntent(text) && _focusedMatches.isEmpty)) {
      final catalogQuery = action == 'catalog_search'
          ? (data['catalog_query']?.toString().trim() ?? '')
          : (targetQuery?.isNotEmpty == true
              ? targetQuery!
              : (data['catalog_query']?.toString().trim() ?? text));
      if (catalogQuery.isEmpty) {
        _endVoice(hint: _voiceErrorFor(effLang));
        return;
      }
      if (mounted) {
        setState(() => _busyState = _AssistantBusyState.searchingStores);
        _emitVoiceSessionState();
      }
      await _searchAndReply(
        id,
        catalogQuery,
        effLang,
        packSizeHint: packSize,
      );
    } else if (action == 'cart_add' ||
        action == 'cart_update' ||
        action == 'cart_remove' ||
        action == 'cart_show' ||
        action == 'cart_clear') {
      if (mounted && action != 'cart_show') {
        setState(() => _busyState = _AssistantBusyState.updatingCart);
        _emitVoiceSessionState();
      }
      await _handleVoiceCartAction(
        id,
        action!,
        effLang,
        targetQuery: (targetQuery != null && targetQuery.isNotEmpty)
            ? targetQuery
            : data['catalog_query']?.toString().trim(),
        spokenText: text,
        quantity: quantity,
        packSize: packSize,
      );
    } else if (action == 'conversation') {
      final reply = data['reply']?.toString().trim() ?? '';
      if (reply.isEmpty) {
        _endVoice(hint: _voiceErrorFor(effLang));
        return;
      }
      if (streamedSentences > 0 && lastSpokenLen > 0) {
        // Speak remaining tail of streamed reply without repeating prefix, keeping full reply in history.
        final tail = sentenceBuf.trim().isNotEmpty ? sentenceBuf.trim() : '';
        setState(() {
          _voiceHistory.add({'role': 'assistant', 'text': reply});
          _busyState = _AssistantBusyState.idle;
          _isSpeaking = _voiceOutputEnabled;
        });
        _emitVoiceSessionState();
        await _speakAndListen(
          id,
          tail,
          effLang,
          alreadySpokenPrefix: tail.isNotEmpty,
        );
      } else {
        await _continueVoiceWithReply(id, reply, effLang, addBubble: false);
      }
    } else {
      _endVoice(hint: _voiceErrorFor(effLang));
    }
  }

  Future<void> _handleTrackOrderAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final state = AppStateProvider.of(context);
    await state.fetchOrders();
    if (!mounted || (spokenMode && !_current(id))) return;
    final all = state.myOrders.where(state.isOrderConfirmedForDisplay).toList();
    final active = all.where((o) {
      final s = o.status.trim().toUpperCase();
      return s != 'DELIVERED' && s != 'CANCELLED' && s != 'REJECTED' && s != 'RETURNED';
    }).toList();
    final delivered = all.where((o) => o.status.trim().toUpperCase() == 'DELIVERED').toList();

    if (active.length == 1) {
      final ord = active.first;
      final reply = _localized(
        lang,
        'Opening live tracking for your order from ${ord.storeName}.',
        '${ord.storeName} से आपके ऑर्डर की लाइव ट्रैकिंग खोल रहा हूँ।',
        '${ord.storeName} ke order ki live tracking khol raha hoon.',
      );
      if (spokenMode) {
        if (_voiceOutputEnabled) {
          unawaited(_assistantChannel.invokeMethod<bool>('speak', {'text': reply, 'isHindi': lang != TurnLanguage.english}));
        }
        _endVoice();
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'text', 'time': DateTime.now()}));
      }
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: ord)));
      return;
    }

    if (active.length > 1) {
      final reply = _localized(
        lang,
        'You have ${active.length} active orders. Please select the order you want to track.',
        'आपके ${active.length} चालू ऑर्डर हैं। कृपया वह ऑर्डर चुनें जिसे ट्रैक करना है।',
        'Aapke ${active.length} active orders hain. Track karne ke liye select karein.',
      );
      final orderCards = active.map((o) => {
        'id': o.id,
        'store_name': o.storeName,
        'status': o.status,
        'total_amount': o.totalAmount,
        'item_count': o.items.length,
        'order_obj': o,
      }).toList();
      if (spokenMode) {
        setState(() {
          _voiceSpotlight = {'text': reply, 'type': 'orders', 'orders': orderCards};
          _busyState = _AssistantBusyState.idle;
        });
        await _continueVoiceWithReply(id, reply, lang, type: 'orders', addBubble: false);
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'orders', 'orders': orderCards, 'time': DateTime.now()}));
      }
      return;
    }

    if (delivered.isNotEmpty) {
      final ord = delivered.first;
      final reply = _localized(
        lang,
        'Opening details for your delivered order from ${ord.storeName}.',
        '${ord.storeName} से डिलीवर हो चुके ऑर्डर का विवरण खोल रहा हूँ।',
        '${ord.storeName} ke delivered order ki details khol raha hoon.',
      );
      if (spokenMode) {
        if (_voiceOutputEnabled) {
          unawaited(_assistantChannel.invokeMethod<bool>('speak', {'text': reply, 'isHindi': lang != TurnLanguage.english}));
        }
        _endVoice();
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'text', 'time': DateTime.now()}));
      }
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: ord)));
      return;
    }

    final emptyReply = _localized(
      lang,
      "You don't have any orders yet. Tell me what groceries you'd like to shop for!",
      'अभी आपका कोई ऑर्डर नहीं है। बताइए आज क्या सामान ढूँढें?',
      'Abhi aapka koi order nahi hai. Bataiye kya saaman chahiye?',
    );
    if (spokenMode) {
      await _continueVoiceWithReply(id, emptyReply, lang, addBubble: false);
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': emptyReply, 'type': 'text', 'time': DateTime.now()}));
      if (_voiceOutputEnabled) VoiceService.instance.speak(emptyReply, isHindi: lang != TurnLanguage.english);
    }
  }

  Future<void> _handleFindStoresAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final state = AppStateProvider.of(context);
    if (spokenMode) {
      if (!await _ensureCatalogLoaded(id, lang)) return;
    } else {
      await state.refreshBrowseCatalogIfNeeded();
    }
    if (!mounted || (spokenMode && !_current(id))) return;
    final openStores = state.browseStores.where((s) => s.isOnline).toList();
    final stores = openStores.isNotEmpty ? openStores : state.browseStores;
    if (stores.isEmpty) {
      final msg = _localized(
        lang,
        'No nearby stores were found for your selected address yet.',
        'आपके चुने पते के पास अभी कोई दुकान उपलब्ध नहीं मिली।',
        'Selected address ke paas abhi koi dukaan nahi mili.',
      );
      if (spokenMode) {
        await _continueVoiceWithReply(id, msg, lang, addBubble: false);
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': msg, 'type': 'text', 'time': DateTime.now()}));
      }
      return;
    }
    final topNames = stores.take(3).map((s) => s.shopName).join(', ');
    final reply = _localized(
      lang,
      'Here are ${stores.length} nearby store(s): $topNames. Tap any store to browse items.',
      'यहाँ ${stores.length} नज़दीकी दुकानें हैं: $topNames।',
      'Paas mein ${stores.length} dukaan hain: $topNames.',
    );
    final storeList = stores.take(5).toList();
    if (spokenMode) {
      setState(() {
        _voiceSpotlight = {'text': reply, 'type': 'stores', 'stores': storeList};
        _busyState = _AssistantBusyState.idle;
      });
      await _continueVoiceWithReply(id, reply, lang, type: 'stores', addBubble: false);
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'stores', 'stores': storeList, 'time': DateTime.now()}));
    }
  }

  Future<void> _handleMonthlyRationAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final reply = _localized(
      lang,
      'Opening your Monthly Grocery List.',
      'आपकी मासिक राशन सूची खोल रहा हूँ।',
      'Aapki Monthly Grocery List khol raha hoon.',
    );
    if (spokenMode) {
      if (_voiceOutputEnabled) {
        unawaited(_assistantChannel.invokeMethod<bool>('speak', {'text': reply, 'isHindi': lang != TurnLanguage.english}));
      }
      _endVoice();
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': 'text', 'time': DateTime.now()}));
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MonthlyRationScreen(onNavigateTab: widget.onTabChange)),
    );
  }

  Future<void> _handleRecommendProductsAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final state = AppStateProvider.of(context);
    if (spokenMode) {
      if (!await _ensureCatalogLoaded(id, lang)) return;
    } else {
      await state.refreshBrowseCatalogIfNeeded();
    }
    if (!mounted || (spokenMode && !_current(id))) return;
    final inStock = state.browseProductsByStore.values
        .expand((list) => list)
        .where((p) => p.inStock && p.stockQuantity > 0)
        .take(6)
        .toList();
    final matches = inStock
        .map((p) => AssistantSearchMatch(
              product: p,
              packs: 1,
              effectiveUnit: p.unit,
              unitPrice: p.price,
              totalPrice: p.price,
              availableStock: p.stockQuantity,
            ))
        .toList();
    _focusedMatches = matches;
    final cards = _cardsFromMatches(matches, state);
    final summary = matches.take(2).map((m) => _matchSpeakSummary(m, state, lang)).join('; ');
    final reply = cards.isEmpty
        ? _localized(lang, 'No recommendations available nearby yet.', 'अभी पास में कोई सुझाव उपलब्ध नहीं है।', 'Abhi koi recommendation available nahi hai.')
        : _localized(
            lang,
            'Here are popular items nearby: $summary. Would you like me to add any to your cart?',
            'यहाँ नज़दीकी लोकप्रिय सामान हैं: $summary। क्या मैं इन्हें कार्ट में जोड़ दूँ?',
            'Ye popular items paas mein mil rahe hain: $summary. Kya cart mein add karoon?',
          );
    if (spokenMode) {
      await _continueVoiceWithReply(id, reply, lang, type: cards.isEmpty ? 'text' : 'candidates', candidates: cards, addBubble: false);
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': reply, 'type': cards.isEmpty ? 'text' : 'candidates', 'candidates': cards, 'time': DateTime.now()}));
    }
  }

  Future<void> _handleNavigateCheckoutAction(int id, TurnLanguage lang, {required bool spokenMode}) async {
    final state = AppStateProvider.of(context);
    if (state.cartItems.isEmpty) {
      final msg = _localized(
        lang,
        'Your cart is currently empty. Add products first before checking out.',
        'आपका कार्ट अभी खाली है। चेकआउट से पहले कृपया सामान जोड़ें।',
        'Aapka cart abhi khali hai. Checkout se pehle items add karein.',
      );
      if (spokenMode) {
        await _continueVoiceWithReply(id, msg, lang, addBubble: false);
      } else {
        setState(() => _messages.add({'sender': 'assistant', 'text': msg, 'type': 'text', 'time': DateTime.now()}));
        if (_voiceOutputEnabled) VoiceService.instance.speak(msg, isHindi: lang != TurnLanguage.english);
      }
      return;
    }
    final msg = _localized(
      lang,
      'Opening Checkout so you can review and confirm your order.',
      'चेकआउट खोल रहा हूँ ताकि आप ऑर्डर जाँचकर कन्फर्म कर सकें।',
      'Checkout khol raha hoon taaki aap review karke order confirm kar sakein.',
    );
    if (spokenMode) {
      if (_voiceOutputEnabled) {
        unawaited(_assistantChannel.invokeMethod<bool>('speak', {'text': msg, 'isHindi': lang != TurnLanguage.english}));
      }
      _endVoice();
    } else {
      setState(() => _messages.add({'sender': 'assistant', 'text': msg, 'type': 'text', 'time': DateTime.now()}));
    }
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CheckoutScreen()));
  }

  List<Map<String, dynamic>> _cardsFromMatches(
    List<AssistantSearchMatch> matches,
    CustomerAppState state,
  ) {
    final stores = {for (final s in state.browseStores) s.id: s};
    return matches.take(8).map((m) {
      final st = stores[m.product.storeId];
      return {
        ...m.product.toJson(),
        'unit': m.effectiveUnit,
        'price': m.unitPrice,
        'stock_quantity': m.availableStock,
        'requested_count': m.packs,
        if (m.variant != null) 'variant': m.variant!.toJson(),
        'store_name': st?.shopName,
        'store_latitude': st?.latitude,
        'store_longitude': st?.longitude,
      };
    }).toList();
  }

  String _matchSpeakSummary(
    AssistantSearchMatch m,
    CustomerAppState state,
    TurnLanguage lang,
  ) {
    final name = state.isHindi ? m.product.nameHi : m.product.nameEn;
    final total = '₹${m.totalPrice.toStringAsFixed(2)}';
    final packText = '${m.packs > 1 ? "${m.packs} × " : ""}${m.effectiveUnit}';
    return switch (lang) {
      TurnLanguage.hindi =>
        '$name, $packText (स्टॉक में ${m.availableStock} पैक), $total',
      TurnLanguage.hinglish =>
        '$name, $packText (${m.availableStock} stock mein), $total',
      TurnLanguage.english =>
        '$name, $packText, ${m.availableStock} in stock, $total',
    };
  }

  Future<bool> _ensureCatalogLoaded(int id, TurnLanguage lang) async {
    final state = AppStateProvider.of(context);
    final incomplete = state.browseStores.any(
      (s) => !state.browseProductsByStore.containsKey(s.id),
    );
    try {
      await state
          .refreshBrowseCatalogIfNeeded(force: incomplete)
          .timeout(const Duration(seconds: 25));
    } catch (error, stackTrace) {
      debugPrint('Assistant catalog refresh failed: $error\n$stackTrace');
      if (!_current(id)) return false;
      _endVoice(
        hint: _localized(
          lang,
          'Could not load the catalog. Check your connection or type below.',
          'कैटलॉग लोड नहीं हुआ। कनेक्शन जाँचें या नीचे लिखें।',
          'Catalog load नहीं हुआ। Connection check करें या नीचे type करें।',
        ),
      );
      return false;
    }
    if (!_current(id)) return false;
    final catalog = state.browseProductsByStore;
    if (!state.hasCurrentBrowseCatalog ||
        state.browseStores.any((store) => !catalog.containsKey(store.id))) {
      _endVoice(
        hint: _localized(
          lang,
          'Could not load the catalog. Check your connection or type below.',
          'कैटलॉग लोड नहीं हुआ। कनेक्शन जाँचें या नीचे लिखें।',
          'Catalog load नहीं हुआ। Connection check करें या नीचे type करें।',
        ),
      );
      return false;
    }
    return true;
  }

  Future<void> _searchAndReply(
    int id,
    String text,
    TurnLanguage lang, {
    String? packSizeHint,
  }) async {
    final state = AppStateProvider.of(context);
    String reply;
    List<Map<String, dynamic>> cards = [];
    var queryText = text.trim();
    if (packSizeHint != null &&
        packSizeHint.isNotEmpty &&
        !queryText.toLowerCase().contains(packSizeHint.toLowerCase())) {
      queryText = '$packSizeHint $queryText';
    }

    if (queryText.isEmpty) {
      _focusedMatches = const [];
      reply = _localized(
        lang,
        'What product should I look for?',
        'कौन सा सामान ढूँढूँ?',
        'कौन सा product ढूँढूँ?',
      );
    } else if (!state.hasConfirmedAddress) {
      _focusedMatches = const [];
      reply = _localized(
        lang,
        'Please select your delivery address to search nearby stores.',
        'आस-पास का सामान खोजने के लिए डिलीवरी पता चुनें।',
        'Nearby stores देखने के लिए delivery address चुनें।',
      );
    } else {
      if (!await _ensureCatalogLoaded(id, lang)) return;
      final allProducts =
          state.browseProductsByStore.values.expand((p) => p).toList();
      final clauses = queryText
          .split(RegExp(r'\s*(?:\band\b|\baur\b|\btatha\b|और|,)\s*', caseSensitive: false))
          .map((c) => c.trim())
          .where((c) => c.isNotEmpty)
          .toList();
      List<AssistantSearchMatch>? matches;
      if (clauses.length > 1) {
        final combined = <AssistantSearchMatch>[];
        final seenIds = <String>{};
        for (final cl in clauses) {
          final partSearch = AssistantSearch();
          final partMatches = partSearch.findMatches(cl, allProducts);
          if (partMatches != null && partMatches.isNotEmpty) {
            for (final pm in partMatches.take(2)) {
              if (seenIds.add(pm.product.id)) combined.add(pm);
            }
          }
        }
        if (combined.isNotEmpty) matches = combined;
      }
      matches ??= _search.findMatches(queryText, allProducts);
      if (matches == null) {
        _focusedMatches = const [];
        reply = _localized(
          lang,
          'Which product and quantity would you like?',
          'आपको कौन सा सामान और कितनी मात्रा चाहिए?',
          'Aapko kaun sa product aur kitni quantity chahiye?',
        );
      } else if (matches.isEmpty) {
        final alts = _search.alternatives(allProducts);
        _focusedMatches = alts;
        if (alts.isEmpty) {
          reply = _localized(
            lang,
            'No matching product is available nearby.',
            'आस-पास ऐसा कोई सामान उपलब्ध नहीं मिला।',
            'Nearby कोई matching product उपलब्ध नहीं मिला।',
          );
        } else {
          cards = _cardsFromMatches(alts, state);
          final altText =
              alts.take(2).map((m) => _matchSpeakSummary(m, state, lang)).join('; ');
          reply = _localized(
            lang,
            'No exact match found for that size or budget, but available in-stock alternatives are: $altText. Would you like me to add any to your cart?',
            'उस पैक या बजट में पूरा मैच नहीं मिला, लेकिन स्टॉक में ये विकल्प उपलब्ध हैं: $altText। क्या मैं इनमें से किसी को कार्ट में जोड़ दूँ?',
            'Us pack ya budget mein exact match nahi mila, lekin stock mein ye options hain: $altText. Kya cart mein add karoon?',
          );
        }
      } else {
        _focusedMatches = matches;
        cards = _cardsFromMatches(matches, state);
        final topText = _matchSpeakSummary(matches.first, state, lang);
        if (matches.length > 1) {
          final secondText = _matchSpeakSummary(matches[1], state, lang);
          reply = _localized(
            lang,
            'Here are the available products from nearby stores: $topText, and $secondText. Would you like me to add them to your cart?',
            'नज़दीकी दुकानों में यह उपलब्ध है: $topText, और $secondText। क्या मैं इन्हें आपके कार्ट में जोड़ दूँ?',
            'Paas ki dukaanon mein ye mila: $topText, aur $secondText. Kya main inhein cart mein add kar doon?',
          );
        } else {
          reply = _localized(
            lang,
            'I found $topText. Would you like me to add it to your cart?',
            'यह मिला: $topText। क्या मैं इसे आपके कार्ट में जोड़ दूँ?',
            'Ye mila: $topText. Kya main isse cart mein add kar doon?',
          );
        }
      }
    }
    await _continueVoiceWithReply(
      id,
      reply,
      lang,
      type: cards.isEmpty ? 'text' : 'candidates',
      candidates: cards,
      addBubble: false,
    );
  }

  GBCartItem? _resolveCartTarget(
    CustomerAppState state,
    String? targetQuery,
    TurnLanguage lang, {
    required void Function(String clarification) onAmbiguous,
  }) {
    final items = state.cartItems;
    if (items.isEmpty) return null;
    final q = (targetQuery ?? '').trim().toLowerCase();
    final isPronounOnly = q.isEmpty ||
        RegExp(r'^(that|it|this|one|them|isko|isse|usko|usse|इसे|इसको|उसे)$')
            .hasMatch(q);

    if (!isPronounOnly) {
      final tokens = q
          .split(RegExp(r'[^a-z0-9\u0900-\u097f]+'))
          .where((t) => t.length >= 2)
          .toList();
      final hits = items.where((it) {
        final hay =
            '${it.product.nameEn} ${it.product.nameHi} ${it.product.brand ?? ''}'
                .toLowerCase();
        return hay.contains(q) ||
            (tokens.isNotEmpty && tokens.every(hay.contains));
      }).toList();
      if (hits.length == 1) return hits.first;
      if (hits.length > 1) {
        final names = hits
            .take(3)
            .map((e) => state.isHindi ? e.product.nameHi : e.product.nameEn)
            .join(', ');
        onAmbiguous(_localized(
          lang,
          'You have multiple matching items in your cart ($names). Which one do you mean?',
          'आपके कार्ट में इससे मिलते-जुलते कई सामान हैं ($names)। आपका मतलब किससे है?',
          'Cart mein multiple matching items hain ($names). Kaunsa item?',
        ));
        return null;
      }
      return null;
    }

    if (items.length == 1) return items.first;
    final names = items
        .take(3)
        .map((e) => state.isHindi ? e.product.nameHi : e.product.nameEn)
        .join(', ');
    onAmbiguous(_localized(
      lang,
      'You have multiple items in your cart ($names). Which item should I update?',
      'आपके कार्ट में कई सामान हैं ($names)। किस सामान को बदलना है?',
      'Aapke cart mein multiple items hain ($names). Kaunse item ko change karna hai?',
    ));
    return null;
  }

  Future<void> _handleVoiceCartAction(
    int id,
    String action,
    TurnLanguage lang, {
    String? targetQuery,
    String? spokenText,
    int? quantity,
    String? packSize,
  }) async {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;

    if (action == 'cart_show') {
      final reply = _revisedCartTotalText(state, lang);
      await _continueVoiceWithReply(
        id,
        reply,
        lang,
        type: 'cart_summary',
        addBubble: false,
      );
      return;
    }

    if (action == 'cart_clear') {
      final prevStoreId = state.currentCartStoreId;
      state.clearCart();
      _lastCartTargetKey = null;
      final synced = prevStoreId != null
          ? await _syncAuthenticatedCartIfLoggedIn(state, storeId: prevStoreId)
          : null;
      if (!_current(id)) return;
      final reply = _revisedCartTotalText(state, lang, syncData: synced);
      await _continueVoiceWithReply(id, reply, lang, addBubble: false);
      return;
    }

    if (action == 'cart_add') {
      if (!state.hasConfirmedAddress) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Please select your delivery address before adding items.',
            'सामान जोड़ने से पहले कृपया डिलीवरी पता चुनें।',
            'Items add करने से पहले delivery address चुनें।',
          ),
          lang,
        );
        return;
      }
      if (!await _ensureCatalogLoaded(id, lang)) return;
      final catalog = state.browseProductsByStore.values.expand((p) => p);
      List<AssistantSearchMatch> targets = const [];
      final cleanTarget = (targetQuery ?? '').trim();
      final isPronounTarget = cleanTarget.isEmpty ||
          RegExp(r'^(that|it|this|them|isko|isse|usko)$', caseSensitive: false)
              .hasMatch(cleanTarget);

      if (!isPronounTarget && _focusedMatches.isNotEmpty) {
        final ordinalIdx =
            AssistantSearch.resolveOrdinalIndex('$cleanTarget ${spokenText ?? ''}');
        if (ordinalIdx != null) {
          final clamped = ordinalIdx < 0
              ? _focusedMatches.length - 1
              : ordinalIdx.clamp(0, _focusedMatches.length - 1);
          targets = [_focusedMatches[clamped]];
        } else {
          final low = cleanTarget.toLowerCase();
          final focusedHits = _focusedMatches
              .where((m) =>
                  m.product.nameEn.toLowerCase().contains(low) ||
                  m.product.nameHi.toLowerCase().contains(low))
              .toList();
          targets = focusedHits.isNotEmpty
              ? focusedHits
              : _search.resolveTargetMatches(
                  cleanTarget,
                  catalog,
                  packSize: packSize,
                  explicitQty: quantity,
                );
        }
      } else if (!isPronounTarget) {
        targets = _search.resolveTargetMatches(
          cleanTarget,
          catalog,
          packSize: packSize,
          explicitQty: quantity,
        );
      } else {
        final ordinalIdx = AssistantSearch.resolveOrdinalIndex(spokenText ?? '');
        if (ordinalIdx != null && _focusedMatches.isNotEmpty) {
          final clamped = ordinalIdx < 0
              ? _focusedMatches.length - 1
              : ordinalIdx.clamp(0, _focusedMatches.length - 1);
          targets = [_focusedMatches[clamped]];
        } else {
          targets = _focusedMatches;
        }
      }

      if (targets.isEmpty) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Which product would you like me to add to your cart?',
            'आप किस सामान को कार्ट में जोड़ना चाहते हैं?',
            'Kaunsa product cart mein add karna hai?',
          ),
          lang,
        );
        return;
      }

      final wantsBatchAdd = RegExp(
        r'\b(them|both|all|inhein|dono|sab)\b|सभी|दोनों|इन्हें',
        caseSensitive: false,
      ).hasMatch((spokenText ?? '').toLowerCase());
      if (targets.length > 1 && wantsBatchAdd) {
        final addedSummaries = <Map<String, dynamic>>[];
        final storesMap = {for (final s in state.browseStores) s.id: s};
        for (final m in targets.take(4)) {
          if (m.requiresVariantSelection || m.availableStock <= 0) continue;
          final st = storesMap[m.product.storeId];
          final sName = st?.shopName ?? 'Nearby Store';
          final addCount = m.packs.clamp(1, m.availableStock);
          final before = state.getItemQuantity(m.product.id);
          for (int i = 0; i < addCount; i++) {
            if (!state.addToCart(m.product, sName, storeLatitude: st?.latitude, storeLongitude: st?.longitude, variant: m.variant)) break;
          }
          final added = state.getItemQuantity(m.product.id) - before;
          if (added > 0) {
            addedSummaries.add({
              'name': isHi ? m.product.nameHi : m.product.nameEn,
              'qty': added,
              'unit': m.effectiveUnit,
              'price': m.unitPrice,
              'store_name': sName,
            });
          }
        }
        if (addedSummaries.isNotEmpty) {
          final synced = state.currentCartStoreId != null
              ? await _syncAuthenticatedCartIfLoggedIn(state, storeId: state.currentCartStoreId!)
              : null;
          if (!_current(id)) return;
          final names = addedSummaries.map((a) => '${a['qty']} × ${a['name']}').join(', ');
          final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
          await _continueVoiceWithReply(
            id,
            _localized(
              lang,
              'Added $names to your cart. $totalStr',
              'कार्ट में $names जोड़ दिया गया है। $totalStr',
              'Cart mein $names add kar diya hai. $totalStr',
            ),
            lang,
            type: 'added_items',
            intent: 'ADD_TO_CART',
            addBubble: false,
            addedItems: addedSummaries,
          );
          return;
        }
      }

      if (targets.length > 1) {
        final cards = _cardsFromMatches(targets, state);
        final names = targets
            .take(3)
            .map((m) =>
                '${isHi ? m.product.nameHi : m.product.nameEn} (${m.effectiveUnit}, ₹${m.unitPrice.toStringAsFixed(0)})')
            .join(', ');
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'I found multiple matching options: $names. Which one should I add?',
            'कई विकल्प मिले हैं: $names। इनमें से किसे कार्ट में जोड़ूँ?',
            'Multiple options mile hain: $names. Kaunsa add karoon?',
          ),
          lang,
          type: 'candidates',
          candidates: cards,
        );
        return;
      }

      final m = targets.first;
      if (m.requiresVariantSelection) {
        final cards = _cardsFromMatches([m], state);
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Please specify which pack size of ${isHi ? m.product.nameHi : m.product.nameEn} you want.',
            'कृपया बताएं कि ${m.product.nameHi} का कौन-सा पैक साइज जोड़ना है।',
            '${m.product.nameEn} ka kaunsa pack size add karna hai?',
          ),
          lang,
          type: 'candidates',
          candidates: cards,
        );
        return;
      }

      final samePackAsSearch = _search.activeUnit != null &&
          (packSize == null ||
              packSize.isEmpty ||
              packSize.toLowerCase() == _search.activeUnit!.toLowerCase());
      final desiredPacks = (samePackAsSearch &&
              _focusedMatches.contains(m) &&
              (quantity == null || quantity == 1))
          ? m.packs
          : (quantity != null && quantity > 0 ? quantity : m.packs);

      if (desiredPacks > m.availableStock) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Only ${m.availableStock} pack(s) of ${isHi ? m.product.nameHi : m.product.nameEn} (${m.effectiveUnit}) are in stock.',
            '${m.product.nameHi} (${m.effectiveUnit}) के केवल ${m.availableStock} पैक स्टॉक में उपलब्ध हैं।',
            '${m.product.nameEn} (${m.effectiveUnit}) ke sirf ${m.availableStock} pack stock mein hain.',
          ),
          lang,
        );
        return;
      }

      final stores = {for (final s in state.browseStores) s.id: s};
      final st = stores[m.product.storeId];
      final storeName = st?.shopName ?? 'Nearby Store';

      final beforeQty = m.variant != null
          ? state.getVariantQuantity(m.product.id, m.variant!.id)
          : state.getItemQuantity(m.product.id);
      for (int i = 0; i < desiredPacks; i++) {
        if (!state.addToCart(
          m.product,
          storeName,
          storeLatitude: st?.latitude,
          storeLongitude: st?.longitude,
          variant: m.variant,
        )) {
          break;
        }
      }
      final afterQty = m.variant != null
          ? state.getVariantQuantity(m.product.id, m.variant!.id)
          : state.getItemQuantity(m.product.id);
      final addedCount = afterQty - beforeQty;
      if (addedCount <= 0) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Could not add ${m.product.nameEn} because available stock limit (${m.availableStock}) is reached.',
            '${m.product.nameHi} की अधिकतम स्टॉक सीमा (${m.availableStock}) पूरी हो चुकी है।',
            '${m.product.nameEn} ki stock limit (${m.availableStock}) poori ho chuki hai.',
          ),
          lang,
        );
        return;
      }

      _lastCartTargetKey = '${m.product.id}__${m.variant?.id ?? 'base'}__';
      final synced = await _syncAuthenticatedCartIfLoggedIn(
        state,
        storeId: m.product.storeId,
      );
      if (!_current(id)) return;
      final itemName = isHi ? m.product.nameHi : m.product.nameEn;
      final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
      final changeReply = _localized(
        lang,
        'Added $addedCount × $itemName (${m.effectiveUnit}) to your cart. $totalStr',
        'कार्ट में $addedCount × $itemName (${m.effectiveUnit}) जोड़ दिया गया है। $totalStr',
        'Cart mein $addedCount × $itemName (${m.effectiveUnit}) add kar diya hai. $totalStr',
      );
      await _continueVoiceWithReply(
        id,
        changeReply,
        lang,
        type: 'added_items',
        intent: 'ADD_TO_CART',
        addBubble: false,
        addedItems: [
          {
            'name': itemName,
            'qty': addedCount,
            'total_in_cart': afterQty,
            'unit': m.effectiveUnit,
            'price': m.unitPrice,
            'store_name': storeName,
          }
        ],
      );
      return;
    }

    if (action == 'cart_update') {
      if (state.cartItems.isEmpty) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Your cart is currently empty. What would you like to add?',
            'आपका कार्ट अभी खाली है। कौन-सा सामान जोड़ना है?',
            'Aapka cart abhi khali hai. Kya add karna hai?',
          ),
          lang,
        );
        return;
      }
      String? ambiguityMsg;
      final target = _resolveCartTarget(
        state,
        targetQuery,
        lang,
        onAmbiguous: (msg) => ambiguityMsg = msg,
      );
      if (ambiguityMsg != null) {
        await _continueVoiceWithReply(id, ambiguityMsg!, lang);
        return;
      }
      if (target == null) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'I could not find that item in your cart.',
            'वह सामान आपके कार्ट में नहीं मिला।',
            'Wo item aapke cart mein nahi mila.',
          ),
          lang,
        );
        return;
      }
      if (quantity == null || quantity < 1) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'How many packs of ${isHi ? target.product.nameHi : target.product.nameEn} would you like in your cart?',
            '${target.product.nameHi} के कितने पैक कार्ट में रखने हैं?',
            '${target.product.nameEn} ke kitne pack rakhne hain?',
          ),
          lang,
        );
        return;
      }
      final effStock =
          target.selectedVariant?.stockQuantity ?? target.product.stockQuantity;
      final itemName = isHi ? target.product.nameHi : target.product.nameEn;
      if (quantity > effStock) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Only $effStock pack(s) of $itemName are in stock.',
            '$itemName के केवल $effStock पैक स्टॉक में हैं।',
            '$itemName ke sirf $effStock pack stock mein hain.',
          ),
          lang,
        );
        return;
      }
      final prevQty = target.quantity;
      final itemUnit = target.selectedVariant?.size ?? target.product.unit;
      while (target.quantity < quantity) {
        final before = target.quantity;
        state.incrementItem(target.uniqueKey);
        if (target.quantity == before) break;
      }
      while (target.quantity > quantity) {
        final before = target.quantity;
        state.decrementItem(target.uniqueKey);
        if (state.getItemQuantity(target.product.id) == 0 ||
            target.quantity == before) {
          break;
        }
      }
      _lastCartTargetKey = target.uniqueKey;
      final synced = await _syncAuthenticatedCartIfLoggedIn(
        state,
        storeId: state.currentCartStoreId ?? target.product.storeId,
      );
      if (!_current(id)) return;
      final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
      await _continueVoiceWithReply(
        id,
        _localized(
          lang,
          'Updated $itemName ($itemUnit) from $prevQty to ${target.quantity} pack(s). $totalStr',
          '$itemName ($itemUnit) की मात्रा $prevQty से बदलकर ${target.quantity} पैक कर दी गई है। $totalStr',
          '$itemName ($itemUnit) ko $prevQty se ${target.quantity} pack kar diya hai. $totalStr',
        ),
        lang,
        type: 'cart_summary',
        addBubble: false,
      );
      return;
    }

    if (action == 'cart_remove') {
      if (state.cartItems.isEmpty) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'Your cart is already empty.',
            'आपका कार्ट पहले से खाली है।',
            'Aapka cart pehle se khali hai.',
          ),
          lang,
          addBubble: false,
        );
        return;
      }
      String? ambiguityMsg;
      final target = _resolveCartTarget(
        state,
        targetQuery,
        lang,
        onAmbiguous: (msg) => ambiguityMsg = msg,
      );
      if (ambiguityMsg != null) {
        await _continueVoiceWithReply(id, ambiguityMsg!, lang, addBubble: false);
        return;
      }
      if (target == null) {
        await _continueVoiceWithReply(
          id,
          _localized(
            lang,
            'That item is not in your cart.',
            'वह सामान आपके कार्ट में नहीं है।',
            'Wo item aapke cart mein nahi hai.',
          ),
          lang,
          addBubble: false,
        );
        return;
      }
      final prevStoreId = state.currentCartStoreId ?? target.product.storeId;
      final itemName = isHi ? target.product.nameHi : target.product.nameEn;
      final itemUnit = target.selectedVariant?.size ?? target.product.unit;
      final removedQty = target.quantity;
      for (int i = 0; i < removedQty; i++) {
        state.decrementItem(target.uniqueKey);
      }
      if (_lastCartTargetKey == target.uniqueKey) {
        _lastCartTargetKey = null;
      }
      final synced = await _syncAuthenticatedCartIfLoggedIn(
        state,
        storeId: prevStoreId,
      );
      if (!_current(id)) return;
      final totalStr = _revisedCartTotalText(state, lang, syncData: synced);
      await _continueVoiceWithReply(
        id,
        _localized(
          lang,
          'Removed $removedQty × $itemName ($itemUnit) from your cart. $totalStr',
          'कार्ट से $removedQty × $itemName ($itemUnit) हटा दिया गया है। $totalStr',
          'Cart se $removedQty × $itemName ($itemUnit) hata diya hai. $totalStr',
        ),
        lang,
        type: 'cart_summary',
        addBubble: false,
      );
    }
  }

  Widget _buildGreenWaveform() {
    const heights = [0.42, 0.78, 1.0, 0.65, 0.92, 0.55, 0.38];
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        final active = _session && (_isListening || _isSpeaking);
        final phase = _pulseController.value * 6.283185;
        final energyBoost = _usingLiveAudio ? (_liveRms * 0.45) : 0.0;
        return SizedBox(
          key: const Key('bolo_green_waveform'),
          height: 22,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: List.generate(heights.length, (i) {
              final wave = active
                  ? (0.35 +
                      energyBoost +
                      0.65 *
                          ((heights[i] + 0.5 * ((phase + i * 0.9) % 2 - 1).abs())
                              .clamp(0.25, 1.0)))
                  : 0.22;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 4,
                height: active ? (20.0 * wave).clamp(6.0, 20.0) : 4.0,
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                decoration: BoxDecoration(
                  color: active
                      ? GBColors.primary
                      : GBColors.primary.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(4),
                ),
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildVoiceSelectorRow(BuildContext context, bool isHi, bool isDark) {
    final state = AppStateProvider.of(context);
    final selected = state.preferredVoice;
    Widget pill(String id, String label) {
      final isSel = selected == id;
      final isPrev = _previewingVoice == id;
      return Container(
        key: Key('bolo_voice_$id'),
        decoration: BoxDecoration(
          color: isSel
              ? GBColors.primary.withValues(alpha: 0.12)
              : (isDark ? GBColors.cardDark : Colors.white),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSel
                ? GBColors.primary
                : (isDark ? GBColors.borderDark : GBColors.borderLight),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => state.setPreferredVoice(id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isSel
                        ? GBColors.primary
                        : (isDark ? GBColors.textPrimaryDark : GBColors.textPrimaryLight),
                  ),
                ),
              ),
            ),
            InkWell(
              key: Key('bolo_preview_$id'),
              borderRadius: BorderRadius.circular(20),
              onTap: isPrev ? null : () => _previewVoiceGender(id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 10, 6),
                child: Icon(
                  isPrev ? Icons.graphic_eq_rounded : Icons.volume_up_rounded,
                  size: 16,
                  color: GBColors.primary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        children: [
          pill('female', isHi ? 'महिला आवाज़' : 'Female Voice'),
          pill('male', isHi ? 'पुरुष आवाज़' : 'Male Voice'),
        ],
      ),
    );
  }

  Widget _buildCenteredMicHero(GBLocalizations loc, bool isHi, bool isDark,
      {bool compact = false}) {
    final String statusLabel;
    if (_busyState == _AssistantBusyState.searchingStores) {
      statusLabel = isHi ? 'दुकानों में खोज रहे हैं…' : 'Searching stores…';
    } else if (_busyState == _AssistantBusyState.updatingCart) {
      statusLabel = isHi ? 'कार्ट अपडेट हो रहा है…' : 'Updating cart…';
    } else if (_busyState == _AssistantBusyState.thinking) {
      statusLabel = isHi ? 'सोच रहे हैं…' : 'Thinking…';
    } else if (_isSpeaking) {
      statusLabel = isHi ? 'बोल रहे हैं…' : 'Speaking…';
    } else if (_isListening) {
      statusLabel = isHi ? 'सुन रहे हैं…' : 'Listening…';
    } else {
      statusLabel = loc.tr('tap_to_speak');
    }

    final circleDiameter = compact ? 64.0 : 88.0;
    final outerBoxSize = compact ? 84.0 : 108.0;
    final iconSize = compact ? 32.0 : 42.0;

    return Container(
      width: double.infinity,
      padding:
          EdgeInsets.fromLTRB(20, compact ? 12 : 20, 20, compact ? 10 : 18),
      decoration: compact
          ? BoxDecoration(
              color: isDark ? GBColors.cardDark : Colors.white,
              border: Border(
                bottom: BorderSide(
                    color: isDark ? GBColors.borderDark : GBColors.borderLight),
              ),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact) ...[
            Container(
              key: const Key('bolo_welcome_card'),
              margin: const EdgeInsets.only(bottom: 18),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: GBColors.primary.withValues(alpha: 0.22),
                ),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: GBColors.primary.withValues(alpha: 0.12),
                    child: const Icon(Icons.record_voice_over,
                        color: GBColors.primary, size: 19),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      isHi
                          ? 'नमस्ते! मैं बोलो हूँ। बोलकर या लिखकर बातचीत शुरू करें।'
                          : "Hi! I'm Bolo. Tap the mic to start talking or type below.",
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? GBColors.textPrimaryDark
                            : GBColors.textPrimaryLight,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!_session) _buildVoiceSelectorRow(context, isHi, isDark),
          ],
          if (_voiceUsageWarning.isNotEmpty)
            Container(
              key: const Key('bolo_usage_warning_banner'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _voiceUsageWarning,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: GBColors.primary,
                ),
              ),
            ),
          Center(
            child: GestureDetector(
              key: const Key('btn_assistant_mic'),
              onTap: _toggleVoiceRecognition,
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  final pulseActive = _isListening || _isSpeaking;
                  final scale = pulseActive
                      ? 1.0 + (_pulseController.value * 0.14)
                      : 1.0;
                  final ringAlpha = pulseActive
                      ? (0.28 - (_pulseController.value * 0.14))
                      : 0.0;
                  return SizedBox(
                    width: outerBoxSize,
                    height: outerBoxSize,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (pulseActive)
                          Transform.scale(
                            scale: scale,
                            child: Container(
                              width: circleDiameter + 16,
                              height: circleDiameter + 16,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color:
                                    GBColors.primary.withValues(alpha: ringAlpha),
                              ),
                            ),
                          ),
                        Container(
                          width: circleDiameter,
                          height: circleDiameter,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: GBColors.primary,
                            boxShadow: [
                              BoxShadow(
                                color: GBColors.primary.withValues(alpha: 0.28),
                                blurRadius: 16,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.mic_rounded,
                            color: Colors.white,
                            size: iconSize,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          _buildGreenWaveform(),
          const SizedBox(height: 6),
          SizedBox(
            height: 22,
            child: Center(
              child: Text(
                statusLabel,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: compact ? 13 : 15,
                  fontWeight: FontWeight.w800,
                  color: GBColors.primary,
                ),
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: _session
                ? Center(
                    child: OutlinedButton.icon(
                      key: const Key('assistant_end'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GBColors.error,
                        side: BorderSide(color: GBColors.error.withValues(alpha: 0.55)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      onPressed: _endVoice,
                      icon: const Icon(Icons.call_end, size: 17),
                      label: Text(
                        isHi ? 'कॉल समाप्त करें' : 'End Call',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          if (_voiceErrorHint.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: GBColors.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _voiceErrorHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    color: Colors.orange.shade900,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAssistantBubble(Map<String, dynamic> msg, CustomerAppState state,
      bool isDark, bool isHi) {
    final type = msg['type']?.toString() ?? 'text';
    final addedList =
        (msg['added_items'] as List? ?? []).cast<Map<String, dynamic>>();
    final candidates =
        (msg['candidates'] as List? ?? []).cast<Map<String, dynamic>>();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(16),
          bottomRight: Radius.circular(16),
          bottomLeft: Radius.circular(4),
        ),
        border: Border.all(
            color: isDark ? GBColors.borderDark : GBColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            msg['text']?.toString() ?? '',
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w600, height: 1.38),
          ),
          if (type == 'added_items' && addedList.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final added in addedList)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle,
                              color: GBColors.primary, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${added['name']} (${added['qty']} x ${added['unit']}) • ₹${added['price']}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GBColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onPressed: () => widget.onTabChange(2),
                      child: Text(isHi ? 'कार्ट खोलें' : 'Go to Cart',
                          style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
              ),
            ),
            if (!_session) _buildVoiceSelectorRow(context, isHi, isDark),
          ],
          if (_voiceUsageWarning.isNotEmpty)
            Container(
              key: const Key('bolo_usage_warning_banner'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _voiceUsageWarning,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: GBColors.primary,
                ),
              ),
            ),
          if (type == 'candidates' && candidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final c in candidates)
              Builder(
                builder: (context) {
                  final prod = VerifiedProductImages.sanitizeProduct(
                    GBProduct.fromJson(c),
                  );
                  final thumb = (prod.thumbnailUrl ?? '').trim();
                  final imgUrl = thumb.isNotEmpty
                      ? thumb
                      : (VerifiedProductImages.resolveImageUrl(prod).isNotEmpty
                          ? VerifiedProductImages.resolveImageUrl(prod)
                          : prod.imageUrl);
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      final rawStoreId = (c['store_id'] ?? '').toString().trim();
                      if (rawStoreId.isEmpty) return;
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ProductDetailsScreen(
                            product: prod,
                            storeName: (c['store_name'] ?? 'Nearby Store').toString(),
                            storeLatitude: (c['store_latitude'] as num?)?.toDouble(),
                            storeLongitude: (c['store_longitude'] as num?)?.toDouble(),
                          ),
                        ),
                      );
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.surfaceDark : GBColors.surfaceLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color:
                                isDark ? GBColors.borderDark : GBColors.borderLight),
                      ),
                      child: Row(
                        children: [
                          GBProductImage(
                            imageUrl: imgUrl,
                            width: 44,
                            height: 44,
                            borderRadius: 8,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isHi
                                      ? (c['name_hi'] ?? c['name_en']).toString()
                                      : (c['name_en'] ?? '').toString(),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700, fontSize: 12.5),
                                ),
                                Text(
                                  '${(c['requested_count'] as int? ?? 1) > 1 ? "${c['requested_count']} × " : ""}${c['unit'] ?? ''} • ₹${(c['price'] as num? ?? 0) * (c['requested_count'] as int? ?? 1)}${c['stock_quantity'] != null ? (isHi ? ' • स्टॉक: ${c['stock_quantity']}' : ' • ${c['stock_quantity']} in stock') : ''}${c['store_name'] != null ? ' • ${c['store_name']}' : ''}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: GBColors.textSecondaryLight),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => _addSingleProductMap(
                                c, c['requested_count'] as int? ?? 1, isHi),
                            child: Text(isHi ? '+ जोड़ें' : '+ Add'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
          if (type == 'cart_summary') ...[
            const SizedBox(height: 10),
            if (state.cartItems.isEmpty)
              Text(isHi ? 'कार्ट अभी खाली है।' : 'Cart is currently empty.',
                  style: const TextStyle(fontSize: 12))
            else ...[
              ...state.cartItems.map(
                (it) {
                  final prod = VerifiedProductImages.sanitizeProduct(it.product);
                  final imgUrl = (prod.thumbnailUrl ?? '').trim().isNotEmpty
                      ? prod.thumbnailUrl!.trim()
                      : (VerifiedProductImages.resolveImageUrl(prod).isNotEmpty
                          ? VerifiedProductImages.resolveImageUrl(prod)
                          : prod.imageUrl);
                  final varLabel = it.selectedVariant?.size ?? it.product.unit;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        GBProductImage(
                          imageUrl: imgUrl,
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
                                isHi ? it.product.nameHi : it.product.nameEn,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${it.quantity} × $varLabel',
                                style: const TextStyle(fontSize: 11, color: GBColors.textSecondaryLight),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '₹${(it.effectiveUnitPrice * it.quantity).toStringAsFixed(0)}',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const Divider(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'सामान योग' : 'Items Subtotal',
                      style: const TextStyle(fontSize: 11.5, color: GBColors.textSecondaryLight)),
                  Text('₹${state.cartSubtotal.toStringAsFixed(0)}',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                ],
              ),
              if (state.hasValidCartDistance)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(isHi ? 'डिलीवरी शुल्क' : 'Delivery Fee',
                          style: const TextStyle(fontSize: 11.5, color: GBColors.textSecondaryLight)),
                      Text('₹${state.cartDeliveryFee.toStringAsFixed(0)}',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 3, bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee',
                        style: const TextStyle(fontSize: 11.5, color: GBColors.textSecondaryLight)),
                    Text('₹${state.cartPlatformFee.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'कुल बिल:' : 'Cart Total:',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 13)),
                  Text(
                      '₹${(state.hasValidCartDistance ? state.cartTotal : (state.cartSubtotal + state.cartPlatformFee)).toStringAsFixed(0)}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                          color: GBColors.primary)),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: GBColors.primary,
                      foregroundColor: Colors.white),
                  onPressed: () => widget.onTabChange(2),
                  child: Text(
                      isHi ? 'कार्ट व चेकआउट खोलें' : 'Go to Cart & Checkout'),
                ),
              ),
            ],
          ],
          if (type == 'orders' && (msg['orders'] is List)) ...[
            const SizedBox(height: 10),
            for (final ordMap in (msg['orders'] as List).whereType<Map>())
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.local_shipping_outlined, color: GBColors.primary),
                  title: Text(
                    (ordMap['store_name'] ?? 'Order').toString(),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  subtitle: Text(
                    '₹${((ordMap['total_amount'] as num?) ?? 0).toStringAsFixed(0)} • ${ordMap['status']}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    final ord = ordMap['order_obj'];
                    if (ord is GBOrder) {
                      if (_session) _endVoice();
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: ord)),
                      );
                    }
                  },
                ),
              ),
          ],
          if (type == 'stores' && (msg['stores'] is List)) ...[
            const SizedBox(height: 10),
            for (final stObj in (msg['stores'] as List).whereType<GBStore>())
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.storefront_outlined, color: GBColors.primary),
                  title: Text(
                    stObj.shopName,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  subtitle: Text(
                    '${stObj.village} • ${stObj.isOnline ? (isHi ? "खुला है" : "Open") : (isHi ? "बंद" : "Closed")}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    if (_session) _endVoice();
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => StoreDetailsScreen(store: stObj)),
                    );
                  },
                ),
              ),
          ],
          if (type == 'redirect_support') ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                if (_session) _endVoice();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SupportChatScreen()),
                );
              },
              icon: const Icon(Icons.support_agent_outlined, size: 17),
              label: Text(isHi ? 'सपोर्ट चैट खोलें' : 'Open Support Chat'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final state = AppStateProvider.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isHi = state.isHindi;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: Text(
          isHi ? 'बोलो' : 'Bolo',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: _voiceOutputEnabled
                ? (isHi ? 'आवाज़ उत्तर बंद करें' : 'Mute Voice Reply')
                : (isHi ? 'आवाज़ उत्तर चालू करें' : 'Enable Voice Reply'),
            icon: Icon(_voiceOutputEnabled
                ? Icons.volume_up_outlined
                : Icons.volume_off_outlined),
            onPressed: () {
              setState(() => _voiceOutputEnabled = !_voiceOutputEnabled);
              if (!_voiceOutputEnabled) {
                VoiceService.instance.stopSpeaking();
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Middle Workspace: Stable Centered Green Microphone Hero + Cards/Typed History Only When Needed
          Expanded(
            child: _messages.isEmpty && _voiceSpotlight == null
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: _buildCenteredMicHero(loc, isHi, isDark,
                          compact: false),
                    ),
                  )
                : Column(
                    children: [
                      _buildCenteredMicHero(loc, isHi, isDark, compact: true),
                      Expanded(
                        child: ListView(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(16),
                          children: [
                            if (_voiceSpotlight != null)
                              _buildAssistantBubble(
                                  _voiceSpotlight!, state, isDark, isHi),
                            for (final msg in _messages)
                              msg['sender'] == 'user'
                                  ? Align(
                                      alignment: Alignment.centerRight,
                                      child: Container(
                                        margin:
                                            const EdgeInsets.only(bottom: 10),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 10),
                                        decoration: const BoxDecoration(
                                          color: GBColors.primary,
                                          borderRadius: BorderRadius.only(
                                            topLeft: Radius.circular(16),
                                            topRight: Radius.circular(16),
                                            bottomLeft: Radius.circular(16),
                                            bottomRight: Radius.circular(4),
                                          ),
                                        ),
                                        child: Text(
                                          msg['text']?.toString() ?? '',
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13.5),
                                        ),
                                      ),
                                    )
                                  : _buildAssistantBubble(
                                      msg, state, isDark, isHi),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),

          // Bottom Anchored Text Input + Send Button (sits cleanly above BottomNavigationBar and rises above keyboard)
          Container(
            key: const Key('assistant_bottom_input_bar'),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: isDark ? GBColors.cardDark : Colors.white,
              border: Border(
                top: BorderSide(
                    color: isDark ? GBColors.borderDark : GBColors.borderLight),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('assistant_text_input'),
                      controller: _textController,
                      onSubmitted: _handleUserMessage,
                      decoration: InputDecoration(
                        hintText: isHi ? 'लिखें...' : 'Type a message...',
                        hintStyle: const TextStyle(fontSize: 12.5),
                        prefixIcon: const Icon(Icons.search, size: 19),
                        isDense: true,
                        filled: true,
                        fillColor:
                            isDark ? GBColors.surfaceDark : Colors.grey.shade50,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    backgroundColor: GBColors.primary,
                    child: IconButton(
                      key: const Key('assistant_send_btn'),
                      icon: const Icon(Icons.send_rounded,
                          color: Colors.white, size: 19),
                      onPressed: () => _handleUserMessage(_textController.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
