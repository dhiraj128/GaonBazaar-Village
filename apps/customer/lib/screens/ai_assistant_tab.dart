import 'dart:async';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../services/voice_service.dart';
import '../state/app_state.dart';
import 'monthly_ration_screen.dart';

class AiAssistantTab extends StatefulWidget {
  final void Function(int) onTabChange;
  const AiAssistantTab({super.key, required this.onTabChange});

  @override
  State<AiAssistantTab> createState() => _AiAssistantTabState();
}

class _AiAssistantTabState extends State<AiAssistantTab> with WidgetsBindingObserver {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  bool _isListening = false;
  bool _isProcessing = false;
  bool _voiceSubmittedForSession = false;
  String _voiceStatusHint = '';
  String _selectedLocaleId = 'hi_IN';

  final List<Map<String, dynamic>> _messages = [];
  List<String> _followUpChips = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = AppStateProvider.of(context);
      final isHi = state.isHindi;
      _selectedLocaleId = isHi ? 'hi_IN' : 'en_IN';
      if (_messages.isEmpty) {
        setState(() {
          _messages.add({
            'sender': 'assistant',
            'text': isHi
                ? 'नमस्ते! मैं अपना गाँव बाज़ार स्मार्ट सहायक हूँ। बोलें या लिखें — जैसे "2 kilo potato add karo", "Show my cart", "Where is my order?" या "My payment failed"।'
                : 'Namaste! I am your Apna GaonBazaar Smart Assistant. Ask or speak naturally — try "Add 2 kg potatoes to my cart", "Show my cart", "Where is my order?", or "My payment failed".',
            'type': 'text',
            'time': DateTime.now(),
          });
          _followUpChips = isHi
              ? ['2 किलो आलू कार्ट में जोड़ें', 'मेरा कार्ट दिखाओ', 'मेरा ऑर्डर कहाँ है?']
              : ['Add 2 kg potatoes to my cart', 'Show my cart', 'Where is my order?'];
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      if (_isListening) {
        VoiceService.instance.stopListening();
        if (mounted) setState(() => _isListening = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    VoiceService.instance.cancelListening();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  List<Map<String, dynamic>> _buildHistoryPayload() {
    final start = _messages.length > 8 ? _messages.length - 8 : 0;
    return _messages.sublist(start).map((m) {
      return {
        'role': m['sender'] == 'user' ? 'user' : 'assistant',
        'text': (m['text'] ?? '').toString(),
      };
    }).toList();
  }

  Future<bool> _confirmStoreReplaceIfNeeded(BuildContext context, String newStoreName, bool isHi) async {
    final state = AppStateProvider.of(context);
    if (state.currentCartStoreName == null || state.cartItems.isEmpty) return true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'नई दुकान से कार्ट शुरू करें?' : 'Switch Cart Store?'),
        content: Text(
          isHi
              ? 'आपके कार्ट में पहले से "${state.currentCartStoreName}" का सामान है। क्या आप इसे हटाकर "$newStoreName" से सामान जोड़ना चाहते हैं?'
              : 'Your cart currently contains items from "${state.currentCartStoreName}". Replace it with items from "$newStoreName"?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(isHi ? 'नहीं' : 'Keep Existing')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(isHi ? 'बदलें' : 'Switch Store')),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _handleUserMessage(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty || _isProcessing) return;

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
      _isProcessing = true;
    });
    _scrollToBottom();

    final cartSnapshot = state.cartItems
        .map((c) => {
              'product_id': c.product.id,
              'store_id': c.product.storeId,
              'name': isHi ? c.product.nameHi : c.product.nameEn,
              'quantity': c.quantity,
              'price': c.product.price,
            })
        .toList();

    final res = await state.apiClient.querySmartAssistant(
      query: cleanQuery,
      storeId: state.currentCartStoreId,
      preferredLanguage: isHi ? 'hi' : 'en',
      latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: _buildHistoryPayload(),
      cartItems: cartSnapshot,
    );

    if (!mounted) return;

    if (!res.isSuccess || res.data == null) {
      setState(() {
        _isProcessing = false;
        _messages.add({
          'sender': 'assistant',
          'text': res.errorMessage ??
              (isHi
                  ? 'अभी सहायक से संपर्क नहीं हो पा रहा है। कृपया नेटवर्क जांचकर पुनः प्रयास करें।'
                  : 'Unable to reach Smart Assistant right now. Please check your connection and try again.'),
          'type': 'text',
          'time': DateTime.now(),
        });
      });
      _scrollToBottom();
      return;
    }

    final data = res.data!;
    final intent = (data['intent']?.toString() ?? 'GENERAL_HELP').toUpperCase();
    final replyText = (data['reply']?.toString() ??
            (isHi ? data['reply_hi']?.toString() : data['reply_en']?.toString()) ??
            '')
        .trim();
    final rawItems = (data['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final suggestions = (data['follow_up_suggestions'] as List? ?? []).map((e) => e.toString()).toList();
    final matchedProdMap = data['matched_product'] as Map<String, dynamic>?;
    final singleQty = (data['quantity'] as num?)?.toInt() ?? 1;

    Map<String, dynamic>? addedCardProduct;
    String? displayMessage = replyText;
    String cardType = 'text';

    if (intent == 'ADD_TO_CART') {
      final List<Map<String, dynamic>> itemsToProcess = rawItems.isNotEmpty
          ? rawItems
          : (matchedProdMap != null
              ? [
                  {'product': matchedProdMap, 'quantity': singleQty}
                ]
              : <Map<String, dynamic>>[]);

      if (itemsToProcess.isEmpty) {
        displayMessage = displayMessage.isNotEmpty
            ? displayMessage
            : (isHi ? 'यह सामान नजदीकी 8 किमी दुकानों में उपलब्ध नहीं मिला।' : 'That item was not found in nearby stores within 8 km.');
      } else {
        for (final entry in itemsToProcess) {
          final p = (entry['product'] as Map?)?.cast<String, dynamic>();
          if (p == null) continue;
          final pStoreId = (p['store_id'] ?? state.currentCartStoreId ?? '').toString();
          if (pStoreId.isEmpty) continue;
          final pStoreName = (p['store_name'] ?? 'Nearby Store').toString();
          final reqQty = ((entry['quantity'] as num?)?.toInt() ?? 1).clamp(1, 50);
          final stockQty = (p['stock_quantity'] as num?)?.toInt() ?? 20;
          final safeStock = stockQty > 0 ? stockQty : reqQty;

          if (state.currentCartStoreId != null && state.currentCartStoreId != pStoreId && state.cartItems.isNotEmpty) {
            final replace = await _confirmStoreReplaceIfNeeded(context, pStoreName, isHi);
            if (!mounted) return;
            if (!replace) {
              displayMessage = isHi ? 'कार्ट में मौजूदा दुकान का सामान सुरक्षित रखा गया।' : 'Kept your existing store cart items.';
              continue;
            }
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
            mrp: (p['mrp'] as num?)?.toDouble() ?? ((p['price'] as num?)?.toDouble() ?? 0.0),
            imageUrl: p['image_url']?.toString() ?? '',
            inStock: p['in_stock'] != false,
            stockQuantity: safeStock,
          );
          final addTimes = reqQty > safeStock ? safeStock : reqQty;
          for (int i = 0; i < addTimes; i++) {
            state.addToCart(prod, pStoreName);
          }
          addedCardProduct = {
            'name': isHi ? prod.nameHi : prod.nameEn,
            'qty': addTimes,
            'unit': prod.unit,
            'price': prod.price,
            'store_name': pStoreName,
          };
          cardType = 'added_item';
        }
      }
    } else if (intent == 'REMOVE_FROM_CART' && matchedProdMap != null) {
      final targetId = matchedProdMap['id']?.toString() ?? '';
      final targetName = (matchedProdMap['name_en'] ?? '').toString().toLowerCase();
      final matchInCart = state.cartItems.cast<GBCartItem?>().firstWhere(
            (c) =>
                c?.product.id == targetId ||
                (targetName.isNotEmpty && (c?.product.nameEn.toLowerCase().contains(targetName) ?? false)),
            orElse: () => null,
          );
      if (matchInCart != null) {
        final count = matchInCart.quantity;
        for (int i = 0; i < count; i++) {
          state.decrementItem(matchInCart.product.id);
        }
      }
    } else if (intent == 'CLEAR_CART') {
      state.clearCart();
    } else if (intent == 'SHOW_CART') {
      cardType = 'cart_summary';
    }

    setState(() {
      _isProcessing = false;
      if (suggestions.isNotEmpty) _followUpChips = suggestions;
      _messages.add({
        'sender': 'assistant',
        'text': displayMessage,
        'type': cardType,
        'intent': intent,
        if (addedCardProduct != null) 'added': addedCardProduct,
        'time': DateTime.now(),
      });
    });
    _scrollToBottom();
  }

  Future<void> _startVoiceRecognition() async {
    if (_isListening) {
      await _stopVoiceRecognition();
      return;
    }

    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    _voiceSubmittedForSession = false;

    setState(() {
      _isListening = true;
      _voiceStatusHint = isHi ? 'बोलें... हम सुन रहे हैं' : 'Listening... Speak naturally';
    });

    final started = await VoiceService.instance.startListening(
      localeId: _selectedLocaleId,
      listenMode: stt.ListenMode.dictation,
      listenFor: const Duration(seconds: 25),
      pauseFor: const Duration(seconds: 3),
      onResult: (text, isFinal) {
        if (!mounted) return;
        final clean = text.trim();
        if (clean.isNotEmpty) {
          _textController.text = clean;
          _textController.selection = TextSelection.collapsed(offset: clean.length);
        }
        if (isFinal) {
          setState(() => _isListening = false);
          if (clean.isNotEmpty && !_voiceSubmittedForSession) {
            _voiceSubmittedForSession = true;
            _handleUserMessage(clean);
          }
        }
      },
      onStatus: (status) {
        if (!mounted) return;
        if (status == 'done' || status == 'notListening') {
          setState(() => _isListening = false);
        }
      },
      onError: (err) {
        if (!mounted) return;
        setState(() {
          _isListening = false;
          _voiceStatusHint = '';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi
                  ? 'माइक/स्पीच सेवा उपलब्ध नहीं है ($err)। कृपया टाइप करके भेजें।'
                  : 'Microphone or speech service unavailable ($err). Please type your query.',
            ),
            backgroundColor: GBColors.warning,
          ),
        );
      },
    );

    if (!started && mounted) {
      setState(() {
        _isListening = false;
        _voiceStatusHint = '';
      });
    }
  }

  Future<void> _stopVoiceRecognition() async {
    final captured = await VoiceService.instance.stopListening();
    if (!mounted) return;
    setState(() {
      _isListening = false;
      _voiceStatusHint = '';
    });
    final candidate = _textController.text.trim().isNotEmpty ? _textController.text.trim() : captured;
    if (candidate.isNotEmpty && !_voiceSubmittedForSession) {
      _voiceSubmittedForSession = true;
      await _handleUserMessage(candidate);
    }
  }

  Widget _buildAssistantBubble(Map<String, dynamic> msg, CustomerAppState state, bool isDark, bool isHi) {
    final type = msg['type']?.toString() ?? 'text';
    final intent = msg['intent']?.toString() ?? '';
    final added = msg['added'] as Map<String, dynamic>?;

    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(16),
          bottomRight: Radius.circular(16),
          bottomLeft: Radius.circular(4),
        ),
        border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(msg['text']?.toString() ?? '', style: const TextStyle(fontSize: 14, height: 1.4)),
          if (type == 'added_item' && added != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle, color: GBColors.success, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${added['name']} × ${added['qty']} • ₹${((added['price'] as num) * (added['qty'] as num)).toStringAsFixed(0)} (${added['store_name']})',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => widget.onTabChange(2),
                icon: const Icon(Icons.shopping_cart_outlined, size: 16),
                label: Text(isHi ? 'कार्ट देखें (${state.cartCount})' : 'View Cart (${state.cartCount})'),
              ),
            ),
          ],
          if (type == 'cart_summary') ...[
            const SizedBox(height: 10),
            if (state.cartItems.isEmpty)
              Text(
                isHi ? 'आपका कार्ट खाली है।' : 'Your cart is empty.',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              )
            else ...[
              ...state.cartItems.map((c) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${isHi ? c.product.nameHi : c.product.nameEn} × ${c.quantity}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text('₹${c.totalPrice.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                      ],
                    ),
                  )),
              const Divider(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'अनुमानित कुल:' : 'Cart Total:', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  Text('₹${state.cartTotal.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: GBColors.primary)),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                  onPressed: () => widget.onTabChange(2),
                  child: Text(isHi ? 'कार्ट व चेकआउट खोलें' : 'Go to Cart & Checkout'),
                ),
              ),
            ],
          ],
          if (intent == 'CHECK_ORDER_STATUS' || intent == 'CHECK_PAYMENT_STATUS') ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => widget.onTabChange(3),
              icon: const Icon(Icons.receipt_long_outlined, size: 16),
              label: Text(isHi ? 'मेरे ऑर्डर खोलें' : 'Open My Orders'),
            ),
          ],
          if (intent == 'RATION_HELP') ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => MonthlyRationScreen(onNavigateTab: widget.onTabChange)),
              ),
              icon: const Icon(Icons.list_alt_outlined, size: 16),
              label: Text(isHi ? 'मासिक राशन सूची खोलें' : 'Open Monthly Ration List'),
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
      appBar: AppBar(
        title: Text(loc.tr('ai_assistant_title'), style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          PopupMenuButton<String>(
            initialValue: _selectedLocaleId,
            icon: const Icon(Icons.translate),
            tooltip: isHi ? 'आवाज़ भाषा चुनें' : 'Voice Language',
            onSelected: (val) => setState(() => _selectedLocaleId = val),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'hi_IN', child: Text('हिंदी (Hindi)')),
              PopupMenuItem(value: 'en_IN', child: Text('English (India)')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isListening)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: GBColors.primary.withValues(alpha: 0.12),
              child: Row(
                children: [
                  const Icon(Icons.mic, color: GBColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _textController.text.trim().isNotEmpty ? _textController.text.trim() : _voiceStatusHint,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                  TextButton(
                    onPressed: _stopVoiceRecognition,
                    child: Text(isHi ? 'रोकें व भेजें' : 'Stop & Send'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              itemCount: _messages.length + (_isProcessing ? 1 : 0),
              itemBuilder: (_, idx) {
                if (_isProcessing && idx == _messages.length) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: 10),
                          Text(isHi ? 'सहायक जांच कर रहा है...' : 'Checking stores & your account...'),
                        ],
                      ),
                    ),
                  );
                }
                final msg = _messages[idx];
                final isUser = msg['sender'] == 'user';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Align(
                    alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                    child: isUser
                        ? Container(
                            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                              style: const TextStyle(color: Colors.white, fontSize: 14),
                            ),
                          )
                        : _buildAssistantBubble(msg, state, isDark, isHi),
                  ),
                );
              },
            ),
          ),
          if (_followUpChips.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                itemCount: _followUpChips.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final phrase = _followUpChips[idx];
                  return ActionChip(
                    label: Text(phrase, style: const TextStyle(fontSize: 12)),
                    onPressed: _isProcessing ? null : () => _handleUserMessage(phrase),
                  );
                },
              ),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(_isListening ? Icons.stop_circle : Icons.mic, color: _isListening ? GBColors.error : GBColors.primary),
                    tooltip: isHi ? 'बोलकर पूछें' : 'Speak',
                    onPressed: _isProcessing ? null : _startVoiceRecognition,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      onSubmitted: _handleUserMessage,
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(
                        hintText: isHi ? 'लिखें या माइक से बोलें...' : 'Type or speak a command...',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(Icons.send, color: GBColors.primary),
                    onPressed: _isProcessing ? null : () => _handleUserMessage(_textController.text),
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
