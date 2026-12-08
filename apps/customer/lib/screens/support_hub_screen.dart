import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';
import 'order_tracking_screen.dart';
import 'support_chat_screen.dart';
import 'ticket_details_screen.dart';

class SupportHubScreen extends StatefulWidget {
  const SupportHubScreen({super.key});

  @override
  State<SupportHubScreen> createState() => _SupportHubScreenState();
}

class _SupportHubScreenState extends State<SupportHubScreen> {
  List<Map<String, dynamic>> _myTickets = [];
  List<Map<String, dynamic>> _refundRecords = [];
  bool _isLoadingTickets = false;
  bool _isLoadingRefunds = false;
  String _selectedSection = 'WHERE_IS_ORDER'; // WHERE_IS_ORDER, REPORT_ISSUE, MY_TICKETS, REFUNDS, CONTACT

  String _shortRef(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    return s.length > 8 ? s.substring(0, 8) : s;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = AppStateProvider.of(context);
      if (state.authToken != null) {
        state.fetchOrders();
      }
      _loadTickets();
      _loadRefunds();
    });
  }

  Future<void> _loadTickets() async {
    setState(() => _isLoadingTickets = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.getCustomerTickets();
    if (res.isSuccess && res.data != null) {
      _myTickets = res.data!;
    }
    if (mounted) setState(() => _isLoadingTickets = false);
  }

  Future<void> _loadRefunds() async {
    setState(() => _isLoadingRefunds = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.getRefundStatus();
    if (res.isSuccess && res.data != null) {
      _refundRecords = res.data!;
    }
    if (mounted) setState(() => _isLoadingRefunds = false);
  }

  void _openCreateTicketDialog({String? preselectedOrderId}) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = AppStateProvider.of(context);
    final isHi = loc.isHindi;

    final categories = [
      {'id': 'DELAYED_DELIVERY', 'title': isHi ? 'डिलीवरी में देरी' : 'Delayed Delivery'},
      {'id': 'MISSING_ITEM', 'title': isHi ? 'सामान कम मिला' : 'Missing Item'},
      {'id': 'DAMAGED_ITEM', 'title': isHi ? 'सामान खराब या टूटा' : 'Damaged Item'},
      {'id': 'WRONG_ITEM', 'title': isHi ? 'गलत सामान मिला' : 'Wrong Product'},
      {'id': 'REFUND_REQUEST', 'title': isHi ? 'रिफ़ंड पूछताछ' : 'Refund Inquiry'},
      {'id': 'GENERAL_HELP', 'title': isHi ? 'अन्य सहायता' : 'General Assistance'},
    ];

    String selectedCategory = categories[0]['id']!;
    String? selectedOrderId = preselectedOrderId ?? (state.orders.isNotEmpty ? state.orders.first.id : null);
    final subjectCtrl = TextEditingController(text: categories[0]['title']);
    final messageCtrl = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              backgroundColor: isDark ? GBColors.surfaceDark : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Text(
                isHi ? 'समस्या दर्ज करें' : 'Report an Issue',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Order selection
                    if (state.orders.isNotEmpty) ...[
                      Text(isHi ? 'संबंधित ऑर्डर' : 'Related Order', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        value: selectedOrderId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        items: [
                          DropdownMenuItem<String>(
                            value: null,
                            child: Text(isHi ? 'कोई ऑर्डर नहीं (आम सवाल)' : 'No specific order', style: const TextStyle(fontSize: 12)),
                          ),
                          ...state.orders.map((o) => DropdownMenuItem(
                                value: o.id,
                                child: Text('Order #${o.id.substring(0, o.id.length > 8 ? 8 : o.id.length)} (₹${o.totalAmount.toStringAsFixed(0)})', style: const TextStyle(fontSize: 12)),
                              )),
                        ],
                        onChanged: (val) => setDialogState(() => selectedOrderId = val),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Category selection
                    Text(isHi ? 'समस्या का प्रकार' : 'Issue Category', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      value: selectedCategory,
                      isExpanded: true,
                      decoration: InputDecoration(
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      items: categories
                          .map((c) => DropdownMenuItem(
                                value: c['id']!,
                                child: Text(c['title']!, style: const TextStyle(fontSize: 12)),
                              ))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            selectedCategory = val;
                            final matched = categories.firstWhere((c) => c['id'] == val);
                            subjectCtrl.text = matched['title']!;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),

                    // Detailed message
                    Text(isHi ? 'पूरी बात लिखें' : 'Description', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: messageCtrl,
                      maxLines: 3,
                      decoration: InputDecoration(
                        hintText: isHi ? 'अपनी समस्या के बारे में थोड़ा लिखें...' : 'Describe what happened in detail...',
                        hintStyle: const TextStyle(fontSize: 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.all(10),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.of(ctx).pop(),
                  child: Text(isHi ? 'रद्द करें' : 'Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final msg = messageCtrl.text.trim();
                          if (msg.isEmpty) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  isHi ? 'कृपया अपनी समस्या के बारे में लिखें।' : 'Please enter details of your issue.',
                                ),
                                backgroundColor: GBColors.warning,
                              ),
                            );
                            return;
                          }

                          setDialogState(() => isSubmitting = true);
                          final res = await state.apiClient.createSupportTicket(
                            orderId: selectedOrderId,
                            category: selectedCategory,
                            subject: subjectCtrl.text.trim(),
                            message: msg,
                          );
                          setDialogState(() => isSubmitting = false);

                          if (res.isSuccess && mounted) {
                            Navigator.of(ctx).pop();
                            final shortTicketId = _shortRef(res.data?['id']);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  isHi
                                      ? 'सहायता टिकट #$shortTicketId सफलतापूर्वक दर्ज हुआ।'
                                      : 'Support ticket #$shortTicketId created successfully.',
                                ),
                                backgroundColor: GBColors.success,
                              ),
                            );
                            _loadTickets();
                          } else if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(res.errorMessage ?? (isHi ? 'टिकट दर्ज नहीं हो सका।' : 'Failed to create ticket.')),
                                backgroundColor: GBColors.error,
                              ),
                            );
                          }
                        },
                  child: isSubmitting
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : Text(isHi ? 'टिकट भेजें' : 'Submit Ticket'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isHi = loc.isHindi;
    final state = AppStateProvider.of(context);

    // Get active order if any
    final activeOrders = state.orders.where((o) => o.status != 'DELIVERED' && o.status != 'CANCELLED').toList();
    final latestActive = activeOrders.isNotEmpty ? activeOrders.first : null;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: isHi ? 'पीछे जाएं' : 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          isHi ? 'सहायता केंद्र' : 'Customer Support Hub',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: isHi ? 'ताज़ा करें' : 'Refresh',
            onPressed: () {
              _loadTickets();
              _loadRefunds();
            },
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            // Quick Navigation Filter Pills
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildNavPill(
                    id: 'WHERE_IS_ORDER',
                    icon: Icons.local_shipping_outlined,
                    label: isHi ? 'ऑर्डर ट्रैकिंग' : 'Track Order',
                  ),
                  const SizedBox(width: 8),
                  _buildNavPill(
                    id: 'REPORT_ISSUE',
                    icon: Icons.report_problem_outlined,
                    label: isHi ? 'समस्या दर्ज करें' : 'Report Issue',
                  ),
                  const SizedBox(width: 8),
                  _buildNavPill(
                    id: 'MY_TICKETS',
                    icon: Icons.confirmation_number_outlined,
                    label: isHi ? 'मेरे टिकट (${_myTickets.length})' : 'My Tickets (${_myTickets.length})',
                  ),
                  const SizedBox(width: 8),
                  _buildNavPill(
                    id: 'REFUNDS',
                    icon: Icons.currency_rupee_outlined,
                    label: isHi ? 'रिफ़ंड का हाल' : 'Refund Status',
                  ),
                  const SizedBox(width: 8),
                  _buildNavPill(
                    id: 'CONTACT',
                    icon: Icons.headset_mic_outlined,
                    label: isHi ? 'सीधा संपर्क' : 'Contact Us',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 1. Where Is My Order Active Banner
            if (latestActive != null) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: GBColors.primary.withAlpha(15),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: GBColors.primary.withAlpha(40)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.delivery_dining, color: GBColors.primary, size: 24),
                        const SizedBox(width: 8),
                        Text(
                          isHi ? 'चल रहे ऑर्डर का हाल' : 'Active Order Progress',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: GBColors.primary),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: GBColors.primary, borderRadius: BorderRadius.circular(6)),
                          child: Text(
                            latestActive.status,
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${isHi ? "ऑर्डर" : "Order"} #${latestActive.id.substring(0, latestActive.id.length > 8 ? 8 : latestActive.id.length)} • ₹${latestActive.totalAmount.toStringAsFixed(0)} • ${latestActive.items.length} ${isHi ? "सामान" : "items"}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    if (latestActive.deliveryOtp.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${isHi ? "डिलीवरी पिन: " : "Delivery PIN: "}${latestActive.deliveryOtp}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: GBColors.primary),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: GBColors.primary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: const Icon(Icons.navigation, size: 16),
                            label: Text(isHi ? 'लाइव ट्रैकिंग देखें' : 'Track Live', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => OrderTrackingScreen(order: latestActive)),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: GBColors.primary),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: () => _openCreateTicketDialog(preselectedOrderId: latestActive.id),
                          child: Text(isHi ? 'शिकायत करें' : 'Complain', style: const TextStyle(fontSize: 12, color: GBColors.primary)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // 2. Action Hub: Dedicated Full Support Chat Launcher
            InkWell(
              key: const Key('tile_help_contact_support_chat'),
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                final res = await Navigator.of(context).push<Map<String, dynamic>>(
                  MaterialPageRoute(builder: (_) => const SupportChatScreen()),
                );
                if (!mounted) return;
                if (res?['open_create_ticket'] == true) {
                  _openCreateTicketDialog();
                } else {
                  _loadTickets();
                }
              },
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: GBColors.primary.withValues(alpha: 0.4), width: 1.4),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: GBColors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.support_agent_rounded, color: GBColors.primary, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isHi ? 'मदद चैट पर बात करें' : 'Contact Support Chat',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isHi
                                ? 'ऑर्डर कहां है, पेमेंट, रिफ़ंड, लॉगिन या शिकायत के लिए चैट करें'
                                : 'Chat about order status, failed payments, refunds, OTP/login, or escalate to a ticket',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward_ios, size: 16, color: GBColors.primary),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),

            // Report Issue Action Button
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: GBColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.add_comment_outlined, size: 20),
                label: Text(
                  isHi ? 'नई शिकायत / समस्या दर्ज करें' : 'Report an Issue / New Ticket',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                onPressed: () => _openCreateTicketDialog(),
              ),
            ),

            const SizedBox(height: 20),

            // 3. My Support Tickets Section
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isHi ? 'मेरे सहायता टिकट' : 'My Support Tickets',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
                TextButton(
                  onPressed: _loadTickets,
                  child: Text(isHi ? 'रिफ्रेश' : 'Refresh', style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (_isLoadingTickets)
              const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
            else if (_myTickets.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                ),
                child: Center(
                  child: Column(
                    children: [
                      const Icon(Icons.check_circle_outline, size: 36, color: Colors.grey),
                      const SizedBox(height: 6),
                      Text(
                        isHi ? 'कोई खुला टिकट नहीं है।' : 'No active support tickets.',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isHi ? 'यदि किसी ऑर्डर में समस्या हो तो ऊपर बटन से टिकट बनाएं।' : 'Use Report an Issue above if you need help with any order.',
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              )
            else
              ...List.generate(_myTickets.length, (i) {
                final t = _myTickets[i];
                final status = (t['status'] as String? ?? 'OPEN').toUpperCase();
                final replyCount = (t['reply_count'] as num?)?.toInt() ?? 1;

                return InkWell(
                  onTap: () {
                    final ticketId = t['id']?.toString() ?? '';
                    if (ticketId.isNotEmpty) {
                      Navigator.of(context)
                          .push(
                            MaterialPageRoute(
                              builder: (_) => TicketDetailsScreen(ticketId: ticketId),
                            ),
                          )
                          .then((_) => _loadTickets());
                    }
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: status == 'OPEN'
                                ? Colors.orange.withAlpha(25)
                                : (status == 'RESOLVED' ? GBColors.success.withAlpha(25) : Colors.grey.withAlpha(25)),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            status,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: status == 'OPEN'
                                  ? Colors.orange
                                  : (status == 'RESOLVED' ? GBColors.success : Colors.grey),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t['subject'] as String? ?? 'Support Ticket', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              const SizedBox(height: 2),
                              Text(
                                t['message'] as String? ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: Colors.grey),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.grey.withAlpha(25),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.chat_bubble_outline, size: 11, color: Colors.grey),
                                  const SizedBox(width: 3),
                                  Text('$replyCount', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                ],
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Icon(Icons.arrow_forward_ios, size: 12, color: Colors.grey),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),

            const SizedBox(height: 20),

            // 4. Refund & Replacement Status Section
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    isHi ? 'रिफ़ंड और सामान बदलने का हाल' : 'Refund & Replacement Records',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _loadRefunds,
                  child: Text(isHi ? 'रिफ्रेश' : 'Refresh', style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (_isLoadingRefunds)
              const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
            else if (_refundRecords.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                ),
                child: Center(
                  child: Text(
                    isHi ? 'कोई अटका हुआ रिफ़ंड या शिकायत वाला ऑर्डर नहीं है।' : 'No pending refunds or disputed orders.',
                    style: TextStyle(fontSize: 12, color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight),
                  ),
                ),
              )
            else
              ..._refundRecords.map((r) {
                final methodLabel = (r['refund_method_label'] ?? r['refund_method'] ?? '').toString().trim();
                final refId = (r['gateway_refund_id'] ?? r['transaction_id'] ?? r['id'] ?? '').toString().trim();
                final timeline = (r['expected_timeline'] ?? '').toString().trim();
                final st = (r['status'] ?? 'PROCESSED').toString().toUpperCase();
                final statusColor = st == 'FAILED'
                    ? GBColors.error
                    : (st == 'PROCESSED' ? GBColors.success : Colors.orange.shade800);
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isDark ? GBColors.cardDark : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Order #${_shortRef(r['order_id'])}',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                            ),
                          ),
                          Text(
                            '₹${r['refund_amount']}',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: GBColors.primary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              r['reason']?.toString() ?? (isHi ? 'ऑर्डर रिफंड' : 'Order refund'),
                              style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              st,
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: statusColor),
                            ),
                          ),
                        ],
                      ),
                      if (methodLabel.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          '${loc.tr('refund_source_label')}: $methodLabel',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                      if (refId.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          '${loc.tr('refund_ref_label')}: $refId',
                          style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Colors.grey),
                        ),
                      ],
                      if (timeline.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          '${loc.tr('refund_timeline_label')}: $timeline',
                          style: TextStyle(fontSize: 11, color: Colors.blue.shade700, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ],
                  ),
                );
              }),

            const SizedBox(height: 20),

            // 5. Verified Customer Support Desk
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.support_agent_outlined, color: GBColors.primary, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isHi ? 'अपना गाँव बाज़ार कस्टमर मदद' : 'Apna GaonBazaar Customer Support',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isHi
                        ? 'ईमेल: contact@apnagaonbazaar.in'
                        : 'Email: contact@apnagaonbazaar.in',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GBColors.primary),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.blue.withAlpha(15),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blue.withAlpha(40)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, size: 16, color: Colors.blue),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isHi
                                ? 'ऑर्डर, पेमेंट या डिलीवरी में मदद के लिए ऊपर "नई शिकायत दर्ज करें" बटन दबाएं या contact@apnagaonbazaar.in पर ईमेल करें।'
                                : 'For order, payment, or delivery assistance, submit a ticket above or email contact@apnagaonbazaar.in.',
                            style: const TextStyle(fontSize: 11, color: Colors.blue),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildNavPill({
    required String id,
    required IconData icon,
    required String label,
  }) {
    final isSelected = _selectedSection == id;
    return InkWell(
      onTap: () {
        setState(() => _selectedSection = id);
        if (id == 'REPORT_ISSUE') {
          _openCreateTicketDialog();
        } else if (id == 'MY_TICKETS') {
          _loadTickets();
        } else if (id == 'REFUNDS') {
          _loadRefunds();
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? GBColors.primary : (Theme.of(context).brightness == Brightness.dark ? GBColors.cardDark : Colors.white),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isSelected ? GBColors.primary : Colors.grey.withAlpha(60)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: isSelected ? Colors.white : GBColors.primary),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: isSelected ? Colors.white : (Theme.of(context).brightness == Brightness.dark ? Colors.white : Colors.black87),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
