import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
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

  _FakeRunnerApiClient({
    this.onGetCurrentUser,
    this.onGetRunnerMe,
    this.delay = Duration.zero,
  });

  @override
  Future<void> probeAndSelectHost() async {}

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
    child: MaterialApp(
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
  );
}

GBUser _sampleRunnerUser() =>
    GBUser(id: 'u_r1', phone: '9800000003', name: 'Santosh Partner', role: 'runner');

Map<String, dynamic> _sampleRunnerProfile({
  required bool approved,
  bool payoutConfigured = true,
}) =>
    {
      'id': 'rn_1',
      'full_name': 'Santosh Partner',
      'vehicle_type': 'Motorcycle',
      'is_approved': approved,
      'is_online': approved,
      'bank_account_configured': payoutConfigured,
      'has_payout_account': payoutConfigured,
      'upi_id': payoutConfigured ? 'santosh@oksbi' : 'NOT_CONFIGURED',
    };

void main() {
  testWidgets('Fresh install routes Splash -> RunnerLanguageSelectionScreen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = RunnerAppState(apiClient: _FakeRunnerApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsOneWidget);
    expect(state.hasSavedLocale, isFalse);
  });

  testWidgets('Saved locale without session routes Splash -> RunnerAuthScreen', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final state = RunnerAppState(apiClient: _FakeRunnerApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerAuthScreen), findsOneWidget);
    expect(state.hasSavedLocale, isTrue);
    expect(state.currentUser, isNull);
  });

  testWidgets('Returning valid runner with no profile (404) routes to RunnerOnboardingWizard', (tester) async {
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
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerOnboardingWizard), findsOneWidget);
  });

  testWidgets('Returning valid runner without completed payout/onboarding routes to RunnerOnboardingWizard',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'en',
      'gb_runner_token': 'valid_jwt',
      'gb_runner_user': jsonEncode(_sampleRunnerUser().toJson()),
    });
    final fake = _FakeRunnerApiClient(
      onGetRunnerMe: () => ApiResponse(
        isSuccess: true,
        data: _sampleRunnerProfile(approved: false, payoutConfigured: false),
        statusCode: 200,
      ),
    );
    final state = RunnerAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerOnboardingWizard), findsOneWidget);
  });

  testWidgets('Returning valid unapproved runner routes to RunnerPendingApprovalScreen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_runner_locale': 'hi',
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
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerPendingApprovalScreen), findsOneWidget);
  });

  testWidgets('Returning valid approved runner waits for slow init and routes directly to RunnerDashboardScreen',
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
    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.byType(RunnerSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerDashboardScreen), findsOneWidget);
    expect(state.isApproved, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_runner_profile'), isNotNull);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
  });

  testWidgets('Expired 401 token clears auth cache, preserves saved locale, and routes to RunnerAuthScreen',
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
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerAuthScreen), findsOneWidget);
    expect(state.currentUser, isNull);
    expect(state.authToken, isNull);
    expect(state.runnerProfile, isNull);
    expect(state.hasSavedLocale, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_runner_token'), isNull);
    expect(prefs.getString('gb_runner_user'), isNull);
    expect(prefs.getString('gb_runner_profile'), isNull);
    expect(prefs.getString('gb_runner_locale'), equals('en'));
  });

  testWidgets('Unauthenticated Register New Delivery Partner button guides OTP verification first', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    final state = RunnerAppState(apiClient: _FakeRunnerApiClient(), skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true;

    await tester.pumpWidget(_buildRunnerHarness(state, const RunnerAuthScreen()));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Register New Delivery Partner'));
    await tester.tap(find.text('Register New Delivery Partner'));
    await tester.pump();

    expect(find.byType(RunnerOnboardingWizard), findsNothing);
    expect(find.byType(RunnerAuthScreen), findsOneWidget);
    expect(find.textContaining('verify your mobile number'), findsOneWidget);
  });
}
