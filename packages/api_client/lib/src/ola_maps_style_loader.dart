import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_models/shared_models.dart';

String? _cachedOlaStyleJson;
Future<String>? _inFlightOlaStyle;

/// Fetches Ola Maps vector `style.json`, inlines each vector source's TileJSON
/// with `?api_key=...` appended to every `api.olamaps.io` tile/glyph/sprite URL,
/// and caches the resulting style JSON string in memory for the session.
///
/// Works identically across Android, iOS, and Web without requiring any native
/// OkHttp interceptor or committing secrets.
Future<String> loadResolvedOlaMapsStyleJson({
  String? apiKey,
  http.Client? client,
}) {
  final effectiveKey = (apiKey ?? kCompiledOlaMapsApiKey).trim();
  if (!isValidOlaMapsApiKey(effectiveKey)) {
    return Future.value('');
  }
  if (apiKey == null && client == null && _cachedOlaStyleJson != null) {
    return Future.value(_cachedOlaStyleJson!);
  }
  if (apiKey == null && client == null && _inFlightOlaStyle != null) {
    return _inFlightOlaStyle!;
  }

  final fut = _fetchAndResolveOlaStyle(effectiveKey, client);
  if (apiKey == null && client == null) {
    _inFlightOlaStyle = fut;
    fut.then((res) {
      if (res.startsWith('{')) _cachedOlaStyleJson = res;
      _inFlightOlaStyle = null;
    }, onError: (_) {
      _inFlightOlaStyle = null;
    });
  }
  return fut;
}

Future<String> _fetchAndResolveOlaStyle(String apiKey, http.Client? client) async {
  final httpClient = client ?? http.Client();
  final ownsClient = client == null;
  try {
    final styleUrl = buildOlaMapsStyleUrl(apiKey: apiKey);
    http.Response? res;
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        final r = await httpClient
            .get(Uri.parse(styleUrl))
            .timeout(const Duration(seconds: 20));
        if (r.statusCode == 200) {
          res = r;
          break;
        }
      } catch (_) {
        if (attempt == 1) rethrow;
      }
    }
    if (res == null || res.statusCode != 200) {
      // Never return raw styleUrl to MapLibre Native: it does not propagate
      // ?api_key=... onto source/sprite/glyph sub-requests, causing HTTP 401.
      return '';
    }

    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) {
      return '';
    }

    // Rewrite glyphs & sprite URLs on api.olamaps.io
    final glyphs = decoded['glyphs'];
    if (glyphs is String) {
      decoded['glyphs'] = appendOlaApiKey(glyphs, apiKey);
    }
    final sprite = decoded['sprite'];
    if (sprite is String) {
      decoded['sprite'] = appendOlaApiKey(sprite, apiKey);
    }

    // Inline vector source TileJSON so every .pbf tile request carries api_key
    final sources = decoded['sources'];
    if (sources is Map<String, dynamic>) {
      for (final entry in sources.entries) {
        final sdef = entry.value;
        if (sdef is! Map<String, dynamic>) continue;

        final tiles = sdef['tiles'];
        if (tiles is List) {
          sdef['tiles'] = tiles
              .map((t) => t is String ? appendOlaApiKey(t, apiKey) : t)
              .toList();
          continue;
        }

        final url = sdef['url'];
        if (url is String && url.contains('api.olamaps.io')) {
          try {
            final tjUrl = appendOlaApiKey(url, apiKey);
            final tjRes = await httpClient
                .get(Uri.parse(tjUrl))
                .timeout(const Duration(seconds: 15));
            if (tjRes.statusCode == 200) {
              final tj = jsonDecode(tjRes.body);
              if (tj is Map<String, dynamic> && tj['tiles'] is List) {
                sdef['tiles'] = (tj['tiles'] as List)
                    .map((t) => t is String ? appendOlaApiKey(t, apiKey) : t)
                    .toList();
                if (tj['minzoom'] != null) sdef['minzoom'] = tj['minzoom'];
                if (tj['maxzoom'] != null) sdef['maxzoom'] = tj['maxzoom'];
                sdef.remove('url');
                continue;
              }
            }
          } catch (_) {
            // Fall through to keeping URL with api_key attached
          }
          sdef['url'] = appendOlaApiKey(url, apiKey);
        }
      }
    }

    _enhanceOlaStyleContrast(decoded);
    return jsonEncode(decoded);
  } catch (_) {
    return '';
  } finally {
    if (ownsClient) httpClient.close();
  }
}

