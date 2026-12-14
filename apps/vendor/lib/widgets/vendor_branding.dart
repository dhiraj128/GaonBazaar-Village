import 'package:flutter/material.dart';
import '../theme/vendor_theme.dart';

/// Subtle ledger-ruled paper & farmland contour background that keeps all text sharp.
class VendorLedgerBackground extends StatelessWidget {
  final Widget child;
  const VendorLedgerBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = VendorPalette.isDark(context);
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(color: VendorPalette.pageBg(context)),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _LedgerTexturePainter(isDark: isDark),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _LedgerTexturePainter extends CustomPainter {
  final bool isDark;
  const _LedgerTexturePainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = (isDark ? Colors.white : const Color(0xFF7B6B46)).withValues(alpha: isDark ? 0.035 : 0.055)
      ..strokeWidth = 0.8;
    const stepY = 32.0;
    for (double y = stepY; y < size.height; y += stepY) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    final marginPaint = Paint()
      ..color = const Color(0xFFB45309).withValues(alpha: isDark ? 0.05 : 0.07)
      ..strokeWidth = 1.0;
    canvas.drawLine(const Offset(18, 0), Offset(18, size.height), marginPaint);
  }

  @override
  bool shouldRepaint(covariant _LedgerTexturePainter oldDelegate) => oldDelegate.isDark != isDark;
}

/// Deep forest-green rural village, farmland & shop header backdrop.
class VendorRuralHeaderBackdrop extends StatelessWidget {
  const VendorRuralHeaderBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [VendorPalette.forestDeep, VendorPalette.forestHeader, VendorPalette.forestMid],
        ),
      ),
      child: CustomPaint(
        painter: _RuralHeaderArtPainter(),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _RuralHeaderArtPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Distant farmland hills
    final hillBack = Paint()..color = Colors.white.withValues(alpha: 0.07);
    final hillPath = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.62)
      ..quadraticBezierTo(size.width * 0.28, size.height * 0.42, size.width * 0.58, size.height * 0.66)
      ..quadraticBezierTo(size.width * 0.82, size.height * 0.80, size.width, size.height * 0.56)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(hillPath, hillBack);

    // Subtle wheat & village silhouette on right edge (non-overlapping)
    final accentPaint = Paint()
      ..color = VendorPalette.goldAccent.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final baseX = size.width - 54;
    final baseY = size.height - 6;
    for (int i = 0; i < 3; i++) {
      final sx = baseX + (i * 13.0);
      canvas.drawLine(Offset(sx, baseY), Offset(sx - 4, baseY - 22), accentPaint);
      canvas.drawOval(Rect.fromCenter(center: Offset(sx - 5, baseY - 25), width: 6, height: 10), accentPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Compact rural shop badge illustration used in Profile header & About screen.
class VendorShopEmblem extends StatelessWidget {
  final double size;
  const VendorShopEmblem({super.key, this.size = 54});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [VendorPalette.forestDeep, VendorPalette.forestMid],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: VendorPalette.goldAccent.withValues(alpha: 0.7), width: 1.5),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(size * 0.24)),
              child: CustomPaint(
                size: Size(size, size * 0.35),
                painter: _RuralHeaderArtPainter(),
              ),
            ),
          ),
          Icon(Icons.storefront_rounded, color: VendorPalette.goldSoft, size: size * 0.52),
        ],
      ),
    );
  }
}
