import 'package:shared_models/shared_models.dart';
import 'package:test/test.dart';

void main() {
  test('MapTileFallbackState starts on Geoapify OSM Bright with a valid key and falls back to OSM after 3 errors', () {
    final state = MapTileFallbackState(apiKey: 'synthetic_valid_key_1234567890');
    expect(state.hasPrimaryKey, isTrue);
    expect(state.isUsingFallback, isFalse);
    expect(state.activeStyleName, 'osm-bright');
    expect(state.activeUrlTemplate, contains('maps.geoapify.com/v1/tile/osm-bright'));
    expect(state.activeUrlTemplate, contains('@2x.png'));
    expect(state.maxNativeZoom, 18);
    expect(state.fallbackUrlTemplate, kOsmFallbackTileUrl);
    expect(state.activeAttribution, kGeoapifyAttribution);
    expect(state.showErrorBanner, isFalse);

    expect(state.recordTileError(), isFalse);
    expect(state.recordTileError(), isFalse);
    expect(state.isUsingFallback, isFalse);

    // 3rd primary failure automatically switches to OSM fallback
    expect(state.recordTileError(), isTrue);
    expect(state.isUsingFallback, isTrue);
    expect(state.activeStyleName, 'osm-fallback');
    expect(state.activeUrlTemplate, kOsmFallbackTileUrl);
    expect(state.fallbackUrlTemplate, isNull);
    expect(state.activeAttribution, kOsmFallbackAttribution);
    expect(state.retryGeneration, 1);
    expect(state.showErrorBanner, isFalse);
  });

  test('MapTileFallbackState shows retry banner after 6 fallback errors and enforces bounded manual retries', () {
    final state = MapTileFallbackState(apiKey: 'synthetic_valid_key_1234567890');
    for (int i = 0; i < MapTileFallbackState.primaryFailureThreshold; i++) {
      state.recordTileError();
    }
    expect(state.isUsingFallback, isTrue);

    for (int i = 0; i < MapTileFallbackState.fallbackFailureThreshold - 1; i++) {
      expect(state.recordTileError(), isFalse);
      expect(state.showErrorBanner, isFalse);
    }
    expect(state.recordTileError(), isTrue);
    expect(state.showErrorBanner, isTrue);

    // Manual retries are allowed up to maxManualRetries (3)
    expect(state.canRetry, isTrue);
    expect(state.retry(), isTrue);
    expect(state.manualRetryAttempts, 1);
    expect(state.showErrorBanner, isFalse);
    expect(state.isUsingFallback, isFalse);
    expect(state.primaryErrors, 0);
    expect(state.fallbackErrors, 0);

    expect(state.retry(), isTrue);
    expect(state.retry(), isTrue);
    expect(state.canRetry, isFalse);
    expect(state.retry(), isFalse);
    expect(state.manualRetryAttempts, MapTileFallbackState.maxManualRetries);
  });

  test('MapTileFallbackState defaults directly to OSM fallback when key is empty or placeholder', () {
    for (final raw in ['', '   ', 'short', 'YOUR_GEOAPIFY_KEY_HERE']) {
      final state = MapTileFallbackState(apiKey: raw);
      expect(state.hasPrimaryKey, isFalse);
      expect(state.isUsingFallback, isTrue);
      expect(state.activeUrlTemplate, kOsmFallbackTileUrl);
      expect(state.activeAttribution, kOsmFallbackAttribution);
    }
  });
}
