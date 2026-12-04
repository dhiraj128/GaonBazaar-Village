import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/runner_auth_screen.dart';
import 'package:runner/screens/runner_dashboard_screen.dart';
import 'package:runner/screens/runner_language_selection_screen.dart';
import 'package:runner/screens/runner_onboarding_wizard.dart';
import 'package:runner/screens/runner_pending_approval_screen.dart';
import 'package:runner/screens/splash_screen.dart';
import 'package:runner/state/runner_state.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRunnerApiClient extends GBApiClient {
  final ApiResponse<GBUser> Function()? onGetCurrentUser;
  final ApiResponse<Map<String, dynamic>> Function()? onGetRunnerMe;
  final Duration delay;
  bool logoutCalled = false;

  _FakeRunnerApiClient({
    this.onGetCurrentUser,
    this.onGetRunnerMe,
    this.delay = Duration.zero,
  });

  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<bool>> logoutSession({String? refreshToken}) async {
    logoutCalled = true;
    return ApiResponse(isSuccess: true, data: true, statusCode: 200);
  }

  @override
  Future<ApiResponse<GBUser>> getCurrentUser() async {
    if (delay > Duration.zero) await Future.delayed(delay);
    if (onGetCurrentUser != null) return onGetCurrentUser!();
    return ApiResponse(
      isSuccess: true,
      data: GBUser(id: 'u_r1', phone: '9800000003', name: 'Santosh Partner', role: 'runner'),
      statusCode: 200,
    );
  }

  @override
  Future<ApiResponse<Map<String, dynamic>>> getRunnerMe() async {
    if (delay > Duration.zero) await Future.delayed(delay);
    if (onGetRunnerMe != null) return onGetRunnerMe!();
    return ApiResponse(isSuccess: false, errorMessage: 'Runner profile not found', statusCode: 404);
  }

  @override
  Future<ApiResponse<List<GBOrder>>> getRunnerJobs() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<Map<String, dynamic>>> getRunnerFinances() async =>
      ApiResponse(isSuccess: true, data: const {}, statusCode: 200);

  @override
  Future<ApiResponse<List<GBNotification>>> getNotifications() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);
}

