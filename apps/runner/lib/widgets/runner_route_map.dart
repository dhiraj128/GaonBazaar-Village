import 'dart:ui' as ui;
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart' as osm;
import 'package:shared_models/shared_models.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/runner_theme.dart';

const String _compiledRunnerMapsKey = String.fromEnvironment('GOOGLE_MAPS_API_KEY');
const MethodChannel _runnerMapsConfigChannel = MethodChannel('com.gaonbazaar.runner/maps_config');

bool get _hasValidRunnerMapsKey {
  final k = _compiledRunnerMapsKey.trim();
  return k.isNotEmpty &&
      k.startsWith('AIza') &&
      k != 'AIzaSyGaonBazaarVillageMapsKeyMinapurMuzaffarpur' &&
      k != 'AIzaSyBqHZrBX7WMEw2vt5COVwfK7a4lZpGapMc';
}

Future<void> launchExternalGoogleMapsNavigation(
  BuildContext context, {
  required double? lat,
  required double? lng,
  required String destinationLabel,
  required bool isHindi,
}) async {
  if (!hasValidCoordinates(lat, lng)) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isHindi
              ? '$destinationLabel के सटीक निर्देशांक उपलब्ध नहीं हैं।'
              : 'Exact GPS coordinates are unavailable for $destinationLabel.',
        ),
        backgroundColor: GBColors.error,
      ),
    );
    return;
  }

  final navUri = buildGoogleNavigationUri(lat!, lng!);
  final webUri = buildGoogleMapsDirectionsUri(lat, lng);

  try {
    if (await canLaunchUrl(navUri)) {
      final launched = await launchUrl(navUri, mode: LaunchMode.externalApplication);
      if (launched) return;
    }
    if (await canLaunchUrl(webUri)) {
      final launched = await launchUrl(webUri, mode: LaunchMode.externalApplication);
      if (launched) return;
    }
    await launchUrl(webUri, mode: LaunchMode.platformDefault);
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isHindi
              ? 'Google Maps खोला नहीं जा सका।'
              : 'Could not launch Google Maps navigation.',
        ),
        backgroundColor: GBColors.error,
      ),
    );
  }
}

/// Interactive Runner tracking map supporting native Google Maps (`google_maps_flutter`)
/// when a Runner-authorized Android Maps key is present, with interactive road/satellite
/// `FlutterMap` fallback so active runs always show real roads, pins, and routes.
class RunnerRouteOverviewMap extends StatefulWidget {
  final GBOrder order;
  final double? runnerLatitude;
  final double? runnerLongitude;
  final List<List<double>> routePoints;
  final bool isHindi;
  final bool isGpsStale;
  final double height;

  const RunnerRouteOverviewMap({
    super.key,
    required this.order,
    required this.runnerLatitude,
    required this.runnerLongitude,
    this.routePoints = const [],
    required this.isHindi,
    this.isGpsStale = false,
    this.height = 228,
  });

  @override
  State<RunnerRouteOverviewMap> createState() => _RunnerRouteOverviewMapState();
}

class _RunnerRouteOverviewMapState extends State<RunnerRouteOverviewMap> {
  final MapController _osmController = MapController();
  final MapTileFallbackState _tileState = MapTileFallbackState();
  gmaps.GoogleMapController? _googleController;
  gmaps.BitmapDescriptor? _motorcycleMarkerIcon;
  bool _hasManifestMapsKey = false;
  bool _satelliteMode = false;
  double _zoom = 14.2;

