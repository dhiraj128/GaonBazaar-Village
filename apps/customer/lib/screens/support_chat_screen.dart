import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import '../state/app_state.dart';
import 'order_tracking_screen.dart';
import 'ticket_details_screen.dart';

class SupportChatScreen extends StatefulWidget {
  final String? initialOrderId;
  const SupportChatScreen({super.key, this.initialOrderId});

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<Map<String, dynamic>> _messages = [];
  bool _isTyping = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = AppStateProvider.of(context);
      final isHi = state.isHindi;
      if (_messages.isEmpty) {
        setState(() {
          _messages.add({
            'isUser': false,
            'text': isHi
                ? 'नमस्ते! अपना गाँव बाज़ार सहायता में आपका स्वागत है। आज मैं आपकी क्या मदद कर सकता हूँ?'
                : 'Hello! Welcome to Apna GaonBazaar Support. How can I help you today?',
            'actions': isHi
                ? ['मेरा ऑर्डर कहाँ है?', 'पैसे कट गए / पेमेंट फेल', 'ऑर्डर रद्द / रिफ़ंड', 'ओटीपी / लॉगिन समस्या']
                : ['Where is my order?', 'Payment deducted / failed', 'Cancel / Refund status', 'OTP / Login help'],
          });
        });
      }
      state.fetchOrders();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  List<Map<String, dynamic>> _historyPayload() {
    return _messages.skip(_messages.length > 8 ? _messages.length - 8 : 0).map((m) {
      return {
        'role': m['isUser'] == true ? 'user' : 'assistant',
        'text': m['text'] ?? '',
      };
    }).toList();
  }

  Future<void> _sendQuery(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _isTyping) return;
    _controller.clear();

    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;

    setState(() {
      _messages.add({'isUser': true, 'text': text});
      _isTyping = true;
    });
    _scrollToBottom();

    final res = await state.apiClient.querySupportAI(
      query: text,
      orderId: widget.initialOrderId,
      language: isHi ? 'hi' : 'en',
      latitude: state.hasConfirmedAddress ? state.selectedAddress.latitude : null,
      longitude: state.hasConfirmedAddress ? state.selectedAddress.longitude : null,
      history: _historyPayload(),
    );

    if (!mounted) return;
    if (res.isSuccess && res.data != null) {
      final data = res.data!;
      final reply = data['reply']?.toString().trim() ??
          (isHi ? 'मैं इस पर सहायता कर सकता हूँ।' : 'I am here to help.');
      final actions = (data['suggested_actions'] as List? ?? []).map((e) => e.toString()).toList();
      final ticketId = data['ticket_id']?.toString();
      final orderId = data['order_id']?.toString();

      setState(() {
        _isTyping = false;
        _messages.add({
          'isUser': false,
          'text': reply,
          'actions': actions,
          'ticket_id': ticketId,
          'order_id': orderId,
        });
      });
    } else {
      setState(() {
        _isTyping = false;
        _messages.add({
          'isUser': false,
          'text': res.errorMessage ??
              (isHi
                  ? 'अभी सहायता सर्वर से संपर्क नहीं हो पा रहा है। आप सहायता टिकट बना सकते हैं या contact@apnagaonbazaar.in पर लिख सकते हैं।'
                  : 'Unable to reach Support Chat right now. You can create a support ticket or email contact@apnagaonbazaar.in.'),
          'actions': isHi ? ['सहायता टिकट बनाएं'] : ['Create Support Ticket'],
        });
      });
    }
    _scrollToBottom();
  }

  void _handleSuggestedAction(String action) {
    final lower = action.toLowerCase();
    final state = AppStateProvider.of(context);
    if (lower.contains('my support tickets') || lower.contains('मेरे टिकट देखें') || lower.contains('view tickets')) {
      Navigator.of(context).pop({'open_my_tickets': true});
      return;
    }
    if (lower.contains('ticket') || lower.contains('टिकट') || lower.contains('समस्या') || lower.contains('report')) {
      Navigator.of(context).pop({'open_create_ticket': true});
      return;
    }
    if (lower.contains('track') || lower.contains('ऑर्डर ट्रैक') || lower.contains('my orders') || lower.contains('मेरे ऑर्डर')) {
      if (state.myOrders.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: state.myOrders.first)),
        );
        return;
      }
    }
    _sendQuery(action);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final isHi = state.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isHi ? 'सपोर्ट चैट' : 'Support Chat',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
            Text(
              isHi ? 'ऑर्डर, भुगतान, रिफ़ंड और खाता सहायता' : 'Orders, payments, refunds & account help',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight,
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.of(context).pop({'open_create_ticket': true}),
            icon: const Icon(Icons.confirmation_number_outlined, size: 18),
            label: Text(isHi ? 'टिकट बनाएं' : 'New Ticket', style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              itemCount: _messages.length + (_isTyping ? 1 : 0),
              itemBuilder: (context, idx) {
                if (_isTyping && idx == _messages.length) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: isDark ? GBColors.cardDark : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: GBColors.primary),
                          ),
                          const SizedBox(width: 8),
                          Text(isHi ? 'जांच की जा रही है...' : 'Checking your account details...', style: const TextStyle(fontSize: 12.5)),
                        ],
                      ),
                    ),
                  );
                }

                final msg = _messages[idx];
                final isUser = msg['isUser'] == true;
                final text = msg['text']?.toString() ?? '';
                final actions = (msg['actions'] as List? ?? []).map((e) => e.toString()).toList();
                final ticketId = msg['ticket_id']?.toString();

                return Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: isUser
                          ? GBColors.primary
                          : (isDark ? GBColors.cardDark : Colors.white),
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(16),
                        topRight: const Radius.circular(16),
                        bottomLeft: Radius.circular(isUser ? 16 : 4),
                        bottomRight: Radius.circular(isUser ? 4 : 16),
                      ),
                      border: isUser
                          ? null
                          : Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          text,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.4,
                            color: isUser ? Colors.white : (isDark ? Colors.white : GBColors.textPrimaryLight),
                          ),
                        ),
                        if (ticketId != null && ticketId.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => TicketDetailsScreen(ticketId: ticketId)),
                              );
                            },
                            icon: const Icon(Icons.confirmation_number_outlined, size: 16),
                            label: Text(isHi ? 'टिकट खोलें' : 'View Support Ticket'),
                          ),
                        ],
                        if (!isUser && actions.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: actions.map((a) {
                              return ActionChip(
                                label: Text(a, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                                onPressed: () => _handleSuggestedAction(a),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // Input Box
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            decoration: BoxDecoration(
              color: isDark ? GBColors.surfaceDark : Colors.white,
              border: Border(top: BorderSide(color: isDark ? GBColors.borderDark : GBColors.borderLight)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      onSubmitted: _sendQuery,
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(
                        hintText: isHi ? 'ऑर्डर, भुगतान या मदद के बारे में पूछें...' : 'Ask about an order, payment, refund, or OTP...',
                        hintStyle: const TextStyle(fontSize: 13),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    backgroundColor: GBColors.primary,
                    child: IconButton(
                      icon: const Icon(Icons.send_rounded, color: Colors.white, size: 19),
                      onPressed: () => _sendQuery(_controller.text),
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