Widget _buildRunnerHarness(RunnerAppState state, Widget home) {
  return RunnerStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (context, _) => MaterialApp(
        theme: GBTheme.lightTheme,
        locale: Locale(state.currentLocale),
        supportedLocales: const [Locale('hi'), Locale('en')],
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

GBUser _sampleRunnerUser({bool isActive = true}) => GBUser(
      id: 'u_r1',
      phone: '9800000003',
      name: 'Santosh Partner',
      role: 'runner',
      isActive: isActive,
    );

Map<String, dynamic> _sampleRunnerProfile({
  required bool approved,
  bool onboardingSubmitted = true,
  bool payoutConfigured = true,
  String? rejectionReason,
  bool isSuspended = false,
}) =>
    {
      'id': 'rn_1',
      'full_name': 'Santosh Partner',
      'vehicle_type': 'Motorcycle',
      'vehicle_number': 'BR-06-AB-1234',
      'dl_number': 'DL-BR06-2022001',
      'is_approved': approved,
      'onboarding_submitted': onboardingSubmitted,
      'rejection_reason': rejectionReason,
      'is_suspended': isSuspended,
      'is_online': approved,
      'bank_account_configured': payoutConfigured,
      'has_payout_account': payoutConfigured,
      'upi_id': payoutConfigured ? 'santosh@oksbi' : 'NOT_CONFIGURED',
      'payout_method': payoutConfigured ? 'upi' : null,
      'service_area_latitude': 26.2230,
      'service_area_longitude': 85.3520,
      'service_area_village': 'Chaturshi',
      'service_area_district': 'Muzaffarpur',
    };

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
      'Runner splash branding uses royal-blue color, Gaon Mitra title, centered logo, and ~2.2s duration',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = RunnerAppState(apiClient: _FakeRunnerApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, equals(const Color(0xFF1E3A8A)));
    expect(scaffold.backgroundColor, isNot(equals(GBColors.primary)));
    expect(find.text('गाँव मित्र'), findsOneWidget);
    expect(find.text('Gaon Mitra'), findsOneWidget);
    expect(find.byIcon(Icons.two_wheeler_rounded), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.byType(RunnerSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(RunnerLanguageSelectionScreen), findsOneWidget);
  });

  testWidgets('Fresh install routes Splash -> LanguageSelection -> persists locale -> RunnerAuthScreen (no Register button)',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = RunnerAppState(apiClient: _FakeRunnerApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsOneWidget);
    expect(state.hasSavedLocale, isFalse);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Continue'), findsOneWidget);

    await tester.tap(find.text('हिंदी'));
    await tester.pumpAndSettle();
    expect(find.text('आगे बढ़ें'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Continue'));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerAuthScreen), findsOneWidget);
    expect(state.currentLocale, equals('en'));
    expect(state.hasSavedLocale, isTrue);
    expect(find.text('Register New Delivery Partner'), findsNothing);
    expect(find.text('Mobile Number Verification'), findsOneWidget);
  });

  testWidgets('Saved locale without session skips LanguageSelection and opens RunnerAuthScreen directly',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final state = RunnerAppState(apiClient: _FakeRunnerApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsNothing);
    expect(find.byType(RunnerAuthScreen), findsOneWidget);
    expect(state.hasSavedLocale, isTrue);
  });

  testWidgets('Returning valid runner with no profile (404) routes directly to RunnerOnboardingWizard without Language or OTP',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'valid_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
    });
    final fake = _FakeRunnerApiClient(
      delay: const Duration(milliseconds: 250),
      onGetRunnerMe: () => ApiResponse(isSuccess: false, errorMessage: 'Not found', statusCode: 404),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsNothing);
    expect(find.byType(RunnerOnboardingWizard), findsOneWidget);
    expect(state.authToken, equals('valid_jwt'));
  });

  testWidgets('Returning valid runner without completed onboarding routes directly to RunnerOnboardingWizard',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'valid_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
    });
    final fake = _FakeRunnerApiClient(
      onGetRunnerMe: () => ApiResponse(
        isSuccess: true,
        data: _sampleRunnerProfile(approved: false, onboardingSubmitted: false, payoutConfigured: false),
        statusCode: 200,
      ),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsNothing);
    expect(find.byType(RunnerOnboardingWizard), findsOneWidget);
  });

  testWidgets('Returning unapproved runner routes directly to RunnerPendingApprovalScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'valid_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
    });
    final fake = _FakeRunnerApiClient(
      onGetRunnerMe: () => ApiResponse(
        isSuccess: true,
        data: _sampleRunnerProfile(approved: false, payoutConfigured: true),
        statusCode: 200,
      ),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerPendingApprovalScreen), findsOneWidget);
    expect(find.text('Registration Submitted Successfully'), findsOneWidget);
  });

  testWidgets('Rejected runner sees Admin note and Edit & Resubmit launches prefilled Wizard',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'valid_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
    });
    final fake = _FakeRunnerApiClient(
      onGetRunnerMe: () => ApiResponse(
        isSuccess: true,
        data: _sampleRunnerProfile(
          approved: false,
          payoutConfigured: true,
          rejectionReason: 'Re-enter IFSC code',
        ),
        statusCode: 200,
      ),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerPendingApprovalScreen), findsOneWidget);
    expect(find.text('Correction Needed'), findsWidgets);
    expect(find.textContaining('Re-enter IFSC code'), findsOneWidget);

    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Edit & Resubmit'));
    await tester.pumpAndSettle();
    expect(find.byType(RunnerOnboardingWizard), findsOneWidget);
  });

  testWidgets('Suspended runner (403) routes directly to Account Restricted screen and blocks Dashboard',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'susp_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
    });
    final fake = _FakeRunnerApiClient(
      onGetCurrentUser: () => ApiResponse(
        isSuccess: false,
        errorMessage: 'Account has been suspended by administration.',
        statusCode: 403,
      ),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerDashboardScreen), findsNothing);
    expect(find.byType(RunnerPendingApprovalScreen), findsOneWidget);
    expect(find.text('Account Restricted'), findsOneWidget);
  });

  testWidgets('Returning approved runner skips LanguageSelection & OTP and lands straight on RunnerDashboardScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'valid_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
    });
    final fake = _FakeRunnerApiClient(
      delay: const Duration(milliseconds: 1100),
      onGetRunnerMe: () => ApiResponse(
        isSuccess: true,
        data: _sampleRunnerProfile(approved: true, payoutConfigured: true),
        statusCode: 200,
      ),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.byType(RunnerSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsNothing);
    expect(find.byType(RunnerDashboardScreen), findsOneWidget);
    expect(state.authToken, equals('valid_jwt'));
    expect(state.isApproved, isTrue);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
  });

  testWidgets('Expired 401 token clears auth cache, preserves saved locale, and opens RunnerAuthScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'expired_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
      'gb_runner_profile': jsonEncode(_sampleRunnerProfile(approved: true)),
    });
    final fake = _FakeRunnerApiClient(
      onGetCurrentUser: () => ApiResponse(isSuccess: false, errorMessage: 'Session expired', statusCode: 401),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsNothing);
    expect(find.byType(RunnerAuthScreen), findsOneWidget);
    expect(state.currentUser, isNull);
    expect(state.authToken, isNull);
    expect(state.runnerProfile, isNull);
    expect(state.hasSavedLocale, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_runner_token'), isNull);
    expect(prefs.getString('gb_runner_locale'), equals('en'));
  });
}
