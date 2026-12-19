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
    final res = await httpClient
        .get(Uri.parse(styleUrl))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      return styleUrl;
    }

    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) {
      return styleUrl;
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
                .timeout(const Duration(seconds: 10));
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

    return jsonEncode(decoded);
  } catch (_) {
    return buildOlaMapsStyleUrl(apiKey: apiKey);
  } finally {
    if (ownsClient) httpClient.close();
  }
}
