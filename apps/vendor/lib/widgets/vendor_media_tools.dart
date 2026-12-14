import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../state/vendor_state.dart';
import '../theme/vendor_theme.dart';

class VendorPricingCalculation {
  final double vendorPrice;
  final double? mrp;
  final double customerPrice;
  final double markup;
  final bool valid;
  final String ruleLabelEn;
  final String ruleLabelHi;

  const VendorPricingCalculation({
    required this.vendorPrice,
    required this.mrp,
    required this.customerPrice,
    required this.markup,
    required this.valid,
    required this.ruleLabelEn,
    required this.ruleLabelHi,
  });
}

Map<String, dynamic> _resolveVendorCategoryPricingRule(String? category) {
  final raw = (category ?? 'grocery').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  switch (raw) {
    case 'food':
    case 'preparedfood':
    case 'restaurant':
    case 'restaurants':
    case 'foodandrestaurants':
      return {'usesGrocery': false, 'pct': 2.0, 'maxCap': 10.0};
    case 'fashion':
    case 'clothing':
    case 'fashionandclothing':
    case 'footwear':
    case 'shoes':
      return {'usesGrocery': false, 'pct': 3.0, 'maxCap': 100.0};
    case 'mobiles':
    case 'mobilesandtablets':
    case 'smartphones':
    case 'phone':
    case 'phones':
      return {'usesGrocery': false, 'pct': 2.0, 'maxCap': 500.0};
    case 'laptops':
    case 'laptop':
    case 'laptopsandcomputers':
      return {'usesGrocery': false, 'pct': 2.0, 'maxCap': 1500.0};
    case 'electronics':
    case 'electronicsandtvs':
    case 'tv':
    case 'homeappliances':
    case 'appliances':
      return {'usesGrocery': false, 'pct': 3.0, 'maxCap': 1000.0};
    case 'mobileaccessories':
    case 'mobileacc':
      return {'usesGrocery': false, 'pct': 3.0, 'maxCap': 50.0};
    case 'beauty':
    case 'beautyproducts':
    case 'beautyandpersonalcare':
      return {'usesGrocery': false, 'pct': 2.0, 'maxCap': 30.0};
    default:
      return {'usesGrocery': true, 'pct': 0.0, 'maxCap': null};
  }
}