/// Patches Ola Maps `default-light-standard` style JSON to:
/// 1. Fix invalid single-element `line-dasharray: [1]` layers flagged by MapLibre.
/// 2. Raise road, casing, waterway, and rural village/locality label contrast so
///    roads and labels stand out clearly on Android instead of faint white lines.
void _enhanceOlaStyleContrast(Map<String, dynamic> style) {
  final layers = style['layers'];
  if (layers is! List) return;

  for (final rawLayer in layers) {
    if (rawLayer is! Map<String, dynamic>) continue;
    final id = (rawLayer['id'] ?? '').toString().toLowerCase();
    final type = (rawLayer['type'] ?? '').toString();
    final srcLayer = (rawLayer['source-layer'] ?? '').toString();
    final paint = (rawLayer['paint'] is Map<String, dynamic>)
        ? rawLayer['paint'] as Map<String, dynamic>
        : <String, dynamic>{};
    rawLayer['paint'] = paint;

    // 1. Fix invalid single-element line-dasharray ([1] -> [1, 1])
    final da = paint['line-dasharray'];
    if (da is List && da.length == 1) {
      paint['line-dasharray'] = [da.first, da.first];
    }

    // 2. Soft warm map canvas so roads stand out clearly
    if (type == 'background') {
      paint['background-color'] = '#F1EFEA';
      continue;
    }

    // 3. Roads & casings contrast + earlier minzoom for rural readability
    if (srcLayer == 'transportation' && type == 'line') {
      if (id.contains('casing')) {
        if (id.contains('motorway') || id.contains('trunk')) {
          paint['line-color'] = '#B45309';
        } else if (id.contains('primary')) {
          paint['line-color'] = '#C2410C';
        } else if (id.contains('secondary') || id.contains('tertiary')) {
          paint['line-color'] = '#64748B';
        } else {
          paint['line-color'] = '#94A3B8';
          if ((rawLayer['minzoom'] is num) && (rawLayer['minzoom'] as num) > 11) {
            rawLayer['minzoom'] = 11;
          }
        }
      } else {
        if (id.contains('motorway') || id.contains('trunk')) {
          paint['line-color'] = '#FBBF24';
        } else if (id.contains('primary')) {
          paint['line-color'] = '#FCD34D';
        } else if (id.contains('secondary') || id.contains('tertiary')) {
          paint['line-color'] = '#FEF08A';
        } else if (id.contains('minor') || id.contains('service') || id.contains('street') || id.contains('residential')) {
          paint['line-color'] = '#FFFFFF';
          if ((rawLayer['minzoom'] is num) && (rawLayer['minzoom'] as num) > 11) {
            rawLayer['minzoom'] = 11;
          }
        }
      }
    }

    // 4. Waterways clearer blue
    if ((srcLayer == 'waterway' && type == 'line') || (srcLayer == 'water' && type == 'fill')) {
      if (type == 'line') paint['line-color'] = '#60A5FA';
      if (type == 'fill') paint['fill-color'] = '#93C5FD';
    }

    // 5. Village / locality / neighbourhood labels sharper & visible earlier
    if (srcLayer == 'place' && type == 'symbol') {
      if (id.contains('village')) {
        rawLayer['minzoom'] = 11;
        paint['text-color'] = '#1E293B';
        paint['text-halo-color'] = '#FFFFFF';
        paint['text-halo-width'] = 1.6;
      } else if (id.contains('locality') || id.contains('neighbourhood') || id.contains('quarter')) {
        rawLayer['minzoom'] = 12;
        paint['text-color'] = '#334155';
        paint['text-halo-color'] = '#FFFFFF';
        paint['text-halo-width'] = 1.4;
      } else if (id.contains('town') || id.contains('city')) {
        paint['text-color'] = '#0F172A';
        paint['text-halo-color'] = '#FFFFFF';
        paint['text-halo-width'] = 1.8;
      }
    }
  }
}
