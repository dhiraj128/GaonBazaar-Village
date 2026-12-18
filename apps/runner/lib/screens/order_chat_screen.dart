import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_models/shared_models.dart';
import 'package:api_client/api_client.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/runner_theme.dart';

class OrderChatScreen extends StatefulWidget {
  final GBApiClient apiClient;
  final String orderId;
  final String currentRole; // 'customer' or 'runner'
  final String partnerName;
  final String? partnerPhone;
  final bool isVendorPartner;
  final bool isHindi;

  const OrderChatScreen({
    super.key,
    required this.apiClient,
    required this.orderId,
    required this.currentRole,
    required this.partnerName,
    this.partnerPhone,
    this.isVendorPartner = false,
    this.isHindi = false,
  });

  @override
  State<OrderChatScreen> createState() => _OrderChatScreenState();
}

class _OrderChatScreenState extends State<OrderChatScreen> {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  List<GBOrderMessage> _messages = [];
  bool _isLoading = true;
  bool _isSending = false;
  bool _isLocatingPin = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _fetchMessages();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) => _fetchMessages(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _fetchMessages({bool silent = false}) async {
    if (!silent) setState(() => _isLoading = true);
    final res = await widget.apiClient.getOrderMessages(widget.orderId);
    if (!mounted) return;
    if (res.isSuccess && res.data != null) {
      final newLen = res.data!.length;
      final oldLen = _messages.length;
      setState(() {
        _messages = res.data!;
        _isLoading = false;
      });
      if (newLen > oldLen) {
        _scrollToBottom();
      }
    } else {
      if (!silent) setState(() => _isLoading = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendText() async {
    final text = _msgController.text.trim();
    if (text.isEmpty || _isSending) return;

    _msgController.clear();
    setState(() => _isSending = true);

    final res = await widget.apiClient.sendOrderMessage(
      widget.orderId,
      messageType: 'TEXT',
      content: text,
    );

    if (!mounted) return;
    setState(() => _isSending = false);

    if (res.isSuccess && res.data != null) {
      setState(() => _messages.add(res.data!));
      _scrollToBottom();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? (widget.isHindi ? 'संदेश भेजा नहीं जा सका' : 'Failed to send message')),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  Future<void> _shareCurrentLocationPin() async {
    if (_isLocatingPin || _isSending) return;
    final isHi = widget.isHindi;
    setState(() => _isLocatingPin = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() => _isLocatingPin = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'लाइव लोकेशन साझा करने के लिए GPS अनुमति दें।' : 'Enable GPS permission to share live location.'),
            backgroundColor: GBColors.error,
          ),
        );
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 7)),
      );
      String placeTitle = isHi ? 'राइडर की लाइव लोकेशन' : 'Runner Live Location';
      try {
        final geo = await widget.apiClient.reverseGeocodeCoordinates(pos.latitude, pos.longitude);
        if (geo.isSuccess && geo.data != null) {
          final d = geo.data!;
          final parts = <String>[];
          for (final key in ['road', 'street', 'village', 'locality', 'district']) {
            final v = (d[key] ?? '').toString().trim();
            if (v.isNotEmpty && !parts.any((p) => p.toLowerCase() == v.toLowerCase())) {
              parts.add(v);
            }
            if (parts.length >= 2) break;
          }
          final label = parts.isNotEmpty
              ? parts.join(', ')
              : (d['display_name'] ?? '').toString().split(',').take(2).join(', ').trim();
          if (label.isNotEmpty) {
            placeTitle = label;
          }
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() => _isLocatingPin = false);

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isHi ? 'लाइव लोकेशन साझा करें' : 'Share Live Location'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                placeTitle,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 6),
              Text(
                widget.isVendorPartner
                    ? (isHi
                        ? 'यह लोकेशन कार्ड दुकानदार को चैट में दिखाई देगा।'
                        : 'This readable location card will be shared in chat with the store.')
                    : (isHi
                        ? 'यह लोकेशन कार्ड ग्राहक को चैट में दिखाई देगा।'
                        : 'This readable location card will be shared in chat with the customer.'),
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(isHi ? 'रद्द करें' : 'Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: RunnerPalette.royalBlue, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(isHi ? 'लोकेशन भेजें' : 'Share Location'),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) return;
      setState(() => _isSending = true);
      final res = await widget.apiClient.sendOrderMessage(
        widget.orderId,
        messageType: 'LIVE_LOCATION',
        content: placeTitle,
        latitude: pos.latitude,
        longitude: pos.longitude,
        locationTitle: placeTitle,
      );
      if (!mounted) return;
      setState(() => _isSending = false);
      if (res.isSuccess && res.data != null) {
        setState(() => _messages.add(res.data!));
        _scrollToBottom();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.errorMessage ?? (isHi ? 'लोकेशन भेजी नहीं जा सकी' : 'Could not share location')), backgroundColor: GBColors.error),
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLocatingPin = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isHi ? 'वर्तमान लोकेशन प्राप्त नहीं हो सकी।' : 'Unable to fetch current GPS location.'),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  Future<void> _openGoogleMapsCoordinates(double lat, double lng) async {
    final webUri = buildGoogleMapsPinUri(lat, lng);
    final geoUri = Uri.parse('geo:$lat,$lng?q=$lat,$lng');
    if (await canLaunchUrl(webUri)) {
      final opened = await launchUrl(webUri, mode: LaunchMode.externalApplication);
      if (opened) return;
    }
    if (await canLaunchUrl(geoUri)) {
      final opened = await launchUrl(geoUri, mode: LaunchMode.externalApplication);
      if (opened) return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.isHindi ? 'Google Maps खोला नहीं जा सका' : 'Could not open Google Maps')),
      );
    }
  }

  Future<void> _callPartner() async {
    final isHi = widget.isHindi;
    final phone = (widget.partnerPhone ?? '').trim();
    if (phone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.isVendorPartner
                  ? (isHi ? 'दुकानदार का मोबाइल नंबर उपलब्ध नहीं है' : 'Store contact number is unavailable')
                  : (isHi ? 'ग्राहक का मोबाइल नंबर उपलब्ध नहीं है' : 'Customer contact number is unavailable'),
            ),
          ),
        );
      }
      return;
    }
    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${isHi ? "कॉल हो रही है" : "Calling"} $phone...')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isHi = widget.isHindi;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: RunnerPalette.navyDeep,
        foregroundColor: Colors.white,
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.white.withValues(alpha: 0.16),
              child: const Icon(Icons.person, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.partnerName,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Colors.white),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    widget.isVendorPartner
                        ? (isHi ? 'दुकानदार • पिकअप सहायता' : 'Vendor • Store Pickup')
                        : (isHi ? 'ग्राहक • चैट सक्रिय' : 'Customer • Online'),
                    style: const TextStyle(fontSize: 11, color: Color(0xFF93C5FD), fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.phone_in_talk, color: Colors.white),
            tooltip: widget.isVendorPartner
                ? (isHi ? 'दुकानदार को कॉल करें' : 'Call Store')
                : (isHi ? 'ग्राहक को कॉल करें' : 'Call Customer'),
            onPressed: _callPartner,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _messages.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.chat_bubble_outline, size: 48, color: Colors.grey.shade400),
                              const SizedBox(height: 10),
                              Text(
                                isHi ? 'अभी कोई संदेश नहीं है' : 'No messages yet',
                                style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.grey),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.isVendorPartner
                                    ? (isHi
                                        ? 'यहाँ से दुकानदार से रास्ता पूछें या लाइव लोकेशन भेजें'
                                        : 'Coordinate pickup or share live location with the store')
                                    : (isHi
                                        ? 'यहाँ से ग्राहक से रास्ता पूछें या लाइव लोकेशन भेजें'
                                        : 'Ask directions or share live location with customer'),
                                style: const TextStyle(fontSize: 12, color: Colors.grey),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          itemCount: _messages.length,
                          itemBuilder: (ctx, idx) {
                            final m = _messages[idx];
                            final isMe = m.senderRole == widget.currentRole;
                            return _buildMessageBubble(m, isMe, isDark);
                          },
                        ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(8, 8, 10, 10),
              decoration: BoxDecoration(
                color: isDark ? RunnerPalette.darkCard : Colors.white,
                border: Border(top: BorderSide(color: isDark ? RunnerPalette.darkBorder : Colors.grey.shade200)),
              ),
              child: Row(
                children: [
                  IconButton(
                    key: const Key('btn_chat_share_location'),
                    tooltip: isHi ? 'लाइव लोकेशन भेजें' : 'Share Live Location',
                    onPressed: (_isLocatingPin || _isSending) ? null : _shareCurrentLocationPin,
                    icon: _isLocatingPin
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.location_on_rounded, color: RunnerPalette.royalBlue),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _msgController,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: widget.isVendorPartner
                            ? (isHi ? 'दुकानदार को संदेश लिखें...' : 'Message store...')
                            : (isHi ? 'ग्राहक को संदेश लिखें...' : 'Type reply to customer...'),
                        hintStyle: const TextStyle(fontSize: 13),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                        filled: true,
                        fillColor: isDark ? RunnerPalette.darkSurfaceAlt : Colors.grey.shade100,
                      ),
                      onSubmitted: (_) => _sendText(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: RunnerPalette.royalBlue,
                    child: IconButton(
                      icon: _isSending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Icon(Icons.send, color: Colors.white, size: 18),
                      onPressed: _isSending ? null : _sendText,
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

  Widget _buildMessageBubble(GBOrderMessage m, bool isMe, bool isDark) {
    final isHi = widget.isHindi;
    final normType = m.messageType.toUpperCase();
    if (normType == 'LOCATION_PIN' || normType == 'LIVE_LOCATION' || normType == 'LIVE_LOCATION_START') {
      return Align(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          constraints: const BoxConstraints(maxWidth: 290),
          decoration: BoxDecoration(
            color: isMe
                ? RunnerPalette.royalTint
                : (isDark ? RunnerPalette.darkCard : Colors.white),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: RunnerPalette.royalBlue.withValues(alpha: 0.45), width: 1.5),
            boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 1))],
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.location_on, color: RunnerPalette.royalBlue, size: 20),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        m.locationTitle ?? (isHi ? 'साझा किया गया स्थान' : 'Shared Location Pin'),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: isDark && !isMe ? Colors.white : RunnerPalette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (m.latitude != null && m.longitude != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 36,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RunnerPalette.royalBlue,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      icon: const Icon(Icons.navigation, size: 16),
                      label: Text(
                        isHi ? 'Google Maps में खोलें' : 'Open in Google Maps',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                      onPressed: () => _openGoogleMapsCoordinates(m.latitude!, m.longitude!),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: const BoxConstraints(maxWidth: 270),
        decoration: BoxDecoration(
          color: isMe
              ? RunnerPalette.royalBlue
              : (isDark ? RunnerPalette.darkCard : Colors.grey.shade200),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(isMe ? 14 : 2),
            bottomRight: Radius.circular(isMe ? 2 : 14),
          ),
        ),
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(
              m.content ?? '',
              style: TextStyle(
                color: isMe ? Colors.white : (isDark ? Colors.white : Colors.black87),
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '${m.senderName} • ${m.createdAt.hour.toString().padLeft(2, '0')}:${m.createdAt.minute.toString().padLeft(2, '0')}',
              style: TextStyle(
                color: isMe ? Colors.white70 : Colors.grey.shade600,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
