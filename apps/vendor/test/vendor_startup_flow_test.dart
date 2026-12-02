import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/splash_screen.dart';
import 'package:vendor/screens/vendor_auth_screen.dart';
import 'package:vendor/screens/vendor_dashboard_screen.dart';
import 'package:vendor/screens/vendor_language_selection_screen.dart';
import 'package:vendor/screens/vendor_onboarding_wizard.dart';
import 'package:vendor/screens/vendor_pending_approval_screen.dart';
import 'package:vendor/state/vendor_state.dart';

class _FakeVendorApiClient extends GBApiClient {
  final ApiResponse<GBUser> Function()? onGetCurrentUser;
  final ApiResponse<GBStore> Function()? onGetMyStore;
  final Duration delay;

  _FakeVendorApiClient({
    this.onGetCurrentUser,
    this.onGetMyStore,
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
      data: GBUser(id: 'u_v1', phone: '9800000001', name: 'Test Vendor', role: 'vendor'),
      statusCode: 200,
    );
  }

  @override
  Future<ApiResponse<GBStore>> getMyStore() async {
    if (delay > Duration.zero) await Future.delayed(delay);
    if (onGetMyStore != null) return onGetMyStore!();
    return ApiResponse(isSuccess: false, errorMessage: 'Store not found', statusCode: 404);
  }

  @override
  Future<ApiResponse<List<GBOrder>>> getVendorOrders() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<List<GBProduct>>> getVendorProducts([String? storeId]) async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<Map<String, dynamic>>> getVendorFinances() async =>
      ApiResponse(isSuccess: true, data: const {}, statusCode: 200);

  @override
  Future<ApiResponse<List<GBCategory>>> getCategories() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);

  @override
  Future<ApiResponse<List<GBNotification>>> getNotifications() async =>
      ApiResponse(isSuccess: true, data: const [], statusCode: 200);
}

Widget _buildVendorHarness(VendorAppState state, Widget home) {
  return VendorStateProvider(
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

GBUser _sampleVendorUser() =>
    GBUser(id: 'u_v1', phone: '9800000001', name: 'Raju Shopkeeper', role: 'vendor');

GBStore _sampleStore({required bool approved}) => GBStore(
      id: 'str_1',
      ownerId: 'u_v1',
      shopName: 'Maa Sharda Kirana',
      ownerName: 'Raju Shopkeeper',
      category: 'Kirana',
      latitude: 26.22,
      longitude: 85.35,
      village: 'Rampur',
      block: 'Block A',
      district: 'Muzaffarpur',
      isOnline: approved,
      isApproved: approved,
      upiId: 'raju@oksbi',
    );

void main() {
  testWidgets('Fresh install routes Splash -> VendorLanguageSelectionScreen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
    expect(state.hasSavedLocale, isFalse);
  });

  testWidgets('Saved locale without session routes Splash -> VendorAuthScreen', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(state.hasSavedLocale, isTrue);
    expect(state.currentUser, isNull);
  });

  testWidgets('Returning valid vendor with no store (404) routes to VendorOnboardingWizard', (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    final fake = _FakeVendorApiClient(
      delay: const Duration(milliseconds: 300),
      onGetMyStore: () => ApiResponse(isSuccess: false, errorMessage: 'Not found', statusCode: 404),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(VendorOnboardingWizard), findsOneWidget);
  });

  testWidgets('Returning valid vendor with unapproved store routes to VendorPendingApprovalScreen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'hi',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    final fake = _FakeVendorApiClient(
      delay: const Duration(milliseconds: 200),
      onGetMyStore: () => ApiResponse(isSuccess: true, data: _sampleStore(approved: false), statusCode: 200),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
  });

  testWidgets('Returning valid approved vendor waits for slow init and routes directly to VendorDashboardScreen',
      (tester) async {
    final store = _sampleStore(approved: true);
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    // Exceeds old 1800ms blind splash timer (2100ms validation delay + network fetch)
    final fake = _FakeVendorApiClient(
      delay: const Duration(milliseconds: 1100),
      onGetMyStore: () => ApiResponse(isSuccess: true, data: store, statusCode: 200),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2000));
    // Still waiting for session validation at 2000ms (< 2200ms)
    expect(find.byType(VendorSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorDashboardScreen), findsOneWidget);
    expect(state.isStoreApproved, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_vendor_store'), isNotNull);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
  });

  testWidgets('Expired 401 token clears auth cache, preserves saved locale, and routes to VendorAuthScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'expired_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
      'gb_vendor_store': jsonEncode(_sampleStore(approved: true).toJson()),
    });
    final fake = _FakeVendorApiClient(
      onGetCurrentUser: () => ApiResponse(isSuccess: false, errorMessage: 'Session expired', statusCode: 401),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pumpAndSettle();

    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(state.currentUser, isNull);
    expect(state.authToken, isNull);
    expect(state.myStore, isNull);
    expect(state.hasSavedLocale, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_vendor_token'), isNull);
    expect(prefs.getString('gb_vendor_user'), isNull);
    expect(prefs.getString('gb_vendor_store'), isNull);
    expect(prefs.getString('gb_vendor_locale'), equals('en'));
  });

  testWidgets('Unauthenticated Register New Store button guides OTP verification instead of opening broken form',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true)
      ..currentLocale = 'en'
      ..hasSavedLocale = true;

    await tester.pumpWidget(_buildVendorHarness(state, const VendorAuthScreen()));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Register New Store'));
    await tester.tap(find.text('Register New Store'));
    await tester.pump();

    expect(find.byType(VendorOnboardingWizard), findsNothing);
    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(find.textContaining('verify your mobile number'), findsOneWidget);
  });
}
