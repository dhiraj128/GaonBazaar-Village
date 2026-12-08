import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:runner/screens/runner_auth_screen.dart';
import 'package:runner/screens/runner_dashboard_screen.dart';
import 'package:runner/screens/splash_screen.dart';
import 'package:runner/state/runner_state.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

GBUser _sampleRunnerUser() => GBUser(
      id: 'run_manoj_01',
      phone: '9876543210',
      name: 'Manoj Singh',
      role: 'runner',
      preferredLanguage: 'en',
      isActive: true,
      aadhaarVerified: true,
    );

Map<String, dynamic> _sampleApprovedRunnerProfile() => {
      'id': 'rn_01',
      'user_id': 'run_manoj_01',
      'full_name': 'Manoj Singh',
      'vehicle_type': 'Motorcycle',
      'vehicle_number': 'BR06CD4321',
      'is_online': true,
      'is_approved': true,
      'onboarding_submitted': true,
      'aadhaar_verified': true,
      'service_area_village': 'Chaturshi',
      'service_area_district': 'Muzaffarpur',
      'service_radius_km': 8,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('Concurrent Runner 401 responses trigger single /auth/refresh rotation and retry once cleanly', () async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    var refreshCalls = 0;
    final validAccessTokens = <String>{'run_access_fresh'};

    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/refresh')) {
          refreshCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['refresh_token'], equals('run_refresh_old'));
          return http.Response(
            jsonEncode({
              'access_token': 'run_access_fresh',
              'refresh_token': 'run_refresh_rotated',
              'token_type': 'bearer',
              'user': _sampleRunnerUser().toJson(),
            }),
            200,
          );
        }

        final bare = (request.headers['Authorization'] ?? '').replaceFirst('Bearer ', '');
        if (!validAccessTokens.contains(bare)) {
          return http.Response(jsonEncode({'detail': 'Expired access token'}), 401);
        }

        if (path.endsWith('/runner/jobs') || path.endsWith('/notifications')) {
          return http.Response(jsonEncode([]), 200);
        }
        return http.Response(jsonEncode({}), 200);
      }),
    );

    final state = RunnerAppState(apiClient: client, skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true
      ..currentUser = _sampleRunnerUser()
      ..runnerProfile = _sampleApprovedRunnerProfile()
      ..isApproved = true
      ..authToken = 'run_access_expired'
      ..refreshToken = 'run_refresh_old';
    client.setAuthToken('run_access_expired');

    await Future.wait([
      state.fetchJobs(),
      state.fetchFinances(),
      state.fetchNotifications(),
    ]);

    expect(refreshCalls, equals(1));
    expect(state.authToken, equals('run_access_fresh'));
    expect(state.refreshToken, equals('run_refresh_rotated'));
    expect(state.currentUser, isNotNull);
  });

  test('Runner /auth/refresh TimeoutException preserves active session & routes to Dashboard offline', () async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
      'gb_runner_profile': jsonEncode(_sampleApprovedRunnerProfile()),
    });
    FlutterSecureStorage.setMockInitialValues({
      'gb_runner_secure_access_token': 'run_access_expired',
      'gb_runner_secure_refresh_token': 'run_refresh_valid',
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

    final state = RunnerAppState(apiClient: client, skipHostProbe: true);
    await state.init();

    await Future.wait([
      state.fetchJobs(),
      state.fetchFinances(),
    ]);

    expect(state.currentUser, isNotNull);
    expect(state.runnerProfile, isNotNull);
    expect(state.authToken, equals('run_access_expired'));
    expect(state.refreshToken, equals('run_refresh_valid'));
    expect(resolveRunnerStartScreen(state), isA<RunnerDashboardScreen>());
  });

  test('Runner terminal refresh revocation (401) logs out cleanly and preserves saved language -> RunnerAuthScreen',
      () async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'hi',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
      'gb_runner_profile': jsonEncode(_sampleApprovedRunnerProfile()),
    });
    FlutterSecureStorage.setMockInitialValues({
      'gb_runner_secure_access_token': 'run_dead_access',
      'gb_runner_secure_refresh_token': 'run_revoked_refresh',
    });

    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async {
        return http.Response(jsonEncode({'detail': 'Token revoked'}), 401);
      }),
    );

    final state = RunnerAppState(apiClient: client, skipHostProbe: true);
    await state.init();

    expect(state.currentUser, isNull);
    expect(state.authToken, isNull);
    expect(state.refreshToken, isNull);
    expect(state.hasSavedLocale, isTrue);
    expect(state.currentLocale, equals('hi'));
    expect(resolveRunnerStartScreen(state), isA<RunnerAuthScreen>());
  });
}
