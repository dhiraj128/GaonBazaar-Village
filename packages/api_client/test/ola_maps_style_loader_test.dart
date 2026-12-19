import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test('loadResolvedOlaMapsStyleJson inlines TileJSON with api_key, fixes bad dasharray, and boosts road/label contrast', () async {
    final mockClient = MockClient((req) async {
      if (req.url.path.contains('style.json')) {
        return http.Response(
          jsonEncode({
            'version': 8,
            'glyphs': 'https://api.olamaps.io/tiles/vector/v1/fonts/{fontstack}/{range}.pbf',
            'sprite': 'https://api.olamaps.io/tiles/vector/v1/styles/default-light-standard/sprite',
            'sources': {
              'openmaptiles': {
                'type': 'vector',
                'url': 'https://api.olamaps.io/tiles/vector/v1/data/planet.json',
              },
            },
            'layers': [
              {'id': 'bg', 'type': 'background', 'paint': {'background-color': '#eceff4'}},
              {
                'id': 'tunnel_street_casing',
                'type': 'line',
                'source-layer': 'transportation',
                'minzoom': 15,
                'paint': {'line-dasharray': [1], 'line-color': 'rgba(220, 222, 229, 1)'},
              },
              {
                'id': 'road_minor_casing',
                'type': 'line',
                'source-layer': 'transportation',
                'minzoom': 15,
                'paint': {'line-color': 'rgba(220, 222, 229, 1)'},
              },
              {
                'id': 'place_village',
                'type': 'symbol',
                'source-layer': 'place',
                'minzoom': 13,
                'paint': {'text-color': 'rgba(90, 104, 115, 1)'},
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.contains('planet.json')) {
        return http.Response(
          jsonEncode({
            'minzoom': 0,
            'maxzoom': 14,
            'tiles': ['https://api.olamaps.io/tiles/vector/v1/data/planet/{z}/{x}/{y}.pbf'],
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    final resolved = await loadResolvedOlaMapsStyleJson(
      apiKey: 'synthetic_ola_key_1234567890',
      client: mockClient,
    );
    final style = jsonDecode(resolved) as Map<String, dynamic>;

    expect(style['glyphs'], contains('api_key=synthetic_ola_key_1234567890'));
    expect(style['sprite'], contains('api_key=synthetic_ola_key_1234567890'));

    final src = (style['sources'] as Map)['openmaptiles'] as Map;
    expect(src['url'], isNull);
    expect((src['tiles'] as List).first, contains('api_key=synthetic_ola_key_1234567890'));
    expect(src['maxzoom'], 14);

    final layers = (style['layers'] as List).cast<Map<String, dynamic>>();
    final bg = layers.firstWhere((l) => l['id'] == 'bg');
    expect((bg['paint'] as Map)['background-color'], '#F1EFEA');

    final tunnel = layers.firstWhere((l) => l['id'] == 'tunnel_street_casing');
    expect((tunnel['paint'] as Map)['line-dasharray'], [1, 1]);
    expect(tunnel['minzoom'], 11);

    final minorCasing = layers.firstWhere((l) => l['id'] == 'road_minor_casing');
    expect((minorCasing['paint'] as Map)['line-color'], '#94A3B8');
    expect(minorCasing['minzoom'], 11);

    final village = layers.firstWhere((l) => l['id'] == 'place_village');
    expect(village['minzoom'], 11);
    expect((village['paint'] as Map)['text-color'], '#1E293B');
  });
}
