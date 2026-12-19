import 'dart:math' as math;

bool hasValidCoordinates(double? lat, double? lng) {
  if (lat == null || lng == null) return false;
  if (lat.isNaN || lng.isNaN) return false;
  if (lat == 0.0 && lng == 0.0) return false;
  return lat.abs() <= 90.0 && lng.abs() <= 180.0;
}

double calculateHaversineKm(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  if (!hasValidCoordinates(lat1, lng1) || !hasValidCoordinates(lat2, lng2)) {
    return 0.0;
  }
  const earthRadiusKm = 6371.0;
  final dLat = _toRadians(lat2 - lat1);
  final dLng = _toRadians(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_toRadians(lat1)) *
          math.cos(_toRadians(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusKm * c;
}

double? tryCalculateHaversineKm(
  double? lat1,
  double? lng1,
  double? lat2,
  double? lng2,
) {
  if (!hasValidCoordinates(lat1, lng1) || !hasValidCoordinates(lat2, lng2)) {
    return null;
  }
  return calculateHaversineKm(lat1!, lng1!, lat2!, lng2!);
}

int? estimateDeliveryMinutes(
  double? distanceKm, {
  bool includePrepBuffer = false,
}) {
  if (distanceKm == null) return null;
  final dist = distanceKm < 0 ? 0.0 : distanceKm;
  if (includePrepBuffer) {
    return (10.0 + dist * 3.0).round().clamp(10, 90);
  }
  final buffer = dist > 0.1 ? 2.0 : 0.0;
  return (dist * 3.0 + buffer).round().clamp(1, 90);
}

double _toRadians(double deg) => deg * math.pi / 180.0;

String formatDistanceKmLabel(double distanceKm, {bool isHindi = false}) {
  final safe = distanceKm < 0 ? 0.0 : distanceKm;
  final unit = isHindi ? 'किमी' : 'km';
  return '${safe.toStringAsFixed(1)} $unit';
}

Uri buildGoogleMapsDirectionsUri(double lat, double lng) {
  return Uri.parse(
    'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving&dir_action=navigate',
  );
}

Uri buildGoogleNavigationUri(double lat, double lng) {
  return Uri.parse('google.navigation:q=$lat,$lng&mode=d');
}

Uri buildGoogleMapsPinUri(double lat, double lng) {
  return Uri.parse(
    'https://www.google.com/maps/search/?api=1&query=$lat,$lng',
  );
}

/// Geoapify API key injected exclusively at CI/build time via `--dart-define=GEOAPIFY_API_KEY=...`.
/// Never hardcoded or stored locally.
const String kCompiledGeoapifyApiKey = String.fromEnvironment('GEOAPIFY_API_KEY');

const String kGeoapifyAttribution =
    'Powered by Geoapify | © OpenMapTiles © OpenStreetMap contributors';

const String kOsmFallbackAttribution = '© OpenStreetMap contributors';

bool get hasGeoapifyApiKey {
  final k = kCompiledGeoapifyApiKey.trim();
  return k.isNotEmpty && k.length >= 16 && !k.toLowerCase().contains('your_');
}

String buildGeoapifyTileUrlTemplate({String? apiKey}) {
  final key = (apiKey ?? kCompiledGeoapifyApiKey).trim();
  if (key.isNotEmpty && key.length >= 16 && !key.toLowerCase().contains('your_')) {
    return 'https://maps.geoapify.com/v1/tile/osm-bright/{z}/{x}/{y}.png?apiKey=${Uri.encodeQueryComponent(key)}';
  }
  return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
}

String get activeMapAttribution =>
    hasGeoapifyApiKey ? kGeoapifyAttribution : kOsmFallbackAttribution;

String get activeMapStyleName => hasGeoapifyApiKey ? 'osm-bright' : 'osm-fallback';