VendorPricingCalculation computeVendorPricingPreview(
  double vendorPrice,
  double? mrp, {
  String? category,
  double? markupPct,
  double? maxMarkupAmount,
  bool? usesExistingGroceryRules,
}) {
  if (vendorPrice <= 0) {
    return const VendorPricingCalculation(
      vendorPrice: 0,
      mrp: null,
      customerPrice: 0,
      markup: 0,
      valid: false,
      ruleLabelEn: 'Enter selling price > ₹0',
      ruleLabelHi: '₹0 से अधिक बिक्री मूल्य डालें',
    );
  }
  final v = (vendorPrice * 100).roundToDouble() / 100.0;
  final double? m = (mrp != null && mrp > 0) ? (mrp * 100).roundToDouble() / 100.0 : null;
  if (m != null && v > m) {
    return VendorPricingCalculation(
      vendorPrice: v,
      mrp: m,
      customerPrice: v,
      markup: 0,
      valid: false,
      ruleLabelEn: 'Selling price cannot exceed printed MRP (₹${m.toStringAsFixed(0)}).',
      ruleLabelHi: 'बिक्री मूल्य छपी MRP (₹${m.toStringAsFixed(0)}) से ज़्यादा नहीं हो सकता।',
    );
  }
  if (m != null && (m == 5.0 || m == 10.0)) {
    return VendorPricingCalculation(
      vendorPrice: v,
      mrp: m,
      customerPrice: v,
      markup: 0,
      valid: true,
      ruleLabelEn: 'Fixed ₹5/₹10 MRP item: ₹0 platform markup',
      ruleLabelHi: '₹5/₹10 MRP पैक: ₹0 प्लेटफ़ॉर्म मार्कअप',
    );
  }

  final fallback = _resolveVendorCategoryPricingRule(category);
  final bool useGrocery = usesExistingGroceryRules ??
      ((markupPct != null && markupPct > 0) ? false : (fallback['usesGrocery'] as bool));

  if (!useGrocery) {
    final double pct = markupPct ?? (fallback['pct'] as double);
    final double? cap = maxMarkupAmount ?? (fallback['maxCap'] as double?);
    double mk = ((v * pct / 100.0) * 100).roundToDouble() / 100.0;
    if (cap != null && mk > cap) mk = cap;
    double cp = ((v + mk) * 100).roundToDouble() / 100.0;
    if (m != null && cp > m) {
      cp = m;
      mk = ((cp - v) * 100).roundToDouble() / 100.0;
    }
    final pctLabel = pct == pct.roundToDouble() ? pct.toStringAsFixed(0) : pct.toStringAsFixed(1);
    final capLabel = cap != null ? ' (max ₹${cap.toStringAsFixed(0)})' : '';
    final capLabelHi = cap != null ? ' (अधिकतम ₹${cap.toStringAsFixed(0)})' : '';
    return VendorPricingCalculation(
      vendorPrice: v,
      mrp: m,
      customerPrice: cp,
      markup: mk,
      valid: true,
      ruleLabelEn: 'Category markup $pctLabel%$capLabel: +₹${mk.toStringAsFixed(mk == mk.roundToDouble() ? 0 : 2)}',
      ruleLabelHi: 'श्रेणी मार्कअप $pctLabel%$capLabelHi: +₹${mk.toStringAsFixed(mk == mk.roundToDouble() ? 0 : 2)}',
    );
  }

  if (m != null) {
    if (v < m) {
      final cp = math.min(v + 2.0, m);
      final mk = ((cp - v) * 100).roundToDouble() / 100.0;
      return VendorPricingCalculation(
        vendorPrice: v,
        mrp: m,
        customerPrice: cp,
        markup: mk,
        valid: true,
        ruleLabelEn: 'MRP item below MRP: +₹${mk.toStringAsFixed(mk == mk.roundToDouble() ? 0 : 2)} platform markup (capped at MRP)',
        ruleLabelHi: 'MRP से कम कीमत: +₹${mk.toStringAsFixed(mk == mk.roundToDouble() ? 0 : 2)} प्लेटफ़ॉर्म मार्कअप',
      );
    }
    return VendorPricingCalculation(
      vendorPrice: v,
      mrp: m,
      customerPrice: v,
      markup: 0,
      valid: true,
      ruleLabelEn: 'Sold at full MRP: ₹0 platform markup',
      ruleLabelHi: 'पूरी MRP पर बिक्री: ₹0 मार्कअप',
    );
  }
  final cp = ((v + 5.0) * 100).roundToDouble() / 100.0;
  return VendorPricingCalculation(
    vendorPrice: v,
    mrp: null,
    customerPrice: cp,
    markup: 5.0,
    valid: true,
    ruleLabelEn: 'Loose / Non-MRP item: +₹5 fixed platform markup',
    ruleLabelHi: 'खुला / बिना MRP सामान: +₹5 तय प्लेटफ़ॉर्म मार्कअप',
  );
}

class VendorSpokenQuery {
  final String rawText;
  final String productQuery;
  final String? suggestedUnit;

  const VendorSpokenQuery({
    required this.rawText,
    required this.productQuery,
    this.suggestedUnit,
  });
}

