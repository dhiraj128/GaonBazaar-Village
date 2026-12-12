import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:api_client/api_client.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/customer_catalog_helpers.dart';

class OrderChatScreen extends StatefulWidget {
  final GBApiClient apiClient;
  final String orderId;
  final String currentRole; // 'customer' or 'runner'
  final String partnerName;
  final String? partnerPhone;
  final bool allowLocationSharing;
  final bool isOrderActive;

  const OrderChatScreen({
    super.key,
    required this.apiClient,
    required this.orderId,
    required this.currentRole,
    required this.partnerName,
    this.partnerPhone,
    this.allowLocationSharing = true,
    this.isOrderActive = true,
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
  bool _isSharingLiveLocation = false;
  bool _isDetectingLocation = false;
  double? _previewLat;
  double? _previewLng;
  String? _previewPlaceName;
  String _activeSharePlaceName = 'Delivery Location';
  Timer? _pollTimer;
  Timer? _liveLocationTimer;
  Timer? _liveSessionExpiryTimer;

  @override
  void initState() {
    super.initState();
    _fetchMessages();
    // Poll for new messages every 4 seconds while screen is open
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) => _fetchMessages(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _liveLocationTimer?.cancel();
    _liveSessionExpiryTimer?.cancel();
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
      final isHi = GBLocalizations.of(context).isHindi;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.errorMessage ?? (isHi ? 'संदेश भेजने में त्रुटि हुई।' : 'Failed to send message'),
          ),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  static bool _looksLikeRawCoords(String value) {
    return RegExp(r'^\s*-?\d+(?:\.\d+)?\s*,\s*-?\d+(?:\.\d+)?\s*$').hasMatch(value);
  }

  String _formatReadablePlaceName(Map<String, dynamic>? geo, bool isHi) {
    if (geo != null) {
      final landmark = (geo['landmark'] ?? geo['road'] ?? geo['neighbourhood'] ?? '').toString().trim();
      final village = (geo['village'] ?? geo['tola'] ?? geo['suburb'] ?? '').toString().trim();
      final block = (geo['block'] ?? geo['city'] ?? geo['district'] ?? '').toString().trim();
      if (landmark.isNotEmpty && !_looksLikeRawCoords(landmark)) {
        return landmark.toLowerCase().startsWith('near ') ? landmark : 'Near $landmark';
      }
      final parts = [village, block].where((s) => s.isNotEmpty && !_looksLikeRawCoords(s)).toList();
      if (parts.isNotEmpty) {
        return parts.join(', ');
      }
      final formatted = (geo['formatted_address'] ?? geo['display_name'] ?? '').toString().trim();
      if (formatted.isNotEmpty && !_looksLikeRawCoords(formatted)) {
        return formatted.split(',').take(2).map((s) => s.trim()).where((s) => s.isNotEmpty).join(', ');
      }
    }
    return isHi ? 'वर्तमान डिलीवरी स्थान' : 'Near Delivery Area';
  }

  String _cleanDisplayPlaceTitle(String? rawTitle, String? content, bool isHi) {
    const genericPlaceholders = {
      'live customer location',
      'gps location pin',
      'customer live location update',
    };
    final t = (rawTitle ?? '').trim();
    if (t.isNotEmpty && !genericPlaceholders.contains(t.toLowerCase()) && !_looksLikeRawCoords(t)) {
      return t;
    }
    final c = (content ?? '').trim();
    if (c.isNotEmpty && !genericPlaceholders.contains(c.toLowerCase()) && !_looksLikeRawCoords(c)) {
      return c;
    }
    return isHi ? 'वर्तमान डिलीवरी स्थान' : 'Shared Delivery Location';
  }

  Future<void> _toggleLiveLocation() async {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    if (_isSharingLiveLocation) {
      _liveLocationTimer?.cancel();
      _liveSessionExpiryTimer?.cancel();
      setState(() {
        _isSharingLiveLocation = false;
        _previewLat = null;
        _previewLng = null;
        _previewPlaceName = null;
      });
      await widget.apiClient.sendOrderMessage(
        widget.orderId,
        messageType: 'LIVE_LOCATION_STOP',
        content: isHi ? 'लाइव लोकेशन साझा करना बंद किया गया' : 'Live location sharing stopped',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isHi ? 'लाइव लोकेशन बंद कर दी गई' : 'Live location sharing stopped')),
      );
      return;
    }

    if (!widget.isOrderActive || !widget.allowLocationSharing) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            !widget.isOrderActive
                ? (isHi ? 'डिलीवरी पूर्ण होने के बाद लाइव लोकेशन शेयर नहीं की जा सकती।' : 'Live location sharing is unavailable for completed orders.')
                : (isHi ? 'डिलीवरी पार्टनर असाइन होने के बाद ही लाइव लोकेशन शेयर कर सकते हैं।' : 'Live location sharing is available once a runner is assigned.'),
          ),
        ),
      );
      return;
    }

    if (_isDetectingLocation) return;
    setState(() => _isDetectingLocation = true);

    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() => _isDetectingLocation = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'लाइव लोकेशन शेयर करने के लिए लोकेशन अनुमति आवश्यक है।' : 'Location permission is required to share live location.'),
            backgroundColor: GBColors.warning,
          ),
        );
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 6),
      );
      String resolvedPlace = isHi ? 'वर्तमान डिलीवरी स्थान' : 'Near Delivery Area';
      try {
        final geoRes = await widget.apiClient.reverseGeocodeCoordinates(
          pos.latitude,
          pos.longitude,
        );
        if (geoRes.isSuccess && geoRes.data != null) {
          resolvedPlace = _formatReadablePlaceName(geoRes.data, isHi);
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _isDetectingLocation = false;
        _previewLat = pos.latitude;
        _previewLng = pos.longitude;
        _previewPlaceName = resolvedPlace;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isDetectingLocation = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'लोकेशन प्राप्त करने में असमर्थ। कृपया GPS जांचें।' : 'Unable to access GPS location.'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    }
  }

  Future<void> _confirmAndSendPreviewLocation() async {
    final lat = _previewLat;
    final lng = _previewLng;
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    if (lat == null || lng == null) return;

    final placeName = (_previewPlaceName ?? '').trim().isNotEmpty
        ? _previewPlaceName!.trim()
        : (isHi ? 'वर्तमान डिलीवरी स्थान' : 'Near Delivery Area');

    setState(() {
      _activeSharePlaceName = placeName;
      _previewLat = null;
      _previewLng = null;
      _previewPlaceName = null;
      _isSharingLiveLocation = true;
    });

    await widget.apiClient.sendOrderMessage(
      widget.orderId,
      messageType: 'LIVE_LOCATION',
      content: placeName,
      latitude: lat,
      longitude: lng,
      locationTitle: placeName,
    );
    _fetchMessages(silent: true);

    _liveLocationTimer?.cancel();
    _liveLocationTimer = Timer.periodic(const Duration(seconds: 15), (_) => _sendLiveLocationUpdate());
    _liveSessionExpiryTimer?.cancel();
    _liveSessionExpiryTimer = Timer(const Duration(minutes: 15), () {
      if (mounted && _isSharingLiveLocation) {
        _toggleLiveLocation();
      }
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(loc.tr('live_location_active')),
        backgroundColor: GBColors.success,
      ),
    );
  }

  Future<void> _sendLiveLocationUpdate() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 5),
      );
      final res = await widget.apiClient.sendOrderMessage(
        widget.orderId,
        messageType: 'LIVE_LOCATION',
        content: _activeSharePlaceName,
        latitude: pos.latitude,
        longitude: pos.longitude,
        locationTitle: _activeSharePlaceName,
      );
      if (!res.isSuccess && (res.statusCode == 400 || res.statusCode == 403)) {
        _liveLocationTimer?.cancel();
        _liveSessionExpiryTimer?.cancel();
        if (mounted) setState(() => _isSharingLiveLocation = false);
        return;
      }
      _fetchMessages(silent: true);
    } catch (_) {}
  }

  Future<void> _openGoogleMapsDirections(double lat, double lng) async {
    final uri = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        final isHi = GBLocalizations.of(context).isHindi;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isHi ? 'Google Maps नहीं खुल सका।' : 'Could not open Google Maps'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: GBColors.primary.withAlpha(40),
              child: Icon(
                widget.currentRole == 'customer' ? Icons.two_wheeler : Icons.person,
                color: GBColors.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.partnerName,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    widget.currentRole == 'customer'
                        ? (isHi ? 'डिलीवरी पार्टनर चैट' : 'Delivery Partner Chat')
                        : (isHi ? 'ग्राहक चैट' : 'Customer Chat'),
                    style: const TextStyle(fontSize: 11, color: GBColors.success, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Live Location Active Warning Banner
            if (_isSharingLiveLocation)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                color: GBColors.success.withAlpha(25),
                child: Row(
                  children: [
                    const Icon(Icons.share_location, color: GBColors.success, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        isHi ? 'आपकी लाइव लोकेशन साझा की जा रही है' : 'Live location is currently being shared',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GBColors.success),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: GBColors.error,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                      onPressed: _toggleLiveLocation,
                      child: Text(
                        isHi ? 'बंद करें' : 'Stop Sharing',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),

            // Message List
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
                                isHi ? 'बातचीत शुरू करें' : 'Start conversation',
                                style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.grey),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isHi
                                    ? 'पते या लैंडमार्क के बारे में संदेश भेजें'
                                    : 'Send delivery instructions or share live location when runner is assigned',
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
                            return _buildMessageBubble(m, isMe, isDark, isHi);
                          },
                        ),
            ),

            // Preview & confirm detected location card (matching "02 Review your location")
            if (_previewLat != null && _previewLng != null)
              Container(
                key: const Key('chat_location_preview_card'),
                margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : CustomerPalette.homeChipSurface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isDark ? GBColors.borderDark : CustomerPalette.homeChipBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isHi ? 'लाइव लोकेशन साझा करें' : 'Share live location',
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() {
                            _previewLat = null;
                            _previewLng = null;
                            _previewPlaceName = null;
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _MiniMapPinGraphic(isDark: isDark, height: 84),
                    const SizedBox(height: 10),
                    Text(
                      _previewPlaceName ?? (isHi ? 'वर्तमान डिलीवरी स्थान' : 'Near Delivery Area'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isHi ? '15 मिनट के लिए साझा की जाएगी' : 'Sharing for 15 min',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? GBColors.textSecondaryDark : CustomerPalette.mutedText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      key: const Key('btn_confirm_share_live_location'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: CustomerPalette.primaryGreen,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(42),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _confirmAndSendPreviewLocation,
                      child: Text(
                        isHi ? 'लाइव लोकेशन साझा करें' : 'Share live location',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                    ),
                  ],
                ),
              ),

            // Bottom composer with Location Pin OUTSIDE the message field on the left
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                border: Border(top: BorderSide(color: isDark ? GBColors.borderDark : Colors.grey.shade200)),
              ),
              child: Row(
                children: [
                  if (widget.isOrderActive && widget.allowLocationSharing) ...[
                    Material(
                      color: _isSharingLiveLocation
                          ? GBColors.error.withValues(alpha: 0.14)
                          : CustomerPalette.homeChipSurface,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        key: const Key('btn_chat_location_pin'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: _toggleLiveLocation,
                        child: Container(
                          width: 42,
                          height: 42,
                          alignment: Alignment.center,
                          child: _isDetectingLocation
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: CustomerPalette.primaryGreen,
                                  ),
                                )
                              : Icon(
                                  _isSharingLiveLocation ? Icons.stop_circle_outlined : Icons.location_on,
                                  color: _isSharingLiveLocation
                                      ? GBColors.error
                                      : CustomerPalette.primaryGreen,
                                  size: 21,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: TextField(
                      controller: _msgController,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: isHi ? 'संदेश लिखें...' : 'Type a message...',
                        hintStyle: const TextStyle(fontSize: 13),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                        filled: true,
                        fillColor: isDark ? GBColors.backgroundDark : Colors.grey.shade100,
                      ),
                      onSubmitted: (_) => _sendText(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: CustomerPalette.primaryGreen,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: _isSending ? null : _sendText,
                      child: Container(
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        child: _isSending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              )
                            : const Icon(Icons.send_rounded, color: Colors.white, size: 19),
                      ),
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

  Widget _buildMessageBubble(GBOrderMessage m, bool isMe, bool isDark, bool isHi) {
    if (m.messageType == 'LOCATION_PIN' ||
        m.messageType == 'LIVE_LOCATION' ||
        m.messageType == 'LIVE_LOCATION_START') {
      final placeTitle = _cleanDisplayPlaceTitle(m.locationTitle, m.content, isHi);
      return Align(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          key: const Key('chat_live_location_map_card'),
          margin: const EdgeInsets.symmetric(vertical: 6),
          constraints: const BoxConstraints(maxWidth: 280),
          decoration: BoxDecoration(
            color: isDark ? GBColors.cardDark : CustomerPalette.homeChipSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? GBColors.borderDark : CustomerPalette.homeChipBorder,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MiniMapPinGraphic(isDark: isDark, height: 76),
                const SizedBox(height: 8),
                Text(
                  isHi ? 'लाइव लोकेशन' : 'Live location',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                    color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  placeTitle,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (m.latitude != null && m.longitude != null)
                      InkWell(
                        onTap: () => _openGoogleMapsDirections(m.latitude!, m.longitude!),
                        child: Text(
                          isHi ? 'मैप देखें' : 'View map',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreenDeep,
                          ),
                        ),
                      ),
                    if (isMe && _isSharingLiveLocation) ...[
                      Text(
                        '·',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white60 : CustomerPalette.primaryGreenDeep,
                        ),
                      ),
                      InkWell(
                        onTap: _toggleLiveLocation,
                        child: Text(
                          isHi ? 'साझा करना बंद करें' : 'Stop sharing',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: GBColors.error,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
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
              ? GBColors.primary
              : (isDark ? GBColors.cardDark : Colors.grey.shade200),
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

class _MiniMapPinGraphic extends StatelessWidget {
  final bool isDark;
  final double height;

  const _MiniMapPinGraphic({required this.isDark, required this.height});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF143524) : const Color(0xFFD2E8D8),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.infinite,
            painter: _MiniMapPathPainter(isDark: isDark),
          ),
          Icon(
            Icons.location_on,
            size: 28,
            color: isDark ? GBColors.primaryLight : CustomerPalette.primaryGreen,
          ),
        ],
      ),
    );
  }
}

class _MiniMapPathPainter extends CustomPainter {
  final bool isDark;
  const _MiniMapPathPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final roadPaint = Paint()
      ..color = isDark ? Colors.white24 : Colors.white
      ..strokeWidth = 7.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(0, size.height * 0.78)
      ..lineTo(size.width * 0.36, size.height * 0.44)
      ..lineTo(size.width * 0.60, size.height * 0.56)
      ..lineTo(size.width, size.height * 0.22);

    canvas.drawPath(path, roadPaint);
  }

  @override
  bool shouldRepaint(covariant _MiniMapPathPainter oldDelegate) => oldDelegate.isDark != isDark;
}
