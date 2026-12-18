import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/runner_theme.dart';

/// Single continuous 4-scene animated delivery rider banner rendered at the top of the
/// Gaon Mitra Missions dashboard directly below the navy AppBar.
///
/// Scenes (each ~6s in a continuous 24s cycle):
/// 1. Village Farmland (0.00 - 0.25)
/// 2. Village Market   (0.25 - 0.50)
/// 3. Order Pickup     (0.50 - 0.75)
/// 4. Customer Delivery(0.75 - 1.00)
///
/// When Off Duty (`!isOnline`), displays a calm stationary parked rider scene.
/// Pauses cleanly when inactive/backgrounded or when reduced-motion is enabled.
class RunnerDashboardBanner extends StatefulWidget {
  /// Allows dedicated banner animation tests to exercise continuous ticking under TestWidgetsFlutterBinding
  /// without stalling unrelated `pumpAndSettle()` regression tests.
  static bool enableAnimationInTests = false;

  final bool isOnline;
  final bool isHindi;
  final bool isVisible;
  final String locationLabel;
  final bool hasAuthorizedLocation;
  final VoidCallback onToggleDuty;
  final VoidCallback? onTapLocation;
  final double? debugProgress;

  const RunnerDashboardBanner({
    super.key,
    required this.isOnline,
    required this.isHindi,
    this.isVisible = true,
    required this.locationLabel,
    this.hasAuthorizedLocation = false,
    required this.onToggleDuty,
    this.onTapLocation,
    this.debugProgress,
  });

  @override
  State<RunnerDashboardBanner> createState() => _RunnerDashboardBannerState();
}

