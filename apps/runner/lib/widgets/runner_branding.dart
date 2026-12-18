import 'package:flutter/material.dart';
import '../theme/runner_theme.dart';

/// Distinct Gaon Mitra emblem (deep navy crest with royal blue rim & rider icon).
class RunnerEmblem extends StatelessWidget {
  final double size;
  const RunnerEmblem({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [RunnerPalette.royalBlue, RunnerPalette.navyDeep],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.35),
          width: size >= 64 ? 2.2 : 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: size >= 64 ? 14 : 6,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Center(
        child: Icon(
          Icons.two_wheeler_rounded,
          color: Colors.white,
          size: size * 0.56,
        ),
      ),
    );
  }
}

/// Subtle rural highway & horizon vector backdrop painted inside navy AppBars.
class RunnerHeaderBackdrop extends StatelessWidget {
  const RunnerHeaderBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [RunnerPalette.navyDeep, RunnerPalette.navyHeader],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: IgnorePointer(
        child: CustomPaint(
          painter: _RunnerHeaderPainter(),
        ),
      ),
    );
  }
}

class _RunnerHeaderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final hillPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.05)
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.72)
      ..quadraticBezierTo(size.width * 0.25, size.height * 0.48, size.width * 0.55, size.height * 0.76)
      ..quadraticBezierTo(size.width * 0.80, size.height * 0.52, size.width, size.height * 0.70)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, hillPaint);

    final dashPaint = Paint()
      ..color = RunnerPalette.goldAccent.withValues(alpha: 0.22)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final y = size.height - 6;
    for (double x = 16; x < size.width - 20; x += 26) {
      canvas.drawLine(Offset(x, y), Offset(x + 12, y), dashPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
