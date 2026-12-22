import 'dart:async';
import 'package:flutter/material.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../theme/vendor_theme.dart';
import 'vendor_media_tools.dart';

/// Screen 3: Fast, full-frame live camera QR scanner for Aadhaar QR codes.
/// Detection runs across the full frame; the visual box is purely an alignment guide.
class VendorAadhaarQrCameraScreen extends StatefulWidget {
  final bool isHindi;
  const VendorAadhaarQrCameraScreen({super.key, this.isHindi = false});

  @override
  State<VendorAadhaarQrCameraScreen> createState() => _VendorAadhaarQrCameraScreenState();
}

class _VendorAadhaarQrCameraScreenState extends State<VendorAadhaarQrCameraScreen>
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
        backgroundColor: VendorPalette.forestDeep,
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
              final next = await toggleVendorCameraTorch(_controller, _torchOn);
              if (mounted) setState(() => _torchOn = next);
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
          const VendorScannerOverlay(
            cutoutSize: Size(256, 256),
            borderRadius: 18,
            verticalOffset: -24,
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
                  color: VendorPalette.forestDeep.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: VendorPalette.goldAccent.withValues(alpha: 0.55)),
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
                            color: VendorPalette.goldAccent,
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
      ),
    );
  }
}
