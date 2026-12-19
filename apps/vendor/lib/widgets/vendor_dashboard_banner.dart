import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/vendor_theme.dart';

/// Single continuous 4-scene animated homepage banner for Gaon Dukaan (Vendor App),
/// matching the visual smoothness of Gaon Mitra while celebrating Gaon Dukaan's
/// forest-green, gold, and warm wheat storefront identity.
///
/// Scenes (each ~6s in a smooth 24s continuous loop):
/// 1. Rural Village Shop            (0.00 - 0.25)
/// 2. Shopkeeper Receives Order     (0.25 - 0.50)
/// 3. Shopkeeper Packs Products     (0.50 - 0.75)
/// 4. Gaon Mitra Collects Parcel    (0.75 - 1.00)
///
/// Pauses cleanly when the Orders tab is not visible, when the app is backgrounded,
/// when reduced-motion is preferred, or when the shop is closed (`!isStoreOnline`).
class VendorDashboardBanner extends StatefulWidget {
  /// Allows dedicated banner animation tests to tick under TestWidgetsFlutterBinding
  /// without stalling unrelated `pumpAndSettle()` regression tests.
  static bool enableAnimationInTests = false;

  final bool isStoreOnline;
  final bool isHindi;
  final bool isVisible;
  final double? debugProgress;

  const VendorDashboardBanner({
    super.key,
    required this.isStoreOnline,
    required this.isHindi,
    this.isVisible = true,
    this.debugProgress,
  });

  @override
  State<VendorDashboardBanner> createState() => _VendorDashboardBannerState();
}

