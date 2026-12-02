import 'dart:async';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../services/voice_service.dart';
import '../state/app_state.dart';
import 'support_chat_screen.dart';

class AiAssistantTab extends StatefulWidget {
  final void Function(int) onTabChange;
  const AiAssistantTab({super.key, required this.onTabChange});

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
  bool _voiceSubmittedForSession = false;
  String _liveTranscript = '';
  String _voiceErrorHint = '';
  String _selectedLocaleId = 'hi_IN';

  final List<Map<String, dynamic>> _messages = [];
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
            ? ['1 लीटर दूध और 2 पैकेट बिस्कुट जोड़ो', 'मुझे दो किलो चावल और एक लीटर तेल चाहिए', 'मेरा कार्ट दिखाओ']
            : ['Add one litre milk and two packets of biscuits', '2 kg potatoes and 1 kg onion', 'Show my cart'];
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      if (_isListening) {
        _stopPulse();
        VoiceService.instance.stopListening();
        if (mounted) setState(() => _isListening = false);
      }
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
    if (_isListening) {
      VoiceService.instance.cancelListening();
    }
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
    return _messages.skip(_messages.length > 6 ? _messages.length - 6 : 0).map((m) {
      return {
        'role': m['sender'] == 'user' ? 'user' : 'assistant',
        'text': m['text'] ?? '',
      };
    }).toList();
  }

  Future<bool> _confirmStoreReplaceIfNeeded(BuildContext context, String newStoreName, bool isHi) async {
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
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(isHi ? 'नहीं' : 'Keep Existing')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isHi ? 'कार्ट बदलें' : 'Replace Cart'),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _addSingleProductMap(Map<String, dynamic> p, int reqQty, bool isHi) async {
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
      final replace = await _confirmStoreReplaceIfNeeded(context, pStoreName, isHi);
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
      mrp: (p['mrp'] as num?)?.toDouble() ?? ((p['price'] as num?)?.toDouble() ?? 0.0),
      imageUrl: p['image_url']?.toString() ?? '',
      inStock: true,
      stockQuantity: stockQty,
    );
    final beforeQty = state.getItemQuantity(prod.id);
    final addTimes = reqQty.clamp(1, stockQty);
    for (int i = 0; i < addTimes; i++) {
      if (!state.addToCart(prod, pStoreName)) break;
    }
    final afterQty = state.getItemQuantity(prod.id);
    final actualAdded = afterQty - beforeQty;
    final verified = actualAdded > 0 && state.currentCartStoreId == pStoreId;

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
      _liveTranscript = '';
      _voiceErrorHint = '';
      _isProcessing = true;
    });
    _scrollToBottom();

    final cartSnapshot = state.cartItems
        .map((c) => {
              'product_id': c.product.id,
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
                  ? 'अभी शॉपिंग सहायक से संपर्क नहीं हो पा रहा है। कृपया नेटवर्क जांचकर पुनः प्रयास करें।'
                  : 'Unable to reach Smart Shopping Assistant right now. Please check your internet and try again.'),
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
    final candidates = (data['candidate_products'] as List? ?? []).cast<Map<String, dynamic>>();
    final suggestions = (data['follow_up_suggestions'] as List? ?? []).map((e) => e.toString()).toList();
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
        final pName = (isHi ? (p['name_hi'] ?? p['name_en']) : (p['name_en'] ?? 'Item')).toString();
        final pStoreId = (p['store_id'] ?? '').toString().trim();
        final stockQty = (p['stock_quantity'] as num?)?.toInt() ?? 0;
        final inStock = p['in_stock'] != false && stockQty > 0;

        if (pStoreId.isEmpty || !inStock) {
          skippedReasons.add(
            isHi ? '$pName अभी उपलब्ध नहीं है' : '$pName is currently out of stock',
          );
          continue;
        }

        final pStoreName = (p['store_name'] ?? 'Nearby Store').toString();
        if (state.hasCartStoreConflict(pStoreId) && state.cartItems.isNotEmpty) {
          final replace = await _confirmStoreReplaceIfNeeded(context, pStoreName, isHi);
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

        final reqQty = ((entry['quantity'] as num?)?.toInt() ?? 1).clamp(1, stockQty);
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
          inStock: true,
          stockQuantity: stockQty,
        );

        final int beforeQty = state.getItemQuantity(prod.id);
        for (int i = 0; i < reqQty; i++) {
          if (!state.addToCart(prod, pStoreName)) break;
        }
        final int afterQty = state.getItemQuantity(prod.id);
        final int actualAdded = afterQty - beforeQty;

        if (actualAdded > 0 && state.currentCartStoreId == pStoreId) {
          addedItemsSummary.add({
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
                ? '$pName कार्ट में नहीं जोड़ा जा सका (स्टॉक सीमा या स्टोर मेल नहीं)'
                : 'Could not add $pName (stock limit reached)',
          );
        }
      }

      if (addedItemsSummary.isNotEmpty) {
        cardType = 'added_items';
        final verifiedList = addedItemsSummary
            .map((a) => '${a['qty']} x ${a['name']} (${a['unit']})')
            .join(', ');
        displayMessage = isHi
            ? 'कार्ट में जोड़ा गया: $verifiedList'
            : 'Added to cart: $verifiedList';
        if (skippedReasons.isNotEmpty) {
          displayMessage = '$displayMessage\n${skippedReasons.join('. ')}';
        }
      } else {
        cardType = 'text';
        displayMessage = skippedReasons.isNotEmpty
            ? skippedReasons.join('. ')
            : (isHi
                ? 'कोई भी सामान कार्ट में नहीं जोड़ा जा सका। कृपया उपलब्ध सामान चुनें।'
                : 'No items were added to your cart. Please choose an available item.');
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
    } else if ((intent == 'NEEDS_CLARIFICATION' || intent == 'SEARCH') && candidates.isNotEmpty) {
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
  }

  Future<void> _toggleVoiceRecognition() async {
    if (_isListening) {
      await _stopVoiceRecognition();
      return;
    }

    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    _voiceSubmittedForSession = false;

    setState(() {
      _isListening = true;
      _liveTranscript = '';
      _voiceErrorHint = '';
    });
    _startPulse();

    final started = await VoiceService.instance.startListening(
      localeId: _selectedLocaleId,
      listenMode: stt.ListenMode.dictation,
      listenFor: const Duration(seconds: 25),
      pauseFor: const Duration(seconds: 3),
      onResult: (text, isFinal) {
        if (!mounted) return;
        final clean = text.trim();
        setState(() {
          if (clean.isNotEmpty) {
            _liveTranscript = clean;
            _textController.text = clean;
            _textController.selection = TextSelection.collapsed(offset: clean.length);
          }
        });
        if (isFinal) {
          _stopPulse();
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
          _stopPulse();
          setState(() => _isListening = false);
        }
      },
      onError: (err) {
        if (!mounted) return;
        _stopPulse();
        final lower = err.toLowerCase();
        final msg = (lower.contains('permission') || lower.contains('audio'))
            ? (isHi
                ? 'माइक्रोफ़ोन अनुमति अस्वीकृत है। फ़ोन सेटिंग्स में माइक अनुमति चालू करें या नीचे टाइप करें।'
                : 'Microphone permission denied. Please enable Microphone permission in Android Settings or type below.')
            : (isHi
                ? 'आवाज़ स्पष्ट नहीं मिली ($err)। कृपया दोबारा बोलें या नीचे लिखें।'
                : 'Voice recognition unavailable ($err). Tap mic to try again or type below.');
        setState(() {
          _isListening = false;
          _voiceErrorHint = msg;
        });
      },
    );

    if (!started && mounted) {
      _stopPulse();
      setState(() {
        _isListening = false;
        _voiceErrorHint = isHi
            ? 'इस डिवाइस पर स्पीच सेवा उपलब्ध नहीं है या माइक अनुमति बंद है।'
            : 'Speech recognition unavailable or microphone permission denied on this device.';
      });
    }
  }

  Future<void> _stopVoiceRecognition() async {
    _stopPulse();
    final captured = await VoiceService.instance.stopListening();
    if (!mounted) return;
    setState(() {
      _isListening = false;
    });
    final candidate = _textController.text.trim().isNotEmpty
        ? _textController.text.trim()
        : (_liveTranscript.trim().isNotEmpty ? _liveTranscript.trim() : captured);
    if (candidate.isNotEmpty && !_voiceSubmittedForSession) {
      _voiceSubmittedForSession = true;
      await _handleUserMessage(candidate);
    }
  }

  Widget _buildCenteredMicHero(bool isHi, bool isDark) {
    final String statusLabel;
    if (_isProcessing) {
      statusLabel = isHi ? 'उत्पाद खोजे जा रहे हैं...' : 'Finding items...';
    } else if (_isListening) {
      statusLabel = isHi ? 'सुन रहे हैं... अभी बोलिए (रोकने के लिए टैप करें)' : 'Listening... Speak now (Tap to Stop)';
    } else {
      statusLabel = isHi ? 'बोलने के लिए माइक टैप करें' : 'Tap to Speak';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        border: Border(
          bottom: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: GestureDetector(
              onTap: _isProcessing ? null : _toggleVoiceRecognition,
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  final scale = _isListening ? 1.0 + (_pulseController.value * 0.16) : 1.0;
                  final ringAlpha = _isListening ? (0.32 - (_pulseController.value * 0.16)) : 0.0;
                  return SizedBox(
                    width: 108,
                    height: 108,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_isListening)
                          Transform.scale(
                            scale: scale,
                            child: Container(
                              width: 96,
                              height: 96,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: GBColors.error.withValues(alpha: ringAlpha),
                              ),
                            ),
                          ),
                        Container(
                          width: 82,
                          height: 82,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _isListening ? GBColors.error : GBColors.primary,
                            boxShadow: [
                              BoxShadow(
                                color: (_isListening ? GBColors.error : GBColors.primary).withValues(alpha: 0.3),
                                blurRadius: 14,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            _isListening ? Icons.stop_rounded : Icons.mic_rounded,
                            color: Colors.white,
                            size: 40,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            statusLabel,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: _isListening ? GBColors.error : GBColors.primary,
            ),
          ),
          if (_liveTranscript.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
              ),
              child: Text(
                '"$_liveTranscript"',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ],
          if (_voiceErrorHint.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: GBColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _voiceErrorHint,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: Colors.orange.shade900, fontWeight: FontWeight.w600),
              ),
            ),
          ],
          const SizedBox(height: 12),
          // Product Search Input + Send Button immediately below Tap-to-Speak Microphone
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _textController,
                  onSubmitted: _handleUserMessage,
                  decoration: InputDecoration(
                    hintText: isHi
                        ? 'लिखें (जैसे "2 kilo chawal aur 1 litre tel")...'
                        : 'Type items (e.g. "1L milk and 2 biscuits")...',
                    hintStyle: const TextStyle(fontSize: 12.5),
                    prefixIcon: const Icon(Icons.search, size: 19),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CircleAvatar(
                backgroundColor: GBColors.primary,
                child: IconButton(
                  icon: const Icon(Icons.send_rounded, color: Colors.white, size: 19),
                  onPressed: () => _handleUserMessage(_textController.text),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAssistantBubble(Map<String, dynamic> msg, CustomerAppState state, bool isDark, bool isHi) {
    final type = msg['type']?.toString() ?? 'text';
    final addedList = (msg['added_items'] as List? ?? []).cast<Map<String, dynamic>>();
    final candidates = (msg['candidates'] as List? ?? []).cast<Map<String, dynamic>>();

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
        border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            msg['text']?.toString() ?? '',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.38),
          ),
          if (type == 'added_items' && addedList.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: GBColors.primary.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final added in addedList)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle, color: GBColors.primary, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${added['name']} (${added['qty']} x ${added['unit']}) • ₹${added['price']}',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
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
                      child: Text(isHi ? 'कार्ट खोलें' : 'Go to Cart', style: const TextStyle(fontSize: 12)),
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
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.surfaceDark : GBColors.surfaceLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? (c['name_hi'] ?? c['name_en']).toString() : (c['name_en'] ?? '').toString(),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                          ),
                          Text(
                            '${c['unit'] ?? ''} • ₹${c['price'] ?? 0}${c['store_name'] != null ? ' • ${c['store_name']}' : ''}',
                            style: const TextStyle(fontSize: 11, color: GBColors.textSecondaryLight),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => _addSingleProductMap(c, 1, isHi),
                      child: Text(isHi ? '+ जोड़ें' : '+ Add'),
                    ),
                  ],
                ),
              ),
          ],
          if (type == 'cart_summary') ...[
            const SizedBox(height: 10),
            if (state.cartItems.isEmpty)
              Text(isHi ? 'कार्ट अभी खाली है।' : 'Cart is currently empty.', style: const TextStyle(fontSize: 12))
            else ...[
              ...state.cartItems.map(
                (it) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text('${it.quantity}x ${isHi ? it.product.nameHi : it.product.nameEn}', style: const TextStyle(fontSize: 12.5))),
                      Text('₹${(it.product.price * it.quantity).toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                    ],
                  ),
                ),
              ),
              const Divider(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(isHi ? 'कुल राशि:' : 'Cart Total:', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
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
          if (type == 'redirect_support') ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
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
      appBar: AppBar(
        title: Text(loc.tr('ai_assistant_title'), style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          if (state.cartCount > 0)
            TextButton.icon(
              onPressed: () => widget.onTabChange(2),
              icon: const Icon(Icons.shopping_cart_outlined, size: 17),
              label: Text(
                '${state.cartCount} • ₹${state.cartSubtotal.toStringAsFixed(0)}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
              ),
            ),
          PopupMenuButton<String>(
            initialValue: _selectedLocaleId,
            icon: const Icon(Icons.translate),
            tooltip: isHi ? 'आवाज़ भाषा चुनें' : 'Voice Language',
            onSelected: (val) => setState(() => _selectedLocaleId = val),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'hi_IN', child: Text('हिंदी / Hinglish (hi-IN)')),
              PopupMenuItem(value: 'en_IN', child: Text('English / Hinglish (en-IN)')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Upper-Central Voice Microphone Hero + Product Search Input & Send immediately below
          _buildCenteredMicHero(isHi, isDark),

          // Quick Shopping Suggestions
          if (_followUpChips.isNotEmpty)
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              color: isDark ? GBColors.surfaceDark : Colors.white,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _followUpChips.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) => ActionChip(
                  label: Text(_followUpChips[i], style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  onPressed: () => _handleUserMessage(_followUpChips[i]),
                ),
              ),
            ),

          // Conversation & Verified Results Area
          Expanded(
            child: _messages.isEmpty && !_isProcessing
                ? SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: GBColors.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: GBColors.primary.withValues(alpha: 0.22)),
                          ),
                          child: Column(
                            children: [
                              const Icon(Icons.shopping_bag_outlined, color: GBColors.primary, size: 28),
                              const SizedBox(height: 8),
                              Text(
                                isHi
                                    ? 'बोलकर या लिखकर किराना सामान कार्ट में जोड़ें'
                                    : 'Speak or Type to Add Items to Cart',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isHi
                                    ? 'उदाहरण: "1 लीटर दूध और 2 पैकेट बिस्कुट जोड़ो" या "2 किलो आटा"'
                                    : 'Try: "Add 1 litre milk and 2 biscuits" or "5 kg atta"',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length + (_isProcessing ? 1 : 0),
                    itemBuilder: (_, idx) {
                      if (_isProcessing && idx == _messages.length) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: isDark ? GBColors.cardDark : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                              const SizedBox(width: 10),
                              Text(isHi ? 'सामान खोजा जा रहा है...' : 'Searching stores & updating cart...'),
                            ],
                          ),
                        );
                      }

                      final msg = _messages[idx];
                      final isUser = msg['sender'] == 'user';
                      if (!isUser) {
                        return _buildAssistantBubble(msg, state, isDark, isHi);
                      }

                      return Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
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
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13.5),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
