import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Opens a focused live camera scanner for official UIDAI Aadhaar Secure QR codes.
class VendorAadhaarQrCameraScreen extends StatefulWidget {
  final bool isHindi;
  const VendorAadhaarQrCameraScreen({super.key, required this.isHindi});

  @override
  State<VendorAadhaarQrCameraScreen> createState() => _VendorAadhaarQrCameraScreenState();
}

class _VendorAadhaarQrCameraScreenState extends State<VendorAadhaarQrCameraScreen> {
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
  void dispose() {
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

    // Hold 1.6s when an auxiliary URL/old small QR is seen first so camera autofocus + zoom can lock dense Secure QR.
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
        backgroundColor: Colors.black,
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
      body: Stack(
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
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: GBColors.primary, width: 3),
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 36,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                isHi
                    ? 'आधार कार्ड के बड़े क्यूआर कोड को फ्रेम के अंदर रखें।'
                    : 'Align the large Aadhaar QR inside the square frame in bright light.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
