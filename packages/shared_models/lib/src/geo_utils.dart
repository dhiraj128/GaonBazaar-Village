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

/// Ola Maps (Krutrim) API key injected exclusively at CI/build time via `--dart-define=OLA_MAPS_API_KEY=...`.
/// Never hardcoded, committed, or printed in logs.
const String kCompiledOlaMapsApiKey = String.fromEnvironment('OLA_MAPS_API_KEY');

const String kOlaMapsLightStyleBaseUrl =
    'https://api.olamaps.io/tiles/vector/v1/styles/default-light-standard/style.json';

bool isValidOlaMapsApiKey(String? rawKey) {
  final k = (rawKey ?? '').trim();
  return k.isNotEmpty && k.length >= 16 && !k.toLowerCase().contains('your_');
}

bool get hasOlaMapsApiKey => isValidOlaMapsApiKey(kCompiledOlaMapsApiKey);

String buildOlaMapsStyleUrl({String? apiKey}) {
  final key = (apiKey ?? kCompiledOlaMapsApiKey).trim();
  if (!isValidOlaMapsApiKey(key)) return '';
  return '$kOlaMapsLightStyleBaseUrl?api_key=${Uri.encodeQueryComponent(key)}';
}

String appendOlaApiKey(String rawUrl, String apiKey) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty || !trimmed.contains('api.olamaps.io')) return rawUrl;
  if (trimmed.contains('api_key=')) return rawUrl;
  final sep = trimmed.contains('?') ? '&' : '?';
  return '$trimmed${sep}api_key=${Uri.encodeQueryComponent(apiKey.trim())}';
}

const String kGeoapifyAttribution =
    'Powered by Geoapify | © OpenMapTiles © OpenStreetMap contributors';

const String kOsmFallbackTileUrl =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

const String kOsmFallbackAttribution = '© OpenStreetMap contributors';

const String kMapTilesLoadErrorEn =
    'Map tiles could not be loaded. Check your connection and retry.';

const String kMapTilesLoadErrorHi =
    'मैप टाइल लोड नहीं हो सकीं। अपना कनेक्शन जाँचकर पुनः प्रयास करें।';

bool isValidGeoapifyApiKey(String? rawKey) {
  final k = (rawKey ?? '').trim();
  return k.isNotEmpty && k.length >= 16 && !k.toLowerCase().contains('your_');
}

bool get hasGeoapifyApiKey => isValidGeoapifyApiKey(kCompiledGeoapifyApiKey);

String buildGeoapifyTileUrlTemplate({String? apiKey}) {
  final key = (apiKey ?? kCompiledGeoapifyApiKey).trim();
  if (isValidGeoapifyApiKey(key)) {
    return 'https://maps.geoapify.com/v1/tile/osm-bright/{z}/{x}/{y}.png?apiKey=${Uri.encodeQueryComponent(key)}';
  }
  return kOsmFallbackTileUrl;
}

String get activeMapAttribution =>
    hasGeoapifyApiKey ? kGeoapifyAttribution : kOsmFallbackAttribution;

String get activeMapStyleName => hasGeoapifyApiKey ? 'osm-bright' : 'osm-fallback';

/// Shared pure-Dart state machine for Geoapify -> OSM automatic fallback,
/// bounded manual retries, dynamic attribution, and non-blocking error banners.
class MapTileFallbackState {
  static const int primaryFailureThreshold = 3;
  static const int fallbackFailureThreshold = 6;
  static const int maxManualRetries = 3;

  final String? _apiKeyOverride;
  bool _usingFallback;
  int _primaryErrors = 0;
  int _fallbackErrors = 0;
  int _retryGeneration = 0;
  int _manualRetryAttempts = 0;
  bool _showErrorBanner = false;

  MapTileFallbackState({String? apiKey})
      : _apiKeyOverride = apiKey,
        _usingFallback = !isValidGeoapifyApiKey(apiKey ?? kCompiledGeoapifyApiKey);

  bool get hasPrimaryKey =>
      isValidGeoapifyApiKey(_apiKeyOverride ?? kCompiledGeoapifyApiKey);

  bool get isUsingFallback => _usingFallback;
  bool get showErrorBanner => _showErrorBanner;
  int get primaryErrors => _primaryErrors;
  int get fallbackErrors => _fallbackErrors;
  int get retryGeneration => _retryGeneration;
  int get manualRetryAttempts => _manualRetryAttempts;
  bool get canRetry => _manualRetryAttempts < maxManualRetries;

  String get activeUrlTemplate => _usingFallback
      ? kOsmFallbackTileUrl
      : buildGeoapifyTileUrlTemplate(apiKey: _apiKeyOverride);

  String? get fallbackUrlTemplate =>
      _usingFallback ? null : kOsmFallbackTileUrl;

  String get activeAttribution =>
      _usingFallback ? kOsmFallbackAttribution : kGeoapifyAttribution;

  String get activeStyleName => _usingFallback ? 'osm-fallback' : 'osm-bright';

  int get maxNativeZoom => _usingFallback ? 19 : 20;

  /// Records a tile load failure. Returns `true` when UI state changed
  /// (switched from Geoapify to OSM fallback, or toggled the retry banner).
  bool recordTileError() {
    if (!_usingFallback) {
      _primaryErrors += 1;
      if (_primaryErrors >= primaryFailureThreshold) {
        _usingFallback = true;
        _retryGeneration += 1;
        return true;
      }
      return false;
    }

    _fallbackErrors += 1;
    if (_fallbackErrors >= fallbackFailureThreshold && !_showErrorBanner) {
      _showErrorBanner = true;
      return true;
    }
    return false;
  }

  /// Resets error counters for a bounded manual retry.
  /// Returns `true` when a retry was allowed (below [maxManualRetries]).
  bool retry({bool preferPrimary = true}) {
    if (!canRetry) return false;
    _manualRetryAttempts += 1;
    _primaryErrors = 0;
    _fallbackErrors = 0;
    _showErrorBanner = false;
    _usingFallback = preferPrimary ? !hasPrimaryKey : true;
    _retryGeneration += 1;
    return true;
  }
}

