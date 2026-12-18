import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../theme/runner_theme.dart';

/// Opens a focused live camera scanner for official UIDAI Aadhaar Secure QR codes
/// with a square cutout guide, corner brackets, and bounded scan window.
class RunnerAadhaarQrCameraScreen extends StatefulWidget {
  final bool isHindi;
  const RunnerAadhaarQrCameraScreen({super.key, required this.isHindi});

  @override
  State<RunnerAadhaarQrCameraScreen> createState() => _RunnerAadhaarQrCameraScreenState();
}

class _RunnerAadhaarQrCameraScreenState extends State<RunnerAadhaarQrCameraScreen>
    with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.normal,
    cameraResolution: const Size(1920, 1080),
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
    if (!_controller.value.hasCameraPermission) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _controller.stop();
    } else if (state == AppLifecycleState.resumed) {
      _controller.start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fallbackPopTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    final best = selectBestCameraAadhaarQr(
      capture.barcodes.map((b) => (rawValue: b.rawValue, rawBytes: b.rawBytes)),
    );
    if (best == null) return;

    if (best.isLikelySecureQr) {
      _fallbackPopTimer?.cancel();
      _handled = true;
      Navigator.of(context).pop(best.payload);
      return;
    }

    _pendingFallbackPayload = best.payload;
    _fallbackPopTimer ??= Timer(const Duration(milliseconds: 1600), () {
      if (!mounted || _handled) return;
      final fallback = _pendingFallbackPayload;
      if (fallback != null && fallback.isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(fallback);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isHi = widget.isHindi;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: RunnerPalette.navyDeep,
        foregroundColor: Colors.white,
        title: Text(
          isHi ? 'आधार क्यूआर स्कैन करें' : 'Scan Aadhaar QR',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
            tooltip: isHi ? 'फ़्लैशलाइट' : 'Torch',
            onPressed: () async {
              await _controller.toggleTorch();
              if (mounted) setState(() => _torchOn = !_torchOn);
            },
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          const boxSize = 250.0;
          final left = ((constraints.maxWidth - boxSize) / 2).clamp(0.0, constraints.maxWidth);
          final top = ((constraints.maxHeight - boxSize) / 2).clamp(0.0, constraints.maxHeight);
          final scanWindow = Rect.fromLTWH(left, top, boxSize, boxSize);

          return Stack(
            children: [
              MobileScanner(
                controller: _controller,
                scanWindow: scanWindow,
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
                            isHi
                                ? 'कैमरा उपलब्ध नहीं है या अनुमति अस्वीकृत है। आप क्यूआर फोटो या ई-आधार पीडीएफ अपलोड कर सकते हैं।'
                                : 'Camera is unavailable or permission was denied. You can upload a QR image or e-Aadhaar PDF instead.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white, fontSize: 14),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: Text(isHi ? 'वापस जाएं' : 'Go Back'),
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
                  painter: _SquareQrCutoutPainter(scanWindow: scanWindow),
                ),
              ),
              Positioned(
                left: 24,
                right: 24,
                bottom: 36,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    isHi
                        ? 'आधार कार्ड के बड़े क्यूआर कोड को चौकोर फ्रेम के अंदर रखें।'
                        : 'Align the large Aadhaar QR inside the square frame in bright light.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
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
