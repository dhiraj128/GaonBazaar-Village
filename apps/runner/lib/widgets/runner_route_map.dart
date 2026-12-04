import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as osm;
import 'package:shared_models/shared_models.dart';
import 'package:url_launcher/url_launcher.dart';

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

/// Interactive route map showing exact saved Store Pickup & Customer Delivery pins
/// alongside the Runner's live GPS location dot (no Customer-restricted Android SDK key needed).
class RunnerRouteOverviewMap extends StatefulWidget {
  final GBOrder order;
  final double? runnerLatitude;
  final double? runnerLongitude;
  final bool isHindi;
  final double height;

  const RunnerRouteOverviewMap({
    super.key,
    required this.order,
    required this.runnerLatitude,
    required this.runnerLongitude,
    required this.isHindi,
    this.height = 220,
  });

  @override
  State<RunnerRouteOverviewMap> createState() => _RunnerRouteOverviewMapState();
}

class _RunnerRouteOverviewMapState extends State<RunnerRouteOverviewMap> {
  final MapController _mapController = MapController();
  bool _satelliteMode = false;
  double _zoom = 14.0;

  List<osm.LatLng> _collectPoints() {
    final pts = <osm.LatLng>[];
    if (hasValidCoordinates(widget.order.storeLatitude, widget.order.storeLongitude)) {
      pts.add(osm.LatLng(widget.order.storeLatitude!, widget.order.storeLongitude!));
    }
    if (hasValidCoordinates(widget.order.deliveryLatitude, widget.order.deliveryLongitude)) {
      pts.add(osm.LatLng(widget.order.deliveryLatitude!, widget.order.deliveryLongitude!));
    }
    if (hasValidCoordinates(widget.runnerLatitude, widget.runnerLongitude)) {
      pts.add(osm.LatLng(widget.runnerLatitude!, widget.runnerLongitude!));
    }
    return pts;
  }

  void _fitAllPins() {
    final pts = _collectPoints();
    if (pts.isEmpty) return;
    try {
      if (pts.length == 1) {
        _mapController.move(pts.first, 15.0);
      } else {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(pts),
            padding: const EdgeInsets.all(38),
          ),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasStore = hasValidCoordinates(widget.order.storeLatitude, widget.order.storeLongitude);
    final hasCustomer = hasValidCoordinates(widget.order.deliveryLatitude, widget.order.deliveryLongitude);
    final hasRunner = hasValidCoordinates(widget.runnerLatitude, widget.runnerLongitude);
    final allPts = _collectPoints();

    if (allPts.isEmpty) {
      return Container(
        height: 110,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? GBColors.cardDark : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Row(
          children: [
            const Icon(Icons.location_off_outlined, color: Colors.grey),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.isHindi
                    ? 'इस ऑर्डर के लिए सटीक मानचित्र निर्देशांक उपलब्ध नहीं हैं।'
                    : 'Exact pickup and drop map coordinates are unavailable for this order.',
                style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }

    final initialCenter = allPts.first;
    final initialCameraFit = allPts.length > 1
        ? CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(allPts),
            padding: const EdgeInsets.all(38),
          )
        : null;

    final tileUrl = _satelliteMode
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

    final storeDropLine = <osm.LatLng>[];
    if (hasStore && hasCustomer) {
      storeDropLine.addAll([
        osm.LatLng(widget.order.storeLatitude!, widget.order.storeLongitude!),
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
                color: GBColors.primary,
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
          width: 40,
          height: 40,
          child: Tooltip(
            message: widget.isHindi ? 'आपकी लोकेशन' : 'Your Live GPS',
            child: Container(
              decoration: BoxDecoration(
                color: Colors.blue.shade700,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
              ),
              child: const Icon(Icons.two_wheeler, color: Colors.white, size: 18),
            ),
          ),
        ),
    ];

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          border: Border.all(color: GBColors.primary.withValues(alpha: 0.25)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Stack(
          children: [
            FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: initialCenter,
                initialZoom: 14.5,
                initialCameraFit: initialCameraFit,
                minZoom: 5,
                maxZoom: 18,
                onPositionChanged: (pos, _) => _zoom = pos.zoom,
              ),
              children: [
                TileLayer(
                  urlTemplate: tileUrl,
                  userAgentPackageName: 'com.gaonbazaar.runner',
                ),
                if (runnerApproachLine.length == 2 || storeDropLine.length == 2)
                  PolylineLayer(
                    polylines: [
                      if (runnerApproachLine.length == 2)
                        Polyline(
                          points: runnerApproachLine,
                          color: Colors.blue.shade600,
                          strokeWidth: 3.0,
                          pattern: StrokePattern.dashed(segments: const [8, 6]),
                        ),
                      if (storeDropLine.length == 2)
                        Polyline(
                          points: storeDropLine,
                          color: GBColors.primary,
                          strokeWidth: 4.0,
                        ),
                    ],
                  ),
                MarkerLayer(markers: markers),
              ],
            ),
            // Legend Pill
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: (isDark ? GBColors.cardDark : Colors.white).withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasStore) ...[
                      const Icon(Icons.storefront, size: 13, color: GBColors.primary),
                      const SizedBox(width: 3),
                      Text(widget.isHindi ? 'दुकान' : 'Store', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                    ],
                    if (hasStore && hasCustomer) const SizedBox(width: 8),
                    if (hasCustomer) ...[
                      const Icon(Icons.person_pin_circle, size: 13, color: GBColors.error),
                      const SizedBox(width: 3),
                      Text(widget.isHindi ? 'ग्राहक' : 'Customer', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                    ],
                    if (hasRunner) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.two_wheeler, size: 13, color: Colors.blue.shade700),
                      const SizedBox(width: 3),
                      Text(widget.isHindi ? 'आप' : 'You', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                    ],
                  ],
                ),
              ),
            ),
            // Map Layer + Zoom + Fit Controls
            Positioned(
              right: 10,
              bottom: 10,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Material(
                    elevation: 2,
                    borderRadius: BorderRadius.circular(8),
                    color: isDark ? GBColors.cardDark : Colors.white,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => _satelliteMode = !_satelliteMode),
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: Icon(
                          _satelliteMode ? Icons.map_outlined : Icons.satellite_alt,
                          size: 17,
                          color: GBColors.primary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Material(
                    elevation: 2,
                    borderRadius: BorderRadius.circular(8),
                    color: isDark ? GBColors.cardDark : Colors.white,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _fitAllPins,
                      child: const Padding(
                        padding: EdgeInsets.all(7),
                        child: Icon(Icons.fit_screen, size: 17, color: GBColors.primary),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Material(
                    elevation: 2,
                    borderRadius: BorderRadius.circular(8),
                    color: isDark ? GBColors.cardDark : Colors.white,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () {
                            _zoom = (_zoom + 1).clamp(5.0, 18.0);
                            _mapController.move(_mapController.camera.center, _zoom);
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
                            _mapController.move(_mapController.camera.center, _zoom);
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
}
