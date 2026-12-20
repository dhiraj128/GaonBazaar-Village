import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/runner_dashboard_screen.dart';
import 'package:runner/state/runner_state.dart';
import 'package:runner/widgets/runner_route_map.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _SilentTileHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _SilentHttpRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _SilentHttpRequest();
}

class _SilentHttpRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _SilentHttpHeaders();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<HttpClientResponse> close() async => _SilentHttpResponse();
}

class _SilentHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SilentHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  int get statusCode => 200;

  @override
  int get contentLength => _kTransparentPng.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_kTransparentPng).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestRunnerApiClient extends GBApiClient {
  final List<GBOrder> jobs;
  final Map<String, dynamic> profile;

  _TestRunnerApiClient({required this.jobs, required this.profile});

  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<Map<String, dynamic>>> getRunnerMe() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: profile);

  @override
  Future<ApiResponse<List<GBOrder>>> getRunnerJobs() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: jobs);

  @override
  Future<ApiResponse<Map<String, dynamic>>> getRunnerFinances() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: const {});

  @override
  Future<ApiResponse<List<GBNotification>>> getNotifications() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: const []);

  @override
  Future<ApiResponse<Map<String, dynamic>>> updateRunnerLocation({
    required double latitude,
    required double longitude,
    double? heading,
    double? speed,
    DateTime? updatedAt,
  }) async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: {'status': 'ok', 'latitude': latitude, 'longitude': longitude});
}

void main() {
  test('Google Maps URI helpers preserve exact confirmed coordinates', () {
    final dir = buildGoogleMapsDirectionsUri(26.329124, 85.268443);
    expect(dir.toString(), contains('destination=26.329124,85.268443'));
    final nav = buildGoogleNavigationUri(26.324557, 85.263908);
    expect(nav.toString(), 'google.navigation:q=26.324557,85.263908&mode=d');
    expect(calculateHaversineKm(26.32455, 85.26390, 26.32455, 85.26390), 0.0);
  });

  testWidgets('RunnerDashboardScreen computes real pickup & zero drop distances without 0.6/1.2 stubs',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_r_pdf_nav': 0});
    final job = GBOrder(
      id: 'ord_geo_1',
      customerId: 'cust_1',
      customerName: 'Sita Devi',
      storeId: 'str_1',
      storeName: 'Chaturshi Kirana',
      storeLatitude: 26.32455,
      storeLongitude: 85.26390,
      deliveryLatitude: 26.32455,
      deliveryLongitude: 85.26390,
      deliveryAddress: 'Chaturshi, Minapur, Muzaffarpur',
      status: 'PACKED',
      subtotal: 120,
      deliveryFee: 15,
      platformFee: 3,
      totalAmount: 138,
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
      deliveryOtp: '4821',
      distanceKm: 0.0,
      placedAt: DateTime(2026, 12, 4),
      cancelUntil: DateTime(2026, 12, 4, 0, 3),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: const [],
      timeline: const [],
    );
    // Runner ~2.5 km away from Chaturshi Kirana
    final profile = <String, dynamic>{
      'id': 'rn_1',
      'full_name': 'Santosh',
      'vehicle_type': 'Motorcycle',
      'is_approved': true,
      'is_online': true,
      'current_latitude': 26.30200,
      'current_longitude': 85.26390,
      'bank_account_configured': true,
    };

    final state = RunnerAppState(
      apiClient: _TestRunnerApiClient(jobs: [job], profile: profile),
      skipHostProbe: true,
    );
    state.setLocale('en');
    state.authToken = 'tok_r';
    state.currentUser = GBUser(id: 'u_r1', phone: '9800000003', name: 'Santosh', role: 'runner');
    state.runnerProfile = profile;
    state.isApproved = true;
    state.isOnline = true;
    state.activeJobs = [job];

    await tester.pumpWidget(
      RunnerStateProvider(
        notifier: state,
        child: MaterialApp(
          theme: GBTheme.lightTheme,
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('hi')],
          localizationsDelegates: const [
            GBLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const RunnerDashboardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('2.5 km'), findsOneWidget);
    expect(find.textContaining('0.0 km'), findsOneWidget);
    expect(find.textContaining('0.6 km'), findsNothing);
    expect(find.textContaining('1.2 km'), findsNothing);
  });

  testWidgets('RunnerRouteOverviewMap renders Store before pickup and Customer after pickup with Live GPS pin',
      (tester) async {
    final prePickupOrder = GBOrder(
      id: 'ord_geo_2',
      customerId: 'cust_1',
      storeId: 'str_1',
      storeName: 'Chaturshi Kirana',
      storeLatitude: 26.32455,
      storeLongitude: 85.26390,
      deliveryLatitude: 26.32912,
      deliveryLongitude: 85.26844,
      deliveryAddress: 'Chaturshi',
      status: 'RUNNER_ASSIGNED',
      subtotal: 120,
      deliveryFee: 15,
      platformFee: 3,
      totalAmount: 138,
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
      deliveryOtp: '5190',
      placedAt: DateTime(2026, 12, 4),
      cancelUntil: DateTime(2026, 12, 4, 0, 3),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: const [],
      timeline: const [],
    );

    final deliveryOrder = GBOrder(
      id: 'ord_geo_3',
      customerId: 'cust_1',
      storeId: 'str_1',
      storeName: 'Chaturshi Kirana',
      storeLatitude: 26.32455,
      storeLongitude: 85.26390,
      deliveryLatitude: 26.32912,
      deliveryLongitude: 85.26844,
      deliveryAddress: 'Chaturshi',
      status: 'OUT_FOR_DELIVERY',
      subtotal: 120,
      deliveryFee: 15,
      platformFee: 3,
      totalAmount: 138,
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
      deliveryOtp: '5190',
      placedAt: DateTime(2026, 12, 4),
      cancelUntil: DateTime(2026, 12, 4, 0, 3),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: const [],
      timeline: const [],
    );

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RunnerRouteOverviewMap(
              order: prePickupOrder,
              runnerLatitude: 26.32200,
              runnerLongitude: 85.26100,
              isHindi: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Store'), findsOneWidget);
      expect(find.text('Customer'), findsNothing);
      expect(find.text('You'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RunnerRouteOverviewMap(
              order: deliveryOrder,
              runnerLatitude: 26.32600,
              runnerLongitude: 85.26500,
              isHindi: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Customer'), findsOneWidget);
      expect(find.text('Store'), findsNothing);
      expect(find.text('You'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, createHttpClient: (_) => _SilentTileHttpClient());
  });
}
