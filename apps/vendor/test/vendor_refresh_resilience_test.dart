import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/splash_screen.dart';
import 'package:vendor/screens/vendor_auth_screen.dart';
import 'package:vendor/screens/vendor_dashboard_screen.dart';
import 'package:vendor/state/vendor_state.dart';

GBUser _sampleVendorUser() => GBUser(
      id: 'vend_dhiraj_01',
      phone: '9876543210',
      name: 'DHIRAJ KUMAR',
      role: 'vendor',
      preferredLanguage: 'en',
      isActive: true,
      aadhaarVerified: true,
    );

GBStore _sampleApprovedStore() => GBStore(
      id: 'st_karan_01',
      ownerId: 'vend_dhiraj_01',
      shopName: 'karan kirana',
      ownerName: 'DHIRAJ KUMAR',
      category: 'Grocery',
      latitude: 26.2315,
      longitude: 85.3610,
      village: 'Chaturshi',
      isApproved: true,
      isOnline: true,
      onboardingSubmitted: true,
      aadhaarVerified: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('Concurrent Vendor 401 responses trigger single /auth/refresh rotation and retry once cleanly', () async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    var refreshCalls = 0;
    final validAccessTokens = <String>{'vend_access_fresh'};

    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/refresh')) {
          refreshCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['refresh_token'], equals('vend_refresh_old'));
          return http.Response(
            jsonEncode({
              'access_token': 'vend_access_fresh',
              'refresh_token': 'vend_refresh_rotated',
              'token_type': 'bearer',
              'user': _sampleVendorUser().toJson(),
            }),
            200,
          );
        }

        final bare = (request.headers['Authorization'] ?? '').replaceFirst('Bearer ', '');
        if (!validAccessTokens.contains(bare)) {
          return http.Response(jsonEncode({'detail': 'Expired access token'}), 401);
        }

        if (path.endsWith('/vendor/orders') || path.endsWith('/vendor/products')) {
          return http.Response(jsonEncode([]), 200);
        }
        return http.Response(jsonEncode({}), 200);
      }),
    );

    final state = VendorAppState(apiClient: client, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..currentUser = _sampleVendorUser()
      ..myStore = _sampleApprovedStore()
      ..authToken = 'vend_access_expired'
      ..refreshToken = 'vend_refresh_old';
    client.setAuthToken('vend_access_expired');

    await Future.wait([
      state.fetchOrders(),
      state.fetchProducts(),
      state.fetchFinances(),
    ]);

    expect(refreshCalls, equals(1));
    expect(state.authToken, equals('vend_access_fresh'));
    expect(state.refreshToken, equals('vend_refresh_rotated'));
    expect(state.currentUser, isNotNull);
  });

  test('Vendor /auth/refresh TimeoutException preserves active session & routes to Dashboard offline', () async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
      'gb_vendor_store': jsonEncode(_sampleApprovedStore().toJson()),
    });
    FlutterSecureStorage.setMockInitialValues({
      'gb_vendor_secure_access_token': 'vend_access_expired',
      'gb_vendor_secure_refresh_token': 'vend_refresh_valid',
    });

    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          throw TimeoutException('Simulated Render cold start timeout');
        }
        return http.Response(jsonEncode({'detail': 'Expired'}), 401);
      }),
    );

    final state = VendorAppState(apiClient: client, skipHostProbe: true);
    await state.init();

    // Concurrent post-timeout 401s must NOT wipe the saved session when offline
    await Future.wait([
      state.fetchOrders(),
      state.fetchFinances(),
    ]);

    expect(state.currentUser, isNotNull);
    expect(state.myStore, isNotNull);
    expect(state.authToken, equals('vend_access_expired'));
    expect(state.refreshToken, equals('vend_refresh_valid'));
    expect(resolveVendorStartScreen(state), isA<VendorDashboardScreen>());
  });

  test('Vendor terminal refresh revocation (401) logs out cleanly and preserves saved language -> VendorAuthScreen',
      () async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'hi',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
      'gb_vendor_store': jsonEncode(_sampleApprovedStore().toJson()),
    });
    FlutterSecureStorage.setMockInitialValues({
      'gb_vendor_secure_access_token': 'vend_dead_access',
      'gb_vendor_secure_refresh_token': 'vend_revoked_refresh',
    });

    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async {
        return http.Response(jsonEncode({'detail': 'Token revoked'}), 401);
      }),
    );

    final state = VendorAppState(apiClient: client, skipHostProbe: true);
    await state.init();

    expect(state.currentUser, isNull);
    expect(state.authToken, isNull);
    expect(state.refreshToken, isNull);
    expect(state.hasSavedLocale, isTrue);
    expect(state.currentLocale, equals('hi'));
    expect(resolveVendorStartScreen(state), isA<VendorAuthScreen>());
  });
}