VendorSpokenQuery parseSpokenProductQuery(String spoken) {
  final trimmed = spoken.trim();
  if (trimmed.isEmpty) {
    return const VendorSpokenQuery(rawText: '', productQuery: '');
  }
  final reg = RegExp(
    r'(\d+(?:\.\d+)?)\s*(kg|kilo|kilogram|किलो|g|gm|gram|ग्राम|l|lt|ltr|litre|liter|लीटर|ml|मिली|pc|pcs|piece|पीस|pack|packet|पैकेट|dozen|दर्जन)(?=\s|$|[.,])',
    caseSensitive: false,
  );
  final match = reg.firstMatch(trimmed);
  if (match == null) {
    return VendorSpokenQuery(rawText: trimmed, productQuery: trimmed);
  }
  final numPart = match.group(1) ?? '';
  final rawUnit = (match.group(2) ?? '').toLowerCase();
  String canonicalUnit = rawUnit;
  if (rawUnit.contains('kilo') || rawUnit == 'kg' || rawUnit == 'किलो') {
    canonicalUnit = 'kg';
  } else if (rawUnit == 'g' || rawUnit == 'gm' || rawUnit == 'gram' || rawUnit == 'ग्राम') {
    canonicalUnit = 'g';
  } else if (rawUnit.startsWith('lit') || rawUnit == 'l' || rawUnit == 'lt' || rawUnit == 'ltr' || rawUnit == 'लीटर') {
    canonicalUnit = 'L';
  } else if (rawUnit == 'ml' || rawUnit == 'मिली') {
    canonicalUnit = 'ml';
  } else if (rawUnit.startsWith('pc') || rawUnit.startsWith('pi') || rawUnit == 'पीस') {
    canonicalUnit = 'piece';
  } else if (rawUnit.startsWith('pack') || rawUnit == 'पैकेट') {
    canonicalUnit = 'packet';
  } else if (rawUnit.startsWith('doz') || rawUnit == 'दर्जन') {
    canonicalUnit = 'dozen';
  }
  final cleanedQuery = trimmed
      .replaceRange(match.start, match.end, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return VendorSpokenQuery(
    rawText: trimmed,
    productQuery: cleanedQuery.isNotEmpty ? cleanedQuery : trimmed,
    suggestedUnit: '$numPart $canonicalUnit'.trim(),
  );
}

Future<VendorSpokenQuery?> showVendorVoiceSearchSheet(
  BuildContext context, {
  required bool isHindi,
}) async {
  return showModalBottomSheet<VendorSpokenQuery>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _VendorVoiceSearchSheet(isHindi: isHindi),
  );
}

class _VendorVoiceSearchSheet extends StatefulWidget {
  final bool isHindi;
  const _VendorVoiceSearchSheet({required this.isHindi});

  @override
  State<_VendorVoiceSearchSheet> createState() => _VendorVoiceSearchSheetState();
}

class _VendorVoiceSearchSheetState extends State<_VendorVoiceSearchSheet> {
  static const MethodChannel _channel = MethodChannel('com.gaonbazaar.vendor/voice');
  final TextEditingController _fallbackCtrl = TextEditingController();

  bool _listening = false;
  late String _langTag;
  String _partial = '';
  String? _statusNote;