class _VendorDashboardBannerState extends State<VendorDashboardBanner>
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
  void didUpdateWidget(covariant VendorDashboardBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.debugProgress != null) {
      _controller.stop();
      _controller.value = widget.debugProgress!.clamp(0.0, 1.0);
      return;
    }
    if (oldWidget.isStoreOnline != widget.isStoreOnline ||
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
    final shouldAnimate = widget.isStoreOnline && widget.isVisible && _appActive && !reduceMotion;
    if (shouldAnimate && (!inWidgetTest || VendorDashboardBanner.enableAnimationInTests)) {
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
    final isDark = VendorPalette.isDark(context);
    final isOnline = widget.isStoreOnline;

    return LayoutBuilder(
      builder: (context, constraints) {
        final bannerHeight = constraints.maxWidth >= 600 ? 124.0 : 102.0;
        return Semantics(
          label: widget.isHindi
              ? 'गाँव दुकान एनिमेटेड स्टोरी बैनर'
              : 'Gaon Dukaan animated village shop story banner',
          child: Container(
            key: const Key('vendor_orders_banner'),
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark
                    ? VendorPalette.darkBorder
                    : (isOnline
                        ? VendorPalette.forestMid.withValues(alpha: 0.45)
                        : VendorPalette.wheatBorder),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: VendorPalette.forestDeep.withValues(alpha: isDark ? 0.25 : 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: SizedBox(
                height: bannerHeight,
                width: double.infinity,
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) {
                        return CustomPaint(
                          painter: _GaonDukaanScenePainter(
                            progress: _controller.value,
                            isOnline: isOnline,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GaonDukaanScenePainter extends CustomPainter {
  final double progress;
  final bool isOnline;

  _GaonDukaanScenePainter({
    required this.progress,
    required this.isOnline,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (!isOnline) {
      _paintClosedShopDusk(canvas, size);
      return;
    }

    final sceneFloat = (progress * 4.0) % 4.0;
    final sceneIdx = sceneFloat.floor();
    final localT = sceneFloat - sceneIdx;

    // Smooth horizontal ease-in-out slide across adjacent scenes in the final 14%
    const transitionStart = 0.86;
    if (localT >= transitionStart) {
      final blend = ((localT - transitionStart) / (1.0 - transitionStart)).clamp(0.0, 1.0);
      final ease = Curves.easeInOutCubic.transform(blend);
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

  void _paintClosedShopDusk(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final skyPaint = Paint()
      ..shader = const LinearGradient(
        colors: [VendorPalette.forestDeep, Color(0xFF15382B), Color(0xFF214E3D)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), skyPaint);

    // Subtle stars & crescent moon
    final starPaint = Paint()..color = const Color(0xFFFEF3C7).withValues(alpha: 0.72);
    for (int i = 0; i < 10; i++) {
      canvas.drawCircle(Offset(w * (0.08 + i * 0.095), h * (0.14 + (i % 3) * 0.11)), 1.3, starPaint);
    }
    canvas.drawCircle(Offset(w * 0.84, h * 0.24), 10, Paint()..color = const Color(0xFFFDE68A));
    canvas.drawCircle(Offset(w * 0.865, h * 0.21), 8.5, Paint()..color = const Color(0xFF15382B));

    // Calm hills & road
    final roadTop = h * 0.78;
    _drawRollingHills(canvas, w, roadTop, const Color(0xFF0E291F), const Color(0xFF14382B));
    canvas.drawRect(Rect.fromLTWH(0, roadTop, w, h - roadTop), Paint()..color = const Color(0xFF1F2D27));

    // Closed shutters shopfront + warm lantern
    final shopX = w * 0.5;
    _drawStorefrontStructure(
      canvas,
      shopX,
      roadTop,
      scale: math.min(w / 320, h / 102).clamp(0.75, 1.15),
      shutterClosed: true,
      swayPhase: 0.0,
      lanternGlow: 1.0,
    );
  }

  void _paintScene(Canvas canvas, Size size, int sceneIdx, double t) {
    switch (sceneIdx) {
      case 0:
        _paintScene1VillageShop(canvas, size, t);
        break;
      case 1:
        _paintScene2ReceiveOrder(canvas, size, t);
        break;
      case 2:
        _paintScene3PackParcel(canvas, size, t);
        break;
      default:
        _paintScene4PartnerPickup(canvas, size, t);
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // SCENE 1: Rural Village Shop — sun-warmed morning, swaying awning & buntings
  // ---------------------------------------------------------------------------
  void _paintScene1VillageShop(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    final roadTop = h * 0.79;
    final sc = (h / 104).clamp(0.82, 1.25);

    _drawMorningSkyAndSun(canvas, w, h, t);
    _drawRollingHills(canvas, w, roadTop, const Color(0xFF1F5D42), const Color(0xFF2D7A56));

    // Golden wheat field stripes at sides
    _drawWheatStalks(canvas, w * 0.06, roadTop, t, count: 4);
    _drawWheatStalks(canvas, w * 0.89, roadTop, t + 0.4, count: 4);

    // Village swaying trees
    final sway = math.sin(t * math.pi * 4) * 2.4;
    _drawTree(canvas, w * 0.16, roadTop, sway, 38 * sc);
    _drawTree(canvas, w * 0.84, roadTop, -sway * 0.8, 42 * sc);

    // Earth road & path stones
    _drawVillageRoad(canvas, w, h, roadTop);

    // Inviting open rural shop centered nicely
    final shopCenterX = w * 0.5;
    _drawStorefrontStructure(
      canvas,
      shopCenterX,
      roadTop,
      scale: sc,
      shutterClosed: false,
      swayPhase: t * math.pi * 4,
      lanternGlow: 0.65 + 0.35 * math.sin(t * math.pi * 6),
    );

    // Friendly Shopkeeper waving welcome at counter
    final waveAngle = math.sin(t * math.pi * 6) * 0.35;
    _drawShopkeeper(
      canvas,
      shopCenterX + 2 * sc,
      roadTop - 6 * sc,
      scale: sc * 0.82,
      headTilt: math.sin(t * math.pi * 2) * 0.06,
      rightArmAngle: -1.15 + waveAngle,
      leftArmAngle: 0.25,
    );
  }

  // ---------------------------------------------------------------------------
  // SCENE 2: Shopkeeper Receiving an Online Order — chime rings & happy tap
  // ---------------------------------------------------------------------------
  void _paintScene2ReceiveOrder(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    final sc = (h / 104).clamp(0.82, 1.25);

    // Warm cream & forest interior wall
    final wallPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFFFAF1DC), Color(0xFFF3E6CA)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), wallPaint);

    // Forest-green wainscot trim & shelves
    canvas.drawRect(Rect.fromLTWH(0, h * 0.64, w, h * 0.36), Paint()..color = const Color(0xFFE7F2EB));
    _drawInteriorShelves(canvas, w * 0.14, h * 0.14, w * 0.34, h * 0.44);
    _drawInteriorShelves(canvas, w * 0.62, h * 0.14, w * 0.30, h * 0.44);

    // Wooden shop counter across lower third
    final counterY = h * 0.68;
    _drawWoodenCounter(canvas, w, h, counterY);

    // Shopkeeper behind counter leaning cheerfully toward smartphone
    final lean = math.sin(math.min(1.0, t * 2) * math.pi * 0.5) * 0.06;
    final armTap = math.sin(t * math.pi * 4) * 0.18;
    _drawShopkeeper(
      canvas,
      w * 0.40,
      counterY + 2 * sc,
      scale: sc * 1.05,
      headTilt: lean,
      rightArmAngle: -0.45 + armTap,
      leftArmAngle: 0.35,
    );

    // Smartphone on wooden dock on counter (right-center)
    final phoneX = w * 0.63;
    final phoneY = counterY - 2 * sc;
    _drawOrderAlertSmartphone(canvas, phoneX, phoneY, sc, t);

    // Order tally notebook on left of counter
    canvas.save();
    canvas.translate(w * 0.23, counterY - 3 * sc);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(-14 * sc, -6 * sc, 28 * sc, 8 * sc), const Radius.circular(2)),
      Paint()..color = VendorPalette.forestHeader,
    );
    canvas.drawRect(Rect.fromLTWH(-12 * sc, -7 * sc, 24 * sc, 2.5 * sc), Paint()..color = Colors.white);
    canvas.restore();
  }

  // ---------------------------------------------------------------------------
  // SCENE 3: Shopkeeper Packing the Ordered Products — items -> fold -> seal
  // ---------------------------------------------------------------------------
  void _paintScene3PackParcel(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    final sc = (h / 104).clamp(0.82, 1.25);

    // Soft mint-cream back wall with subtle rural shop shelves
    final wallPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFFF6EFE0), Color(0xFFE8F3EC)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), wallPaint);
    _drawInteriorShelves(canvas, w * 0.08, h * 0.10, w * 0.28, h * 0.44);
    _drawInteriorShelves(canvas, w * 0.66, h * 0.10, w * 0.26, h * 0.44);

    final counterY = h * 0.72;
    _drawWoodenCounter(canvas, w, h, counterY);

    // Animation timeline within 6s:
    // 0.00 - 0.30: Item 1 placed in box
    // 0.30 - 0.56: Item 2 placed in box
    // 0.56 - 0.76: Box flaps fold closed smoothly
    // 0.76 - 1.00: Tape seals & Gaon Dukaan seal badge pops cleanly
    final item1T = (t / 0.30).clamp(0.0, 1.0);
    final item2T = ((t - 0.28) / 0.28).clamp(0.0, 1.0);
    final flapClose = ((t - 0.55) / 0.20).clamp(0.0, 1.0);
    final sealT = ((t - 0.74) / 0.20).clamp(0.0, 1.0);

    // Shopkeeper reaching smoothly during packing
    final activeMotion = math.sin(t * math.pi * 6);
    _drawShopkeeper(
      canvas,
      w * 0.35,
      counterY + 2 * sc,
      scale: sc * 1.02,
      headTilt: 0.06,
      rightArmAngle: flapClose < 0.1 ? (-0.25 + activeMotion * 0.25) : -0.65,
      leftArmAngle: flapClose < 0.1 ? (0.45 - activeMotion * 0.22) : 0.65,
    );

    final boxX = w * 0.56;
    final boxY = counterY - 2 * sc;
    final boxW = 36 * sc;
    final boxH = 26 * sc;

    // Animated grocery items arcing cleanly into open box
    if (item1T < 0.96) {
      final ease1 = Curves.easeInOutCubic.transform(item1T);
      final ix = _lerp(w * 0.43, boxX - 4 * sc, ease1);
      final iy = _lerp(boxY - 4 * sc, boxY - 12 * sc, ease1) - math.sin(ease1 * math.pi) * 18 * sc;
      _drawGroceryJar(canvas, ix, iy, sc, const Color(0xFF16A34A), const Color(0xFFFACC15));
    }
    if (item2T < 0.96) {
      final ease2 = Curves.easeInOutCubic.transform(item2T);
      final ix = _lerp(w * 0.72, boxX + 5 * sc, ease2);
      final iy = _lerp(boxY - 4 * sc, boxY - 12 * sc, ease2) - math.sin(ease2 * math.pi) * 20 * sc;
      _drawGroceryCarton(canvas, ix, iy, sc, const Color(0xFFEA580C));
    }

    // Packing box body + folding flaps + sealing tape + green seal badge
    _drawAnimatedPackingBox(canvas, boxX, boxY, boxW, boxH, sc, flapClose, sealT);
  }

  // ---------------------------------------------------------------------------
  // SCENE 4: Gaon Mitra Delivery Partner Collecting the Parcel — handover & ride
  // ---------------------------------------------------------------------------
  void _paintScene4PartnerPickup(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    final roadTop = h * 0.79;
    final sc = (h / 104).clamp(0.82, 1.25);

    _drawMorningSkyAndSun(canvas, w, h, t);
    _drawRollingHills(canvas, w, roadTop, const Color(0xFF1B5A40), const Color(0xFF287553));

    final sway = math.sin(t * math.pi * 4) * 2.0;
    _drawTree(canvas, w * 0.68, roadTop, sway, 38 * sc);
    _drawTree(canvas, w * 0.90, roadTop, -sway * 0.8, 34 * sc);
    _drawVillageRoad(canvas, w, h, roadTop);

    // Shop on the left side
    final shopX = w * 0.24;
    _drawStorefrontStructure(
      canvas,
      shopX,
      roadTop,
      scale: sc * 0.92,
      shutterClosed: false,
      swayPhase: t * math.pi * 4,
      lanternGlow: 0.7,
    );

    // Arrival (0.00-0.34), Handover (0.34-0.66), Departure (0.66-1.00)
    final double riderX;
    final double wheelRot;
    final double bounce;
    final double leanAngle;
    bool holdingParcel = false;
    bool parcelInCarrier = false;

    if (t < 0.34) {
      final p = Curves.easeOutCubic.transform(t / 0.34);
      riderX = _lerp(w * 1.10, w * 0.56, p);
      wheelRot = t * math.pi * 12;
      bounce = math.sin(t * math.pi * 12) * 0.8 * (1.0 - p);
      leanAngle = -0.04 * (1.0 - p);
    } else if (t < 0.66) {
      riderX = w * 0.56;
      wheelRot = 0.0;
      bounce = 0.0;
      leanAngle = 0.0;
      final hp = (t - 0.34) / 0.32;
      holdingParcel = hp >= 0.45 && hp < 0.88;
      parcelInCarrier = hp >= 0.88;
    } else {
      final p = Curves.easeInQuad.transform((t - 0.66) / 0.34);
      riderX = _lerp(w * 0.56, w * 1.15, p);
      wheelRot = (t - 0.66) * math.pi * 18;
      bounce = math.sin((t - 0.66) * math.pi * 16) * 1.0;
      leanAngle = 0.045;
      parcelInCarrier = true;
    }

    // Shopkeeper handing over packed parcel cleanly to Gaon Mitra
    final shopkeeperRightArm = t < 0.34
        ? -0.45
        : (t < 0.66 ? -0.95 : -1.25 + math.sin(t * math.pi * 10) * 0.35);
    _drawShopkeeper(
      canvas,
      shopX + 28 * sc,
      roadTop - 3 * sc,
      scale: sc * 0.78,
      headTilt: 0.04,
      rightArmAngle: shopkeeperRightArm,
      leftArmAngle: 0.25,
    );

    // Flying / handed parcel arc before rider stows it
    if (t >= 0.20 && t < 0.60) {
      final handT = ((t - 0.34) / 0.22).clamp(0.0, 1.0);
      final px = _lerp(shopX + 36 * sc, w * 0.56 - 4 * sc, Curves.easeInOut.transform(handT));
      final py = _lerp(roadTop - 22 * sc, roadTop - 28 * sc, handT) - math.sin(handT * math.pi) * 8 * sc;
      _drawSealedMiniParcel(canvas, px, py, sc * 0.9);
    }

    // Gaon Mitra delivery partner on signature blue motorcycle
    _drawGaonMitraRider(
      canvas,
      riderX,
      roadTop + 1,
      scale: sc * 0.84,
      wheelRot: wheelRot,
      bounce: bounce,
      leanAngle: leanAngle,
      parcelInCarrier: parcelInCarrier,
      headlightActive: t >= 0.66,
      armReach: t >= 0.36 && t < 0.64,
      holdingParcel: holdingParcel,
    );
  }

  // ===========================================================================
  // Reusable Painter Primitives
  // ===========================================================================

  double _lerp(double a, double b, double t) => a + (b - a) * t;

  void _drawMorningSkyAndSun(Canvas canvas, double w, double h, double t) {
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF0E402E), Color(0xFF15573F), Color(0xFFF6EFE0)],
        stops: [0.0, 0.45, 1.0],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), skyPaint);

    // Rising morning sun softly glowing
    final sunX = w * 0.18;
    final sunY = h * (0.28 + math.sin(t * math.pi * 2) * 0.02);
    canvas.drawCircle(
      Offset(sunX, sunY),
      20,
      Paint()..color = const Color(0xFFFDE68A).withValues(alpha: 0.25),
    );
    canvas.drawCircle(Offset(sunX, sunY), 10, Paint()..color = const Color(0xFFFBBF24));

    // Gently drifting soft clouds
    final cOffset = (t * 28) % (w + 80);
    _drawCloud(canvas, (w * 0.35 + cOffset) % (w + 60) - 30, h * 0.19, 0.85);
    _drawCloud(canvas, (w * 0.78 + cOffset * 0.7) % (w + 60) - 30, h * 0.25, 0.65);
  }

  void _drawCloud(Canvas canvas, double x, double y, double s) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.28);
    canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: 34 * s, height: 14 * s), p);
    canvas.drawCircle(Offset(x - 10 * s, y + 2 * s), 7 * s, p);
    canvas.drawCircle(Offset(x + 11 * s, y + 2 * s), 8 * s, p);
  }

  void _drawRollingHills(Canvas canvas, double w, double roadTop, Color back, Color front) {
    final pBack = Path()
      ..moveTo(0, roadTop)
      ..lineTo(0, roadTop - 22)
      ..quadraticBezierTo(w * 0.25, roadTop - 38, w * 0.55, roadTop - 18)
      ..quadraticBezierTo(w * 0.82, roadTop - 34, w, roadTop - 16)
      ..lineTo(w, roadTop)
      ..close();
    canvas.drawPath(pBack, Paint()..color = back);

    final pFront = Path()
      ..moveTo(0, roadTop)
      ..lineTo(0, roadTop - 12)
      ..quadraticBezierTo(w * 0.32, roadTop - 24, w * 0.65, roadTop - 10)
      ..quadraticBezierTo(w * 0.86, roadTop - 20, w, roadTop - 9)
      ..lineTo(w, roadTop)
      ..close();
    canvas.drawPath(pFront, Paint()..color = front);
  }

  void _drawVillageRoad(Canvas canvas, double w, double h, double roadTop) {
    canvas.drawRect(
      Rect.fromLTWH(0, roadTop, w, h - roadTop),
      Paint()..color = const Color(0xFF8C7250),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, roadTop, w, 2.5),
      Paint()..color = VendorPalette.goldAccent.withValues(alpha: 0.7),
    );
    // Cobble/path dashes
    final stone = Paint()..color = const Color(0xFFD6C4A3).withValues(alpha: 0.45);
    for (double x = 14; x < w; x += 28) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, roadTop + (h - roadTop) * 0.45, 11, 2.5), const Radius.circular(1.2)),
        stone,
      );
    }
  }

  void _drawWheatStalks(Canvas canvas, double baseX, double groundY, double t, {int count = 4}) {
    final p = Paint()
      ..color = VendorPalette.goldAccent.withValues(alpha: 0.85)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    for (int i = 0; i < count; i++) {
      final x = baseX + i * 7.5;
      final sway = math.sin(t * math.pi * 4 + i * 0.7) * 2.5;
      canvas.drawLine(Offset(x, groundY), Offset(x + sway, groundY - 17), p);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x + sway, groundY - 19), width: 4.5, height: 7.5),
        Paint()..color = VendorPalette.goldAccent,
      );
    }
  }

  void _drawTree(Canvas canvas, double x, double groundY, double sway, double h) {
    canvas.drawRect(
      Rect.fromLTWH(x - 3, groundY - h * 0.48, 6, h * 0.48),
      Paint()..color = const Color(0xFF5D4037),
    );
    canvas.drawCircle(Offset(x + sway, groundY - h * 0.62), h * 0.34, Paint()..color = const Color(0xFF15803D));
    canvas.drawCircle(Offset(x - h * 0.16 + sway, groundY - h * 0.54), h * 0.24, Paint()..color = const Color(0xFF22C55E));
    canvas.drawCircle(Offset(x + h * 0.16 + sway, groundY - h * 0.54), h * 0.24, Paint()..color = const Color(0xFF16A34A));
  }

  void _drawStorefrontStructure(
    Canvas canvas,
    double cx,
    double groundY, {
    required double scale,
    required bool shutterClosed,
    required double swayPhase,
    required double lanternGlow,
  }) {
    canvas.save();
    canvas.translate(cx, groundY);
    canvas.scale(scale, scale);

    // Cream stucco wall body
    const wallW = 104.0;
    const wallH = 54.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-wallW / 2, -wallH, wallW, wallH), const Radius.circular(3)),
      Paint()..color = const Color(0xFFFFF8E8),
    );
    canvas.drawRect(
      const Rect.fromLTWH(-wallW / 2, -5, wallW, 5),
      Paint()..color = VendorPalette.forestHeader,
    );

    // Interior doorway / open counter
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-38, -36, 76, 31), const Radius.circular(2)),
      Paint()..color = shutterClosed ? const Color(0xFF334155) : const Color(0xFF1E3A2F),
    );

    if (shutterClosed) {
      // Ribbed closed steel shutter
      final ribPaint = Paint()
        ..color = const Color(0xFF64748B)
        ..strokeWidth = 1.2;
      for (double y = -33; y < -5; y += 4.5) {
        canvas.drawLine(Offset(-36, y), Offset(36, y), ribPaint);
      }
    } else {
      // Interior stocked jars & crates visible behind counter
      final jarColors = [
        const Color(0xFFF59E0B),
        const Color(0xFFEF4444),
        const Color(0xFF22C55E),
        const Color(0xFF38BDF8),
        const Color(0xFFF97316),
      ];
      for (int i = 0; i < jarColors.length; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(-32 + i * 13.5, -31, 9, 10), const Radius.circular(2)),
          Paint()..color = jarColors[i],
        );
      }
      // Front counter ledge & produce baskets
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-42, -13, 84, 8), const Radius.circular(2)),
        Paint()..color = const Color(0xFF8B5A2B),
      );
      canvas.drawOval(Rect.fromCenter(center: const Offset(-26, -3), width: 16, height: 8), Paint()..color = const Color(0xFFB45309));
      canvas.drawCircle(const Offset(-28, -5), 3, Paint()..color = const Color(0xFFEF4444));
      canvas.drawCircle(const Offset(-24, -5), 3, Paint()..color = const Color(0xFF22C55E));
    }

    // Forest-green & cream striped canopy awning (subtle sway on front scallops)
    final ripple = math.sin(swayPhase) * 0.9;
    final roofPath = Path()
      ..moveTo(-58, -wallH + 4)
      ..lineTo(-48, -wallH - 12)
      ..lineTo(48, -wallH - 12)
      ..lineTo(58, -wallH + 4)
      ..close();
    canvas.drawPath(roofPath, Paint()..color = VendorPalette.forestHeader);

    // Striped awning scallops (alternating forest green & gold/cream)
    for (int i = 0; i < 6; i++) {
      final sx = -54.0 + i * 18.0;
      final isGold = i.isEven;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(sx, -wallH + 3, 18, 9 + (i.isOdd ? ripple : -ripple)),
          bottomLeft: const Radius.circular(6),
          bottomRight: const Radius.circular(6),
        ),
        Paint()..color = isGold ? VendorPalette.goldAccent : const Color(0xFFFFFCF5),
      );
    }

    // Hanging shop signboard crest
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-24, -wallH - 17, 48, 9), const Radius.circular(3)),
      Paint()..color = VendorPalette.forestDeep,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-22, -wallH - 15.5, 44, 6), const Radius.circular(2)),
      Paint()..color = VendorPalette.goldAccent,
    );

    // Warm hanging lantern on left beam
    canvas.drawCircle(
      const Offset(-46, -wallH + 17),
      7,
      Paint()..color = const Color(0xFFFBBF24).withValues(alpha: 0.25 * lanternGlow),
    );
    canvas.drawCircle(const Offset(-46, -wallH + 17), 3, Paint()..color = const Color(0xFFFDE68A));

    canvas.restore();
  }

  void _drawShopkeeper(
    Canvas canvas,
    double x,
    double baseY, {
    required double scale,
    required double headTilt,
    required double rightArmAngle,
    required double leftArmAngle,
  }) {
    canvas.save();
    canvas.translate(x, baseY);
    canvas.scale(scale, scale);

    // Kurta torso + Gaon Dukaan forest-green apron
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-9, -24, 18, 22), const Radius.circular(5)),
      Paint()..color = const Color(0xFFFFF8E8),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-7, -21, 14, 19), const Radius.circular(3)),
      Paint()..color = VendorPalette.forestHeader,
    );
    // Gold apron strap/pocket accent
    canvas.drawRect(const Rect.fromLTWH(-4, -12, 8, 4), Paint()..color = VendorPalette.goldAccent);

    // Articulated arms
    final armPaint = Paint()
      ..color = const Color(0xFFD99B66)
      ..strokeWidth = 3.6
      ..strokeCap = StrokeCap.round;

    canvas.save();
    canvas.translate(-8, -20);
    canvas.rotate(leftArmAngle);
    canvas.drawLine(Offset.zero, const Offset(-6, 10), armPaint);
    canvas.restore();

    canvas.save();
    canvas.translate(8, -20);
    canvas.rotate(rightArmAngle);
    canvas.drawLine(Offset.zero, const Offset(8, 10), armPaint);
    canvas.restore();

    // Head with gentle tilt + friendly smile
    canvas.save();
    canvas.translate(0, -28);
    canvas.rotate(headTilt);
    canvas.drawCircle(Offset.zero, 7.2, Paint()..color = const Color(0xFFD99B66));
    // Hair / cap top
    canvas.drawArc(
      const Rect.fromLTWH(-7.2, -7.5, 14.4, 9),
      math.pi,
      math.pi,
      true,
      Paint()..color = const Color(0xFF1E293B),
    );
    // Eyes & smile
    canvas.drawCircle(const Offset(-2.3, -0.5), 0.9, Paint()..color = const Color(0xFF0F172A));
    canvas.drawCircle(const Offset(2.3, -0.5), 0.9, Paint()..color = const Color(0xFF0F172A));
    canvas.drawArc(
      const Rect.fromLTWH(-2.6, 1.0, 5.2, 3.0),
      0.15,
      math.pi - 0.3,
      false,
      Paint()
        ..color = const Color(0xFF7C2D12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.restore();

    canvas.restore();
  }

  void _drawInteriorShelves(Canvas canvas, double x, double y, double w, double h) {
    final framePaint = Paint()..color = const Color(0xFFA68B60).withValues(alpha: 0.45);
    canvas.drawRect(Rect.fromLTWH(x, y + h * 0.45, w, 3), framePaint);
    canvas.drawRect(Rect.fromLTWH(x, y + h * 0.92, w, 3), framePaint);

    final colors = [
      VendorPalette.forestMid,
      VendorPalette.goldAccent,
      const Color(0xFFEA580C),
      VendorPalette.tealAction,
    ];
    for (int row = 0; row < 2; row++) {
      final base = y + (row == 0 ? h * 0.45 : h * 0.92);
      for (int c = 0; c < 4; c++) {
        final ix = x + 6 + c * (w * 0.23);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(ix, base - 12, 8, 12), const Radius.circular(1.8)),
          Paint()..color = colors[(row + c) % colors.length].withValues(alpha: 0.72),
        );
      }
    }
  }

  void _drawWoodenCounter(Canvas canvas, double w, double h, double counterY) {
    canvas.drawRect(Rect.fromLTWH(0, counterY, w, 6), Paint()..color = const Color(0xFF8B5A2B));
    canvas.drawRect(Rect.fromLTWH(0, counterY + 6, w, h - counterY - 6), Paint()..color = VendorPalette.forestHeader);
    canvas.drawRect(
      Rect.fromLTWH(0, counterY + 9, w, 2),
      Paint()..color = VendorPalette.goldAccent.withValues(alpha: 0.65),
    );
  }

  void _drawOrderAlertSmartphone(Canvas canvas, double x, double counterY, double sc, double t) {
    canvas.save();
    canvas.translate(x, counterY);
    canvas.scale(sc, sc);

    // Subtle chime bounce
    final chimeShake = math.sin(t * math.pi * 10) * 0.04;
    canvas.rotate(chimeShake);

    // Expanding emerald notification rings
    for (int r = 0; r < 2; r++) {
      final ringP = (t * 2.2 + r * 0.5) % 1.0;
      canvas.drawCircle(
        const Offset(0, -24),
        10 + ringP * 22,
        Paint()
          ..color = const Color(0xFF16A34A).withValues(alpha: (1.0 - ringP) * 0.42)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }

    // Smartphone frame & illuminated emerald/cream screen
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-12, -36, 24, 36), const Radius.circular(4)),
      Paint()..color = const Color(0xFF0F172A),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-10, -33, 20, 30), const Radius.circular(2.5)),
      Paint()..color = const Color(0xFFDCFCE7),
    );
    // Mini order header & animated checklist lines inside screen
    canvas.drawRect(const Rect.fromLTWH(-8.5, -31, 17, 5), Paint()..color = VendorPalette.forestHeader);
    final itemsVisible = ((t * 4.0).clamp(0.0, 3.0)).ceil();
    for (int idx = 0; idx < itemsVisible; idx++) {
      final ly = -23.0 + idx * 5.2;
      canvas.drawCircle(Offset(-6, ly + 1.5), 1.4, Paint()..color = const Color(0xFF16A34A));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(-3, ly, 10, 2.8), const Radius.circular(1)),
        Paint()..color = const Color(0xFF134B37).withValues(alpha: 0.7),
      );
    }

    // Golden bell alert badge popping at top-right of smartphone
    final bellScale = 0.88 + 0.16 * math.sin(t * math.pi * 8).abs();
    canvas.save();
    canvas.translate(10, -35);
    canvas.scale(bellScale, bellScale);
    canvas.drawCircle(Offset.zero, 6.2, Paint()..color = VendorPalette.goldAccent);
    canvas.drawCircle(const Offset(0, 1.8), 1.3, Paint()..color = Colors.white);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-2.6, -2.5, 5.2, 4), const Radius.circular(2)),
      Paint()..color = Colors.white,
    );
    canvas.restore();

    canvas.restore();
  }

  void _drawGroceryJar(Canvas canvas, double x, double y, double sc, Color lid, Color body) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(sc, sc);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-4.5, -8, 9, 10), const Radius.circular(2)), Paint()..color = body);
    canvas.drawRect(const Rect.fromLTWH(-4, -10.5, 8, 2.5), Paint()..color = lid);
    canvas.restore();
  }

  void _drawGroceryCarton(Canvas canvas, double x, double y, double sc, Color color) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(sc, sc);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-5, -10, 10, 12), const Radius.circular(1.8)), Paint()..color = color);
    canvas.drawRect(const Rect.fromLTWH(-3.5, -6, 7, 3), Paint()..color = Colors.white.withValues(alpha: 0.75));
    canvas.restore();
  }

  void _drawAnimatedPackingBox(
    Canvas canvas,
    double cx,
    double baseY,
    double w,
    double h,
    double sc,
    double flapClose,
    double sealT,
  ) {
    canvas.save();
    canvas.translate(cx, baseY);

    // Back inner wall
    canvas.drawRect(Rect.fromLTWH(-w / 2, -h, w, h * 0.4), Paint()..color = const Color(0xFFB4844A));
    // Front kraft body
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(-w / 2, -h * 0.75, w, h * 0.75), const Radius.circular(3)),
      Paint()..color = const Color(0xFFD9A86C),
    );
    canvas.drawRect(Rect.fromLTWH(-w / 2, -h * 0.75, w, 2), Paint()..color = const Color(0xFF9E6E36));

    // Animated folding flaps (angle sweeps from open outwards -> closed flat inward)
    final leftFlapAngle = _lerp(-1.95, 0.0, Curves.easeInOut.transform(flapClose));
    final rightFlapAngle = _lerp(1.95, 0.0, Curves.easeInOut.transform(flapClose));
    final flapPaint = Paint()..color = const Color(0xFFE7BC84);

    canvas.save();
    canvas.translate(-w / 2, -h * 0.75);
    canvas.rotate(leftFlapAngle);
    canvas.drawRect(Rect.fromLTWH(0, -3.5 * sc, w * 0.5, 3.5 * sc), flapPaint);
    canvas.restore();

    canvas.save();
    canvas.translate(w / 2, -h * 0.75);
    canvas.rotate(rightFlapAngle);
    canvas.drawRect(Rect.fromLTWH(-w * 0.5, -3.5 * sc, w * 0.5, 3.5 * sc), flapPaint);
    canvas.restore();

    // Gold packing tape sweeping cleanly once flaps close
    if (sealT > 0.02) {
      final tapeW = w * 0.85 * Curves.easeOut.transform(math.min(1.0, sealT * 1.4));
      canvas.drawRect(
        Rect.fromLTWH(-tapeW / 2, -h * 0.75 - 2.5 * sc, tapeW, 3.2 * sc),
        Paint()..color = VendorPalette.goldAccent,
      );
      canvas.drawRect(
        Rect.fromLTWH(-3 * sc, -h * 0.75, 6 * sc, 7 * sc * math.min(1.0, sealT * 1.4)),
        Paint()..color = VendorPalette.goldAccent,
      );
    }

    // Popping emerald Gaon Dukaan verification check seal
    if (sealT > 0.45) {
      final badgeP = ((sealT - 0.45) / 0.55).clamp(0.0, 1.0);
      final popScale = Curves.elasticOut.transform(badgeP);
      canvas.save();
      canvas.translate(0, -h * 0.36);
      canvas.scale(popScale, popScale);
      canvas.drawCircle(Offset.zero, 6.2 * sc, Paint()..color = VendorPalette.forestHeader);
      final tick = Path()
        ..moveTo(-2.5 * sc, 0)
        ..lineTo(-0.5 * sc, 2.2 * sc)
        ..lineTo(3.0 * sc, -2.0 * sc);
      canvas.drawPath(
        tick,
        Paint()
          ..color = const Color(0xFF86EFAC)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8 * sc
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    }

    canvas.restore();
  }

  void _drawSealedMiniParcel(Canvas canvas, double x, double y, double sc) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(sc, sc);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-7, -6, 14, 12), const Radius.circular(2)),
      Paint()..color = const Color(0xFFD9A86C),
    );
    canvas.drawRect(const Rect.fromLTWH(-7, -1, 14, 2.2), Paint()..color = VendorPalette.goldAccent);
    canvas.drawRect(const Rect.fromLTWH(-1.5, -6, 3, 12), Paint()..color = VendorPalette.forestHeader);
    canvas.restore();
  }

  void _drawGaonMitraRider(
    Canvas canvas,
    double x,
    double groundY, {
    required double scale,
    required double wheelRot,
    required double bounce,
    required double leanAngle,
    required bool parcelInCarrier,
    required bool headlightActive,
    required bool armReach,
    required bool holdingParcel,
  }) {
    canvas.save();
    canvas.translate(x, groundY + bounce);
    canvas.scale(scale, scale);
    canvas.rotate(leanAngle);

    // Soft road shadow
    canvas.drawOval(
      Rect.fromCenter(center: Offset(0, -bounce), width: 54, height: 7),
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );

    void drawWheel(double wx, double wy) {
      canvas.drawCircle(Offset(wx, wy), 9.5, Paint()..color = const Color(0xFF0F172A));
      canvas.drawCircle(
        Offset(wx, wy),
        5.8,
        Paint()
          ..color = const Color(0xFFCBD5E1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      final spokePaint = Paint()
        ..color = const Color(0xFF94A3B8)
        ..strokeWidth = 1.1;
      for (int s = 0; s < 4; s++) {
        final a = wheelRot + s * (math.pi / 2);
        canvas.drawLine(Offset(wx, wy), Offset(wx + math.cos(a) * 5.2, wy + math.sin(a) * 5.2), spokePaint);
      }
      canvas.drawCircle(Offset(wx, wy), 2.0, Paint()..color = const Color(0xFF1D4ED8));
    }

    drawWheel(-17, -9.5);
    drawWheel(18, -9.5);

    // Royal-blue motorcycle frame
    final framePath = Path()
      ..moveTo(-17, -9.5)
      ..lineTo(-3, -22)
      ..lineTo(11, -24)
      ..lineTo(18, -9.5);
    canvas.drawPath(
      framePath,
      Paint()
        ..color = const Color(0xFF1D4ED8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    // Rear delivery carrier + amber badge + parcel secured inside
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-27, -36, 16, 13), const Radius.circular(3)),
      Paint()..color = const Color(0xFF1E3A8A),
    );
    canvas.drawRect(const Rect.fromLTWH(-25, -31, 12, 3), Paint()..color = const Color(0xFFF59E0B));
    if (parcelInCarrier) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-23, -41, 9, 6), const Radius.circular(1.5)),
        Paint()..color = const Color(0xFFD9A86C),
      );
      canvas.drawRect(const Rect.fromLTWH(-23, -39, 9, 1.8), Paint()..color = VendorPalette.goldAccent);
    }

    // Warm yellow headlight & beam when departing
    if (headlightActive) {
      canvas.drawOval(
        Rect.fromLTWH(20, -29, 18, 9),
        Paint()..color = const Color(0xFFFEF08A).withValues(alpha: 0.35),
      );
    }
    canvas.drawCircle(const Offset(18, -26), 2.8, Paint()..color = const Color(0xFFFEF08A));

    // Gaon Mitra rider in royal-blue uniform & helmet
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-6, -39, 12, 16), const Radius.circular(4)),
      Paint()..color = const Color(0xFF1E40AF),
    );
    // Rider arm reaching toward shop counter vs holding handlebar
    canvas.drawLine(
      const Offset(4, -34),
      armReach ? const Offset(-10, -30) : const Offset(13, -29),
      Paint()
        ..color = const Color(0xFF3B82F6)
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
    if (holdingParcel) {
      _drawSealedMiniParcel(canvas, -11, -30, 0.72);
    }

    // Royal-blue helmet + visor
    canvas.drawCircle(const Offset(2, -45), 6.2, Paint()..color = const Color(0xFF1D4ED8));
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(2.5, -47.5, 5.2, 3.6), const Radius.circular(1.5)),
      Paint()..color = const Color(0xFF0F172A),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GaonDukaanScenePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.isOnline != isOnline;
  }
}
