import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Welcoming bilingual empty-state screen shown when a selected delivery pin
/// currently has no active partner local shops within service radius.
class ServiceUnreachableView extends StatefulWidget {
  final String locationKey;
  final VoidCallback onChangeAddress;

  const ServiceUnreachableView({
    super.key,
    required this.locationKey,
    required this.onChangeAddress,
  });

  @override
  State<ServiceUnreachableView> createState() => _ServiceUnreachableViewState();
}

class _ServiceUnreachableViewState extends State<ServiceUnreachableView> {
  static const String _kNotifyPinsKey = 'gb_service_unreachable_notify_pins_v1';
  bool _isNotified = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadNotifyState();
  }

  @override
  void didUpdateWidget(covariant ServiceUnreachableView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.locationKey != widget.locationKey) {
      _loadNotifyState();
    }
  }

  String get _normalizedKey {
    final raw = widget.locationKey.trim();
    return raw.isEmpty ? 'current_pin' : raw;
  }

  Future<void> _loadNotifyState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_kNotifyPinsKey) ?? const [];
      if (mounted) {
        setState(() => _isNotified = saved.contains(_normalizedKey));
      }
    } catch (_) {}
  }

  Future<void> _handleNotifyTap() async {
    if (_isNotified || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = List<String>.from(prefs.getStringList(_kNotifyPinsKey) ?? const []);
      if (!saved.contains(_normalizedKey)) {
        saved.add(_normalizedKey);
        await prefs.setStringList(_kNotifyPinsKey, saved);
      }
      if (!mounted) return;
      final loc = GBLocalizations.of(context);
      setState(() {
        _isNotified = true;
        _isSaving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF0D5C36),
          content: Text(
            loc.tr('service_unreachable_notify_toast'),
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bodyText = loc.tr('service_unreachable_body');
    final paragraphs = bodyText.split('\n\n');
    final enParagraph = paragraphs.isNotEmpty ? paragraphs.first : bodyText;
    final hiParagraph = paragraphs.length > 1 ? paragraphs.sublist(1).join('\n\n') : '';

    final cardColor = isDark ? GBColors.cardDark : Colors.white;
    final borderColor = isDark ? GBColors.borderDark : const Color(0xFFE0EAE3);
    final mutedText = isDark ? GBColors.textSecondaryDark : const Color(0xFF4B5563);
    final primaryText = isDark ? Colors.white : const Color(0xFF14241B);

    return Padding(
      key: const ValueKey('service_unreachable_screen'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Welcome Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? const [Color(0xFF113825), Color(0xFF174D32)]
                    : const [Color(0xFFE8F6EE), Color(0xFFF3FBF6)],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark
                    ? const Color(0xFF2B6F4B)
                    : const Color(0xFFBCE1CB),
              ),
            ),
            child: Text(
              loc.tr('service_unreachable_welcome'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w800,
                height: 1.35,
                color: isDark ? const Color(0xFFB7F0CE) : const Color(0xFF0D5C36),
              ),
            ),
          ),

          const SizedBox(height: 14),

          // Main Welcoming Card
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: borderColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Column(
              children: [
                // Custom Flat-Vector Illustration: Rider on Motorcycle at Village Entrance + Coming Soon Sign
                _VillageRiderIllustrationCard(
                  signText: loc.tr('service_unreachable_sign'),
                  isDark: isDark,
                ),

                const SizedBox(height: 14),

                // Soft Amber/Gold Status Badge
                Container(
                  key: const ValueKey('service_unreachable_badge'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF3A2D12) : const Color(0xFFFFF6DE),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isDark ? const Color(0xFFB48323) : const Color(0xFFF3CF7A),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          loc.tr('service_unreachable_badge'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.8,
                            fontWeight: FontWeight.w800,
                            color: isDark ? const Color(0xFFFDE68A) : const Color(0xFF92400E),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // Main Bilingual Body Copy
                Text(
                  enParagraph,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.2,
                    height: 1.48,
                    fontWeight: FontWeight.w600,
                    color: primaryText,
                  ),
                ),
                if (hiParagraph.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: 48,
                    height: 2,
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF2B6F4B) : const Color(0xFFCDE7D7),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    hiParagraph,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.8,
                      height: 1.52,
                      fontWeight: FontWeight.w500,
                      color: mutedText,
                    ),
                  ),
                ],

                const SizedBox(height: 18),

                // Primary Button (Dark Green): Change Address / पता बदलें
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const ValueKey('btn_service_unreachable_change_address'),
                    onPressed: widget.onChangeAddress,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0D5C36),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.location_on_outlined, size: 19),
                    label: Text(
                      loc.tr('service_unreachable_change_address'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13.8,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                // Secondary Button (Outline): Notify Me When We Launch Here / शुरू होने पर सूचित करें
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('btn_service_unreachable_notify'),
                    onPressed: _isSaving ? null : _handleNotifyTap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _isNotified
                          ? const Color(0xFF15803D)
                          : (isDark ? const Color(0xFFB7F0CE) : const Color(0xFF0D5C36)),
                      side: BorderSide(
                        color: _isNotified
                            ? const Color(0xFF15803D)
                            : (isDark ? const Color(0xFF3E8C62) : const Color(0xFF9AC9AE)),
                        width: 1.2,
                      ),
                      backgroundColor: _isNotified
                          ? (isDark ? const Color(0xFF123724) : const Color(0xFFEAF7EF))
                          : Colors.transparent,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: Icon(
                      _isNotified
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_none_rounded,
                      size: 17,
                    ),
                    label: Text(
                      _isNotified
                          ? loc.tr('service_unreachable_notified')
                          : loc.tr('service_unreachable_notify_me'),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Bottom Subtle Footnote
          Text(
            loc.tr('service_unreachable_footnote'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white54 : const Color(0xFF6B7280),
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _VillageRiderIllustrationCard extends StatelessWidget {
  final String signText;
  final bool isDark;

  const _VillageRiderIllustrationCard({
    required this.signText,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final parts = signText.split('\n');
    final topSign = parts.isNotEmpty ? parts.first : signText;
    final bottomSign = parts.length > 1 ? parts[1] : '';

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 196,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _VillageEntranceRiderPainter(isDark: isDark),
            ),
            // Crisp real-font wooden roadside signpost overlay on the right
            Positioned(
              right: 16,
              top: 50,
              child: Transform.rotate(
                angle: 0.035,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF8E6),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF8C5327), width: 2.2),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.14),
                            blurRadius: 5,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            topSign,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0D5C36),
                              height: 1.15,
                            ),
                          ),
                          if (bottomSign.isNotEmpty)
                            Text(
                              bottomSign,
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFB45309),
                                height: 1.2,
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Wooden post
                    Container(
                      width: 6,
                      height: 62,
                      decoration: const BoxDecoration(
                        color: Color(0xFF7A441D),
                        borderRadius: BorderRadius.only(
                          bottomLeft: Radius.circular(2),
                          bottomRight: Radius.circular(2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VillageEntranceRiderPainter extends CustomPainter {
  final bool isDark;
  _VillageEntranceRiderPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Warm morning sky gradient
    final skyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? const [Color(0xFF173A2B), Color(0xFF234D39), Color(0xFF2D593F)]
            : const [Color(0xFFDFF4EA), Color(0xFFF3FBF5), Color(0xFFFFF6DF)],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), skyPaint);

    // 2. Soft golden morning sun & glow
    final sunCenter = Offset(w * 0.24, h * 0.23);
    canvas.drawCircle(
      sunCenter,
      36,
      Paint()..color = const Color(0xFFF6C453).withValues(alpha: isDark ? 0.16 : 0.28),
    );
    canvas.drawCircle(
      sunCenter,
      20,
      Paint()..color = const Color(0xFFFAD677).withValues(alpha: isDark ? 0.55 : 0.92),
    );

    // Soft clouds
    final cloudPaint = Paint()
      ..color = Colors.white.withValues(alpha: isDark ? 0.14 : 0.80);
    _drawCloud(canvas, Offset(w * 0.55, h * 0.18), 1.0, cloudPaint);
    _drawCloud(canvas, Offset(w * 0.82, h * 0.26), 0.72, cloudPaint);

    // 3. Distant green hills & sunlit mustard fields
    final farHill = Path()
      ..moveTo(0, h * 0.62)
      ..quadraticBezierTo(w * 0.24, h * 0.42, w * 0.52, h * 0.56)
      ..quadraticBezierTo(w * 0.78, h * 0.44, w, h * 0.59)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      farHill,
      Paint()..color = isDark ? const Color(0xFF1E5238) : const Color(0xFFA9DCB9),
    );

    final nearHill = Path()
      ..moveTo(0, h * 0.70)
      ..quadraticBezierTo(w * 0.26, h * 0.58, w * 0.60, h * 0.69)
      ..quadraticBezierTo(w * 0.84, h * 0.60, w, h * 0.68)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      nearHill,
      Paint()..color = isDark ? const Color(0xFF19462F) : const Color(0xFF7BC494),
    );

    // Golden mustard field accent strip
    final fieldPath = Path()
      ..moveTo(0, h * 0.72)
      ..quadraticBezierTo(w * 0.18, h * 0.66, w * 0.34, h * 0.73)
      ..lineTo(w * 0.34, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      fieldPath,
      Paint()..color = const Color(0xFFEFC65F).withValues(alpha: isDark ? 0.26 : 0.48),
    );

    // 4. Cozy village huts behind the archway
    _drawHut(canvas, Offset(w * 0.13, h * 0.64), 0.85, isDark);
    _drawHut(canvas, Offset(w * 0.25, h * 0.61), 0.70, isDark);

    // 5. Lush trees framing village entrance
    _drawTree(canvas, Offset(w * 0.06, h * 0.67), 1.0, isDark);
    _drawTree(canvas, Offset(w * 0.46, h * 0.64), 0.88, isDark);
    _drawTree(canvas, Offset(w * 0.90, h * 0.67), 0.95, isDark);

    // 6. Winding village road
    final roadPath = Path()
      ..moveTo(w * 0.20, h * 0.66)
      ..quadraticBezierTo(w * 0.34, h * 0.77, w * 0.18, h)
      ..lineTo(w * 0.76, h)
      ..quadraticBezierTo(w * 0.56, h * 0.78, w * 0.38, h * 0.66)
      ..close();
    canvas.drawPath(
      roadPath,
      Paint()..color = isDark ? const Color(0xFF3E4842) : const Color(0xFFDCCCB2),
    );

    // Subtle road center dashes
    final dashPaint = Paint()
      ..color = Colors.white.withValues(alpha: isDark ? 0.35 : 0.65)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.31, h * 0.72), Offset(w * 0.33, h * 0.76), dashPaint);
    canvas.drawLine(Offset(w * 0.36, h * 0.82), Offset(w * 0.39, h * 0.88), dashPaint);
    canvas.drawLine(Offset(w * 0.42, h * 0.93), Offset(w * 0.45, h * 0.98), dashPaint);

    // 7. Welcoming traditional village entrance archway (cream pillars + terracotta roof + mango-leaf toran)
    _drawVillageArchway(canvas, w * 0.29, h * 0.67, isDark);

    // 8. Soft curved foreground grass banks & tiny wildflowers
    final groundPaint = Paint()
      ..color = isDark ? const Color(0xFF133A26) : const Color(0xFF53A36E);
    final leftBank = Path()
      ..moveTo(0, h * 0.87)
      ..quadraticBezierTo(w * 0.14, h * 0.84, w * 0.21, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(leftBank, groundPaint);
    final rightBank = Path()
      ..moveTo(w, h * 0.86)
      ..quadraticBezierTo(w * 0.82, h * 0.85, w * 0.72, h)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(rightBank, groundPaint);

    // 9. Delivery Rider on Green-and-White Motorcycle with Delivery Box
    _drawDeliveryRider(canvas, Offset(w * 0.46, h * 0.82));
  }

  void _drawCloud(Canvas canvas, Offset center, double scale, Paint paint) {
    canvas.drawCircle(center, 11 * scale, paint);
    canvas.drawCircle(center + Offset(12 * scale, -3 * scale), 13 * scale, paint);
    canvas.drawCircle(center + Offset(25 * scale, 1 * scale), 10 * scale, paint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center + Offset(12 * scale, 5 * scale), width: 36 * scale, height: 12 * scale),
        Radius.circular(6 * scale),
      ),
      paint,
    );
  }

  void _drawTree(Canvas canvas, Offset base, double scale, bool isDark) {
    canvas.drawRect(
      Rect.fromCenter(center: base + Offset(0, -10 * scale), width: 6 * scale, height: 22 * scale),
      Paint()..color = const Color(0xFF7B4A27),
    );
    final leafDark = Paint()..color = isDark ? const Color(0xFF0E3D26) : const Color(0xFF2E7D4C);
    final leafLight = Paint()..color = isDark ? const Color(0xFF1B5D3C) : const Color(0xFF43A062);
    canvas.drawCircle(base + Offset(-8 * scale, -22 * scale), 13 * scale, leafDark);
    canvas.drawCircle(base + Offset(8 * scale, -21 * scale), 12 * scale, leafDark);
    canvas.drawCircle(base + Offset(0, -30 * scale), 15 * scale, leafLight);
  }

  void _drawHut(Canvas canvas, Offset base, double scale, bool isDark) {
    final wallPaint = Paint()..color = isDark ? const Color(0xFF4D4032) : const Color(0xFFF6E7CC);
    final roofPaint = Paint()..color = const Color(0xFFC26438);
    final rect = Rect.fromCenter(center: base + Offset(0, -10 * scale), width: 36 * scale, height: 22 * scale);
    canvas.drawRect(rect, wallPaint);
    canvas.drawRect(
      Rect.fromCenter(center: base + Offset(-5 * scale, -5 * scale), width: 8 * scale, height: 12 * scale),
      Paint()..color = const Color(0xFF7A4A28),
    );
    final roof = Path()
      ..moveTo(rect.left - 5 * scale, rect.top + 1 * scale)
      ..lineTo(rect.center.dx, rect.top - 16 * scale)
      ..lineTo(rect.right + 5 * scale, rect.top + 1 * scale)
      ..close();
    canvas.drawPath(roof, roofPaint);
  }

  void _drawVillageArchway(Canvas canvas, double centerX, double baseY, bool isDark) {
    final pillarPaint = Paint()..color = isDark ? const Color(0xFFD8CCB4) : const Color(0xFFFFF4DE);
    final trimPaint = Paint()..color = const Color(0xFFB85C38);
    const pillarW = 14.0;
    const pillarH = 66.0;
    const span = 88.0;

    final leftX = centerX - span / 2;
    final rightX = centerX + span / 2;

    // Pillars
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(leftX - pillarW / 2, baseY - pillarH, pillarW, pillarH),
        const Radius.circular(3),
      ),
      pillarPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(rightX - pillarW / 2, baseY - pillarH, pillarW, pillarH),
        const Radius.circular(3),
      ),
      pillarPaint,
    );
    // Terracotta caps & bases
    canvas.drawRect(Rect.fromLTWH(leftX - 9, baseY - 6, 18, 6), trimPaint);
    canvas.drawRect(Rect.fromLTWH(rightX - 9, baseY - 6, 18, 6), trimPaint);

    // Arch beam
    final archRect = Rect.fromLTWH(leftX - 11, baseY - pillarH - 14, span + 22, 16);
    canvas.drawRRect(
      RRect.fromRectAndRadius(archRect, const Radius.circular(6)),
      trimPaint,
    );
    final innerBeam = Rect.fromLTWH(leftX - 5, baseY - pillarH - 10, span + 10, 8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerBeam, const Radius.circular(4)),
      pillarPaint,
    );

    // Festive marigold & mango-leaf toran dots across the archway
    for (int i = 0; i < 7; i++) {
      final t = i / 6.0;
      final dx = (leftX + 10) + t * (span - 20);
      final sag = math.sin(t * math.pi) * 6;
      canvas.drawCircle(
        Offset(dx, baseY - pillarH + 5 + sag),
        3.2,
        Paint()..color = i.isEven ? const Color(0xFFF59E0B) : const Color(0xFF15803D),
      );
    }
  }

  void _drawDeliveryRider(Canvas canvas, Offset center) {
    // Ground contact shadow
    canvas.drawOval(
      Rect.fromCenter(center: center + const Offset(2, 22), width: 102, height: 14),
      Paint()..color = Colors.black.withValues(alpha: 0.16),
    );

    // Wheels
    final tirePaint = Paint()..color = const Color(0xFF1F2937);
    final rimPaint = Paint()..color = const Color(0xFFE5E7EB);
    canvas.drawCircle(center + const Offset(-26, 13), 13.5, tirePaint);
    canvas.drawCircle(center + const Offset(-26, 13), 7, rimPaint);
    canvas.drawCircle(center + const Offset(28, 13), 13.5, tirePaint);
    canvas.drawCircle(center + const Offset(28, 13), 7, rimPaint);

    // Rear delivery box (GaonBazaar forest green + golden stripe)
    final boxRect = Rect.fromLTWH(center.dx - 44, center.dy - 26, 30, 26);
    canvas.drawRRect(
      RRect.fromRectAndRadius(boxRect, const Radius.circular(5)),
      Paint()..color = const Color(0xFF0D5C36),
    );
    canvas.drawRect(
      Rect.fromLTWH(center.dx - 44, center.dy - 15, 30, 4),
      Paint()..color = const Color(0xFFF6C453),
    );

    // Scooter / Motorcycle body (white + green)
    final body = Path()
      ..moveTo(center.dx - 34, center.dy + 9)
      ..lineTo(center.dx - 16, center.dy + 2)
      ..lineTo(center.dx + 14, center.dy + 2)
      ..quadraticBezierTo(center.dx + 22, center.dy - 12, center.dx + 24, center.dy - 19)
      ..lineTo(center.dx + 31, center.dy - 17)
      ..quadraticBezierTo(center.dx + 34, center.dy + 2, center.dx + 30, center.dy + 12)
      ..lineTo(center.dx - 26, center.dy + 13)
      ..close();
    canvas.drawPath(body, Paint()..color = Colors.white);
    canvas.drawPath(
      body,
      Paint()
        ..color = const Color(0xFF0D5C36)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // Green accent fairing stripe
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(center.dx - 22, center.dy + 3, 30, 6),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFF17804C),
    );

    // Rider legs (dark slate jeans)
    final legPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center + const Offset(-4, -9), center + const Offset(8, 2), legPaint);
    canvas.drawLine(center + const Offset(8, 2), center + const Offset(10, 12), legPaint);

    // Rider torso (forest green t-shirt)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center + const Offset(-4, -22), width: 18, height: 24),
        const Radius.circular(8),
      ),
      Paint()..color = const Color(0xFF0D5C36),
    );

    // Rider arm reaching handlebar
    final armPaint = Paint()
      ..color = const Color(0xFF17804C)
      ..strokeWidth = 6.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center + const Offset(1, -26), center + const Offset(20, -19), armPaint);

    // Handlebar & warm headlight
    canvas.drawLine(
      center + const Offset(18, -21),
      center + const Offset(28, -25),
      Paint()
        ..color = const Color(0xFF1F2937)
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(center + const Offset(31, -6), 4.5, Paint()..color = const Color(0xFFFDE68A));

    // Rider head (warm skin tone + friendly smile)
    final headCenter = center + const Offset(0, -40);
    canvas.drawCircle(headCenter, 9.5, Paint()..color = const Color(0xFFD69E72));

    // Helmet (forest green with bright gold stripe & clear visor)
    final helmetRect = Rect.fromCenter(center: headCenter + const Offset(-1, -3), width: 22, height: 18);
    canvas.drawArc(
      helmetRect,
      math.pi * 0.92,
      math.pi * 1.18,
      true,
      Paint()..color = const Color(0xFF0D5C36),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(headCenter.dx + 1, headCenter.dy - 6, 9, 4.5),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFFBAE6FD),
    );
    // Warm smile
    canvas.drawArc(
      Rect.fromCenter(center: headCenter + const Offset(4, 2.5), width: 6, height: 5),
      0.1,
      math.pi * 0.85,
      false,
      Paint()
        ..color = const Color(0xFF4A2C1D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _VillageEntranceRiderPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