  // Native Google Maps SDK for Android/iOS (standard tier — no custom Cloud Map ID);
  // external Google Maps handles turn-by-turn navigation via google.navigation URI.
  bool get _useNativeGoogleMaps =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _initManifestMapsKey();
    _initMotorcycleMarker();
  }

  @override
  void dispose() {
    _googleController?.dispose();
    _googleController = null;
    _osmController.dispose();
    super.dispose();
  }

  Future<void> _initManifestMapsKey() async {
    try {
      final hasKey = await _runnerMapsConfigChannel.invokeMethod<bool>('hasManifestApiKey');
      if (mounted && hasKey == true && !_hasManifestMapsKey) {
        setState(() => _hasManifestMapsKey = true);
      }
    } catch (_) {}
  }

  Future<void> _initMotorcycleMarker() async {
    try {
      const sz = 96.0;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder, const Rect.fromLTWH(0, 0, sz, sz));
      const center = Offset(sz / 2, sz / 2);

      canvas.drawCircle(
        center.translate(0, 2),
        sz * 0.44,
        Paint()..color = Colors.black.withValues(alpha: 0.25),
      );
      canvas.drawCircle(center, sz * 0.42, Paint()..color = RunnerPalette.royalBlue);
      canvas.drawCircle(
        center,
        sz * 0.42,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5.0,
      );

      final stroke = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final fill = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill;

      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(27, 41, 16, 14), const Radius.circular(3)),
        fill,
      );
      canvas.drawCircle(const Offset(65, 33), 6.2, fill);
      final riderPath = Path()
        ..moveTo(49, 55)
        ..lineTo(59, 43)
        ..lineTo(68, 49)
        ..lineTo(75, 49);
      canvas.drawPath(riderPath, stroke);
      final bikePath = Path()
        ..moveTo(35, 68)
        ..lineTo(44, 59)
        ..lineTo(67, 59)
        ..lineTo(74, 48)
        ..moveTo(67, 59)
        ..lineTo(77, 70);
      canvas.drawPath(bikePath, stroke);
      canvas.drawCircle(const Offset(36, 71), 8.2, stroke);
      canvas.drawCircle(const Offset(76, 71), 8.2, stroke);

      final img = await recorder.endRecording().toImage(sz.toInt(), sz.toInt());
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      if (byteData != null && mounted) {
        setState(() {
          _motorcycleMarkerIcon = gmaps.BitmapDescriptor.bytes(
            byteData.buffer.asUint8List(),
            width: 42,
            height: 42,
          );
        });
      }
    } catch (_) {}
  }

  bool get _isPickupPhase {
    final st = widget.order.status.trim().toUpperCase();
    return st == 'RUNNER_ASSIGNED' || st == 'ASSIGNED' || st == 'PACKED';
  }

  List<osm.LatLng> _collectPoints() {
    final pts = <osm.LatLng>[];
    final showStore = _isPickupPhase && hasValidCoordinates(widget.order.storeLatitude, widget.order.storeLongitude);
    final showCustomer = !_isPickupPhase && hasValidCoordinates(widget.order.deliveryLatitude, widget.order.deliveryLongitude);
    if (!widget.isGpsStale && hasValidCoordinates(widget.runnerLatitude, widget.runnerLongitude)) {
      pts.add(osm.LatLng(widget.runnerLatitude!, widget.runnerLongitude!));
    }
    if (showStore) {
      pts.add(osm.LatLng(widget.order.storeLatitude!, widget.order.storeLongitude!));
    }
    if (showCustomer) {
      pts.add(osm.LatLng(widget.order.deliveryLatitude!, widget.order.deliveryLongitude!));
    }
    for (final pt in widget.routePoints) {
      if (pt.length >= 2 && hasValidCoordinates(pt[0], pt[1])) {
        pts.add(osm.LatLng(pt[0], pt[1]));
      }
    }
    return pts;
  }

  void _fitAllPins() {
    final pts = _collectPoints();
    if (pts.isEmpty) return;
    if (_useNativeGoogleMaps && _googleController != null) {
      final gPts = pts.map((p) => gmaps.LatLng(p.latitude, p.longitude)).toList();
      if (gPts.length == 1) {
        _googleController!.animateCamera(gmaps.CameraUpdate.newLatLngZoom(gPts.first, 15.0));
        return;
      }
      double minLat = gPts.first.latitude, maxLat = gPts.first.latitude;
      double minLng = gPts.first.longitude, maxLng = gPts.first.longitude;
      for (final p in gPts) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLng) minLng = p.longitude;
        if (p.longitude > maxLng) maxLng = p.longitude;
      }
      if ((maxLat - minLat).abs() < 0.0005 && (maxLng - minLng).abs() < 0.0005) {
        _googleController!.animateCamera(gmaps.CameraUpdate.newLatLngZoom(gPts.first, 15.5));
        return;
      }
      _googleController!.animateCamera(
        gmaps.CameraUpdate.newLatLngBounds(
          gmaps.LatLngBounds(
            southwest: gmaps.LatLng(minLat, minLng),
            northeast: gmaps.LatLng(maxLat, maxLng),
          ),
          48,
        ),
      );
      return;
    }

    try {
      if (pts.length == 1) {
        _osmController.move(pts.first, 15.0);
      } else {
        _osmController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(pts),
            padding: const EdgeInsets.all(42),
          ),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasStore = _isPickupPhase && hasValidCoordinates(widget.order.storeLatitude, widget.order.storeLongitude);
    final hasCustomer = !_isPickupPhase && hasValidCoordinates(widget.order.deliveryLatitude, widget.order.deliveryLongitude);
    final hasRunner = !widget.isGpsStale && hasValidCoordinates(widget.runnerLatitude, widget.runnerLongitude);
    final allPts = _collectPoints();

    if (allPts.isEmpty) {
      return Container(
        height: 112,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? RunnerPalette.darkCard : RunnerPalette.cardSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: isDark ? RunnerPalette.darkBorder : RunnerPalette.cardBorder),
        ),
        child: Row(
          children: [
            const Icon(Icons.location_off_outlined, color: RunnerPalette.royalBlue),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.isHindi
                    ? 'इस ऑर्डर के लिए सटीक मानचित्र निर्देशांक उपलब्ध नहीं हैं।'
                    : 'Exact pickup and drop map coordinates are unavailable for this order.',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? RunnerPalette.darkTextSecondary : RunnerPalette.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_useNativeGoogleMaps) {
      return _buildGoogleMapView(
        isDark: isDark,
        hasStore: hasStore,
        hasCustomer: hasCustomer,
        hasRunner: hasRunner,
        initialCenter: gmaps.LatLng(allPts.first.latitude, allPts.first.longitude),
      );
    }

    return _buildInteractiveOsmMapView(
      isDark: isDark,
      hasStore: hasStore,
      hasCustomer: hasCustomer,
      hasRunner: hasRunner,
      allPts: allPts,
    );
  }

  Widget _buildGoogleMapView({
    required bool isDark,
    required bool hasStore,
    required bool hasCustomer,
    required bool hasRunner,
    required gmaps.LatLng initialCenter,
  }) {
    final gMarkers = <gmaps.Marker>{
      if (hasStore)
        gmaps.Marker(
          markerId: const gmaps.MarkerId('store_pickup'),
          position: gmaps.LatLng(widget.order.storeLatitude!, widget.order.storeLongitude!),
          icon: gmaps.BitmapDescriptor.defaultMarkerWithHue(gmaps.BitmapDescriptor.hueAzure),
          infoWindow: gmaps.InfoWindow(title: widget.order.storeName),
        ),
      if (hasCustomer)
        gmaps.Marker(
          markerId: const gmaps.MarkerId('customer_drop'),
          position: gmaps.LatLng(widget.order.deliveryLatitude!, widget.order.deliveryLongitude!),
          icon: gmaps.BitmapDescriptor.defaultMarkerWithHue(gmaps.BitmapDescriptor.hueRed),
          infoWindow: gmaps.InfoWindow(
            title: widget.isHindi ? 'ग्राहक लोकेशन' : 'Customer Drop',
            snippet: widget.order.deliveryAddress,
          ),
        ),
      if (hasRunner)
        gmaps.Marker(
          markerId: const gmaps.MarkerId('runner_gps'),
          position: gmaps.LatLng(widget.runnerLatitude!, widget.runnerLongitude!),
          icon: _motorcycleMarkerIcon ??
              gmaps.BitmapDescriptor.defaultMarkerWithHue(gmaps.BitmapDescriptor.hueBlue),
          infoWindow: gmaps.InfoWindow(
            title: widget.isHindi ? 'आप (डिलीवरी साथी)' : 'You (Gaon Mitra)',
          ),
        ),
    };

    final roadPts = widget.routePoints
        .where((p) => p.length >= 2 && hasValidCoordinates(p[0], p[1]))
        .map((p) => gmaps.LatLng(p[0], p[1]))
        .toList();

    final gPolylines = <gmaps.Polyline>{
      if (roadPts.length >= 2)
        gmaps.Polyline(
          polylineId: const gmaps.PolylineId('road_route'),
          points: roadPts,
          color: RunnerPalette.royalBlue,
          width: 5,
        )
      else ...{
        if (hasRunner && hasStore)
          gmaps.Polyline(
            polylineId: const gmaps.PolylineId('runner_to_store'),
            points: [
              gmaps.LatLng(widget.runnerLatitude!, widget.runnerLongitude!),
              gmaps.LatLng(widget.order.storeLatitude!, widget.order.storeLongitude!),
            ],
            color: RunnerPalette.royalBlue,
            width: 4,
            patterns: [gmaps.PatternItem.dash(14), gmaps.PatternItem.gap(8)],
          ),
        if (hasRunner && hasCustomer)
          gmaps.Polyline(
            polylineId: const gmaps.PolylineId('runner_to_customer'),
            points: [
              gmaps.LatLng(widget.runnerLatitude!, widget.runnerLongitude!),
              gmaps.LatLng(widget.order.deliveryLatitude!, widget.order.deliveryLongitude!),
            ],
            color: RunnerPalette.navyHeader,
            width: 5,
          ),
      }
    };

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          border: Border.all(color: RunnerPalette.royalBlue.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Stack(
          children: [
            gmaps.GoogleMap(
              key: const Key('runner_active_google_map'),
              initialCameraPosition: gmaps.CameraPosition(target: initialCenter, zoom: 14.5),
              mapType: _satelliteMode ? gmaps.MapType.hybrid : gmaps.MapType.normal,
              markers: gMarkers,
              polylines: gPolylines,
              myLocationEnabled: false,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: true,
              zoomGesturesEnabled: true,
              scrollGesturesEnabled: true,
              mapToolbarEnabled: false,
              onMapCreated: (ctrl) {
                _googleController = ctrl;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _fitAllPins();
                });
              },
            ),
            _buildLegendPill(isDark, hasStore, hasCustomer, hasRunner),
            if (!_satelliteMode && _tileState.showErrorBanner)
              Positioned(
                left: 8,
                right: 8,
                bottom: 28,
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
                            widget.isHindi ? kMapTilesLoadErrorHi : kMapTilesLoadErrorEn,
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
                              widget.isHindi ? 'पुनः प्रयास' : 'Retry',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: RunnerPalette.royalBlue),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 8,
              bottom: 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _satelliteMode ? '© Esri World Imagery' : _tileState.activeAttribution,
                    style: const TextStyle(fontSize: 8, color: Colors.black87, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 10,
              top: 10,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _mapIconButton(
                    isDark: isDark,
                    icon: _satelliteMode ? Icons.map_outlined : Icons.satellite_alt,
                    onTap: () => setState(() => _satelliteMode = !_satelliteMode),
                  ),
                  const SizedBox(height: 6),
                  _mapIconButton(
                    isDark: isDark,
                    icon: Icons.my_location_rounded,
                    onTap: _fitAllPins,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInteractiveOsmMapView({
    required bool isDark,
    required bool hasStore,
    required bool hasCustomer,
    required bool hasRunner,
    required List<osm.LatLng> allPts,
  }) {
    final initialCenter = allPts.first;
    final initialCameraFit = allPts.length > 1
        ? CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(allPts),
            padding: const EdgeInsets.all(42),
          )
        : null;

    final tileUrl = _satelliteMode
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        : _tileState.activeUrlTemplate;

    final roadPts = widget.routePoints
        .where((p) => p.length >= 2 && hasValidCoordinates(p[0], p[1]))
        .map((p) => osm.LatLng(p[0], p[1]))
        .toList();

    final runnerDropLine = <osm.LatLng>[];
    if (hasRunner && hasCustomer) {
      runnerDropLine.addAll([
        osm.LatLng(widget.runnerLatitude!, widget.runnerLongitude!),
        osm.LatLng(widget.order.deliveryLatitude!, widget.order.deliveryLongitude!),
      ]);
    }
    final runnerApproachLine = <osm.LatLng>[];
    if (hasRunner && hasStore) {
      runnerApproachLine.addAll([
        osm.LatLng(widget.runnerLatitude!, widget.runnerLongitude!),
        osm.LatLng(widget.order.storeLatitude!, widget.order.storeLongitude!),
      ]);
    }

    final markers = <Marker>[
      if (hasStore)
        Marker(
          point: osm.LatLng(widget.order.storeLatitude!, widget.order.storeLongitude!),
          width: 44,
          height: 44,
          child: Tooltip(
            message: widget.isHindi ? 'पिकअप स्टोर' : 'Store Pickup',
            child: Container(
              decoration: BoxDecoration(
                color: RunnerPalette.navyHeader,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
              ),
              child: const Icon(Icons.storefront, color: Colors.white, size: 20),
            ),
          ),
        ),
      if (hasCustomer)
        Marker(
          point: osm.LatLng(widget.order.deliveryLatitude!, widget.order.deliveryLongitude!),
          width: 44,
          height: 44,
          child: Tooltip(
            message: widget.isHindi ? 'ग्राहक पिन' : 'Customer Drop Pin',
            child: Container(
              decoration: BoxDecoration(
                color: GBColors.error,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
              ),
              child: const Icon(Icons.person_pin_circle, color: Colors.white, size: 22),
            ),
          ),
        ),
      if (hasRunner)
        Marker(
          point: osm.LatLng(widget.runnerLatitude!, widget.runnerLongitude!),
          width: 42,
          height: 42,
          child: Tooltip(
            message: widget.isHindi ? 'आपकी लोकेशन' : 'Your Live GPS',
            child: Container(
              decoration: BoxDecoration(
                color: RunnerPalette.royalBlue,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
              ),
              child: const Icon(Icons.two_wheeler_rounded, color: Colors.white, size: 20),
            ),
          ),
        ),
    ];

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          border: Border.all(color: RunnerPalette.royalBlue.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Stack(
          children: [
            FlutterMap(
              key: const Key('runner_active_osm_map'),
              mapController: _osmController,
              options: MapOptions(
                initialCenter: initialCenter,
                initialZoom: 13.5,
                initialCameraFit: initialCameraFit,
                minZoom: 5,
                maxZoom: _satelliteMode ? 18 : _tileState.maxNativeZoom.toDouble(),
                backgroundColor: const Color(0xFFF2EFE9),
                onPositionChanged: (pos, _) => _zoom = pos.zoom,
              ),
              children: [
                TileLayer(
                  key: ValueKey('runner_route_tile_${_satelliteMode ? 'sat' : _tileState.activeStyleName}_${_tileState.retryGeneration}'),
                  urlTemplate: tileUrl,
                  fallbackUrl: _satelliteMode ? null : _tileState.fallbackUrlTemplate,
                  maxNativeZoom: _satelliteMode ? 18 : _tileState.maxNativeZoom,
                  evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
                  userAgentPackageName: 'com.gaonbazaar.runner',
                  keepBuffer: 2,
                  panBuffer: 1,
                  errorTileCallback: _satelliteMode
                      ? null
                      : (tile, error, stackTrace) {
                          final safeErr = error.toString().replaceAll(RegExp(r'apiKey=[^&\s]+', caseSensitive: false), 'apiKey=REDACTED');
                          debugPrint('[GBMap:RunnerRoute] tile_error style=${_tileState.activeStyleName} z=${tile.coordinates.z}/${tile.coordinates.x}/${tile.coordinates.y} err=$safeErr');
                          if (_tileState.recordTileError()) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) setState(() {});
                            });
                            WidgetsBinding.instance.ensureVisualUpdate();
                          }
                        },
                ),
                if (roadPts.length >= 2 || runnerApproachLine.length == 2 || runnerDropLine.length == 2)
                  PolylineLayer(
                    polylines: [
                      if (roadPts.length >= 2)
                        Polyline(
                          points: roadPts,
                          color: RunnerPalette.royalBlue,
                          strokeWidth: 4.5,
                        )
                      else ...[
                        if (runnerApproachLine.length == 2)
                          Polyline(
                            points: runnerApproachLine,
                            color: RunnerPalette.royalBlue,
                            strokeWidth: 3.2,
                            pattern: StrokePattern.dashed(segments: const [8, 6]),
                          ),
                        if (runnerDropLine.length == 2)
                          Polyline(
                            points: runnerDropLine,
                            color: RunnerPalette.navyHeader,
                            strokeWidth: 4.2,
                          ),
                      ],
                    ],
                  ),
                MarkerLayer(markers: markers),
              ],
            ),
            _buildLegendPill(isDark, hasStore, hasCustomer, hasRunner),
            if (!_satelliteMode && _tileState.showErrorBanner)
              Positioned(
                left: 8,
                right: 8,
                bottom: 28,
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
                            widget.isHindi ? kMapTilesLoadErrorHi : kMapTilesLoadErrorEn,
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
                              widget.isHindi ? 'पुनः प्रयास' : 'Retry',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: RunnerPalette.royalBlue),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 8,
              bottom: 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _satelliteMode ? '© Esri World Imagery' : _tileState.activeAttribution,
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
                  _mapIconButton(
                    isDark: isDark,
                    icon: _satelliteMode ? Icons.map_outlined : Icons.satellite_alt,
                    onTap: () => setState(() => _satelliteMode = !_satelliteMode),
                  ),
                  const SizedBox(height: 6),
                  _mapIconButton(
                    isDark: isDark,
                    icon: Icons.my_location_rounded,
                    onTap: _fitAllPins,
                  ),
                  const SizedBox(height: 6),
                  Material(
                    elevation: 2,
                    borderRadius: BorderRadius.circular(8),
                    color: isDark ? RunnerPalette.darkCard : Colors.white,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () {
                            _zoom = (_zoom + 1).clamp(5.0, 18.0);
                            _osmController.move(_osmController.camera.center, _zoom);
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.add, size: 17),
                          ),
                        ),
                        const Divider(height: 1),
                        InkWell(
                          onTap: () {
                            _zoom = (_zoom - 1).clamp(5.0, 18.0);
                            _osmController.move(_osmController.camera.center, _zoom);
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.remove, size: 17),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegendPill(bool isDark, bool hasStore, bool hasCustomer, bool hasRunner) {
    return Positioned(
      left: 10,
      top: 10,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: (isDark ? RunnerPalette.darkCard : Colors.white).withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasStore) ...[
              const Icon(Icons.storefront, size: 13, color: RunnerPalette.navyHeader),
              const SizedBox(width: 3),
              Text(widget.isHindi ? 'दुकान' : 'Store', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
            ],
            if (hasStore && hasCustomer) const SizedBox(width: 8),
            if (hasCustomer) ...[
              const Icon(Icons.person_pin_circle, size: 13, color: GBColors.error),
              const SizedBox(width: 3),
              Text(widget.isHindi ? 'ग्राहक' : 'Customer', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
            ],
            if (hasRunner || widget.isGpsStale) ...[
              const SizedBox(width: 8),
              Icon(
                Icons.two_wheeler_rounded,
                size: 13,
                color: hasRunner ? RunnerPalette.royalBlue : Colors.amber.shade800,
              ),
              const SizedBox(width: 3),
              Text(
                hasRunner
                    ? (widget.isHindi ? 'आप' : 'You')
                    : (widget.isHindi ? 'GPS पुराना/प्रतीक्षा' : 'GPS Waiting'),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: hasRunner ? null : Colors.amber.shade800,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _mapIconButton({
    required bool isDark,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      elevation: 2,
      borderRadius: BorderRadius.circular(8),
      color: isDark ? RunnerPalette.darkCard : Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 17, color: RunnerPalette.royalBlue),
        ),
      ),
    );
  }
}
