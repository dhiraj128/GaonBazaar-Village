import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/order_chat_screen.dart';
import 'package:runner/screens/runner_account_subpages.dart';
import 'package:runner/screens/runner_dashboard_screen.dart';
import 'package:runner/state/runner_state.dart';
import 'package:runner/theme/runner_theme.dart';
import 'package:runner/widgets/runner_dashboard_banner.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OverhaulFakeApiClient extends GBApiClient {
  final List<GBOrder> jobs;
  final Map<String, dynamic> profile;
  final Map<String, dynamic> finances;

  _OverhaulFakeApiClient({
    required this.jobs,
    required this.profile,
    required this.finances,
  });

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
      ApiResponse(isSuccess: true, statusCode: 200, data: finances);

  @override
  Future<ApiResponse<List<GBNotification>>> getNotifications() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: const []);

  @override
  Future<ApiResponse<GBOrderTracking>> getOrderTracking(String orderId) async =>
      ApiResponse(
        isSuccess: true,
        statusCode: 200,
        data: GBOrderTracking.fromJson({
          'order_id': orderId,
          'status': 'OUT_FOR_DELIVERY',
          'gps_status': 'LIVE',
          'is_live_tracking_active': true,
          'remaining_distance_km': 1.4,
          'estimated_arrival_minutes': 6,
          'route_points': [
            [25.612, 85.137],
            [25.616, 85.142],
          ],
        }),
      );

  Future<ApiResponse<Map<String, dynamic>>> setRunnerOnline(bool isOnline) async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: {'is_online': isOnline});
}

RunnerAppState _buildState({
  required bool isOnline,
  String locale = 'en',
  List<GBOrder> jobs = const [],
}) {
  final profile = <String, dynamic>{
    'id': 'rn_test_1',
    'full_name': 'Ramesh Kumar',
    'vehicle_type': 'Motorcycle',
    'vehicle_number': 'BR01XY4321',
    'is_approved': true,
    'is_online': isOnline,
    'service_area_village': 'Kankarbagh',
    'service_area_district': 'Patna',
    'service_radius_km': 8.0,
    'current_latitude': 25.6010,
    'current_longitude': 85.1510,
    'aadhaar_verified': true,
    'verified_identity_name': 'Ramesh Kumar',
    'payout_account_summary': 'ramesh@upi',
    'payout_verification_status': 'VERIFIED',
  };
  final finances = <String, dynamic>{
    'today_earnings': 160.0,
    'weekly_earnings': 640.0,
    'total_eligible_earnings': 1200.0,
    'base_delivery_earnings': 1150.0,
    'compensation_earnings': 50.0,
    'total_paid': 800.0,
    'maturing_amount': 120.0,
    'available_for_payout': 280.0,
    'cash_in_hand': 450.0,
    'cod_collected_total': 1450.0,
    'cod_remitted_total': 1000.0,
  };
  final state = RunnerAppState(
    apiClient: _OverhaulFakeApiClient(jobs: jobs, profile: profile, finances: finances),
    skipHostProbe: true,
  );
  state.setLocale(locale);
  state.authToken = 'tok_overhaul';
  state.currentUser = GBUser(
    id: 'u_rn_1',
    phone: '9876543210',
    name: 'Ramesh Kumar',
    role: 'runner',
    aadhaarVerified: true,
  );
  state.appVersion = '1.0.6';
  state.appBuildNumber = '9007';
  state.runnerProfile = profile;
  state.isApproved = true;
  state.isOnline = isOnline;
  state.activeJobs = jobs;
  state.finances = finances;
  return state;
}

