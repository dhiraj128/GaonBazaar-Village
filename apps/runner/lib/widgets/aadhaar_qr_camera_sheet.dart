import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../theme/runner_theme.dart';

/// Screen 3: Fast, full-frame live camera QR scanner for Aadhaar QR codes.
/// Detection runs across the full frame; the visual box is purely an alignment guide.
class RunnerAadhaarQrCameraScreen extends StatefulWidget {
  final bool isHindi;
  const RunnerAadhaarQrCameraScreen({super.key, this.isHindi = false});

  @override
  State<RunnerAadhaarQrCameraScreen> createState() => _RunnerAadhaarQrCameraScreenState();
}

class _RunnerAadhaarQrCameraScreenState extends State<RunnerAadhaarQrCameraScreen>
    with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.unrestricted,
    cameraResolution: const Size(1280, 720),
    autoZoom: true,
  );
  bool _handled = false;
  bool _torchOn = false;
  Timer? _fallbackPopTimer;
  String? _pendingFallbackPayload;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_handled) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _controller.stop().catchError((_) {});
    } else if (state == AppLifecycleState.resumed) {
      _controller.start().catchError((_) {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fallbackPopTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _finishWithPayload(String payload) async {
    if (_handled) return;
    _handled = true;
    _fallbackPopTimer?.cancel();
    await _controller.stop().catchError((_) {});
    if (mounted) {
      Navigator.of(context).pop(payload);
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    final best = selectBestCameraAadhaarQr(
      capture.barcodes.map((b) => (rawValue: b.rawValue, rawBytes: b.rawBytes)),
    );
    if (best == null) return;

    if (best.isLikelySecureQr) {
      unawaited(_finishWithPayload(best.payload));
      return;
    }

    // Brief grace window so dense Secure QR wins if visible alongside a legacy/URL QR.
    _pendingFallbackPayload = best.payload;
    _fallbackPopTimer ??= Timer(const Duration(milliseconds: 600), () {
      if (!mounted || _handled) return;
      final fallback = _pendingFallbackPayload;
      if (fallback != null && fallback.isNotEmpty) {
        unawaited(_finishWithPayload(fallback));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: RunnerPalette.navyDeep,
        foregroundColor: Colors.white,
        title: Text(
          loc.tr('kyc_scanner_title'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          TextButton.icon(
            key: const Key('btn_scanner_flash'),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded, size: 20),
            label: Text(
              loc.tr('kyc_scanner_flash'),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            onPressed: () async {
              try {
                await _controller.toggleTorch();
                if (mounted) setState(() => _torchOn = !_torchOn);
              } catch (_) {}
            },
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          const boxSize = 256.0;
          final left = ((constraints.maxWidth - boxSize) / 2).clamp(0.0, constraints.maxWidth);
          final top = ((constraints.maxHeight - boxSize) / 2 - 24).clamp(24.0, constraints.maxHeight);
          final guideRect = Rect.fromLTWH(left, top, boxSize, boxSize);

          return Stack(
            children: [
              MobileScanner(
                controller: _controller,
                onDetect: _onDetect,
                errorBuilder: (context, error) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.videocam_off_rounded, color: Colors.white70, size: 48),
                          const SizedBox(height: 12),
                          Text(
                            loc.tr('kyc_scanner_unavailable'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white, fontSize: 14),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: Text(loc.tr('kyc_btn_back')),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              IgnorePointer(
                child: CustomPaint(
                  size: Size(constraints.maxWidth, constraints.maxHeight),
                  painter: _SquareQrCutoutPainter(scanWindow: guideRect),
                ),
              ),
              Positioned(
                left: 24,
                right: 24,
                bottom: 34,
                child: SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: RunnerPalette.navyDeep.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: RunnerPalette.goldAccent.withValues(alpha: 0.55)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          loc.tr('kyc_scanner_guide'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: RunnerPalette.goldAccent,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                loc.tr('kyc_scanner_status'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SquareQrCutoutPainter extends CustomPainter {
  final Rect scanWindow;
  _SquareQrCutoutPainter({required this.scanWindow});

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final hole = Path()..addRRect(RRect.fromRectAndRadius(scanWindow, const Radius.circular(16)));
    final overlay = Path.combine(PathOperation.difference, full, hole);
    canvas.drawPath(overlay, Paint()..color = Colors.black.withValues(alpha: 0.62));

    canvas.drawRRect(
      RRect.fromRectAndRadius(scanWindow, const Radius.circular(16)),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    const cornerLen = 26.0;
    final p = Paint()
      ..color = RunnerPalette.goldAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;

    final l = scanWindow.left;
    final t = scanWindow.top;
    final r = scanWindow.right;
    final b = scanWindow.bottom;

    canvas.drawPath(Path()..moveTo(l, t + cornerLen)..lineTo(l, t)..lineTo(l + cornerLen, t), p);
    canvas.drawPath(Path()..moveTo(r - cornerLen, t)..lineTo(r, t)..lineTo(r, t + cornerLen), p);
    canvas.drawPath(Path()..moveTo(l, b - cornerLen)..lineTo(l, b)..lineTo(l + cornerLen, b), p);
    canvas.drawPath(Path()..moveTo(r - cornerLen, b)..lineTo(r, b)..lineTo(r, b - cornerLen), p);
  }

  @override
  bool shouldRepaint(covariant _SquareQrCutoutPainter oldDelegate) =>
      oldDelegate.scanWindow != scanWindow;
}