  @override
  void initState() {
    super.initState();
    _langTag = widget.isHindi ? 'hi-IN' : 'en-IN';
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPartialResult' && mounted) {
        setState(() => _partial = (call.arguments ?? '').toString());
      }
    });
    _startListening();
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    if (_listening) {
      _channel.invokeMethod('cancelListening').catchError((_) {});
    }
    _fallbackCtrl.dispose();
    super.dispose();
  }

  Future<void> _startListening() async {
    if (!mounted) return;
    setState(() {
      _listening = true;
      _partial = '';
      _statusNote = null;
    });
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'startListening',
        {'languageTag': _langTag},
      );
      if (!mounted) return;
      setState(() => _listening = false);
      if (raw == null) return;
      if (raw['permissionDenied'] == true) {
        setState(() {
          _statusNote = widget.isHindi
              ? 'माइक की अनुमति नहीं मिली। नीचे टाइप करके भी खोज सकते हैं।'
              : 'Microphone permission denied. You can also type below.';
        });
        return;
      }
      if (raw['unavailable'] == true) {
        setState(() {
          _statusNote = widget.isHindi
              ? 'इस डिवाइस पर वॉइस सेवा उपलब्ध नहीं है — नीचे टाइप करें।'
              : 'On-device speech service is unavailable here — please type below.';
        });
        return;
      }
      if (raw['cancelled'] == true) return;
      final spoken = (raw['text'] ?? '').toString().trim();
      final speechDetected = raw['speechDetected'] != false;
      if (_isValidSpokenProductQuery(spoken, speechDetected: speechDetected)) {
        Navigator.of(context).pop(parseSpokenProductQuery(spoken));
        return;
      }
      final err = (raw['error'] ?? (spoken.isNotEmpty ? 'NO_MATCH' : '')).toString();
      setState(() {
        _statusNote = err == 'NO_MATCH' || err == 'TIMEOUT'
            ? (widget.isHindi ? 'आवाज़ साफ़ नहीं सुनाई दी। फिर से बोलें या नीचे टाइप करें।' : 'Did not catch that clearly. Tap Retry or type below.')
            : (widget.isHindi ? 'सुनने में समस्या आई ($err)। पुनः प्रयास करें।' : 'Voice capture notice ($err). Tap Retry or type below.');
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _listening = false;
        _statusNote = widget.isHindi
            ? 'वॉइस माइक इस प्लेटफ़ॉर्म पर उपलब्ध नहीं है — नीचे टाइप करके खोजें।'
            : 'Voice microphone is unavailable on this platform — type below to search.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _listening = false;
        _statusNote = widget.isHindi ? 'फिर से कोशिश करें या नीचे टाइप करें।' : 'Please retry or type below.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHi = widget.isHindi;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isHi ? 'बोलकर उत्पाद खोजें' : 'Voice Product Search',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'hi-IN', label: Text('हिंदी')),
                  ButtonSegment(value: 'en-IN', label: Text('EN')),
                ],
                selected: {_langTag},
                onSelectionChanged: (s) {
                  setState(() => _langTag = s.first);
                  _startListening();
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          CircleAvatar(
            radius: 34,
            backgroundColor: _listening ? GBColors.primary : Colors.grey.shade200,
            child: Icon(
              _listening ? Icons.mic : Icons.mic_none_rounded,
              color: _listening ? Colors.white : GBColors.primary,
              size: 32,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _listening
                ? (isHi ? 'सुन रहे हैं... उत्पाद का नाम बोलें (उदा: "5 किलो आलू" या "सरसों तेल")' : 'Listening... Speak product name (e.g. "5 kg potato" or "mustard oil")')
                : (_statusNote ?? (isHi ? 'तैयार' : 'Ready')),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _listening ? GBColors.primary : Colors.grey.shade700),
          ),
          if (_partial.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('"$_partial"', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(isHi ? 'रद्द करें' : 'Cancel'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _listening ? null : _startListening,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(isHi ? 'फिर से सुनें' : 'Retry'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _fallbackCtrl,
            textInputAction: TextInputAction.search,
            onSubmitted: (val) {
              if (val.trim().isNotEmpty) {
                Navigator.of(context).pop(parseSpokenProductQuery(val.trim()));
              }
            },
            decoration: InputDecoration(
              hintText: isHi ? 'या यहाँ लिखें (उदा: 2 लीटर सरसों तेल)' : 'Or type here (e.g. 2 L mustard oil)',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              suffixIcon: IconButton(
                icon: const Icon(Icons.arrow_forward, color: GBColors.primary),
                onPressed: () {
                  final v = _fallbackCtrl.text.trim();
                  if (v.isNotEmpty) Navigator.of(context).pop(parseSpokenProductQuery(v));
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

bool _isValidSpokenProductQuery(String spoken, {bool speechDetected = true}) {
  final clean = spoken.trim();
  if (clean.length < 2) return false;
  final compact = clean.toLowerCase().replaceAll(RegExp(r'[\s.,!?]+'), '');
  if (compact.length < 2) return false;
  const noiseFillers = {'uh', 'um', 'hmm', 'hm', 'mm', 'ok', 'ah', 'haan', 'हम्', 'हूँ', 'उम्'};
  if (noiseFillers.contains(compact)) return false;
  if (!speechDetected && clean.length < 3) return false;
  return true;
}

class VendorScannerOverlay extends StatelessWidget {
  final Size cutoutSize;
  final double borderRadius;
  final double verticalOffset;
  final Color accentColor;
  final Color backdropColor;

  const VendorScannerOverlay({
    super.key,
    required this.cutoutSize,
    this.borderRadius = 16,
    this.verticalOffset = -28,
    this.accentColor = VendorPalette.goldAccent,
    this.backdropColor = const Color(0x9E000000),
  });

  static Rect computeCutoutRect(Size viewport, Size requestedSize, {double verticalOffset = -28}) {
    final w = math.min(requestedSize.width, math.max(120.0, viewport.width - 40.0));
    final h = math.min(requestedSize.height, math.max(100.0, viewport.height - 140.0));
    final left = (viewport.width - w) / 2.0;
    final double top = ((viewport.height - h) / 2.0 + verticalOffset)
        .clamp(24.0, math.max(24.0, viewport.height - h - 24.0))
        .toDouble();
    return Rect.fromLTWH(left, top, w, h);
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          final rect = computeCutoutRect(size, cutoutSize, verticalOffset: verticalOffset);
          return CustomPaint(
            size: size,
            painter: VendorScanOverlayPainter(
              cutoutRect: rect,
              borderRadius: borderRadius,
              accentColor: accentColor,
              backdropColor: backdropColor,
            ),
          );
        },
      ),
    );
  }
}

class VendorScanOverlayPainter extends CustomPainter {
  final Rect cutoutRect;
  final double borderRadius;
  final Color accentColor;
  final Color backdropColor;

  const VendorScanOverlayPainter({
    required this.cutoutRect,
    required this.borderRadius,
    required this.accentColor,
    required this.backdropColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final holeRRect = RRect.fromRectAndRadius(cutoutRect, Radius.circular(borderRadius));
    final hole = Path()..addRRect(holeRRect);
    final dimmed = Path.combine(PathOperation.difference, full, hole);
    canvas.drawPath(dimmed, Paint()..color = backdropColor);

    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawRRect(holeRRect, borderPaint);

    // Bold corner L-guides
    const cornerLen = 24.0;
    final cornerPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round;

    final l = cutoutRect.left;
    final t = cutoutRect.top;
    final r = cutoutRect.right;
    final b = cutoutRect.bottom;

    // Top-left
    canvas.drawLine(Offset(l, t + cornerLen), Offset(l, t), cornerPaint);
    canvas.drawLine(Offset(l, t), Offset(l + cornerLen, t), cornerPaint);
    // Top-right
    canvas.drawLine(Offset(r - cornerLen, t), Offset(r, t), cornerPaint);
    canvas.drawLine(Offset(r, t), Offset(r, t + cornerLen), cornerPaint);
    // Bottom-left
    canvas.drawLine(Offset(l, b - cornerLen), Offset(l, b), cornerPaint);
    canvas.drawLine(Offset(l, b), Offset(l + cornerLen, b), cornerPaint);
    // Bottom-right
    canvas.drawLine(Offset(r - cornerLen, b), Offset(r, b), cornerPaint);
    canvas.drawLine(Offset(r, b - cornerLen), Offset(r, b), cornerPaint);
  }

  @override
  bool shouldRepaint(covariant VendorScanOverlayPainter oldDelegate) =>
      oldDelegate.cutoutRect != cutoutRect ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.backdropColor != backdropColor;
}

Future<bool> toggleVendorCameraTorch(MobileScannerController controller, bool currentState) async {
  try {
    await controller.toggleTorch();
    return !currentState;
  } catch (_) {
    return currentState;
  }
}

class VendorBarcodeScannerScreen extends StatefulWidget {
  final bool isHindi;
  const VendorBarcodeScannerScreen({super.key, required this.isHindi});

  @override
  State<VendorBarcodeScannerScreen> createState() => _VendorBarcodeScannerScreenState();
}

class _VendorBarcodeScannerScreenState extends State<VendorBarcodeScannerScreen> with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
      BarcodeFormat.code128,
      BarcodeFormat.qrCode,
    ],
    detectionSpeed: DetectionSpeed.normal,
    autoZoom: true,
  );
  bool _handled = false;
  bool _torchOn = false;
  String? _lastScannedValue;
  DateTime? _lastScannedAt;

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
    _controller.dispose();
    super.dispose();
  }

  Future<void> _enterManually() async {
    final isHi = widget.isHindi;
    final ctrl = TextEditingController();
    String? manual;
    try {
      manual = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isHi ? 'बारकोड नंबर लिखें' : 'Enter Barcode Manually'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.text,
            decoration: InputDecoration(
              hintText: 'EAN-13 / UPC / SKU (e.g. 8901314010012)',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
            ElevatedButton(
              onPressed: () {
                final v = ctrl.text.trim();
                if (v.isNotEmpty) Navigator.of(ctx).pop(v);
              },
              child: Text(isHi ? 'खोजें' : 'Look Up'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
    if (manual != null && manual.isNotEmpty && mounted && !_handled) {
      _handled = true;
      Navigator.of(context).pop(manual);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHi = widget.isHindi;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: VendorPalette.forestDeep,
        foregroundColor: Colors.white,
        title: Text(isHi ? 'प्रोडक्ट बारकोड स्कैन करें' : 'Scan Product Barcode'),
        actions: [
          IconButton(
            icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
            tooltip: isHi ? 'फ़्लैशलाइट' : 'Flashlight',
            onPressed: () async {
              final next = await toggleVendorCameraTorch(_controller, _torchOn);
              if (mounted) setState(() => _torchOn = next);
            },
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = Size(constraints.maxWidth, constraints.maxHeight);
          const cutoutSize = Size(310, 170);
          final scanRect = VendorScannerOverlay.computeCutoutRect(viewport, cutoutSize, verticalOffset: -36);
          return Stack(
            children: [
              MobileScanner(
                controller: _controller,
                scanWindow: scanRect,
                onDetect: (capture) {
                  if (_handled) return;
                  final now = DateTime.now();
                  for (final b in capture.barcodes) {
                    final val = (b.rawValue ?? '').trim();
                    if (val.isEmpty) continue;
                    if (_lastScannedValue == val &&
                        _lastScannedAt != null &&
                        now.difference(_lastScannedAt!) < const Duration(milliseconds: 1500)) {
                      continue;
                    }
                    _lastScannedValue = val;
                    _lastScannedAt = now;
                    _handled = true;
                    Navigator.of(context).pop(val);
                    return;
                  }
                },
                errorBuilder: (ctx, err) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.qr_code_scanner, size: 52, color: Colors.white70),
                        const SizedBox(height: 12),
                        Text(
                          isHi ? 'कैमरा उपलब्ध नहीं है। बारकोड हाथ से लिखें।' : 'Camera unavailable. Enter barcode number manually.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                        const SizedBox(height: 14),
                        ElevatedButton(
                          onPressed: _enterManually,
                          child: Text(isHi ? 'बारकोड लिखें' : 'Enter Barcode Manually'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const VendorScannerOverlay(
                cutoutSize: cutoutSize,
                borderRadius: 14,
                verticalOffset: -36,
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(
                  child: Container(
                    margin: const EdgeInsets.all(16),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: VendorPalette.forestDeep.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: VendorPalette.goldAccent.withValues(alpha: 0.55)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isHi
                              ? 'पैकेट के पीछे छपे बारकोड को आयताकार फ्रेम के अंदर रखें'
                              : 'Align the product barcode inside the rectangular frame',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white54),
                            ),
                            onPressed: _enterManually,
                            icon: const Icon(Icons.keyboard_alt_outlined, size: 18),
                            label: Text(isHi ? 'हाथ से बारकोड लिखें' : 'Enter Barcode Manually'),
                          ),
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

class VendorImageEditResult {
  final int rotateDegrees;
  final List<double>? cropBox; // [x, y, w, h]
  const VendorImageEditResult({required this.rotateDegrees, this.cropBox});
}

Future<VendorImageEditResult?> showVendorImageCropRotateDialog(
  BuildContext context, {
  required Uint8List imageBytes,
  required bool isHindi,
}) {
  return showDialog<VendorImageEditResult>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _VendorImageCropRotateDialog(imageBytes: imageBytes, isHindi: isHindi),
  );
}

class _VendorImageCropRotateDialog extends StatefulWidget {
  final Uint8List imageBytes;
  final bool isHindi;
  const _VendorImageCropRotateDialog({required this.imageBytes, required this.isHindi});

  @override
  State<_VendorImageCropRotateDialog> createState() => _VendorImageCropRotateDialogState();
}

class _VendorImageCropRotateDialogState extends State<_VendorImageCropRotateDialog> {
  int _rotateDeg = 0;
  double _cropZoom = 1.0; // 1.0 = full, 1.25 = centered 80%, 1.5 = tight 66%

  @override
  Widget build(BuildContext context) {
    final isHi = widget.isHindi;
    final cropFraction = 1.0 / _cropZoom;
    final margin = (1.0 - cropFraction) / 2.0;

    return AlertDialog(
      title: Text(isHi ? 'फ़ोटो सेट और क्रॉप करें' : 'Crop & Rotate Photo', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 240,
              height: 240,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: GBColors.primary, width: 2),
              ),
              child: Transform.scale(
                scale: _cropZoom,
                child: Transform.rotate(
                  angle: _rotateDeg * math.pi / 180.0,
                  child: Image.memory(widget.imageBytes, fit: BoxFit.contain),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () => setState(() => _rotateDeg = (_rotateDeg + 90) % 360),
                  icon: const Icon(Icons.rotate_right, size: 18),
                  label: Text(isHi ? '90° घुमाएँ' : 'Rotate 90°'),
                ),
                ChoiceChip(
                  label: Text(isHi ? 'पूरा' : 'Full'),
                  selected: _cropZoom == 1.0,
                  onSelected: (_) => setState(() => _cropZoom = 1.0),
                ),
                ChoiceChip(
                  label: Text(isHi ? 'सेंटर क्रॉप' : 'Center 80%'),
                  selected: _cropZoom == 1.25,
                  onSelected: (_) => setState(() => _cropZoom = 1.25),
                ),
                ChoiceChip(
                  label: Text(isHi ? 'ज़ूम क्रॉप' : 'Tight 65%'),
                  selected: _cropZoom == 1.5,
                  onSelected: (_) => setState(() => _cropZoom = 1.5),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
        ElevatedButton(
          onPressed: () {
            final box = _cropZoom > 1.0 ? <double>[margin, margin, cropFraction, cropFraction] : null;
            Navigator.of(context).pop(VendorImageEditResult(rotateDegrees: _rotateDeg, cropBox: box));
          },
          child: Text(isHi ? 'फ़ोटो अपलोड करें' : 'Apply & Upload'),
        ),
      ],
    );
  }
}

Future<void> showVendorLanguagePopup(BuildContext context, VendorAppState state) async {
  String chosen = state.currentLocale;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setDlgState) {
        final isHi = chosen == 'hi';
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            isHi ? 'भाषा चुनें' : 'Choose Language',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          content: RadioGroup<String>(
            groupValue: chosen,
            onChanged: (v) {
              if (v != null) setDlgState(() => chosen = v);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<String>(
                  value: 'en',
                  title: const Text('English', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('All menus and product fields in English'),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  activeColor: GBColors.primary,
                ),
                RadioListTile<String>(
                  value: 'hi',
                  title: const Text('हिंदी (Hindi)', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('आसान बोलचाल की हिंदी'),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  activeColor: GBColors.primary,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(state.isHindi ? 'रद्द करें' : 'Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                if (chosen != state.currentLocale) {
                  await state.setLocale(chosen);
                }
              },
              child: Text(isHi ? 'सहेजें और जारी रखें' : 'Save & Continue'),
            ),
          ],
        );
      },
    ),
  );
}
