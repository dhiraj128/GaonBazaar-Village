import 'dart:async';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:flutter/services.dart';
import '../services/assistant_search.dart';
import '../services/voice_service.dart';
import '../state/app_state.dart';
import 'support_chat_screen.dart';

const _assistantChannel = MethodChannel('com.gaonbazaar.customer/tts');

class AiAssistantTab extends StatefulWidget {
  final void Function(int) onTabChange;
  final bool active;
  const AiAssistantTab(
      {super.key, this.active = true, required this.onTabChange});

  @override
  State<AiAssistantTab> createState() => _AiAssistantTabState();
}

class _AiAssistantTabState extends State<AiAssistantTab>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _pulseController;

  bool _isListening = false;
  bool _isProcessing = false;
  bool _session = false;
  bool _isSpeaking = false;
  int _generation = 0;
  AssistantSearch _search = AssistantSearch();
  List<AssistantSearchMatch> _focusedMatches = const [];
  String? _lastCartTargetKey;
  bool _voiceOutputEnabled = true;
  int _silentTurns = 0;
  String _voiceErrorHint = '';
  String _selectedLocaleId = 'hi_IN';
  String? _syncedAppLocale;

  final List<Map<String, dynamic>> _messages = [];
  final List<Map<String, dynamic>> _voiceHistory = [];
  List<String> _followUpChips = const [];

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
      final isHi = state.isHindi;
      _selectedLocaleId = isHi ? 'hi_IN' : 'en_IN';
      setState(() {
        _followUpChips = isHi
            ? [
                '1 लीटर दूध और 2 पैकेट बिस्कुट जोड़ो',
                'मुझे दो किलो चावल और एक लीटर तेल चाहिए',
                'मेरा कार्ट दिखाओ'
              ]
            : [
                'Add one litre milk and two packets of biscuits',
                '2 kg potatoes and 1 kg onion',
                'Show my cart'
              ];
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppStateProvider.of(context);
    if (_syncedAppLocale != state.preferredLanguage) {
      _syncedAppLocale = state.preferredLanguage;
      _selectedLocaleId = state.isHindi ? 'hi_IN' : 'en_IN';
      _followUpChips = state.isHindi
          ? const [
              '1 लीटर दूध और 2 पैकेट बिस्कुट जोड़ो',
              '2 किलो आलू और 1 किलो प्याज',
              'मेरा कार्ट दिखाओ'
            ]
          : const [
              'Add 1 litre milk and 2 biscuits',
              '2 kg potatoes and 1 kg onion',
              'Show my cart'
            ];
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _session) _endVoice();
  }

  @override
  void didUpdateWidget(AiAssistantTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _endVoice();
      VoiceService.instance.stopSpeaking();
    }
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
    WidgetsBinding.instance.removeObserver(this);
    _stopPulse();
    _pulseController.dispose();
    _generation++;
    if (_session) unawaited(_cancelNative());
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

  Future<bool> _confirmStoreReplaceIfNeeded(
      BuildContext context, String newStoreName, bool isHi) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'दूसरी दुकान का कार्ट?' : 'Replace Existing Cart?'),
        content: Text(
          isHi
              ? 'आपके कार्ट में पहले से किसी और दुकान का सामान है। क्या आप इसे साफ करके "$newStoreName" का सामान जोड़ना चाहते हैं?'
              : 'Your cart already has items from another store. Clear your current cart and add items from "$newStoreName"?',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(isHi ? 'नहीं' : 'Keep Existing')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: GBColors.primary,
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isHi ? 'कार्ट बदलें' : 'Replace Cart'),
          ),
        ],
      ),
    );
    return res == true;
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
    if (state.hasCartStoreConflict(pStoreId) && state.cartItems.isNotEmpty) {
      final replace =
          await _confirmStoreReplaceIfNeeded(context, pStoreName, isHi);
      if (!mounted || !replace) return;
      state.clearCart();
    }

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

  Future<void> _handleUserMessage(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return;
    if (_session) _endVoice();
    if (_isProcessing) return;

    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;

    setState(() {
      _messages.add({
        'sender': 'user',
        'text': cleanQuery,
        'type': 'text',
        'time': DateTime.now(),
      });
      _textController.clear();
      _voiceErrorHint = '';
      _isProcessing = true;
    });
    _scrollToBottom();

    final cartSnapshot = _cartSnapshotPayload(state, isHi);

    final res = await state.apiClient.querySmartAssistant(
      query: cleanQuery,
      storeId: state.currentCartStoreId,
      preferredLanguage: isHi ? 'hi' : 'en',
      latitude:
          state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude:
          state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: _buildHistoryPayload(),
      cartItems: cartSnapshot,
    );

    if (!mounted) return;

    if (res.isSuccess && res.data != null) {
      // handled below
    } else {
      final errText = res.errorMessage ??
          (isHi
              ? 'अभी शॉपिंग सहायक से संपर्क नहीं हो पा रहा है। कृपया नेटवर्क जांचकर पुनः प्रयास करें।'
              : 'Unable to reach Smart Shopping Assistant right now. Please check your internet and try again.');
      setState(() {
        _isProcessing = false;
        _messages.add({
          'sender': 'assistant',
          'text': errText,
          'type': 'text',
          'time': DateTime.now(),
        });
      });
      _scrollToBottom();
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
    final suggestions = (data['follow_up_suggestions'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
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
        if (state.hasCartStoreConflict(pStoreId) &&
            state.cartItems.isNotEmpty) {
          final replace =
              await _confirmStoreReplaceIfNeeded(context, pStoreName, isHi);
          if (!mounted) return;
          if (!replace) {
            skippedReasons.add(
              isHi
                  ? '$pName (${state.currentCartStoreName ?? "मौजूदा दुकान"} के कार्ट को सुरक्षित रखा गया)'
                  : '$pName skipped (kept existing store cart)',
            );
            continue;
          }
          state.clearCart();
        }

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
    } else if (intent == 'REDIRECT_SUPPORT') {
      cardType = 'redirect_support';
    }

    setState(() {
      _isProcessing = false;
      if (suggestions.isNotEmpty) _followUpChips = suggestions;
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
      VoiceService.instance.speak(displayMessage, isHindi: isHi);
    }
  }

  bool _current(int id) =>
      mounted && widget.active && id == _generation && _session;

  void _endVoice({String hint = ''}) {
    ++_generation;
    if (_session) {
      unawaited(_cancelNative());
      unawaited(VoiceService.instance.stopSpeaking());
    }
    _voiceHistory.clear();
    _focusedMatches = const [];
    _stopPulse();
    setState(() {
      if (_session) _isProcessing = false;
      _session = _isSpeaking = _isListening = false;
      _voiceErrorHint = hint;
    });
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
    final isHi = AppStateProvider.of(context).isHindi;
    if (_isSpeaking) {
      final id = ++_generation;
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
    _silentTurns = 0;
    final id = ++_generation;
    setState(() {
      _session = true;
      _isListening = false;
      _isProcessing = true;
      _voiceErrorHint = '';
    });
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
    await _startVoiceGreeting(id);
  }

  Future<void> _startVoiceGreeting(int id) async {
    final state = AppStateProvider.of(context);
    final language = state.isHindi ? TurnLanguage.hindi : TurnLanguage.english;
    final result = await state.apiClient.queryAssistantConversation(
      query: '',
      turnType: 'greeting',
      preferredLanguage: _conversationLanguage(language),
      history: const [],
    );
    if (!_current(id)) return;
    final reply = result.data?['reply']?.toString().trim() ?? '';
    if (!result.isSuccess || reply.isEmpty) {
      _endVoice(
        hint: _voiceErrorFor(
          language,
          statusCode: result.statusCode,
          errorMessage: result.errorMessage,
          isGreetingStart: true,
        ),
      );
      return;
    }
    await _continueVoiceWithReply(id, reply, language);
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
    final errLower = (errorMessage ?? '').toLowerCase();
    return switch (statusCode) {
      401 || 403 => _localized(
          language,
          'Please sign in with your customer account to continue.',
          'जारी रखने के लिए कृपया अपने ग्राहक खाते से साइन इन करें।',
          'Continue karne ke liye customer account se sign in karein.',
        ),
      404 => _localized(
          language,
          'The voice conversation service is not available on the deployed backend. An app/backend update is required.',
          'वॉइस बातचीत सेवा इस बैकएंड पर उपलब्ध नहीं है। ऐप/बैकएंड अपडेट आवश्यक है।',
          'Deployed backend पर conversation service उपलब्ध नहीं है। App/backend update चाहिए।',
        ),
      429 => _localized(
          language,
          'Daily voice conversation limit reached for today. You can still type below.',
          'आज की वॉइस बातचीत सीमा पूरी हो गई है। आप नीचे लिखकर खोज सकते हैं।',
          'Aaj ki voice limit poori ho gayi hai. Aap neeche type karke use kar sakte hain.',
        ),
      503 => errLower.contains('not configured')
          ? _localized(
              language,
              'The conversational AI model is not configured on the backend.',
              'बैकएंड पर बातचीत वाला AI मॉडल कॉन्फ़िगर नहीं है।',
              'Backend पर conversational AI model configure नहीं है।',
            )
          : _localized(
              language,
              'Voice assistant is temporarily busy or unavailable right now. Please try again shortly, or type below.',
              'वॉइस सहायक अभी व्यस्त या अस्थायी रूप से अनुपलब्ध है। कृपया थोड़ी देर में फिर कोशिश करें या नीचे लिखें।',
              'Voice assistant abhi busy ya temporary unavailable hai. Thodi der baad try karein ya neeche type karein.',
            ),
      _ => isGreetingStart
          ? _localized(
              language,
              'Could not start the conversation. Check your connection and try again.',
              'बातचीत शुरू नहीं हो सकी। कृपया नेटवर्क जाँचें और फिर कोशिश करें।',
              'Conversation start nahi ho saki. Connection check karke phir try karein.',
            )
          : _localized(
              language,
              'I could not reach the conversation service. Please try again.',
              'बातचीत सेवा से संपर्क नहीं हो पाया। कृपया फिर कोशिश करें।',
              'Conversation service से संपर्क नहीं हो पाया। फिर कोशिश करें।',
            ),
    };
  }

  Future<void> _continueVoiceWithReply(
    int id,
    String reply,
    TurnLanguage language, {
    String type = 'text',
    String? intent,
    List<Map<String, dynamic>> addedItems = const [],
    List<Map<String, dynamic>> candidates = const [],
  }) async {
    if (!_current(id)) return;
    setState(() {
      _messages.add({
        'sender': 'assistant',
        'text': reply,
        'type': type,
        if (intent != null) 'intent': intent,
        if (addedItems.isNotEmpty) 'added_items': addedItems,
        'candidates': candidates,
        'time': DateTime.now(),
      });
      _voiceHistory.add({'role': 'assistant', 'text': reply});
      _isProcessing = false;
      _isSpeaking = _voiceOutputEnabled;
    });
    _scrollToBottom();
    await _speakAndListen(id, reply, language);
  }

  Future<void> _speakAndListen(
      int id, String reply, TurnLanguage language) async {
    if (!_current(id)) return;
    if (!_voiceOutputEnabled) {
      unawaited(_listen(id));
      return;
    }

    final playback = _assistantChannel.invokeMethod<bool>('speak', {
      'text': reply,
      'isHindi': language != TurnLanguage.english,
    }).timeout(const Duration(seconds: 40));
    final interruption =
        _assistantChannel.invokeMapMethod<String, dynamic>('assistantListen', {
      'locale': _selectedLocaleId.replaceAll('_', '-'),
      'echo': reply,
    }).catchError((Object _) => null);

    try {
      final ok = await playback;
      if (!_current(id)) return;
      if (ok == null) {
        setState(() {
          _isSpeaking = false;
          _isListening = true;
        });
        final turn = await interruption.timeout(const Duration(seconds: 55));
        if (!_current(id)) return;
        if (turn != null) {
          await _acceptTurn(id, turn);
        } else {
          unawaited(_listen(id));
        }
        return;
      }

      await _cancelNative();
      if (!_current(id)) return;
      if (ok != true) {
        _endVoice(
          hint: language == TurnLanguage.hindi
              ? 'आवाज़ में जवाब नहीं चल पाया। नीचे लिखकर पूछ सकते हैं।'
              : 'Spoken reply was unavailable. You can type below.',
        );
        return;
      }
      unawaited(_listen(id));
    } catch (error) {
      debugPrint('Assistant voice playback failed: $error');
      if (_current(id)) {
        _endVoice(
          hint: language == TurnLanguage.hindi
              ? 'आवाज़ में जवाब नहीं चल पाया। नीचे लिखकर पूछ सकते हैं।'
              : 'Spoken reply was unavailable. You can type below.',
        );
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
    _startPulse();
    try {
      final turn = await _assistantChannel
          .invokeMapMethod<String, dynamic>('assistantListen', {
        'locale': _selectedLocaleId.replaceAll('_', '-'),
      }).timeout(const Duration(seconds: 55));
      if (!_current(id)) return;
      _stopPulse();
      if (turn == null) {
        _silentTurns += 1;
        if (_silentTurns >= 2) {
          _endVoice(
              hint: VoiceService.formatFriendlySpeechError('no_match',
                  isHi: isHi));
        } else {
          unawaited(_listen(id));
        }
        return;
      }
      await _acceptTurn(id, turn);
    } catch (_) {
      if (_current(id)) {
        _endVoice(
          hint: VoiceService.formatFriendlySpeechError(
            'unavailable',
            isHi: isHi,
          ),
        );
      }
    }
  }

  Future<void> _acceptTurn(int id, Map<String, dynamic> turn) async {
    final text = (turn['text'] as String? ?? '').trim();
    _silentTurns = text.isEmpty ? _silentTurns + 1 : 0;
    if (_silentTurns >= 2) {
      _endVoice(
          hint: VoiceService.formatFriendlySpeechError('no_match',
              isHi: AppStateProvider.of(context).isHindi));
      return;
    }
    if (text.isEmpty) {
      unawaited(_listen(id));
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
      _isProcessing = true;
      _messages.add({
        'sender': 'user',
        'text': text,
        'type': 'text',
        'time': DateTime.now(),
      });
    });

    final state = AppStateProvider.of(context);
    final history = _buildVoiceHistoryPayload();
    final cartSnapshot = _cartSnapshotPayload(state, state.isHindi);
    final searchSnapshot = _search.toContextJson(_focusedMatches);
    final result = await state.apiClient.queryAssistantConversation(
      query: text,
      turnType: 'user',
      preferredLanguage: _conversationLanguage(lang),
      history: history,
      cartItems: cartSnapshot.isNotEmpty ? cartSnapshot : null,
      activeSearch: searchSnapshot,
    );
    if (!_current(id)) return;
    if (!result.isSuccess || result.data == null) {
      _endVoice(
        hint: _voiceErrorFor(
          lang,
          statusCode: result.statusCode,
          errorMessage: result.errorMessage,
        ),
      );
      return;
    }
    _voiceHistory.add({'role': 'user', 'text': text});

    final data = result.data!;
    final action = data['action']?.toString();
    final targetQuery = data['target_query']?.toString().trim();
    final rawQty = data['quantity'];
    final quantity = rawQty is num ? rawQty.toInt() : int.tryParse('$rawQty');
    final packSize = data['pack_size']?.toString().trim();

    if (action == 'catalog_search') {
      final catalogQuery = data['catalog_query']?.toString().trim() ?? '';
      if (catalogQuery.isEmpty) {
        _endVoice(hint: _voiceErrorFor(lang));
        return;
      }
      await _searchAndReply(
        id,
        catalogQuery,
        lang,
        packSizeHint: packSize,
      );
    } else if (action == 'cart_add' ||
        action == 'cart_update' ||
        action == 'cart_remove' ||
        action == 'cart_show' ||
        action == 'cart_clear') {
      await _handleVoiceCartAction(
        id,
        action!,
        lang,
        targetQuery: (targetQuery != null && targetQuery.isNotEmpty)
            ? targetQuery
            : data['catalog_query']?.toString().trim(),
        quantity: quantity,
        packSize: packSize,
      );
    } else if (action == 'conversation') {
      final reply = data['reply']?.toString().trim() ?? '';
      if (reply.isEmpty) {
        _endVoice(hint: _voiceErrorFor(lang));
        return;
      }
      await _continueVoiceWithReply(id, reply, lang);
    } else {
      _endVoice(hint: _voiceErrorFor(lang));
    }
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
      final matches = _search.findMatches(queryText, allProducts);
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
            'No exact match found for that size or budget, but available in-stock alternatives are: $altText.',
            'उस पैक या बजट में पूरा मैच नहीं मिला, लेकिन स्टॉक में ये विकल्प उपलब्ध हैं: $altText।',
            'Us pack ya budget mein exact match nahi mila, lekin stock mein ye options hain: $altText.',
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
            'I found $topText. Another option is $secondText.',
            'यह मिला: $topText। दूसरा विकल्प: $secondText।',
            'Ye option मिला: $topText. Doosra option: $secondText.',
          );
        } else {
          reply = _localized(
            lang,
            'I found $topText.',
            'यह मिला: $topText।',
            'ये option मिला: $topText।',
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
      await _continueVoiceWithReply(id, reply, lang);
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
      } else if (!isPronounTarget) {
        targets = _search.resolveTargetMatches(
          cleanTarget,
          catalog,
          packSize: packSize,
          explicitQty: quantity,
        );
      } else {
        targets = _focusedMatches;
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
      if (state.hasCartStoreConflict(m.product.storeId) &&
          state.cartItems.isNotEmpty) {
        if (!mounted) return;
        final replace =
            await _confirmStoreReplaceIfNeeded(context, storeName, isHi);
        if (!_current(id)) return;
        if (!replace) {
          await _continueVoiceWithReply(
            id,
            _localized(
              lang,
              'Okay, I kept your existing cart unchanged.',
              'ठीक है, आपका मौजूदा कार्ट वैसा ही रखा गया है।',
              'Theek hai, existing cart ko unchanged rakha hai.',
            ),
            lang,
          );
          return;
        }
        state.clearCart();
      }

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
            'That item is not in your cart.',
            'वह सामान आपके कार्ट में नहीं है।',
            'Wo item aapke cart mein nahi hai.',
          ),
          lang,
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
      );
    }
  }

  Widget _buildCenteredMicHero(GBLocalizations loc, bool isHi, bool isDark,
      {bool compact = false}) {
    final String statusLabel;
    if (_isProcessing) {
      statusLabel = isHi ? 'खोज रहे हैं…' : 'Thinking';
    } else if (_isSpeaking) {
      statusLabel = isHi
          ? 'बोल रहे हैं · बीच में बोलने के लिए माइक टैप करें'
          : 'Speaking · Tap mic to interrupt';
    } else if (_isListening) {
      statusLabel = isHi ? 'सुन रहे हैं…' : 'Listening';
    } else {
      statusLabel = loc.tr('tap_to_speak');
    }

    final circleDiameter = compact ? 64.0 : 90.0;
    final outerBoxSize = compact ? 84.0 : 114.0;
    final iconSize = compact ? 32.0 : 44.0;

    return Container(
      width: double.infinity,
      padding:
          EdgeInsets.fromLTRB(20, compact ? 12 : 24, 20, compact ? 10 : 18),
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
          Center(
            child: GestureDetector(
              key: const Key('btn_assistant_mic'),
              onTap: _isProcessing ? null : _toggleVoiceRecognition,
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  final scale = _isListening
                      ? 1.0 + (_pulseController.value * 0.16)
                      : 1.0;
                  final ringAlpha = _isListening
                      ? (0.32 - (_pulseController.value * 0.16))
                      : 0.0;
                  return SizedBox(
                    width: outerBoxSize,
                    height: outerBoxSize,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_isListening)
                          Transform.scale(
                            scale: scale,
                            child: Container(
                              width: circleDiameter + 16,
                              height: circleDiameter + 16,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color:
                                    GBColors.error.withValues(alpha: ringAlpha),
                              ),
                            ),
                          ),
                        Container(
                          width: circleDiameter,
                          height: circleDiameter,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _isListening
                                ? GBColors.error
                                : GBColors.primary,
                            boxShadow: [
                              BoxShadow(
                                color: (_isListening
                                        ? GBColors.error
                                        : GBColors.primary)
                                    .withValues(alpha: 0.3),
                                blurRadius: 16,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            _isListening
                                ? Icons.stop_rounded
                                : Icons.mic_rounded,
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
          Text(
            statusLabel,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 13 : 15,
              fontWeight: FontWeight.w800,
              color: _isListening ? GBColors.error : GBColors.primary,
            ),
          ),
          if (_session)
            TextButton.icon(
              key: const Key('assistant_end'),
              onPressed: _endVoice,
              icon: const Icon(Icons.call_end),
              label: Text(isHi ? 'समाप्त करें' : 'End'),
            ),
          if (!compact && _voiceErrorHint.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              isHi
                  ? 'बोलें “एक लीटर दूध दिखाओ”'
                  : 'Try “Show me one litre of milk”',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color:
                    isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
              ),
            ),
          ],
          if (_voiceErrorHint.isNotEmpty) ...[
            const SizedBox(height: 10),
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
          ],
          if (type == 'candidates' && candidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final c in candidates)
              Container(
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
          ],
          if (type == 'cart_summary') ...[
            const SizedBox(height: 10),
            if (state.cartItems.isEmpty)
              Text(isHi ? 'कार्ट अभी खाली है।' : 'Cart is currently empty.',
                  style: const TextStyle(fontSize: 12))
            else ...[
              ...state.cartItems.map(
                (it) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                          child: Text(
                              '${it.quantity}x ${isHi ? it.product.nameHi : it.product.nameEn}',
                              style: const TextStyle(fontSize: 12.5))),
                      Text(
                          '₹${(it.product.price * it.quantity).toStringAsFixed(0)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 12.5)),
                    ],
                  ),
                ),
              ),
              const Divider(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'कुल बिल:' : 'Cart Total:',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 13)),
                  Text('₹${state.cartTotal.toStringAsFixed(0)}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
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
        title: Text(loc.tr('smart_shopping_assistant'),
            style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          if (state.cartCount > 0)
            TextButton.icon(
              onPressed: () => widget.onTabChange(2),
              icon: const Icon(Icons.shopping_cart_outlined, size: 17),
              label: Text(
                '${state.cartCount} • ₹${state.cartSubtotal.toStringAsFixed(0)}',
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
              ),
            ),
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
          // Middle Workspace: Centered Microphone Hero ("Tap to Speak") + Scrollable Results Area
          Expanded(
            child: _messages.isEmpty && !_isProcessing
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
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(16),
                          itemCount: _messages.length + (_isProcessing ? 1 : 0),
                          itemBuilder: (_, idx) {
                            if (_isProcessing && idx == _messages.length) {
                              return Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color:
                                      isDark ? GBColors.cardDark : Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2)),
                                    const SizedBox(width: 10),
                                    Text(isHi
                                        ? 'सामान खोजा जा रहा है...'
                                        : 'Searching stores & updating cart...'),
                                  ],
                                ),
                              );
                            }

                            final msg = _messages[idx];
                            final isUser = msg['sender'] == 'user';
                            if (!isUser) {
                              return _buildAssistantBubble(
                                  msg, state, isDark, isHi);
                            }

                            return Align(
                              alignment: Alignment.centerRight,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 10),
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
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),

          // Quick Suggestion Chips right above anchored bottom input bar
          if (_followUpChips.isNotEmpty)
            Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              color: isDark ? GBColors.surfaceDark : Colors.white,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _followUpChips.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) => ActionChip(
                  label: Text(_followUpChips[i],
                      style: const TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.w600)),
                  onPressed: () => _handleUserMessage(_followUpChips[i]),
                ),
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
                        hintText: isHi
                            ? 'लिखें (जैसे "2 kilo chawal aur 1 litre tel")...'
                            : 'Type items (e.g. "1L milk and 2 biscuits")...',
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