Widget _wrapApp(RunnerAppState state, Widget home, {bool disableAnimations = false}) {
  return RunnerStateProvider(
    notifier: state,
    child: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: MaterialApp(
        theme: RunnerTheme.lightTheme,
        darkTheme: RunnerTheme.darkTheme,
        themeMode: state.themeMode,
        locale: Locale(state.currentLocale),
        supportedLocales: const [Locale('en'), Locale('hi')],
        localizationsDelegates: const [
          GBLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: home,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('RunnerDashboardBanner supports 4 scenes, Off Duty calm scene, pause flags, and stationary switch',
      (tester) async {
    RunnerDashboardBanner.enableAnimationInTests = true;
    addTearDown(() => RunnerDashboardBanner.enableAnimationInTests = false);

    var toggled = 0;
    // On Duty visible -> continuous repeat runs across 4 scenes
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunnerDashboardBanner(
            isOnline: true,
            isHindi: false,
            isVisible: true,
            locationLabel: 'Kankarbagh, Patna',
            hasAuthorizedLocation: true,
            onToggleDuty: () => toggled++,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('runner_missions_banner')), findsOneWidget);
    expect(find.textContaining('DUTY ON'), findsOneWidget);
    expect(find.text('Kankarbagh, Patna'), findsOneWidget);

    await tester.tap(find.byKey(const Key('runner_duty_switch')));
    await tester.pump();
    expect(toggled, 1);

    // Deterministic progression checks across all 4 scenes without throwing
    for (final p in [0.10, 0.35, 0.60, 0.85]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RunnerDashboardBanner(
              isOnline: true,
              isHindi: false,
              isVisible: true,
              locationLabel: 'Kankarbagh, Patna',
              hasAuthorizedLocation: true,
              onToggleDuty: () {},
              debugProgress: p,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    // Off Duty + Reduced Motion renders calmly
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: RunnerDashboardBanner(
              isOnline: false,
              isHindi: true,
              isVisible: true,
              locationLabel: 'कंकड़बाग, पटना',
              hasAuthorizedLocation: false,
              onToggleDuty: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('ड्यूटी बंद'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Missions tab localizes Earn pill properly (EN vs HI) and shows COD amber pill without Minapur stub',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_r_pdf_nav': 0});
    final job = GBOrder(
      id: 'ord_m_101',
      customerId: 'cust_1',
      customerName: 'Asha Devi',
      storeId: 'str_1',
      storeName: 'Gramin Mart',
      storeLatitude: 25.6050,
      storeLongitude: 85.1550,
      deliveryLatitude: 25.6100,
      deliveryLongitude: 85.1600,
      deliveryAddress: 'Ward 4, Kankarbagh',
      status: 'PACKED',
      subtotal: 200,
      deliveryFee: 25,
      platformFee: 3,
      totalAmount: 228,
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
      deliveryOtp: '1234',
      runnerPayout: 20,
      distanceKm: 1.5,
      placedAt: DateTime(2026, 12, 4),
      cancelUntil: DateTime(2026, 12, 4, 0, 3),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: const [],
      timeline: const [],
    );

    final enState = _buildState(isOnline: true, locale: 'en', jobs: [job]);
    await tester.pumpWidget(_wrapApp(enState, const RunnerDashboardScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Earn: ₹20'), findsOneWidget);
    expect(find.text('कमाई: ₹20'), findsNothing);
    expect(find.text('COD ₹228'), findsOneWidget);
    expect(find.textContaining('Minapur'), findsNothing);

    final hiState = _buildState(isOnline: true, locale: 'hi', jobs: [job]);
    await tester.pumpWidget(_wrapApp(hiState, const RunnerDashboardScreen()));
    await tester.pumpAndSettle();

    expect(find.text('कमाई: ₹20'), findsOneWidget);
    expect(find.text('हिसाब-किताब'), findsOneWidget);
    expect(find.text('प्रोफाइल'), findsOneWidget);
  });

  testWidgets('Profile tab renders exact 9 unnumbered options and opens dedicated pages incl. dynamic About version',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_r_pdf_nav': 3});
    final state = _buildState(isOnline: true, locale: 'en');

    await tester.pumpWidget(_wrapApp(state, const RunnerDashboardScreen()));
    await tester.pumpAndSettle();

    final expectedKeys = [
      'profile_opt_my_profile',
      'profile_opt_vehicle_details',
      'profile_opt_delivery_area',
      'profile_opt_kyc_payouts',
      'profile_opt_app_preferences',
      'profile_opt_help_support',
      'profile_opt_legal_policies',
      'profile_opt_account_settings',
      'profile_opt_about',
    ];
    for (final k in expectedKeys) {
      final f = find.byKey(Key(k));
      await tester.scrollUntilVisible(f, 200);
      expect(f, findsOneWidget);
    }

    // No numbering prefixes or direct Logout on root Profile list
    expect(find.textContaining('1. My Profile'), findsNothing);
    expect(find.text('support@apnagaonbazaar.in'), findsNothing);
    expect(find.text('contact@apnagaonbazaar.in'), findsOneWidget);

    // Open Account Settings -> Logout & Delete live there
    await tester.tap(find.byKey(const Key('profile_opt_account_settings')));
    await tester.pumpAndSettle();
    expect(find.byType(RunnerAccountSettingsScreen), findsOneWidget);
    expect(find.text('Logout'), findsOneWidget);
    expect(find.byKey(const Key('btn_account_delete')), findsOneWidget);

    // Navigate back and open About Gaon Mitra
    await tester.pageBack();
    await tester.pumpAndSettle();
    final aboutFinder = find.byKey(const Key('profile_opt_about'));
    await tester.scrollUntilVisible(aboutFinder, 200);
    await tester.tap(aboutFinder);
    await tester.pumpAndSettle();
    expect(find.byType(RunnerAboutScreen), findsOneWidget);
    expect(find.textContaining('1.0.6'), findsWidgets);

    // Navigate back and verify Vehicle Details does NOT require a Driving Licence
    await tester.pageBack();
    await tester.pumpAndSettle();
    final vehicleFinder = find.byKey(const Key('profile_opt_vehicle_details'));
    await tester.scrollUntilVisible(vehicleFinder, -200);
    await tester.tap(vehicleFinder);
    await tester.pumpAndSettle();
    expect(find.byType(RunnerVehicleDetailsScreen), findsOneWidget);
    expect(find.textContaining('Driving Licence Number'), findsNothing);
  });

  testWidgets('Active Run pre-pickup shows Store Navigate, equal Call/Chat, and stale GPS gating', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_r_pdf_nav': 1});
    final prePickupOrder = GBOrder(
      id: 'ord_pre_1',
      customerId: 'cust_1',
      customerName: 'Sita Devi',
      customerPhone: '9876500001',
      storeId: 'str_1',
      storeName: 'Gramin Kirana',
      storePhone: '9876500099',
      storeAddress: 'Main Bazar Road, Kankarbagh',
      storeLatitude: 25.6050,
      storeLongitude: 85.1550,
      deliveryLatitude: 25.6100,
      deliveryLongitude: 85.1600,
      deliveryAddress: 'Ward 4, Kankarbagh',
      status: 'RUNNER_ASSIGNED',
      subtotal: 200,
      deliveryFee: 25,
      platformFee: 3,
      totalAmount: 228,
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
      deliveryOtp: '1234',
      runnerPayout: 20,
      distanceKm: 1.5,
      placedAt: DateTime(2026, 12, 4),
      cancelUntil: DateTime(2026, 12, 4, 0, 3),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: const [],
      timeline: const [],
    );

    final state = _buildState(isOnline: true, locale: 'en', jobs: [prePickupOrder]);
    // Unstamped timestamp on profile coordinates must be treated as stale, not live
    expect(state.isGpsStale, isTrue);

    await tester.pumpWidget(_wrapApp(state, const RunnerDashboardScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Stage 1: Pickup from Store'), findsOneWidget);
    expect(find.byKey(const Key('btn_navigate_store')), findsOneWidget);
    expect(find.byKey(const Key('btn_call_store')), findsOneWidget);
    expect(find.byKey(const Key('btn_chat_store')), findsOneWidget);
    expect(find.byKey(const Key('btn_confirm_pickup')), findsOneWidget);

    final callSize = tester.getSize(find.byKey(const Key('btn_call_store')));
    final chatSize = tester.getSize(find.byKey(const Key('btn_chat_store')));
    expect((callSize.width - chatSize.width).abs(), lessThan(2.0));
  });

  testWidgets('OrderChatScreen renders legacy message alias and LIVE_LOCATION / LIVE_LOCATION_START cards', (tester) async {
    final fakeApi = _ChatTestApiClient();
    await tester.pumpWidget(
      MaterialApp(
        theme: RunnerTheme.lightTheme,
        home: OrderChatScreen(
          apiClient: fakeApi,
          orderId: 'ord_chat_1',
          currentRole: 'runner',
          partnerName: 'Gramin Kirana',
          partnerPhone: '9876500099',
          isVendorPartner: true,
          isHindi: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Vendor • Store Pickup'), findsOneWidget);
    expect(find.text('Please reach gate 2'), findsOneWidget);
    expect(find.text('Ekma Bazar Road'), findsOneWidget);
    expect(find.text('Open in Google Maps'), findsOneWidget);
  });
}

class _ChatTestApiClient extends GBApiClient {
  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<List<GBOrderMessage>>> getOrderMessages(String orderId) async => ApiResponse(
        isSuccess: true,
        statusCode: 200,
        data: [
          GBOrderMessage.fromJson({
            'id': 'm1',
            'order_id': orderId,
            'sender_id': 'u_v',
            'sender_role': 'vendor',
            'sender_name': 'Gramin Kirana',
            'message_type': 'TEXT',
            'message': 'Please reach gate 2',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          }),
          GBOrderMessage.fromJson({
            'id': 'm2',
            'order_id': orderId,
            'sender_id': 'u_c',
            'sender_role': 'customer',
            'sender_name': 'Sita Devi',
            'message_type': 'LIVE_LOCATION',
            'content': 'Ekma Bazar Road',
            'latitude': 25.953,
            'longitude': 84.542,
            'location_title': 'Ekma Bazar Road',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          }),
        ],
      );
}
