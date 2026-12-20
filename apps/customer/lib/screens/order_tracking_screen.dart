import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_map/flutter_map.dart' as fmap;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart' as osm;
import 'package:url_launcher/url_launcher.dart';
import 'order_chat_screen.dart';
import 'support_hub_screen.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import '../services/razorpay_checkout_helper.dart';
import '../state/app_state.dart';

const String _compiledTrackingMapsKey = String.fromEnvironment('GOOGLE_MAPS_API_KEY');
const MethodChannel _trackingMapsConfigChannel = MethodChannel('com.gaonbazaar.customer/maps_config');

bool get _hasValidTrackingMapsKey {
  final k = _compiledTrackingMapsKey.trim();
  return k.isNotEmpty &&
      k.startsWith('AIza') &&
      k != 'AIzaSyGaonBazaarVillageMapsKeyMinapurMuzaffarpur' &&
      k != 'AIzaSyBqHZrBX7WMEw2vt5COVwfK7a4lZpGapMc';
}

class OrderTrackingScreen extends StatefulWidget {
  final GBOrder order;

  const OrderTrackingScreen({super.key, required this.order});

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen>
    with SingleTickerProviderStateMixin {
  late GBOrder _order;
  GBOrderTracking? _tracking;
  gmaps.GoogleMapController? _trackingMapController;
  final fmap.MapController _trackingFlutterMapController = fmap.MapController();
  final MapTileFallbackState _tileState = MapTileFallbackState();
  gmaps.BitmapDescriptor? _motorcycleMarkerIcon;
  gmaps.BitmapDescriptor? _storeMarkerIcon;
  gmaps.BitmapDescriptor? _homeMarkerIcon;
  late final AnimationController _bikeAnimController;
  gmaps.LatLng? _bikeStartPos;
  gmaps.LatLng? _bikeTargetPos;
  gmaps.LatLng? _bikeDisplayPos;
  double _bikeBearing = 0.0;
  bool _hasManifestMapsKey = false;
  int _secondsRemaining = 0;
  Timer? _timer;
  Timer? _orderRefreshTimer;
  Timer? _liveLocationTimer;
  Timer? _liveExpiryTimer;
  bool _isCancelling = false;
  bool _isProcessingPayment = false;
  bool _isSharingLiveLocation = false;
  bool _trackingSatelliteMode = false;
  List<GBReturnRequest> _orderReturns = [];
  List<Map<String, dynamic>> _orderRefunds = [];
  final RazorpayCheckoutHelper _razorpayHelper = RazorpayCheckoutHelper();

  bool get _isOrderClosed =>
      const {'DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'}.contains(_order.status.toUpperCase());

  bool get _hasAssignedRunner => (_order.runnerId ?? '').trim().isNotEmpty;

  bool get _isConfirmedPayment =>
      _order.paymentMethod.trim().toUpperCase() == 'COD' ||
      const {'PAID', 'REFUNDED', 'PARTIALLY_REFUNDED'}.contains(_order.paymentStatus.trim().toUpperCase());

  // Native Google Maps SDK for Android/iOS (standard tier — no custom Cloud Map ID).
  bool get _useNativeGoogleMaps =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _order = widget.order;
    _secondsRemaining = _order.cancelSecondsRemaining;
    if (_secondsRemaining > 0 && (_order.status.toUpperCase() == 'PLACED' || _order.status.toUpperCase() == 'CONFIRMED')) {
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (_secondsRemaining > 0) {
          setState(() => _secondsRemaining--);
        } else {
          t.cancel();
          setState(() {});
        }
      });
    }
    _bikeAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..addListener(() {
        final start = _bikeStartPos;
        final target = _bikeTargetPos;
        if (start == null || target == null || !mounted) return;
        final t = Curves.easeInOut.transform(_bikeAnimController.value);
        setState(() {
          _bikeDisplayPos = gmaps.LatLng(
            start.latitude + (target.latitude - start.latitude) * t,
            start.longitude + (target.longitude - start.longitude) * t,
          );
        });
      });
    _initManifestMapsKey();
    _initCustomTrackingMarkers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refreshOrderDetails();
      if (!_isOrderClosed) {
        _orderRefreshTimer = Timer.periodic(const Duration(seconds: 6), (_) {
          if (mounted) _refreshOrderDetails();
        });
      }
    });
  }

  double _computeBearingDegrees(gmaps.LatLng from, gmaps.LatLng to) {
    final lat1 = from.latitude * math.pi / 180.0;
    final lat2 = to.latitude * math.pi / 180.0;
    final dLng = (to.longitude - from.longitude) * math.pi / 180.0;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    final brng = math.atan2(y, x) * 180.0 / math.pi;
    return (brng + 360.0) % 360.0;
  }

  void _updateAnimatedBikeTarget(gmaps.LatLng newPos, {gmaps.LatLng? destPos}) {
    final prev = _bikeDisplayPos ?? _bikeTargetPos;
    if (prev == null) {
      _bikeStartPos = newPos;
      _bikeTargetPos = newPos;
      _bikeDisplayPos = newPos;
      if (destPos != null) {
        _bikeBearing = _computeBearingDegrees(newPos, destPos);
      }
      return;
    }
    final moved = (newPos.latitude - prev.latitude).abs() > 1e-6 ||
        (newPos.longitude - prev.longitude).abs() > 1e-6;
    if (!moved) return;
    _bikeBearing = _computeBearingDegrees(prev, newPos);
    _bikeStartPos = prev;
    _bikeTargetPos = newPos;
    _bikeAnimController.forward(from: 0.0);
  }

  Future<void> _initCustomTrackingMarkers() async {
    await Future.wait([
      _initMotorcycleMarker(),
      _initStoreMarker(),
      _initHomeMarker(),
    ]);
  }

  Future<void> _initMotorcycleMarker() async {
    try {
      const double sz = 128.0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const center = Offset(sz / 2, sz / 2);

      // Drop shadow halo
      canvas.drawCircle(
        center + const Offset(0, 3),
        sz * 0.43,
        Paint()..color = Colors.black.withValues(alpha: 0.22),
      );
      // Outer white badge ring
      canvas.drawCircle(center, sz * 0.42, Paint()..color = Colors.white);
      // Inner deep green disc
      canvas.drawCircle(center, sz * 0.36, Paint()..color = const Color(0xFF126B40));

      final strokeWhite = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final fillWhite = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill;

      // Top-down / angled scooter facing UP (0° north) for clean bearing rotation
      // Wheels (front & rear aligned vertically)
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(59, 25, 10, 18), const Radius.circular(5)),
        fillWhite,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(59, 83, 10, 18), const Radius.circular(5)),
        fillWhite,
      );
      // Scooter body / chassis
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(52, 40, 24, 48), const Radius.circular(10)),
        fillWhite,
      );
      // Handlebars
      canvas.drawLine(const Offset(42, 42), const Offset(86, 42), strokeWhite);
      // Delivery bag (rear)
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(49, 67, 30, 21), const Radius.circular(4)),
        Paint()..color = const Color(0xFFF59E0B),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(49, 67, 30, 21), const Radius.circular(4)),
        strokeWhite..strokeWidth = 2.6,
      );
      // Rider helmet
      canvas.drawCircle(const Offset(64, 52), 11, Paint()..color = const Color(0xFF0B4729));
      canvas.drawCircle(const Offset(64, 52), 11, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 3.0);

      final img = await recorder.endRecording().toImage(sz.toInt(), sz.toInt());
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      if (byteData != null && mounted) {
        setState(() {
          _motorcycleMarkerIcon = gmaps.BitmapDescriptor.bytes(
            byteData.buffer.asUint8List(),
            width: 48,
            height: 48,
          );
        });
      }
    } catch (_) {}
  }

  Future<void> _initStoreMarker() async {
    try {
      const double sz = 112.0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const center = Offset(sz / 2, sz / 2);
      canvas.drawCircle(center + const Offset(0, 3), 46, Paint()..color = Colors.black.withValues(alpha: 0.22));
      canvas.drawCircle(center, 45, Paint()..color = Colors.white);
      canvas.drawCircle(center, 39, Paint()..color = const Color(0xFF15803D));
      final p = Paint()..color = Colors.white..style = PaintingStyle.fill;
      // Store roof awning
      final awning = Path()
        ..moveTo(31, 46)
        ..lineTo(38, 32)
        ..lineTo(74, 32)
        ..lineTo(81, 46)
        ..close();
      canvas.drawPath(awning, p);
      // Store body
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(35, 49, 42, 28), const Radius.circular(4)),
        p,
      );
      // Store door
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(49, 57, 14, 20), const Radius.circular(2)),
        Paint()..color = const Color(0xFF15803D),
      );
      final img = await recorder.endRecording().toImage(sz.toInt(), sz.toInt());
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      if (byteData != null && mounted) {
        setState(() {
          _storeMarkerIcon = gmaps.BitmapDescriptor.bytes(
            byteData.buffer.asUint8List(),
            width: 42,
            height: 42,
          );
        });
      }
    } catch (_) {}
  }

  Future<void> _initHomeMarker() async {
    try {
      const double w = 104.0;
      const double h = 124.0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      // Pin teardrop shape
      final pinPath = Path()
        ..moveTo(52, 114)
        ..quadraticBezierTo(16, 74, 16, 48)
        ..arcToPoint(const Offset(88, 48), radius: const Radius.circular(36), clockwise: true)
        ..quadraticBezierTo(88, 74, 52, 114)
        ..close();
      canvas.drawPath(pinPath.shift(const Offset(0, 3)), Paint()..color = Colors.black.withValues(alpha: 0.24));
      canvas.drawPath(pinPath, Paint()..color = const Color(0xFFDC2626));
      canvas.drawPath(
        pinPath,
        Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 5.0,
      );
      // Inner white circle
      canvas.drawCircle(const Offset(52, 48), 23, Paint()..color = Colors.white);
      // Home icon silhouette
      final roof = Path()
        ..moveTo(36, 48)
        ..lineTo(52, 34)
        ..lineTo(68, 48)
        ..close();
      canvas.drawPath(roof, Paint()..color = const Color(0xFFDC2626));
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(41, 47, 22, 15), const Radius.circular(2)),
        Paint()..color = const Color(0xFFDC2626),
      );
      final img = await recorder.endRecording().toImage(w.toInt(), h.toInt());
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      if (byteData != null && mounted) {
        setState(() {
          _homeMarkerIcon = gmaps.BitmapDescriptor.bytes(
            byteData.buffer.asUint8List(),
            width: 38,
            height: 46,
          );
        });
      }
    } catch (_) {}
  }

  Future<void> _initManifestMapsKey() async {
    try {
      final hasKey = await _trackingMapsConfigChannel.invokeMethod<bool>('hasManifestApiKey');
      if (mounted && hasKey == true && !_hasManifestMapsKey) {
        setState(() => _hasManifestMapsKey = true);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    _orderRefreshTimer?.cancel();
    _liveLocationTimer?.cancel();
    _liveExpiryTimer?.cancel();
    _liveLocationTimer = null;
    _liveExpiryTimer = null;
    _isSharingLiveLocation = false;
    _bikeAnimController.dispose();
    _trackingMapController?.dispose();
    _trackingMapController = null;
    _razorpayHelper.dispose();
    super.dispose();
  }

  Future<void> _refreshOrderDetails() async {
    if (!mounted) return;
    final state = AppStateProvider.of(context);
    if (state.authToken == null) return;
    final orderFuture = state.apiClient.getOrderDetails(_order.id);
    final returnsFuture = state.apiClient.getOrderReturns(_order.id);
    final refundsFuture = state.apiClient.getOrderRefunds(_order.id);
    final trackRes = _isConfirmedPayment ? await state.apiClient.getOrderTracking(_order.id) : null;
    final res = await orderFuture;
    final returnsRes = await returnsFuture;
    final refundsRes = await refundsFuture;
    if (!mounted) return;

    GBOrder nextOrder = _order;
    GBOrderTracking? nextTracking = _tracking;
    List<GBReturnRequest> nextReturns = _orderReturns;
    List<Map<String, dynamic>> nextRefunds = _orderRefunds;
    bool updatedAny = false;

    if (res.isSuccess && res.data != null) {
      nextOrder = res.data!;
      updatedAny = true;
    }
    if (returnsRes.isSuccess && returnsRes.data != null) {
      nextReturns = returnsRes.data!;
      updatedAny = true;
    }
    if (refundsRes.isSuccess && refundsRes.data != null) {
      nextRefunds = refundsRes.data!;
      updatedAny = true;
    }
    if (trackRes != null && trackRes.isSuccess && trackRes.data != null && trackRes.data!.orderId.isNotEmpty) {
      nextTracking = trackRes.data!;
      updatedAny = true;
    }

    if (updatedAny) {
      setState(() {
        _order = nextOrder;
        _tracking = nextTracking;
        _orderReturns = nextReturns;
        _orderRefunds = nextRefunds;
      });
      if (res.isSuccess && res.data != null) {
        state.upsertOrder(_order);
      }
      final newRLat = nextTracking?.runnerLatitude;
      final newRLng = nextTracking?.runnerLongitude;
      if (hasValidCoordinates(newRLat, newRLng)) {
        final dLat = nextTracking?.destinationLatitude ?? nextOrder.deliveryLatitude;
        final dLng = nextTracking?.destinationLongitude ?? nextOrder.deliveryLongitude;
        _updateAnimatedBikeTarget(
          gmaps.LatLng(newRLat!, newRLng!),
          destPos: hasValidCoordinates(dLat, dLng) ? gmaps.LatLng(dLat!, dLng!) : null,
        );
      }
      _fitTrackingMapBounds();
      if (_isOrderClosed && _isSharingLiveLocation) {
        await _stopLiveLocationInternal(notifyBackend: true);
      }
      if (_isOrderClosed) {
        _orderRefreshTimer?.cancel();
        _orderRefreshTimer = null;
      }
    }
  }

  void _fitTrackingMapBounds() {
    final t = _tracking;
    final rLat = t?.runnerLatitude;
    final rLng = t?.runnerLongitude;
    final dLat = t?.destinationLatitude ?? _order.deliveryLatitude;
    final dLng = t?.destinationLongitude ?? _order.deliveryLongitude;
    final sLat = t?.storeLatitude ?? _order.storeLatitude;
    final sLng = t?.storeLongitude ?? _order.storeLongitude;

    final osmPoints = <osm.LatLng>[];
    if (hasValidCoordinates(rLat, rLng)) osmPoints.add(osm.LatLng(rLat!, rLng!));
    if (hasValidCoordinates(dLat, dLng)) osmPoints.add(osm.LatLng(dLat!, dLng!));
    if (hasValidCoordinates(sLat, sLng)) osmPoints.add(osm.LatLng(sLat!, sLng!));
    if (t != null) {
      for (final pt in t.routePoints) {
        if (pt.length >= 2 && hasValidCoordinates(pt[0], pt[1])) {
          osmPoints.add(osm.LatLng(pt[0], pt[1]));
        }
      }
    }
    if (osmPoints.isNotEmpty) {
      try {
        if (osmPoints.length == 1) {
          _trackingFlutterMapController.move(osmPoints.first, 15.0);
        } else {
          _trackingFlutterMapController.fitCamera(
            fmap.CameraFit.bounds(
              bounds: fmap.LatLngBounds.fromPoints(osmPoints),
              padding: const EdgeInsets.all(40),
            ),
          );
        }
      } catch (_) {}
    }

    final ctrl = _trackingMapController;
    if (ctrl == null || !_useNativeGoogleMaps) return;
    final points = <gmaps.LatLng>[];

    if (hasValidCoordinates(rLat, rLng)) points.add(gmaps.LatLng(rLat!, rLng!));
    if (hasValidCoordinates(dLat, dLng)) points.add(gmaps.LatLng(dLat!, dLng!));
    if (hasValidCoordinates(sLat, sLng)) points.add(gmaps.LatLng(sLat!, sLng!));
    if (t != null) {
      for (final pt in t.routePoints) {
        if (pt.length >= 2) points.add(gmaps.LatLng(pt[0], pt[1]));
      }
    }
    if (points.length < 2) {
      if (points.length == 1) {
        ctrl.animateCamera(gmaps.CameraUpdate.newLatLngZoom(points.first, 15.0));
      }
      return;
    }
    double minLat = points.first.latitude;
    double maxLat = points.first.latitude;
    double minLng = points.first.longitude;
    double maxLng = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    if ((maxLat - minLat).abs() < 0.0005 && (maxLng - minLng).abs() < 0.0005) {
      ctrl.animateCamera(gmaps.CameraUpdate.newLatLngZoom(points.first, 15.5));
      return;
    }
    try {
      ctrl.animateCamera(
        gmaps.CameraUpdate.newLatLngBounds(
          gmaps.LatLngBounds(
            southwest: gmaps.LatLng(minLat, minLng),
            northeast: gmaps.LatLng(maxLat, maxLng),
          ),
          48,
        ),
      );
    } catch (_) {}
  }

  Future<void> _retryOnlinePayment() async {
    if (_isProcessingPayment) return;
    setState(() => _isProcessingPayment = true);
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    final isReviewerSandbox =
        state.currentUser?.isReviewer == true && _order.id.startsWith('rev_ord_');
    final outcome = isReviewerSandbox
        ? await RazorpayCheckoutHelper.runReviewerDemoPaymentDialog(
            context: context,
            apiClient: state.apiClient,
            order: _order,
            paymentOption: _order.paymentSubmethod ?? 'UPI',
            methodLabel: _order.paymentSubmethod ?? (isHi ? 'डेमो ऑनलाइन भुगतान' : 'Online Payment'),
            isHi: isHi,
          )
        : await _razorpayHelper.payForOrder(
            apiClient: state.apiClient,
            order: _order,
            customerName: state.currentUser?.name ?? _order.customerName ?? 'Customer',
            customerPhone: state.currentUser?.phone ?? _order.customerPhone ?? '',
          );

    final refreshed = await state.apiClient.getOrderDetails(_order.id);
    if (!mounted) return;
    setState(() {
      _isProcessingPayment = false;
      if (refreshed.isSuccess && refreshed.data != null) {
        _order = refreshed.data!;
        state.upsertOrder(_order);
      } else if (outcome.updatedOrder != null) {
        _order = outcome.updatedOrder!;
        state.upsertOrder(_order);
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          outcome.paid
              ? (isHi ? 'ऑनलाइन भुगतान सफल हो गया!' : 'Payment verified and confirmed!')
              : (outcome.message ?? (isHi ? 'भुगतान पूरा नहीं हुआ' : 'Payment not completed yet.')),
        ),
        backgroundColor: outcome.paid ? GBColors.success : GBColors.warning,
      ),
    );
  }

  Future<void> _refreshPaymentStatus() async {
    if (_isProcessingPayment) return;
    setState(() => _isProcessingPayment = true);
    final state = AppStateProvider.of(context);
    final poll = await state.apiClient.getUpiStatus(_order.id);
    final details = await state.apiClient.getOrderDetails(_order.id);
    if (!mounted) return;
    setState(() {
      _isProcessingPayment = false;
      if (details.isSuccess && details.data != null) {
        _order = details.data!;
        state.upsertOrder(_order);
      }
    });
    final pStat = (poll.data?['payment_status'] as String?) ?? _order.paymentStatus;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Payment status: $pStat')),
    );
  }

  Future<void> _switchOrderToCod() async {
    if (_isProcessingPayment) return;
    setState(() => _isProcessingPayment = true);
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    final res = await state.apiClient.switchToCod(_order.id);
    final details = await state.apiClient.getOrderDetails(_order.id);
    if (!mounted) return;
    setState(() {
      _isProcessingPayment = false;
      if (details.isSuccess && details.data != null) {
        _order = details.data!;
        state.upsertOrder(_order);
      } else if (res.isSuccess) {
        _order = _order.copyWith(paymentMethod: 'COD', paymentStatus: 'PENDING');
        state.upsertOrder(_order);
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.isSuccess
              ? (isHi ? 'ऑर्डर कैश ऑन डिलीवरी (COD) में बदल दिया गया' : 'Switched to Cash on Delivery (COD)')
              : (res.errorMessage ?? 'Unable to switch to COD'),
        ),
        backgroundColor: res.isSuccess ? GBColors.success : GBColors.warning,
      ),
    );
  }

  Future<void> _handleCancel() async {
    final loc = GBLocalizations.of(context);
    setState(() => _isCancelling = true);
    final state = AppStateProvider.of(context);
    final response = await state.apiClient.cancelOrder(
      _order.id,
      'Customer cancelled within 120s',
    );
    setState(() => _isCancelling = false);

    if (response.isSuccess && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(loc.tr('order_cancelled_success'))),
      );
      state.fetchOrders();
      Navigator.of(context).pop();
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(response.errorMessage ?? loc.tr('cancel_window_closed')),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  Future<void> _callRunner() async {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    if (!_hasAssignedRunner) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi ? 'अभी कोई डिलीवरी पार्टनर नियुक्त नहीं हुआ है।' : 'Delivery Partner not assigned yet.',
            ),
          ),
        );
      }
      return;
    }
    final phone = (_order.runnerPhone ?? '').trim();
    if (phone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isHi ? 'डिलीवरी पार्टनर का फ़ोन नंबर उपलब्ध नहीं है।' : 'Delivery partner phone number is unavailable.',
            ),
          ),
        );
      }
      return;
    }
    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Calling delivery partner ($phone)...')),
      );
    }
  }

  void _openChatWithPartner() {
    final state = AppStateProvider.of(context);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OrderChatScreen(
          apiClient: state.apiClient,
          orderId: _order.id,
          currentRole: 'customer',
          partnerName: _order.runnerName ?? 'Delivery Partner',
          partnerPhone: _order.runnerPhone,
          allowLocationSharing: _hasAssignedRunner,
          isOrderActive: !_isOrderClosed,
        ),
      ),
    ).then((_) => _refreshOrderDetails());
  }

  Future<void> _stopLiveLocationInternal({required bool notifyBackend}) async {
    _liveLocationTimer?.cancel();
    _liveExpiryTimer?.cancel();
    _liveLocationTimer = null;
    _liveExpiryTimer = null;
    final wasSharing = _isSharingLiveLocation;
    if (mounted) {
      setState(() => _isSharingLiveLocation = false);
    } else {
      _isSharingLiveLocation = false;
    }
    if (notifyBackend && wasSharing && mounted) {
      final state = AppStateProvider.of(context);
      final isHi = GBLocalizations.of(context).isHindi;
      await state.apiClient.sendOrderMessage(
        _order.id,
        messageType: 'LIVE_LOCATION_STOP',
        content: isHi ? 'लाइव लोकेशन साझा करना बंद किया गया' : 'Live location sharing stopped',
      );
    }
  }

  String _getMonthName(int month, bool isHi) {
    const en = ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const hi = ['', 'जनवरी', 'फ़रवरी', 'मार्च', 'अप्रैल', 'मई', 'जून', 'जुलाई', 'अगस्त', 'सितंबर', 'अक्टूबर', 'नवंबर', 'दिसंबर'];
    return isHi ? hi[month] : en[month];
  }

  String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final hr = local.hour > 12 ? local.hour - 12 : (local.hour == 0 ? 12 : local.hour);
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    return '$hr:${local.minute.toString().padLeft(2, '0')} $ampm';
  }

  String _formatLocalDateTime(DateTime dt, bool isHi, {bool includeYear = true}) {
    final local = dt.toLocal();
    final month = _getMonthName(local.month, isHi);
    final time = _formatTime(local);
    if (!includeYear) {
      return '${local.day} $month, $time';
    }
    return '${local.day} $month ${local.year}, $time';
  }


  void _showCommercialReceiptModal() {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pm = _order.paymentMethod.trim().toUpperCase();
    final ps = _order.paymentStatus.trim().toUpperCase();

    if (pm != 'COD' && ps != 'PAID' && ps != 'REFUNDED' && ps != 'PARTIALLY_REFUNDED') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.isHindi
                ? 'ऑनलाइन भुगतान पूर्ण होने के बाद ही रसीद उपलब्ध होती है।'
                : 'A paid receipt is available only once online payment is confirmed.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    final isPaidReceipt = ps == 'PAID' || ps == 'REFUNDED' || ps == 'PARTIALLY_REFUNDED';
    final receiptBadgeText = isPaidReceipt
        ? (loc.isHindi ? 'पक्की पेमेंट रसीद' : 'OFFICIAL PAID RECEIPT')
        : (loc.isHindi
            ? 'कैश ऑन डिलीवरी बिल — पैसे देना बाकी'
            : 'CASH ON DELIVERY — PAYMENT PENDING UPON DELIVERY');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.85,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withAlpha(80),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              // Receipt Actions Header
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      loc.isHindi ? 'पक्का बिल / रसीद' : 'Commercial Receipt',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.share, size: 20, color: GBColors.primary),
                          tooltip: 'Share Receipt',
                          onPressed: () {
                            final summary =
                                'Apna GaonBazaar Receipt\nOrder: #${_order.id}\nStore: ${_order.storeName}\nTotal: ₹${_order.totalAmount.toStringAsFixed(2)} (${_order.paymentMethod} • ${_order.paymentStatus})';
                            Clipboard.setData(ClipboardData(text: summary));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(loc.isHindi ? 'रसीद विवरण क्लिपबोर्ड पर कॉपी किया गया!' : 'Receipt summary copied to clipboard!'),
                                backgroundColor: GBColors.success,
                              ),
                            );
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy_all_outlined, size: 20, color: GBColors.primary),
                          tooltip: 'Copy Receipt Details',
                          onPressed: () {
                            final summary =
                                'Apna GaonBazaar Invoice\nOrder ID: #${_order.id}\nStore: ${_order.storeName}\nSubtotal: ₹${_order.subtotal.toStringAsFixed(2)}\nDelivery: ₹${_order.deliveryFee.toStringAsFixed(2)}\nPlatform Fee: ₹${_order.platformFee.toStringAsFixed(2)}${_order.codFee > 0 ? '\nCOD Handling Fee: ₹${_order.codFee.toStringAsFixed(2)}' : ''}\nTotal: ₹${_order.totalAmount.toStringAsFixed(2)} (${_order.paymentMethod} • ${_order.paymentStatus})';
                            Clipboard.setData(ClipboardData(text: summary));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(loc.isHindi ? 'पूर्ण बिल विवरण कॉपी हो गया!' : 'Full invoice copied to clipboard!'),
                                backgroundColor: GBColors.primary,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 16),
              // Printable Commercial Receipt Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: isDark ? Colors.white12 : Colors.grey.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Hub / Platform Brand
                        Center(
                          child: Column(
                            children: [
                              Text(
                                loc.isHindi ? 'अपना गाँव बाज़ार' : 'Apna GaonBazaar',
                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: GBColors.primary),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                loc.isHindi
                                    ? 'स्थानीय त्वरित वाणिज्य एवं ग्राम डिलीवरी'
                                    : 'Hyperlocal Quick Commerce & Village Delivery',
                                style: TextStyle(fontSize: 11, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(
                                  color: (isPaidReceipt ? Colors.green : Colors.orange).withAlpha(25),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  receiptBadgeText,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: isPaidReceipt ? const Color(0xFF2E7D32) : Colors.orange.shade900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 24),
                        // Order & Seller Metadata
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Receipt No.', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                Text('GB-REC-${_order.id}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                const Text('Date & Time', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                Text(
                                  _formatLocalDateTime(_order.placedAt, loc.isHindi),
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Seller / Store', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                  Text(_order.storeName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                  const Text('Rural Delivery Hub', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  const Text('Delivery Address', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                  Text(_order.deliveryAddress, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 24),
                        // Itemized Table
                        const Row(
                          children: [
                            Expanded(flex: 3, child: Text('Item Description', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                            Expanded(flex: 1, child: Text('Qty', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                            Expanded(flex: 1, child: Text('Price', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                            Expanded(flex: 1, child: Text('Total', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11))),
                          ],
                        ),
                        const Divider(height: 12),
                        ..._order.items.map((item) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(loc.isHindi ? item.nameHi : item.nameEn, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                      Text(item.unit, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                    ],
                                  ),
                                ),
                                Expanded(flex: 1, child: Text('${item.quantity}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12))),
                                Expanded(flex: 1, child: Text('₹${item.unitPrice.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
                                Expanded(flex: 1, child: Text('₹${item.totalPrice.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                              ],
                            ),
                          );
                        }),
                        const Divider(height: 20),
                        // Billing Breakdown
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Items Subtotal', style: TextStyle(fontSize: 12)),
                            Text('₹${_order.subtotal.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              loc.isHindi ? 'डिलीवरी शुल्क (दूरी अनुसार)' : 'Delivery Fee (Distance-tiered)',
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text('₹${_order.deliveryFee.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              loc.isHindi ? 'प्लेटफ़ॉर्म शुल्क (निश्चित दर)' : 'Platform Fee (Strict Rural Rate)',
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text('₹${_order.platformFee.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                          ],
                        ),
                        if (_order.codFee > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                loc.isHindi ? 'कैश ऑन डिलीवरी शुल्क' : 'Cash on Delivery Handling Fee',
                                style: const TextStyle(fontSize: 12),
                              ),
                              Text('₹${_order.codFee.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                            ],
                          ),
                        ],
                        const Divider(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              loc.isHindi ? 'कुल देय / भुगतान राशि' : 'Grand Total Paid/Due',
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                            ),
                            Text('₹${_order.totalAmount.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: GBColors.primary)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.grey.withAlpha(20),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                (() {
                                  final pm = _order.paymentMethod.trim().toUpperCase();
                                  final sub = (_order.paymentSubmethod ?? '').trim().toUpperCase();
                                  if (pm == 'COD') {
                                    return loc.isHindi ? 'भुगतान: कैश ऑन डिलीवरी (COD)' : 'Payment: Cash on Delivery (COD)';
                                  }
                                  String label = _order.paymentMethod;
                                  if (sub.contains('CARD')) {
                                    label = loc.isHindi ? 'क्रेडिट / डेबिट कार्ड' : 'Card';
                                  } else if (sub.contains('NETBANK')) {
                                    label = loc.isHindi ? 'नेट बैंकिंग' : 'Net Banking';
                                  } else if (sub.contains('UPI')) {
                                    label = 'UPI';
                                  }
                                  return loc.isHindi ? 'भुगतान: $label' : 'Payment: $label';
                                })(),
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                              Flexible(
                                child: Text(
                                  isPaidReceipt
                                      ? loc.tr('payment_status_paid')
                                      : loc.tr('payment_status_cod_pending'),
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: isPaidReceipt ? GBColors.success : GBColors.warning,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  DateTime? _timelineTimestampForStage(String stageStatus) {
    final normalizedTarget = stageStatus.toUpperCase();
    for (final entry in _order.timeline) {
      final s = entry.status.trim().toUpperCase();
      if (normalizedTarget == 'PLACED' && (s == 'PLACED' || s == 'PENDING')) {
        return entry.timestamp;
      }
      if (normalizedTarget == 'PACKED' && (s == 'PACKED' || s == 'READY_FOR_PICKUP')) {
        return entry.timestamp;
      }
      if (normalizedTarget == 'RUNNER_ASSIGNED' && (s == 'RUNNER_ASSIGNED' || s == 'ASSIGNED')) {
        return entry.timestamp;
      }
      if (s == normalizedTarget) {
        return entry.timestamp;
      }
    }
    if (normalizedTarget == 'PLACED') return _order.placedAt;
    return null;
  }

  int _resolvedStageIndex(String status) {
    switch (status.trim().toUpperCase()) {
      case 'PLACED':
      case 'PENDING':
      case 'CONFIRMED':
        return 0;
      case 'ACCEPTED':
      case 'PREPARING':
        return 1;
      case 'PACKED':
      case 'READY_FOR_PICKUP':
        return 2;
      case 'RUNNER_ASSIGNED':
      case 'ASSIGNED':
        return 3;
      case 'PICKED_UP':
        return 4;
      case 'OUT_FOR_DELIVERY':
        return 5;
      case 'DELIVERED':
        return 6;
      default:
        return 0;
    }
  }

  String _formatGpsAgeLabel(int? ageSeconds, DateTime? timestamp, bool isHi) {
    if (timestamp == null && ageSeconds == null) {
      return isHi ? 'GPS अपडेट उपलब्ध नहीं' : 'No GPS update yet';
    }
    final dateTimeStr = timestamp != null ? _formatLocalDateTime(timestamp, isHi, includeYear: false) : '';
    if (ageSeconds == null) return dateTimeStr;
    if (ageSeconds < 60) {
      return isHi
          ? '$dateTimeStr ($ageSeconds सेकंड पहले)'
          : '$dateTimeStr (${ageSeconds}s ago)';
    }
    final mins = math.max(1, (ageSeconds / 60).round());
    return isHi
        ? 'लोकेशन रुकी हुई है • $mins मिनट पहले अपडेट'
        : 'Location paused • last updated $mins min ago';
  }

  Widget _buildDynamicLiveTrackingCard(GBLocalizations loc, bool isDark, bool isOutForDelivery) {
    final isHi = loc.isHindi;
    final normStatus = _order.status.trim().toUpperCase();
    final isPickedUpOrTransit = normStatus == 'PICKED_UP' || normStatus == 'OUT_FOR_DELIVERY';
    final isRunnerAssignedStage = normStatus == 'RUNNER_ASSIGNED' || normStatus == 'ASSIGNED';

    final sLat = _tracking?.storeLatitude ?? _order.storeLatitude;
    final sLng = _tracking?.storeLongitude ?? _order.storeLongitude;
    final dLat = _tracking?.destinationLatitude ?? _order.deliveryLatitude;
    final dLng = _tracking?.destinationLongitude ?? _order.deliveryLongitude;
    final rLat = isPickedUpOrTransit ? _tracking?.runnerLatitude : null;
    final rLng = isPickedUpOrTransit ? _tracking?.runnerLongitude : null;

    final hasStoreCoords = hasValidCoordinates(sLat, sLng);
    final hasDestCoords = hasValidCoordinates(dLat, dLng);
    final hasRunnerCoords = hasValidCoordinates(rLat, rLng);

    final rawRemainingKm = isPickedUpOrTransit
        ? (_tracking?.remainingDistanceKm ??
            (hasRunnerCoords && hasDestCoords ? tryCalculateHaversineKm(rLat, rLng, dLat, dLng) : null))
        : null;
    final double? remainingKm = (rawRemainingKm != null && rawRemainingKm >= 0 && rawRemainingKm <= 50.0)
        ? rawRemainingKm
        : null;
    final rawOrderKm = _tracking?.orderDistanceKm ??
        _order.distanceKm ??
        (hasStoreCoords && hasDestCoords ? tryCalculateHaversineKm(sLat, sLng, dLat, dLng) : null);
    final double? orderKm = (rawOrderKm != null && rawOrderKm >= 0 && rawOrderKm <= 50.0)
        ? rawOrderKm
        : null;

    final int? etaMinutes = _tracking?.estimatedArrivalMinutes ??
        (isPickedUpOrTransit
            ? estimateDeliveryMinutes(remainingKm, includePrepBuffer: false)
            : estimateDeliveryMinutes(orderKm, includePrepBuffer: true));

    final gpsStatus = _tracking?.gpsStatus ??
        (isPickedUpOrTransit
            ? (hasRunnerCoords ? 'LIVE' : 'UNAVAILABLE')
            : (_hasAssignedRunner ? 'AWAITING_PICKUP' : 'AWAITING_RUNNER'));

    Color badgeColor;
    String badgeText;
    if (isPickedUpOrTransit && gpsStatus == 'LIVE') {
      badgeColor = GBColors.success;
      badgeText = loc.tr('gps_live_label');
    } else if (isPickedUpOrTransit && gpsStatus == 'STALE') {
      badgeColor = GBColors.warning;
      badgeText = loc.tr('gps_stale_label');
    } else if (isPickedUpOrTransit) {
      badgeColor = GBColors.error;
      badgeText = loc.tr('gps_unavailable_label');
    } else if (isRunnerAssignedStage || _hasAssignedRunner) {
      badgeColor = GBColors.primary;
      badgeText = loc.tr('awaiting_pickup_tracking');
    } else {
      badgeColor = Colors.grey;
      badgeText = isHi ? 'डिलीवरी पार्टनर की प्रतीक्षा है' : 'Awaiting Delivery Partner assignment';
    }

    final runnerName = _tracking?.runnerName ?? _order.runnerName;
    final runnerPhone = _tracking?.runnerPhone ?? _order.runnerPhone;
    final runnerVehicle = _tracking?.runnerVehicle;

    final gmaps.LatLng? initialCenter = hasRunnerCoords
        ? gmaps.LatLng(rLat!, rLng!)
        : (hasDestCoords
            ? gmaps.LatLng(dLat!, dLng!)
            : (hasStoreCoords ? gmaps.LatLng(sLat!, sLng!) : null));

    final markers = <gmaps.Marker>{};
    if (hasStoreCoords) {
      markers.add(
        gmaps.Marker(
          markerId: const gmaps.MarkerId('store'),
          position: gmaps.LatLng(sLat!, sLng!),
          icon: _storeMarkerIcon ?? gmaps.BitmapDescriptor.defaultMarkerWithHue(gmaps.BitmapDescriptor.hueGreen),
          anchor: const Offset(0.5, 0.5),
          infoWindow: gmaps.InfoWindow(title: _tracking?.storeName ?? _order.storeName),
        ),
      );
    }
    if (hasDestCoords) {
      markers.add(
        gmaps.Marker(
          markerId: const gmaps.MarkerId('destination'),
          position: gmaps.LatLng(dLat!, dLng!),
          icon: _homeMarkerIcon ?? gmaps.BitmapDescriptor.defaultMarkerWithHue(gmaps.BitmapDescriptor.hueRed),
          anchor: const Offset(0.5, 0.92),
          infoWindow: gmaps.InfoWindow(
            title: isHi ? 'डिलीवरी स्थान' : 'Delivery Location',
            snippet: _tracking?.destinationAddress ?? _order.deliveryAddress,
          ),
        ),
      );
    }
    if (hasRunnerCoords) {
      final bikePos = _bikeDisplayPos ?? gmaps.LatLng(rLat!, rLng!);
      markers.add(
        gmaps.Marker(
          markerId: const gmaps.MarkerId('runner'),
          position: bikePos,
          icon: _motorcycleMarkerIcon ?? gmaps.BitmapDescriptor.defaultMarkerWithHue(gmaps.BitmapDescriptor.hueOrange),
          flat: true,
          rotation: _bikeBearing,
          anchor: const Offset(0.5, 0.5),
          infoWindow: gmaps.InfoWindow(
            title: runnerName?.isNotEmpty == true ? runnerName! : (isHi ? 'डिलीवरी पार्टनर' : 'Delivery Partner'),
            snippet: remainingKm != null
                ? (isHi ? '${remainingKm.toStringAsFixed(1)} किमी दूर' : '${remainingKm.toStringAsFixed(1)} km away')
                : null,
          ),
        ),
      );
    }

    final polylines = <gmaps.Polyline>{};
    final roadPoints = (_tracking?.routePoints ?? const <List<double>>[])
        .where((pt) => pt.length >= 2)
        .map((pt) => gmaps.LatLng(pt[0], pt[1]))
        .toList();
    if (roadPoints.length >= 2) {
      polylines.add(
        gmaps.Polyline(
          polylineId: const gmaps.PolylineId('road_delivery_route_casing'),
          points: roadPoints,
          color: Colors.white,
          width: 9,
          jointType: gmaps.JointType.round,
          startCap: gmaps.Cap.roundCap,
          endCap: gmaps.Cap.roundCap,
        ),
      );
      polylines.add(
        gmaps.Polyline(
          polylineId: const gmaps.PolylineId('road_delivery_route'),
          points: roadPoints,
          color: GBColors.primary,
          width: 5,
          jointType: gmaps.JointType.round,
          startCap: gmaps.Cap.roundCap,
          endCap: gmaps.Cap.roundCap,
        ),
      );
    } else if (hasRunnerCoords && hasDestCoords) {
      polylines.add(
        gmaps.Polyline(
          polylineId: const gmaps.PolylineId('runner_to_customer'),
          points: [_bikeDisplayPos ?? gmaps.LatLng(rLat!, rLng!), gmaps.LatLng(dLat!, dLng!)],
          color: GBColors.primary,
          width: 5,
          jointType: gmaps.JointType.round,
          startCap: gmaps.Cap.roundCap,
          endCap: gmaps.Cap.roundCap,
        ),
      );
    } else if (hasStoreCoords && hasDestCoords) {
      polylines.add(
        gmaps.Polyline(
          polylineId: const gmaps.PolylineId('store_to_customer'),
          points: [gmaps.LatLng(sLat!, sLng!), gmaps.LatLng(dLat!, dLng!)],
          color: GBColors.primary.withValues(alpha: 0.65),
          width: 4,
          patterns: [gmaps.PatternItem.dash(14), gmaps.PatternItem.gap(8)],
        ),
      );
    }

    return Container(
      key: const Key('section_live_tracking_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? GBColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: GBColors.primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.location_searching, color: GBColors.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      loc.tr('live_delivery_tracking'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                    Text(
                      '${isHi ? "ऑर्डर:" : "Order:"} ${_formatLocalDateTime(_order.placedAt, isHi, includeYear: true)}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              key: const Key('badge_tracking_gps_status'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: badgeColor.withValues(alpha: 0.5)),
              ),
              child: Text(
                badgeText,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: badgeColor),
              ),
            ),
          ),
          const SizedBox(height: 12),

          if (hasStoreCoords || hasDestCoords || hasRunnerCoords) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Builder(builder: (context) {
                final osmCenter = initialCenter != null
                    ? osm.LatLng(initialCenter.latitude, initialCenter.longitude)
                    : (hasRunnerCoords
                        ? osm.LatLng(rLat!, rLng!)
                        : (hasDestCoords ? osm.LatLng(dLat!, dLng!) : osm.LatLng(sLat!, sLng!)));
                final osmRoute = (_tracking?.routePoints ?? const <List<double>>[])
                    .where((pt) => pt.length >= 2 && hasValidCoordinates(pt[0], pt[1]))
                    .map((pt) => osm.LatLng(pt[0], pt[1]))
                    .toList();
                final osmMarkers = <fmap.Marker>[
                  if (hasStoreCoords)
                    fmap.Marker(
                      point: osm.LatLng(sLat!, sLng!),
                      width: 38,
                      height: 38,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFFEA580C),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
                        ),
                        child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 18),
                      ),
                    ),
                  if (hasDestCoords)
                    fmap.Marker(
                      point: osm.LatLng(dLat!, dLng!),
                      width: 38,
                      height: 38,
                      child: Container(
                        decoration: BoxDecoration(
                          color: GBColors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
                        ),
                        child: const Icon(Icons.home_rounded, color: Colors.white, size: 19),
                      ),
                    ),
                  if (hasRunnerCoords)
                    fmap.Marker(
                      point: osm.LatLng(rLat!, rLng!),
                      width: 42,
                      height: 42,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF1D4ED8),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6)],
                        ),
                        child: const Icon(Icons.two_wheeler_rounded, color: Colors.white, size: 22),
                      ),
                    ),
                ];
                final allOsmPts = <osm.LatLng>[
                  if (hasStoreCoords) osm.LatLng(sLat!, sLng!),
                  if (hasDestCoords) osm.LatLng(dLat!, dLng!),
                  if (hasRunnerCoords) osm.LatLng(rLat!, rLng!),
                  ...osmRoute,
                ];
                return SizedBox(
                  height: 220,
                  child: Stack(
                    children: [
                      if (_useNativeGoogleMaps && initialCenter != null)
                        gmaps.GoogleMap(
                          key: const Key('live_tracking_google_map'),
                          initialCameraPosition: gmaps.CameraPosition(
                            target: initialCenter,
                            zoom: 14.5,
                          ),
                          mapType: _trackingSatelliteMode ? gmaps.MapType.hybrid : gmaps.MapType.normal,
                          markers: markers,
                          polylines: polylines,
                          myLocationButtonEnabled: false,
                          zoomControlsEnabled: false,
                          compassEnabled: false,
                          mapToolbarEnabled: false,
                          onMapCreated: (ctrl) {
                            _trackingMapController = ctrl;
                            _fitTrackingMapBounds();
                          },
                        )
                      else
                        fmap.FlutterMap(
                        key: const Key('live_tracking_geoapify_map'),
                        mapController: _trackingFlutterMapController,
                        options: fmap.MapOptions(
                          initialCenter: osmCenter,
                          initialZoom: 13.5,
                          initialCameraFit: allOsmPts.length >= 2
                              ? fmap.CameraFit.bounds(
                                  bounds: fmap.LatLngBounds.fromPoints(allOsmPts),
                                  padding: const EdgeInsets.all(38),
                                  maxZoom: 15.0,
                                )
                              : null,
                          minZoom: 5.0,
                          maxZoom: _tileState.maxNativeZoom.toDouble(),
                          backgroundColor: const Color(0xFFF2EFE9),
                        ),
                        children: [
                          fmap.TileLayer(
                            key: ValueKey('cust_trk_tile_${_tileState.activeStyleName}_${_tileState.retryGeneration}'),
                            urlTemplate: _tileState.activeUrlTemplate,
                            fallbackUrl: _tileState.fallbackUrlTemplate,
                            maxNativeZoom: _tileState.maxNativeZoom,
                            evictErrorTileStrategy: fmap.EvictErrorTileStrategy.dispose,
                            userAgentPackageName: 'com.gaonbazaar.customer',
                            keepBuffer: 2,
                            panBuffer: 1,
                            errorTileCallback: (tile, error, stackTrace) {
                              final safeErr = error.toString().replaceAll(RegExp(r'apiKey=[^&\s]+', caseSensitive: false), 'apiKey=REDACTED');
                              debugPrint('[GBMap:CustomerTracking] tile_error style=${_tileState.activeStyleName} z=${tile.coordinates.z}/${tile.coordinates.x}/${tile.coordinates.y} err=$safeErr');
                              if (_tileState.recordTileError()) {
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (mounted) setState(() {});
                                });
                                WidgetsBinding.instance.ensureVisualUpdate();
                              }
                            },
                          ),
                          if (osmRoute.length >= 2)
                            fmap.PolylineLayer(
                              polylines: [
                                fmap.Polyline(
                                  points: osmRoute,
                                  color: GBColors.primary,
                                  strokeWidth: 4.5,
                                ),
                              ],
                            )
                          else if (hasRunnerCoords && hasDestCoords)
                            fmap.PolylineLayer(
                              polylines: [
                                fmap.Polyline(
                                  points: [osm.LatLng(rLat!, rLng!), osm.LatLng(dLat!, dLng!)],
                                  color: GBColors.primary,
                                  strokeWidth: 3.5,
                                ),
                              ],
                            )
                          else if (hasStoreCoords && hasDestCoords)
                            fmap.PolylineLayer(
                              polylines: [
                                fmap.Polyline(
                                  points: [osm.LatLng(sLat!, sLng!), osm.LatLng(dLat!, dLng!)],
                                  color: GBColors.primary.withValues(alpha: 0.72),
                                  strokeWidth: 3.5,
                                ),
                              ],
                            ),
                          fmap.MarkerLayer(markers: osmMarkers),
                        ],
                      ),
                      if (_tileState.showErrorBanner)
                        Positioned(
                          left: 8,
                          right: 8,
                          top: 8,
                          child: Material(
                            key: const Key('map_tile_error_banner'),
                            elevation: 2,
                            borderRadius: BorderRadius.circular(8),
                            color: isDark ? const Color(0xFF3B240C) : const Color(0xFFFFF7ED),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Row(
                                children: [
                                  Icon(Icons.wifi_off_rounded, size: 14, color: Colors.orange.shade800),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      isHi ? kMapTilesLoadErrorHi : kMapTilesLoadErrorEn,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: isDark ? const Color(0xFFFDE68A) : const Color(0xFF9A3412),
                                      ),
                                    ),
                                  ),
                                  if (_tileState.canRetry)
                                    TextButton(
                                      key: const Key('btn_retry_map_tiles'),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        minimumSize: Size.zero,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () {
                                        if (_tileState.retry()) {
                                          setState(() {});
                                        }
                                      },
                                      child: Text(
                                        isHi ? 'पुनः प्रयास' : 'Retry',
                                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: GBColors.primary),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (!_useNativeGoogleMaps)
                        Positioned(
                          left: 8,
                          bottom: 6,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.88),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                _tileState.activeAttribution,
                                style: const TextStyle(fontSize: 8, color: Colors.black87, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_useNativeGoogleMaps) ...[
                              FloatingActionButton.small(
                                key: const Key('btn_toggle_tracking_satellite'),
                                heroTag: 'toggle_tracking_satellite',
                                tooltip: isHi ? 'सैटेलाइट / मैप बदलें' : 'Toggle Map / Satellite',
                                backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                                foregroundColor: GBColors.primary,
                                onPressed: () => setState(() => _trackingSatelliteMode = !_trackingSatelliteMode),
                                child: Icon(
                                  _trackingSatelliteMode ? Icons.map_outlined : Icons.satellite_alt,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            FloatingActionButton.small(
                              key: const Key('btn_recenter_tracking_map'),
                              heroTag: 'recenter_tracking_map',
                              tooltip: isHi ? 'पूरा मार्ग दिखाएं' : 'Recenter / Fit Route',
                              backgroundColor: isDark ? GBColors.cardDark : Colors.white,
                              foregroundColor: GBColors.primary,
                              onPressed: _fitTrackingMapBounds,
                              child: const Icon(Icons.center_focus_strong, size: 18),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
            const SizedBox(height: 12),
          ],

          if (_hasAssignedRunner || isOutForDelivery) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: GBColors.primary.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(color: GBColors.primary, shape: BoxShape.circle),
                    child: const Icon(Icons.delivery_dining, color: Colors.white, size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          runnerName != null && runnerName.trim().isNotEmpty
                              ? (isHi ? 'डिलीवरी पार्टनर: $runnerName' : 'Delivery Partner: $runnerName')
                              : (isHi ? 'डिलीवरी पार्टनर नियुक्त हुआ' : 'Delivery Partner Assigned'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (runnerVehicle != null && runnerVehicle.trim().isNotEmpty) runnerVehicle,
                            if (runnerPhone != null && runnerPhone.trim().isNotEmpty) runnerPhone,
                            if (isRunnerAssignedStage)
                              (isHi ? 'दुकान से पिकअप के लिए जा रहे हैं' : 'Heading to store for pickup'),
                          ].where((e) => e.isNotEmpty).join(' • '),
                          style: TextStyle(fontSize: 11.5, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],

          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _buildTrackingMetricRow(
                    key: const Key('metric_estimated_arrival'),
                    icon: Icons.schedule_outlined,
                    label: loc.tr('estimated_delivery_time_label'),
                    value: (isPickedUpOrTransit && remainingKm != null && remainingKm <= 0.30)
                        ? (isHi ? 'अभी पहुँच रहे हैं' : 'Arriving now')
                        : etaMinutes != null
                            ? (etaMinutes <= 1
                                ? (isHi ? 'लगभग 1 मिनट' : 'Arriving (~1 min)')
                                : (isHi ? 'लगभग $etaMinutes मिनट' : 'Arriving in $etaMinutes mins'))
                            : (isHi ? 'GPS के बाद' : 'Pending GPS'),
                    subtitle: (etaMinutes != null && etaMinutes > 1)
                        ? (() {
                            final est = DateTime.now().add(Duration(minutes: etaMinutes));
                            final hr12 = est.hour == 0 ? 12 : (est.hour > 12 ? est.hour - 12 : est.hour);
                            final minStr = est.minute.toString().padLeft(2, '0');
                            final ampm = est.hour >= 12 ? 'PM' : 'AM';
                            return isHi ? 'अनुमानित $hr12:$minStr $ampm' : 'Est. $hr12:$minStr $ampm';
                          })()
                        : null,
                    isDark: isDark,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildTrackingMetricRow(
                    key: const Key('metric_remaining_distance'),
                    icon: Icons.straighten_outlined,
                    label: isPickedUpOrTransit ? loc.tr('remaining_distance_label') : loc.tr('distance_label'),
                    value: isPickedUpOrTransit
                        ? (remainingKm != null
                            ? '${remainingKm.toStringAsFixed(1)} ${isHi ? "किमी" : "km"}'
                            : loc.tr('gps_unavailable_label'))
                        : (orderKm != null
                            ? '${orderKm.toStringAsFixed(1)} ${isHi ? "किमी" : "km"}'
                            : loc.tr('distance_unavailable_label')),
                    subtitle: (_tracking?.distanceIsApproximate == true &&
                            ((isPickedUpOrTransit ? remainingKm : orderKm) != null))
                        ? loc.tr('approximate_straight_line_note')
                        : null,
                    isDark: isDark,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _buildTrackingMetricRow(
            key: const Key('metric_last_gps_update'),
            icon: Icons.gps_fixed,
            label: isPickedUpOrTransit
                ? loc.tr('last_gps_update_label')
                : (isHi ? 'अंतिम अपडेट समय' : 'Last update time'),
            value: _tracking?.lastLocationUpdatedAt != null || _tracking?.gpsAgeSeconds != null
                ? _formatGpsAgeLabel(_tracking?.gpsAgeSeconds, _tracking?.lastLocationUpdatedAt, isHi)
                : _formatLocalDateTime(
                    _order.timeline.isNotEmpty ? _order.timeline.last.timestamp : _order.placedAt,
                    isHi,
                    includeYear: false,
                  ),
            isDark: isDark,
          ),
          const SizedBox(height: 8),
          _buildTrackingMetricRow(
            key: const Key('metric_pickup_delivery_updates'),
            icon: Icons.local_shipping_outlined,
            label: isHi ? 'पिकअप व डिलीवरी अपडेट' : 'Pickup & Delivery Updates',
            value: '${_pickupStageSummary(normStatus, isHi)} • ${_deliveryStageSummary(normStatus, isHi)}',
            subtitle: '${isHi ? "पिकअप" : "Pickup"}: ${_tracking?.storeName ?? _order.storeName} → ${isHi ? "डिलीवरी" : "Delivery"}: ${_tracking?.destinationAddress ?? _order.deliveryAddress}',
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  String _pickupStageSummary(String normStatus, bool isHi) {
    switch (normStatus) {
      case 'PICKED_UP':
      case 'OUT_FOR_DELIVERY':
      case 'DELIVERED':
        return isHi ? 'स्टोर से पिकअप हो गया' : 'Picked up from store';
      case 'RUNNER_ASSIGNED':
      case 'ASSIGNED':
        return isHi ? 'डिलीवरी पार्टनर पिकअप के लिए आ रहे हैं' : 'Delivery Partner heading for pickup';
      case 'PACKED':
      case 'READY_FOR_PICKUP':
        return isHi ? 'पार्सल पिकअप के लिए तैयार' : 'Ready for pickup';
      default:
        return isHi ? 'स्टोर ऑर्डर तैयार कर रहा है' : 'Preparing for pickup';
    }
  }

  String _deliveryStageSummary(String normStatus, bool isHi) {
    switch (normStatus) {
      case 'DELIVERED':
        return isHi ? 'डिलीवर हो गया' : 'Delivered';
      case 'OUT_FOR_DELIVERY':
      case 'PICKED_UP':
        return isHi ? 'डिलीवरी के लिए रास्ते में' : 'Out for delivery';
      default:
        return isHi ? 'पिकअप के बाद डिलीवरी शुरू' : 'Delivery starts after pickup';
    }
  }

  Widget _buildTrackingMetricRow({
    Key? key,
    required IconData icon,
    required String label,
    required String value,
    String? subtitle,
    required bool isDark,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: GBColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 11, color: isDark ? Colors.grey.shade400 : Colors.grey.shade600)),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 10, color: isDark ? Colors.grey.shade400 : Colors.grey.shade600),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openReturnExchangeSheet() async {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;
    final state = AppStateProvider.of(context);
    if (_order.items.isEmpty) return;

    GBOrderItem selectedItem = _order.items.first;
    String reqType = 'REFUND';
    String complaintSubtype = 'DAMAGED_ITEM';
    int reqQty = 1;
    bool statutoryOverride = false;
    bool submitting = false;
    bool uploadingEvidence = false;
    final List<String> evidenceUrls = [];
    String? errMsg;
    final notesCtrl = TextEditingController();
    final sizeCtrl = TextEditingController();
    final colourCtrl = TextEditingController();

    String mapSubtypeToReason(String sub) {
      switch (sub) {
        case 'MISSING_ITEM':
        case 'QUANTITY_MISMATCH':
          return 'MISSING_ITEM';
        case 'WRONG_ITEM':
          return 'WRONG_ITEM';
        case 'EXPIRED_ITEM':
          return 'SPOILED';
        case 'SIZE_MISMATCH':
          return 'SIZE_MISMATCH';
        case 'DELIVERY_ISSUE':
        case 'QUALITY_ISSUE':
          return 'DEFECTIVE';
        case 'DAMAGED_ITEM':
        default:
          return 'DAMAGED';
      }
    }

    final subtypeOptions = [
      {'id': 'MISSING_ITEM', 'label': loc.tr('complaint_missing_item')},
      {'id': 'QUANTITY_MISMATCH', 'label': loc.tr('complaint_quantity_mismatch')},
      {'id': 'WRONG_ITEM', 'label': loc.tr('complaint_wrong_item')},
      {'id': 'DAMAGED_ITEM', 'label': loc.tr('complaint_damaged_item')},
      {'id': 'EXPIRED_ITEM', 'label': loc.tr('complaint_expired_item')},
      {'id': 'DELIVERY_ISSUE', 'label': loc.tr('complaint_delivery_issue')},
      {'id': 'SIZE_MISMATCH', 'label': loc.tr('complaint_size_mismatch')},
      {'id': 'QUALITY_ISSUE', 'label': loc.tr('complaint_quality_issue')},
    ];

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isFashionFootwear = ['fashion', 'footwear']
              .contains((selectedItem.category ?? '').trim().toLowerCase());
          return Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, MediaQuery.of(ctx).viewInsets.bottom + 18),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    loc.tr('request_return_exchange'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<GBOrderItem>(
                    initialValue: selectedItem,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: isHi ? 'सामान चुनें' : 'Select Item',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: _order.items.map((it) {
                      return DropdownMenuItem(
                        value: it,
                        child: Text(
                          '${isHi ? it.nameHi : it.nameEn} (${it.returnWindowHours}h)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setSheetState(() {
                        selectedItem = v;
                        if (reqQty > v.quantity) reqQty = v.quantity;
                        if (!['fashion', 'footwear'].contains((v.category ?? '').toLowerCase()) && reqType == 'EXCHANGE') {
                          reqType = 'REFUND';
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text(isHi ? 'सामान लौटाना व पैसे वापसी' : 'Return & Refund'),
                        selected: reqType == 'REFUND',
                        onSelected: (_) => setSheetState(() => reqType = 'REFUND'),
                      ),
                      if (isFashionFootwear)
                        ChoiceChip(
                          label: Text(loc.tr('exchange_size')),
                          selected: reqType == 'EXCHANGE',
                          onSelected: (_) => setSheetState(() {
                            reqType = 'EXCHANGE';
                            complaintSubtype = 'SIZE_MISMATCH';
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: complaintSubtype,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: loc.tr('complaint_subtype_label'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: subtypeOptions
                        .map((opt) => DropdownMenuItem(
                              value: opt['id'],
                              child: Text(opt['label']!, overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) => setSheetState(() => complaintSubtype = v ?? 'DAMAGED_ITEM'),
                  ),
                  if (selectedItem.quantity > 1) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isHi ? 'प्रभावित मात्रा' : 'Affected Quantity',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        Row(
                          children: [
                            IconButton(
                              onPressed: reqQty > 1 ? () => setSheetState(() => reqQty--) : null,
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text('$reqQty / ${selectedItem.quantity}',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                            IconButton(
                              onPressed: reqQty < selectedItem.quantity
                                  ? () => setSheetState(() => reqQty++)
                                  : null,
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                  if (reqType == 'EXCHANGE' && isFashionFootwear) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: sizeCtrl,
                            decoration: InputDecoration(
                              labelText: isHi ? 'नया साइज' : 'New Size',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: colourCtrl,
                            decoration: InputDecoration(
                              labelText: isHi ? 'रंग (जरूरी नहीं)' : 'Colour (opt)',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: isHi ? 'दिक्कत विस्तार से लिखें' : 'Describe the issue',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: uploadingEvidence || evidenceUrls.length >= 4
                              ? null
                              : () async {
                                  final picker = ImagePicker();
                                  final picked = await picker.pickImage(
                                    source: ImageSource.gallery,
                                    maxWidth: 1024,
                                    imageQuality: 80,
                                  );
                                  if (picked == null) return;
                                  setSheetState(() => uploadingEvidence = true);
                                  try {
                                    final bytes = await picked.readAsBytes();
                                    final b64 = base64Encode(bytes);
                                    final uploadRes = await state.apiClient.uploadSupportEvidence(
                                      dataUrl: 'data:image/jpeg;base64,$b64',
                                      fileName: picked.name,
                                      orderId: _order.id,
                                    );
                                    if (!ctx.mounted) return;
                                    if (uploadRes.isSuccess && uploadRes.data?['url'] != null) {
                                      setSheetState(() {
                                        evidenceUrls.add(uploadRes.data!['url'].toString());
                                      });
                                    } else {
                                      setSheetState(() {
                                        errMsg = uploadRes.errorMessage ??
                                            (isHi ? 'फ़ोटो अपलोड नहीं हो सका।' : 'Photo upload failed.');
                                      });
                                    }
                                  } catch (_) {
                                    if (ctx.mounted) {
                                      setSheetState(() {
                                        errMsg = isHi ? 'फ़ोटो अपलोड में त्रुटि।' : 'Failed to read photo.';
                                      });
                                    }
                                  } finally {
                                    if (ctx.mounted) {
                                      setSheetState(() => uploadingEvidence = false);
                                    }
                                  }
                                },
                          icon: uploadingEvidence
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.add_a_photo_outlined, size: 17),
                          label: Text(
                            isHi
                                ? 'फ़ोटो जोड़ें (${evidenceUrls.length}/4)'
                                : 'Add Photo Evidence (${evidenceUrls.length}/4)',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (evidenceUrls.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: evidenceUrls
                          .asMap()
                          .entries
                          .map(
                            (e) => Chip(
                              label: Text('${isHi ? "फ़ोटो" : "Photo"} #${e.key + 1}', style: const TextStyle(fontSize: 11)),
                              onDeleted: () => setSheetState(() => evidenceUrls.removeAt(e.key)),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: statutoryOverride,
                    onChanged: (v) => setSheetState(() => statutoryOverride = v ?? false),
                    title: Text(
                      isHi
                          ? 'खराब, नकली या गलत सामान की खास शिकायत (कानूनी हक)'
                          : 'Statutory exception (defective / counterfeit / wrong item)',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (errMsg != null) ...[
                    Text(errMsg!, style: const TextStyle(color: GBColors.error, fontSize: 12)),
                    const SizedBox(height: 8),
                  ],
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                    onPressed: submitting || uploadingEvidence
                        ? null
                        : () async {
                            setSheetState(() {
                              submitting = true;
                              errMsg = null;
                            });
                            final res = await state.apiClient.createOrderReturn(
                              orderId: _order.id,
                              orderItemId: selectedItem.id,
                              productId: selectedItem.productId,
                              quantity: reqQty,
                              requestType: reqType,
                              complaintSubtype: complaintSubtype,
                              reason: mapSubtypeToReason(complaintSubtype),
                              notes: notesCtrl.text,
                              evidenceUrls: evidenceUrls,
                              requestedSize: sizeCtrl.text.trim().isEmpty ? null : sizeCtrl.text.trim(),
                              requestedColour: colourCtrl.text.trim().isEmpty ? null : colourCtrl.text.trim(),
                              statutoryException: statutoryOverride,
                            );
                            if (!ctx.mounted) return;
                            if (res.isSuccess) {
                              Navigator.of(ctx).pop();
                              await _refreshOrderDetails();
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(isHi ? 'रिटर्न/शिकायत अनुरोध दर्ज हो गया।' : 'Complaint / Return request submitted.'),
                                    backgroundColor: GBColors.success,
                                  ),
                                );
                              }
                            } else {
                              setSheetState(() {
                                submitting = false;
                                errMsg = res.errorMessage ?? (isHi ? 'अनुरोध विफल रहा।' : 'Request failed.');
                              });
                            }
                          },
                    child: Text(submitting ? (isHi ? 'सबमिट हो रहा...' : 'Submitting...') : (isHi ? 'अनुरोध सबमिट करें' : 'Submit Request')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    notesCtrl.dispose();
    sizeCtrl.dispose();
    colourCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final normStatus = _order.status.trim().toUpperCase();
    final isExceptionalStatus =
        normStatus == 'CANCELLED' || normStatus == 'REJECTED' || normStatus == 'RETURNED';

    final stages = [
      {'status': 'PLACED', 'label': loc.tr('stage_order_placed'), 'icon': Icons.shopping_bag_outlined},
      {'status': 'ACCEPTED', 'label': loc.tr('stage_store_accepted'), 'icon': Icons.storefront_outlined},
      {'status': 'PACKED', 'label': loc.tr('stage_package_ready'), 'icon': Icons.inventory_2_outlined},
      {'status': 'RUNNER_ASSIGNED', 'label': loc.tr('stage_runner_assigned'), 'icon': Icons.person_pin_circle_outlined},
      {'status': 'PICKED_UP', 'label': loc.tr('stage_picked_up'), 'icon': Icons.local_shipping_outlined},
      {'status': 'OUT_FOR_DELIVERY', 'label': loc.tr('stage_out_for_delivery'), 'icon': Icons.delivery_dining},
      {'status': 'DELIVERED', 'label': loc.tr('stage_delivered'), 'icon': Icons.check_circle_outline},
    ];

    final currentStageIndex = _resolvedStageIndex(_order.status);

    final isOutForDelivery = _order.status == 'OUT_FOR_DELIVERY' ||
        _order.status == 'RUNNER_ASSIGNED' ||
        _order.status == 'PICKED_UP';
    final canShowDeliveryPin = !_isOrderClosed &&
        (_order.paymentMethod.trim().toUpperCase() == 'COD' ||
            _order.paymentStatus.trim().toUpperCase() == 'PAID');

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: loc.isHindi ? 'पीछे जाएं' : 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(loc.tr('order_tracking'), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Order ID & Status Header Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${loc.tr('order_id')}${_order.shortDisplayId}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GBOrderStatusBadge(status: _order.status),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${_order.storeName} • ${_order.deliveryAddress}',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                    ),
                  ),
                  if (_order.foodPrepStatus != null && _order.foodPrepStatus!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${loc.isHindi ? "रसोई स्थिति" : "Kitchen"}: ${_order.foodPrepStatus!}'
                        '${_order.estimatedPrepMinutes != null ? " (~${_order.estimatedPrepMinutes} min)" : ""}',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.orange.shade900),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Section 1: 4-Digit Delivery Verification PIN Card
            if (canShowDeliveryPin)
              Container(
                key: const Key('section_delivery_verification_pin'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: GBColors.primary.withAlpha(20),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: GBColors.primary.withAlpha(80)),
                ),
                child: Column(
                  children: [
                    Text(
                      loc.tr('delivery_verification_pin'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GBColors.primary),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _order.deliveryOtp,
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 8,
                        color: GBColors.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      loc.tr('show_otp_to_runner'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87),
                    ),
                  ],
                ),
              ),

            if (canShowDeliveryPin) const SizedBox(height: 16),

            // Section 2: Contact Runner with two divided tabs ([Chat] | [Call])
            if (!_isOrderClosed)
              Container(
                key: const Key('section_contact_runner'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? GBColors.borderDark : GBColors.borderLight,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.support_agent_outlined, color: GBColors.primary, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            loc.tr('contact_runner'),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _hasAssignedRunner
                          ? (_order.runnerName?.isNotEmpty == true
                              ? _order.runnerName!
                              : (loc.isHindi ? 'डिलीवरी पार्टनर नियुक्त हुआ' : 'Assigned Delivery Partner'))
                          : (loc.isHindi
                              ? 'डिलीवरी पार्टनर नियुक्त होने के बाद कॉल उपलब्ध होगा'
                              : 'Direct Call unlocks once a delivery partner is assigned'),
                      style: TextStyle(fontSize: 12, color: isDark ? GBColors.textSecondaryDark : GBColors.textSecondaryLight),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: GBColors.primary.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              key: const Key('tab_contact_runner_chat'),
                              onTap: _openChatWithPartner,
                              borderRadius: const BorderRadius.horizontal(left: Radius.circular(9)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.chat_bubble_outline, size: 17, color: GBColors.primary),
                                    const SizedBox(width: 6),
                                    Text(
                                      loc.tr('chat'),
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GBColors.primary),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Container(width: 1, height: 38, color: GBColors.primary.withValues(alpha: 0.25)),
                          Expanded(
                            child: InkWell(
                              key: const Key('tab_contact_runner_call'),
                              onTap: _hasAssignedRunner ? _callRunner : null,
                              borderRadius: const BorderRadius.horizontal(right: Radius.circular(9)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.phone_in_talk,
                                      size: 17,
                                      color: _hasAssignedRunner ? GBColors.primary : Colors.grey,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      loc.tr('call'),
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                        color: _hasAssignedRunner ? GBColors.primary : Colors.grey,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

            if (!_isOrderClosed && (_isConfirmedPayment || isOutForDelivery)) ...[
              const SizedBox(height: 16),
              _buildDynamicLiveTrackingCard(loc, isDark, isOutForDelivery),
            ],

            const SizedBox(height: 16),

            // Live Order Timeline — Exact 7 Standard Operational Stages Only (No Payment Confirmed stage)
            Container(
              key: const Key('section_live_order_timeline'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    loc.tr('live_order_timeline'),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  const SizedBox(height: 14),
                  if (isExceptionalStatus) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: GBColors.error.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: GBColors.error.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, color: GBColors.error, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  normStatus == 'CANCELLED'
                                      ? (loc.isHindi ? 'ऑर्डर रद्द किया गया' : 'Order Cancelled')
                                      : (normStatus == 'REJECTED'
                                          ? (loc.isHindi ? 'ऑर्डर अस्वीकार किया गया' : 'Order Rejected')
                                          : (loc.isHindi ? 'ऑर्डर वापस किया गया' : 'Order Returned')),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: GBColors.error),
                                ),
                                if ((_order.cancellationReason ?? '').trim().isNotEmpty)
                                  Text(
                                    _order.cancellationReason!,
                                    style: const TextStyle(fontSize: 12, color: GBColors.error),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  ...List.generate(stages.length, (index) {
                    final stage = stages[index];
                    final stageStatus = stage['status'] as String;
                    final label = stage['label'] as String;
                    final icon = stage['icon'] as IconData;
                    final ts = _timelineTimestampForStage(stageStatus);
                    final isCompleted = !isExceptionalStatus && (index <= currentStageIndex || ts != null);
                    final isCurrent = !isExceptionalStatus && index == currentStageIndex;

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Column(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isCompleted
                                    ? GBColors.primary
                                    : (isDark ? Colors.white10 : Colors.grey.shade200),
                                border: isCurrent
                                    ? Border.all(color: GBColors.primary.withValues(alpha: 0.45), width: 3)
                                    : null,
                              ),
                              child: Icon(
                                isCompleted ? Icons.check : icon,
                                size: 15,
                                color: isCompleted ? Colors.white : Colors.grey,
                              ),
                            ),
                            if (index < stages.length - 1)
                              Container(
                                width: 2,
                                height: 32,
                                color: !isExceptionalStatus && index < currentStageIndex
                                    ? GBColors.primary
                                    : Colors.grey.withAlpha(60),
                              ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: isCurrent ? FontWeight.w800 : (isCompleted ? FontWeight.w600 : FontWeight.w500),
                                      color: isCompleted
                                          ? (isDark ? Colors.white : Colors.black87)
                                          : Colors.grey,
                                    ),
                                  ),
                                ),
                                if (ts != null)
                                  Text(
                                    _formatLocalDateTime(ts, loc.isHindi, includeYear: false),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: isCompleted ? GBColors.primary : Colors.grey,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Complete Itemized Order Details & Bill Summary Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? GBColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? GBColors.borderDark : GBColors.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    loc.isHindi ? 'ऑर्डर सामग्री एवं बिल विवरण' : 'Order Items & Bill Details',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: _order.paymentStatus == 'PAID'
                          ? GBColors.success.withAlpha(25)
                          : (_order.paymentStatus == 'FAILED'
                              ? GBColors.error.withAlpha(25)
                              : GBColors.warning.withAlpha(25)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _order.paymentStatus == 'PAID'
                          ? loc.tr('payment_status_paid')
                          : (_order.paymentMethod == 'COD'
                              ? loc.tr('payment_status_cod_pending')
                              : (_order.paymentStatus == 'FAILED'
                                  ? loc.tr('payment_incomplete')
                                  : loc.tr('payment_verification_pending'))),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _order.paymentStatus == 'PAID'
                            ? GBColors.success
                            : (_order.paymentStatus == 'FAILED' ? GBColors.error : GBColors.warning),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${loc.isHindi ? "ऑर्डर का समय" : "Order Placed"}: ${_formatLocalDateTime(_order.placedAt, loc.isHindi)}',
                    style: TextStyle(fontSize: 12, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                  ),
                  const Divider(height: 18),
                  if (_order.items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        loc.isHindi ? 'किराना सामग्री पैक हो रही है' : 'Items being packed',
                        style: const TextStyle(fontSize: 13, color: Colors.grey),
                      ),
                    )
                  else
                    ..._order.items.map((item) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            GBProductImage(
                              imageUrl: item.imageUrl,
                              width: 38,
                              height: 38,
                              borderRadius: 6,
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: GBColors.primary.withAlpha(25),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '${item.quantity}x',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: GBColors.primary),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    loc.isHindi ? item.nameHi : item.nameEn,
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                  Text(
                                    '${item.unit} • ₹${item.unitPrice.toStringAsFixed(0)}',
                                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                                  ),
                                  if (item.selectedVariantLabel != null && item.selectedVariantLabel!.isNotEmpty)
                                    Text(
                                      'Option: ${item.selectedVariantLabel!}',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.teal.shade700),
                                    ),
                                  if (item.selectedAddons.isNotEmpty)
                                    Text(
                                      '+ ${item.selectedAddons.map((a) => a['name'] ?? '').where((s) => s.toString().isNotEmpty).join(', ')}',
                                      style: const TextStyle(fontSize: 10.5, color: Colors.grey),
                                    ),
                                  if ((item.deviceSerialOrImei ?? item.deviceSerialMasked ?? '').isNotEmpty)
                                    Text(
                                      'Serial / IMEI: ${item.deviceSerialOrImei ?? item.deviceSerialMasked}',
                                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Colors.blueGrey),
                                    ),
                                ],
                              ),
                            ),
                            Text(
                              '₹${item.totalPrice.toStringAsFixed(0)}',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ],
                        ),
                      );
                    }),
                  const Divider(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(loc.isHindi ? 'सामग्री उप-योग' : 'Item Subtotal', style: const TextStyle(fontSize: 12)),
                      Text('₹${_order.subtotal.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(loc.isHindi ? 'डिलीवरी शुल्क' : 'Delivery Fee', style: const TextStyle(fontSize: 12)),
                      Text('₹${_order.deliveryFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(loc.isHindi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee', style: const TextStyle(fontSize: 12)),
                      Text('₹${_order.platformFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  if (_order.codFee > 0) ...[
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(loc.tr('cod_handling_fee'), style: const TextStyle(fontSize: 12)),
                        Text('₹${_order.codFee.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ],
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        loc.isHindi ? 'कुल राशि' : 'Grand Total',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        '₹${_order.totalAmount.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: GBColors.primary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        _order.paymentMethod == 'COD' ? Icons.payments_outlined : Icons.account_balance_wallet_outlined,
                        size: 16,
                        color: Colors.grey,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${loc.isHindi ? "भुगतान विधि" : "Payment"}: ${_order.paymentMethod == "COD" ? (loc.isHindi ? "कैश ऑन डिलीवरी (COD)" : "Cash on Delivery (COD)") : "Razorpay ${_order.paymentSubmethod ?? 'Online'}"}',
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                    ],
                  ),
                  if (_order.paymentMethod != 'COD' &&
                      _order.paymentStatus != 'PAID' &&
                      _order.paymentStatus != 'REFUNDED' &&
                      _order.status != 'CANCELLED' &&
                      _order.status != 'DELIVERED') ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            loc.isHindi
                                ? 'ऑनलाइन भुगतान पूरा नहीं हुआ (${_order.paymentStatus})'
                                : 'Online Payment Incomplete (${_order.paymentStatus})',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Colors.amber.shade900),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: GBColors.primary,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                  ),
                                  onPressed: _isProcessingPayment ? null : _retryOnlinePayment,
                                  child: Text(
                                    loc.isHindi ? 'UPI भुगतान करें' : 'Retry UPI',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _isProcessingPayment ? null : _switchOrderToCod,
                                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 8)),
                                  child: Text(
                                    loc.isHindi ? 'COD चुनें' : 'Switch to COD',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _isProcessingPayment ? null : _refreshPaymentStatus,
                              child: Text(
                                loc.isHindi ? 'भुगतान स्थिति रीफ़्रेश करें' : 'Refresh Payment Status',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_order.status == 'CANCELLED') ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.red.withAlpha(20),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.cancel, color: Colors.red, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _order.paymentStatus == 'REFUNDED'
                                  ? (loc.isHindi ? 'ऑर्डर रद्द: रिफ़ंड प्रक्रिया शुरू कर दी गई है।' : 'Order Cancelled: Refund initiated to original source.')
                                  : (loc.isHindi ? 'ऑर्डर रद्द कर दिया गया है।' : 'Order has been cancelled.'),
                              style: const TextStyle(fontSize: 12, color: Colors.red, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 16),

            // 120s Cancellation Section + Post-120s Support CTA
            if ((_order.status.toUpperCase() == 'PLACED' || _order.status.toUpperCase() == 'CONFIRMED') && _secondsRemaining > 0)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: GBColors.warning.withAlpha(25),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: GBColors.warning.withAlpha(120)),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.timer_outlined, color: GBColors.warning, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            loc.isHindi
                                ? 'ऑर्डर रद्द करने के लिए शेष समय: ${_secondsRemaining} सेकंड'
                                : 'Time remaining to cancel: ${_secondsRemaining}s',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: _isCancelling ? null : _handleCancel,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GBColors.error,
                        side: const BorderSide(color: GBColors.error),
                        minimumSize: const Size.fromHeight(40),
                      ),
                      child: _isCancelling
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: GBColors.error),
                            )
                          : Text(loc.tr('cancel_order')),
                    ),
                  ],
                ),
              )
            else if (const {'PLACED', 'CONFIRMED', 'PACKED', 'RUNNER_ASSIGNED', 'PICKED_UP', 'OUT_FOR_DELIVERY'}
                .contains(_order.status.toUpperCase()))
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark ? GBColors.cardDark : Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      loc.tr('cancel_window_closed'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      loc.isHindi
                          ? 'आपातकालीन बदलाव या सहायता के लिए हमारी सपोर्ट टीम से संपर्क करें।'
                          : 'For urgent order assistance or verified issues, contact Customer Support.',
                      style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const SupportHubScreen()),
                        );
                      },
                      icon: const Icon(Icons.support_agent_outlined, size: 17),
                      label: Text(
                        loc.tr('cancel_window_support_cta'),
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),

            if (_orderRefunds.isNotEmpty ||
                _order.paymentStatus.toUpperCase() == 'REFUNDED' ||
                _order.paymentStatus.toUpperCase() == 'PARTIALLY_REFUNDED') ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: GBColors.success.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: GBColors.success.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.currency_rupee_rounded, size: 18, color: GBColors.success),
                        const SizedBox(width: 6),
                        Text(
                          loc.tr('refund_details_title'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_orderRefunds.isEmpty) ...[
                      Text(
                        '${loc.tr('refund_status_label')}: ${_order.paymentStatus}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      if (_order.refundMethod != null)
                        Text(
                          '${loc.tr('refund_source_label')}: ${_order.refundMethod}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (_order.refundTimeline != null)
                        Text(
                          '${loc.tr('refund_timeline_label')}: ${_order.refundTimeline}',
                          style: const TextStyle(fontSize: 12),
                        ),
                    ] else
                      for (final rf in _orderRefunds) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isDark ? GBColors.cardDark : Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: GBColors.success.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '₹${rf['refund_amount'] ?? rf['amount'] ?? 0}',
                                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: GBColors.success),
                                  ),
                                  Text(
                                    (rf['refund_status'] ?? rf['status'] ?? 'INITIATED').toString(),
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: GBColors.primary),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${loc.tr('refund_source_label')}: ${rf['refund_method_label'] ?? rf['refund_method'] ?? _order.paymentMethod}',
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                              if ((rf['gateway_refund_id'] ?? '').toString().isNotEmpty)
                                Text(
                                  '${loc.tr('refund_ref_label')}: ${rf['gateway_refund_id']}',
                                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                                ),
                              if ((rf['expected_timeline'] ?? rf['timeline_note'] ?? _order.refundTimeline ?? '').toString().isNotEmpty)
                                Text(
                                  '${loc.tr('refund_timeline_label')}: ${rf['expected_timeline'] ?? rf['timeline_note'] ?? _order.refundTimeline}',
                                  style: TextStyle(fontSize: 11, color: Colors.blue.shade700),
                                ),
                            ],
                          ),
                        ),
                      ],
                    Text(
                      loc.tr('refund_zero_fee_note'),
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 24),

            // Bottom Actions: Strictly View Receipt and Buy Again stacked vertically full-width
            Column(
              key: const Key('section_order_bottom_actions'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_orderReturns.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: isDark ? GBColors.cardDark : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          loc.isHindi ? 'रिटर्न व एक्सचेंज स्थिति' : 'Return / Exchange Requests',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                        const SizedBox(height: 8),
                        for (final rr in _orderReturns) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: GBColors.primary.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${rr.requestType} • ${rr.complaintSubtype ?? rr.reason} (x${rr.quantity})',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                    Text(rr.status, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: GBColors.primary)),
                                  ],
                                ),
                                if (rr.requestedSize != null || rr.requestedColour != null)
                                  Text(
                                    'Requested: ${[rr.requestedSize, rr.requestedColour].where((e) => e != null && e.isNotEmpty).join(' / ')}',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                if (rr.pickupOtp != null && rr.pickupOtp!.isNotEmpty)
                                  Text(
                                    '${loc.isHindi ? "पिकअप OTP" : "Return Pickup PIN"}: ${rr.pickupOtp}',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: GBColors.primary),
                                  ),
                                if (rr.exchangeDeliveryOtp != null && rr.exchangeDeliveryOtp!.isNotEmpty)
                                  Text(
                                    '${loc.isHindi ? "एक्सचेंज डिलीवरी OTP" : "Exchange Delivery PIN"}: ${rr.exchangeDeliveryOtp}',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.teal),
                                  ),
                                if (rr.refundAmount > 0)
                                  Text(
                                    'Refund: ₹${rr.refundAmount.toStringAsFixed(0)}${rr.refundStatus != null ? " • ${rr.refundStatus}" : ""}',
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: GBColors.success),
                                  ),
                                if (rr.refundMethod != null && rr.refundMethod!.isNotEmpty)
                                  Text(
                                    '${loc.tr('refund_source_label')}: ${rr.refundMethod}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                if (rr.gatewayRefundId != null && rr.gatewayRefundId!.isNotEmpty)
                                  Text(
                                    '${loc.tr('refund_ref_label')}: ${rr.gatewayRefundId}',
                                    style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_order.status.toUpperCase() == 'DELIVERED' && _order.items.isNotEmpty) ...[
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('btn_order_return_exchange'),
                      onPressed: _openReturnExchangeSheet,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orange.shade800,
                        side: BorderSide(color: Colors.orange.shade700, width: 1.4),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.assignment_return_outlined, size: 19),
                      label: Text(
                        loc.tr('request_return_exchange'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (_isOrderClosed) ...[
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const Key('btn_order_view_receipt'),
                      onPressed: _showCommercialReceiptModal,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GBColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.receipt_long, size: 19),
                      label: Text(
                        loc.isHindi ? 'रसीद देखें' : 'View Receipt',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