class _RunnerDashboardBannerState extends State<RunnerDashboardBanner>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
    if (widget.debugProgress != null) {
      _controller.value = widget.debugProgress!.clamp(0.0, 1.0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncAnimationState());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimationState();
  }

  @override
  void didUpdateWidget(covariant RunnerDashboardBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.debugProgress != null) {
      _controller.stop();
      _controller.value = widget.debugProgress!.clamp(0.0, 1.0);
      return;
    }
    if (oldWidget.isOnline != widget.isOnline ||
        oldWidget.isVisible != widget.isVisible ||
        oldWidget.debugProgress != widget.debugProgress) {
      _syncAnimationState();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_appActive != active) {
      _appActive = active;
      _syncAnimationState();
    }
  }

  void _syncAnimationState() {
    if (!mounted) return;
    if (widget.debugProgress != null) {
      _controller.stop();
      _controller.value = widget.debugProgress!.clamp(0.0, 1.0);
      return;
    }
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final inWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    final shouldAnimate = widget.isOnline && widget.isVisible && _appActive && !reduceMotion;
    if (shouldAnimate && (!inWidgetTest || RunnerDashboardBanner.enableAnimationInTests)) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isHi = widget.isHindi;
    final isOnline = widget.isOnline;

    return Container(
      key: const Key('runner_missions_banner'),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.only(
          bottomLeft: Radius.circular(20),
          bottomRight: Radius.circular(20),
        ),
        gradient: LinearGradient(
          colors: isOnline
              ? const [RunnerPalette.navyDeep, RunnerPalette.navyHeader]
              : const [Color(0xFF1E293B), Color(0xFF334155)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: RunnerPalette.navyDeep.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.only(
          bottomLeft: Radius.circular(20),
          bottomRight: Radius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Stationary control strip above the animated canvas (never overlapped or blocked)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 11, 10, 10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.18),
                border: Border(
                  bottom: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: isOnline ? const Color(0xFF22C55E) : const Color(0xFF94A3B8),
                      shape: BoxShape.circle,
                      boxShadow: isOnline
                          ? [
                              BoxShadow(
                                color: const Color(0xFF22C55E).withValues(alpha: 0.6),
                                blurRadius: 8,
                              ),
                            ]
                          : null,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isOnline
                              ? (isHi ? 'ड्यूटी चालू • ऑर्डर स्वीकार करने के लिए तैयार' : 'DUTY ON • Ready for Missions')
                              : (isHi ? 'ड्यूटी बंद • विश्राम मोड' : 'DUTY OFF • Resting'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        GestureDetector(
                          onTap: widget.onTapLocation,
                          child: Row(
                            children: [
                              Icon(
                                widget.hasAuthorizedLocation
                                    ? Icons.my_location_rounded
                                    : Icons.location_on_outlined,
                                size: 12.5,
                                color: const Color(0xFF93C5FD),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  widget.locationLabel,
                                  key: const Key('runner_banner_location_text'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFDBEAFE),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Transform.scale(
                    scale: 1.05,
                    child: Switch(
                      key: const Key('runner_duty_switch'),
                      value: isOnline,
                      activeThumbColor: Colors.white,
                      activeTrackColor: const Color(0xFF22C55E),
                      inactiveThumbColor: Colors.white,
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.25),
                      onChanged: (_) => widget.onToggleDuty(),
                    ),
                  ),
                ],
              ),
            ),

            // Single horizontal animated canvas — pointer-transparent & text-free artwork
            SizedBox(
              height: 112,
              width: double.infinity,
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      return CustomPaint(
                        painter: _GaonMitraScenePainter(
                          progress: _controller.value,
                          isOnline: isOnline,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GaonMitraScenePainter extends CustomPainter {
  final double progress;
  final bool isOnline;

  _GaonMitraScenePainter({
    required this.progress,
    required this.isOnline,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (!isOnline) {
      _paintOffDutyStationary(canvas, size);
      return;
    }

    final sceneFloat = (progress * 4.0) % 4.0;
    final sceneIdx = sceneFloat.floor();
    final localT = sceneFloat - sceneIdx;

    // Smooth horizontal scene transition during final 14% of each 6s segment
    const transitionStart = 0.86;
    if (localT >= transitionStart) {
      final blend = (localT - transitionStart) / (1.0 - transitionStart);
      final ease = Curves.easeInOut.transform(blend);
      final nextIdx = (sceneIdx + 1) % 4;

      canvas.save();
      canvas.translate(-size.width * ease, 0);
      _paintScene(canvas, size, sceneIdx, localT);
      canvas.restore();

      canvas.save();
      canvas.translate(size.width * (1.0 - ease), 0);
      _paintScene(canvas, size, nextIdx, 0.0);
      canvas.restore();
    } else {
      _paintScene(canvas, size, sceneIdx, localT);
    }
  }

  void _paintOffDutyStationary(Canvas canvas, Size size) {
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF1E293B), Color(0xFF334155)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), skyPaint);

    // Calm dusk crescent moon & distant hills
    canvas.drawCircle(
      Offset(size.width * 0.84, size.height * 0.25),
      11,
      Paint()..color = const Color(0xFFFDE68A).withValues(alpha: 0.78),
    );
    canvas.drawCircle(
      Offset(size.width * 0.86, size.height * 0.23),
      9.5,
      Paint()..color = const Color(0xFF273549),
    );

    _drawHills(canvas, size, 0.0, const Color(0xFF1F3A3D), const Color(0xFF264E49));
    _drawTree(canvas, Offset(size.width * 0.16, size.height * 0.74), 0.95, 0.0);
    _drawTree(canvas, Offset(size.width * 0.86, size.height * 0.74), 0.85, 0.0);

    // Road band
    _drawRoad(canvas, size, 0.0, stationary: true);

    // Parked bike & calm resting rider (stationary wheel rotation = 0)
    _drawMotorcycleAndRider(
      canvas,
      Offset(size.width * 0.48, size.height * 0.78),
      wheelAngle: 0.0,
      bounceY: 0.0,
      hasParcelInBox: false,
      armReach: 0.0,
    );
  }

  void _paintScene(Canvas canvas, Size size, int sceneIdx, double t) {
    switch (sceneIdx) {
      case 0:
        _paintVillageFarmland(canvas, size, t);
        break;
      case 1:
        _paintVillageMarket(canvas, size, t);
        break;
      case 2:
        _paintOrderPickup(canvas, size, t);
        break;
      default:
        _paintCustomerDelivery(canvas, size, t);
        break;
    }
  }

  // SCENE 1 — Village Farmland
  void _paintVillageFarmland(Canvas canvas, Size size, double t) {
    _drawSky(canvas, size, const [Color(0xFFBFDBFE), Color(0xFFE0F2FE)]);
    _drawClouds(canvas, size, t);

    // Rolling farmland hills moving horizontally
    _drawHills(canvas, size, t * 0.45, const Color(0xFF4ADE80), const Color(0xFF22C55E));

    // Distant village huts scrolling slowly
    for (int i = 0; i < 3; i++) {
      final hx = ((i * 0.44 - t * 0.38) % 1.32) - 0.16;
      _drawVillageHut(canvas, Offset(size.width * hx, size.height * 0.67), 0.82);
    }

    // Trees with gentle sway
    for (int i = 0; i < 4; i++) {
      final tx = ((i * 0.33 - t * 0.75) % 1.25) - 0.12;
      final sway = math.sin((t * 4 * math.pi) + i) * 2.0;
      _drawTree(canvas, Offset(size.width * tx, size.height * 0.74), 0.92, sway);
    }

    _drawRoad(canvas, size, t * 3.0);

    final riderX = size.width * (0.28 + 0.34 * t);
    final bounce = math.sin(t * 16 * math.pi) * 1.4;
    _drawMotorcycleAndRider(
      canvas,
      Offset(riderX, size.height * 0.78),
      wheelAngle: t * 14 * math.pi,
      bounceY: bounce,
      hasParcelInBox: false,
      armReach: 0.0,
    );
  }

  // SCENE 2 — Village Market
  void _paintVillageMarket(Canvas canvas, Size size, double t) {
    _drawSky(canvas, size, const [Color(0xFFDBEAFE), Color(0xFFFEF3C7)]);
    _drawClouds(canvas, size, t);

    // Colorful bazaar shops scrolling smoothly
    final shopColors = [
      (const Color(0xFFDC2626), const Color(0xFFFEF2F2)),
      (const Color(0xFFD97706), const Color(0xFFFFFBEB)),
      (const Color(0xFF059669), const Color(0xFFECFDF5)),
      (const Color(0xFF2563EB), const Color(0xFFEFF6FF)),
    ];
    for (int i = 0; i < 4; i++) {
      final sx = ((i * 0.34 - t * 0.68) % 1.36) - 0.18;
      _drawMarketStall(
        canvas,
        Offset(size.width * sx, size.height * 0.75),
        shopColors[i].$1,
        shopColors[i].$2,
      );
    }

    // Festive market bunting triangles
    final ropePaint = Paint()
      ..color = const Color(0xFF334155).withValues(alpha: 0.45)
      ..strokeWidth = 1.2;
    canvas.drawLine(Offset(0, size.height * 0.18), Offset(size.width, size.height * 0.22), ropePaint);
    final flagColors = [const Color(0xFFEF4444), const Color(0xFFF59E0B), const Color(0xFF1D4ED8), const Color(0xFF10B981)];
    for (int i = 0; i < 12; i++) {
      final fx = (i + 0.5) * (size.width / 12.0);
      final fy = size.height * 0.18 + (fx / size.width) * (size.height * 0.04);
      final p = Path()
        ..moveTo(fx - 5, fy)
        ..lineTo(fx + 5, fy)
        ..lineTo(fx, fy + 9 + math.sin(t * 6 * math.pi + i) * 1.5)
        ..close();
      canvas.drawPath(p, Paint()..color = flagColors[i % flagColors.length]);
    }

    _drawRoad(canvas, size, t * 2.8);

    final riderX = size.width * (0.26 + 0.36 * t);
    final bounce = math.sin(t * 14 * math.pi) * 1.2;
    _drawMotorcycleAndRider(
      canvas,
      Offset(riderX, size.height * 0.78),
      wheelAngle: t * 13 * math.pi,
      bounceY: bounce,
      hasParcelInBox: false,
      armReach: 0.0,
    );
  }

  // SCENE 3 — Order Pickup (Shopkeeper handing parcel to rider)
  void _paintOrderPickup(Canvas canvas, Size size, double t) {
    _drawSky(canvas, size, const [Color(0xFFDBEAFE), Color(0xFFF0FDF4)]);
    _drawClouds(canvas, size, t * 0.3);
    _drawRoad(canvas, size, 0.0, stationary: true);

    // Local Kirana Shop on the left
    final shopBase = Offset(size.width * 0.20, size.height * 0.75);
    _drawMarketStall(canvas, shopBase, RunnerPalette.royalBlue, const Color(0xFFFFFFFF), scale: 1.25);

    // Shopkeeper figure beside counter
    final keeperX = shopBase.dx + 40;
    final keeperY = shopBase.dy;
    final extendArm = (math.sin(t * math.pi)).clamp(0.0, 1.0);
    _drawPerson(
      canvas,
      Offset(keeperX, keeperY),
      shirtColor: const Color(0xFFD97706),
      armExtendX: 10 + 10 * extendArm,
      armExtendY: -18 - 4 * extendArm,
    );

    // Rider parked neatly near shop
    final riderPos = Offset(size.width * 0.62, size.height * 0.78);
    _drawMotorcycleAndRider(
      canvas,
      riderPos,
      wheelAngle: 0.0,
      bounceY: 0.0,
      hasParcelInBox: t > 0.68,
      armReach: -1.0 * (math.sin(t * math.pi)).clamp(0.0, 1.0),
    );

    // Animated parcel moving from shopkeeper -> rider -> bike carrier box
    final startP = Offset(keeperX + 20, keeperY - 19);
    final midP = Offset(riderPos.dx - 16, riderPos.dy - 26);
    final boxP = Offset(riderPos.dx - 20, riderPos.dy - 16);
    final parcelPos = t < 0.60
        ? Offset.lerp(startP, midP, Curves.easeInOut.transform((t / 0.60).clamp(0.0, 1.0)))!
        : Offset.lerp(midP, boxP, Curves.easeIn.transform(((t - 0.60) / 0.25).clamp(0.0, 1.0)))!;

    if (t <= 0.85) {
      _drawParcel(canvas, parcelPos, sizeScale: 1.0);
    }
  }

  // SCENE 4 — Customer Delivery (Rider handing parcel to customer at village home)
  void _paintCustomerDelivery(Canvas canvas, Size size, double t) {
    _drawSky(canvas, size, const [Color(0xFFE0F2FE), Color(0xFFFEF9C3)]);
    _drawClouds(canvas, size, t * 0.3);
    _drawRoad(canvas, size, 0.0, stationary: true);

    // Village Home on right
    final houseX = size.width * 0.76;
    final houseY = size.height * 0.75;
    _drawVillageHome(canvas, Offset(houseX, houseY));

    // Rider parked on left reaching parcel toward customer
    final riderPos = Offset(size.width * 0.35, size.height * 0.78);
    final handProgress = Curves.easeInOut.transform((t / 0.75).clamp(0.0, 1.0));
    _drawMotorcycleAndRider(
      canvas,
      riderPos,
      wheelAngle: 0.0,
      bounceY: 0.0,
      hasParcelInBox: t < 0.20,
      armReach: math.sin(t * math.pi).clamp(0.0, 1.0),
    );

    // Customer standing outside house
    final custX = houseX - 42;
    _drawPerson(
      canvas,
      Offset(custX, houseY),
      shirtColor: const Color(0xFF0F766E),
      armExtendX: -12 - 8 * math.sin(t * math.pi).clamp(0.0, 1.0),
      armExtendY: -19,
    );

    // Parcel moves smoothly from rider to customer hands
    final fromP = Offset(riderPos.dx + 10, riderPos.dy - 24);
    final toP = Offset(custX - 18, houseY - 20);
    final pPos = Offset.lerp(fromP, toP, handProgress)!;
    _drawParcel(canvas, pPos, sizeScale: 1.05);
  }

  void _drawSky(Canvas canvas, Size size, List<Color> colors) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()
        ..shader = LinearGradient(
          colors: colors,
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );
  }

  void _drawClouds(Canvas canvas, Size size, double t) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.85);
    for (int i = 0; i < 3; i++) {
      final cx = size.width * (((i * 0.42 - t * 0.22) % 1.25) - 0.12);
      final cy = size.height * (0.16 + (i % 2) * 0.10);
      canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy), width: 34, height: 12), p);
      canvas.drawCircle(Offset(cx - 7, cy - 3), 6, p);
      canvas.drawCircle(Offset(cx + 5, cy - 4), 7, p);
    }
  }

  void _drawHills(Canvas canvas, Size size, double scroll, Color back, Color front) {
    final baseH = size.height * 0.76;
    final p1 = Path()..moveTo(0, baseH);
    for (double x = 0; x <= size.width; x += 24) {
      final y = baseH - 22 - math.sin((x / 55.0) + scroll * math.pi * 2) * 10;
      p1.lineTo(x, y);
    }
    p1
      ..lineTo(size.width, baseH)
      ..close();
    canvas.drawPath(p1, Paint()..color = back);

    final p2 = Path()..moveTo(0, baseH);
    for (double x = 0; x <= size.width; x += 20) {
      final y = baseH - 12 - math.cos((x / 42.0) + scroll * math.pi * 3) * 7;
      p2.lineTo(x, y);
    }
    p2
      ..lineTo(size.width, baseH)
      ..close();
    canvas.drawPath(p2, Paint()..color = front);
  }

  void _drawRoad(Canvas canvas, Size size, double scroll, {bool stationary = false}) {
    final roadTop = size.height * 0.75;
    canvas.drawRect(
      Rect.fromLTWH(0, roadTop, size.width, size.height - roadTop),
      Paint()..color = const Color(0xFF334155),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, roadTop, size.width, 3),
      Paint()..color = const Color(0xFF64748B),
    );
    final dashPaint = Paint()
      ..color = RunnerPalette.goldAccent.withValues(alpha: 0.9)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    final offset = stationary ? 0.0 : (scroll * 44.0) % 34.0;
    final midY = roadTop + (size.height - roadTop) * 0.52;
    for (double x = -34.0 + (34.0 - offset); x < size.width + 34; x += 34) {
      canvas.drawLine(Offset(x, midY), Offset(x + 16, midY), dashPaint);
    }
  }

  void _drawTree(Canvas canvas, Offset base, double scale, double sway) {
    canvas.drawRect(
      Rect.fromLTWH(base.dx - 2.5 * scale, base.dy - 18 * scale, 5 * scale, 18 * scale),
      Paint()..color = const Color(0xFF78350F),
    );
    canvas.drawCircle(
      Offset(base.dx + sway * 0.6, base.dy - 24 * scale),
      12 * scale,
      Paint()..color = const Color(0xFF15803D),
    );
    canvas.drawCircle(
      Offset(base.dx + sway - 5 * scale, base.dy - 18 * scale),
      9 * scale,
      Paint()..color = const Color(0xFF16A34A),
    );
  }

  void _drawVillageHut(Canvas canvas, Offset base, double scale) {
    canvas.drawRect(
      Rect.fromLTWH(base.dx - 16 * scale, base.dy - 18 * scale, 32 * scale, 18 * scale),
      Paint()..color = const Color(0xFFFEF3C7),
    );
    final roof = Path()
      ..moveTo(base.dx - 20 * scale, base.dy - 18 * scale)
      ..lineTo(base.dx, base.dy - 33 * scale)
      ..lineTo(base.dx + 20 * scale, base.dy - 18 * scale)
      ..close();
    canvas.drawPath(roof, Paint()..color = const Color(0xFFB45309));
    canvas.drawRect(
      Rect.fromLTWH(base.dx - 4 * scale, base.dy - 11 * scale, 8 * scale, 11 * scale),
      Paint()..color = const Color(0xFF78350F),
    );
  }

  void _drawMarketStall(Canvas canvas, Offset base, Color accent, Color bodyColor, {double scale = 1.0}) {
    final w = 44 * scale;
    final h = 32 * scale;
    canvas.drawRect(
      Rect.fromLTWH(base.dx - w / 2, base.dy - h, w, h),
      Paint()..color = bodyColor,
    );
    canvas.drawRect(
      Rect.fromLTWH(base.dx - w / 2, base.dy - h, w, h),
      Paint()
        ..color = accent.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    // Striped awning
    final awning = Path()
      ..moveTo(base.dx - w * 0.56, base.dy - h)
      ..lineTo(base.dx + w * 0.56, base.dy - h)
      ..lineTo(base.dx + w * 0.62, base.dy - h + 10 * scale)
      ..lineTo(base.dx - w * 0.62, base.dy - h + 10 * scale)
      ..close();
    canvas.drawPath(awning, Paint()..color = accent);
    // Shop counter shelf
    canvas.drawRect(
      Rect.fromLTWH(base.dx - w * 0.42, base.dy - 11 * scale, w * 0.84, 3 * scale),
      Paint()..color = const Color(0xFF92400E),
    );
  }

  void _drawVillageHome(Canvas canvas, Offset base) {
    canvas.drawRect(
      Rect.fromLTWH(base.dx - 32, base.dy - 40, 64, 40),
      Paint()..color = const Color(0xFFFFFBEB),
    );
    final roof = Path()
      ..moveTo(base.dx - 38, base.dy - 40)
      ..lineTo(base.dx, base.dy - 62)
      ..lineTo(base.dx + 38, base.dy - 40)
      ..close();
    canvas.drawPath(roof, Paint()..color = RunnerPalette.navyHeader);
    canvas.drawRect(
      Rect.fromLTWH(base.dx - 9, base.dy - 24, 18, 24),
      Paint()..color = const Color(0xFF92400E),
    );
    canvas.drawRect(
      Rect.fromLTWH(base.dx + 14, base.dy - 28, 12, 11),
      Paint()..color = const Color(0xFF93C5FD),
    );
  }

  void _drawPerson(
    Canvas canvas,
    Offset feet, {
    required Color shirtColor,
    required double armExtendX,
    required double armExtendY,
  }) {
    // Legs
    final legPaint = Paint()
      ..color = const Color(0xFF1E293B)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(feet.dx - 3, feet.dy), Offset(feet.dx - 3, feet.dy - 12), legPaint);
    canvas.drawLine(Offset(feet.dx + 3, feet.dy), Offset(feet.dx + 3, feet.dy - 12), legPaint);

    // Torso
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(feet.dx - 6, feet.dy - 27, 12, 16), const Radius.circular(4)),
      Paint()..color = shirtColor,
    );
    // Head
    canvas.drawCircle(Offset(feet.dx, feet.dy - 33), 5.5, Paint()..color = const Color(0xFFFDBA74));
    // Hair
    canvas.drawArc(
      Rect.fromCircle(center: Offset(feet.dx, feet.dy - 33), radius: 5.8),
      math.pi,
      math.pi,
      true,
      Paint()..color = const Color(0xFF1E293B),
    );
    // Arm reaching out
    canvas.drawLine(
      Offset(feet.dx + (armExtendX >= 0 ? 4 : -4), feet.dy - 23),
      Offset(feet.dx + armExtendX, feet.dy + armExtendY),
      Paint()
        ..color = shirtColor
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawParcel(Canvas canvas, Offset center, {double sizeScale = 1.0}) {
    final s = 12 * sizeScale;
    final rect = Rect.fromCenter(center: center, width: s * 1.2, height: s);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(2.5)),
      Paint()..color = const Color(0xFFD97706),
    );
    canvas.drawRect(
      Rect.fromCenter(center: center, width: 2.5 * sizeScale, height: s),
      Paint()..color = const Color(0xFFFEF3C7),
    );
  }

  void _drawMotorcycleAndRider(
    Canvas canvas,
    Offset centerBottom, {
    required double wheelAngle,
    required double bounceY,
    required bool hasParcelInBox,
    required double armReach,
  }) {
    canvas.save();
    canvas.translate(centerBottom.dx, centerBottom.dy + bounceY);

    const rearWheel = Offset(-18, 0);
    const frontWheel = Offset(20, 0);

    // Wheels + spokes
    _drawWheel(canvas, rearWheel, 10.5, wheelAngle);
    _drawWheel(canvas, frontWheel, 10.5, wheelAngle);

    // Motorcycle frame (royal blue & navy)
    final framePaint = Paint()
      ..color = RunnerPalette.royalBlue
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final chassis = Path()
      ..moveTo(-18, 0)
      ..lineTo(-8, -11)
      ..lineTo(10, -11)
      ..lineTo(16, -21)
      ..moveTo(10, -11)
      ..lineTo(20, 0);
    canvas.drawPath(chassis, framePaint);

    // Headlight beam
    canvas.drawCircle(const Offset(18, -19), 3.2, Paint()..color = RunnerPalette.goldAccent);

    // Delivery Box on carrier (navy/royal blue)
    final boxRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-28, -28, 17, 15),
      const Radius.circular(3.5),
    );
    canvas.drawRRect(boxRect, Paint()..color = RunnerPalette.navyDeep);
    canvas.drawRRect(
      boxRect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    if (hasParcelInBox) {
      canvas.drawRect(
        const Rect.fromLTWH(-24, -24, 9, 7),
        Paint()..color = const Color(0xFFF59E0B),
      );
    }

    // Rider seat + legs
    canvas.drawLine(
      const Offset(-8, -12),
      const Offset(4, -12),
      Paint()
        ..color = const Color(0xFF0F172A)
        ..strokeWidth = 4.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      const Offset(-1, -13),
      const Offset(4, -2),
      Paint()
        ..color = const Color(0xFF1E293B)
        ..strokeWidth = 4.5
        ..strokeCap = StrokeCap.round,
    );

    // Consistent Blue-Uniformed Rider Torso & Arms
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-6, -32, 12, 18), const Radius.circular(5)),
      Paint()..color = RunnerPalette.royalBlue,
    );
    // Reflective vest stripe
    canvas.drawRect(
      const Rect.fromLTWH(-6, -24, 12, 3.5),
      Paint()..color = RunnerPalette.goldAccent,
    );

    // Rider arm (handlebar normally, or reaching toward customer/shopkeeper)
    final armEnd = armReach.abs() > 0.05
        ? Offset(armReach > 0 ? 14 : -14, -25)
        : const Offset(13, -21);
    canvas.drawLine(
      const Offset(2, -27),
      armEnd,
      Paint()
        ..color = RunnerPalette.royalBlueDark
        ..strokeWidth = 3.6
        ..strokeCap = StrokeCap.round,
    );

    // Helmeted Head (white & royal blue helmet + visor)
    const headCenter = Offset(1.5, -39);
    canvas.drawCircle(headCenter, 6.8, Paint()..color = RunnerPalette.royalBlueDark);
    canvas.drawArc(
      Rect.fromCircle(center: headCenter, radius: 6.2),
      -0.35,
      1.1,
      true,
      Paint()..color = const Color(0xFFBAE6FD),
    );

    canvas.restore();
  }

  void _drawWheel(Canvas canvas, Offset c, double r, double angle) {
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4,
    );
    canvas.drawCircle(c, 2.2, Paint()..color = const Color(0xFF94A3B8));
    final spokePaint = Paint()
      ..color = const Color(0xFFCBD5E1)
      ..strokeWidth = 1.2;
    for (int i = 0; i < 4; i++) {
      final a = angle + i * (math.pi / 4);
      canvas.drawLine(
        Offset(c.dx + math.cos(a) * (r - 2.5), c.dy + math.sin(a) * (r - 2.5)),
        Offset(c.dx - math.cos(a) * (r - 2.5), c.dy - math.sin(a) * (r - 2.5)),
        spokePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GaonMitraScenePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.isOnline != isOnline;
  }
}
