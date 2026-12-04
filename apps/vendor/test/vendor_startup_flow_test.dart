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
  testWidgets('Vendor splash branding uses distinct non-Customer-green color, Gaon Dukaan title, centered logo, and 2-2.5s duration',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, equals(const Color(0xFFB45309)));
    expect(scaffold.backgroundColor, isNot(equals(GBColors.primary)));
    expect(find.text('गाँव दुकान'), findsOneWidget);
    expect(find.text('Gaon Dukaan'), findsOneWidget);
    expect(find.byIcon(Icons.storefront_rounded), findsOneWidget);

    // Still showing SplashScreen before 2.2s completes
    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.byType(VendorSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
  });

  testWidgets('Fresh install routes Splash -> VendorLanguageSelectionScreen -> selects Hindi/English -> VendorAuthScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
    expect(state.hasSavedLocale, isFalse);

    // Test English selection then switch back to Hindi and back to English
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

    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(state.currentLocale, equals('en'));
    expect(state.hasSavedLocale, isTrue);

    // Back from Auth opens original Language screen, Continue returns to Auth without duplicate stack/loop
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);

    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorAuthScreen), findsOneWidget);
  });

  testWidgets('Saved locale without session still opens original VendorLanguageSelectionScreen with English preselected -> VendorAuthScreen',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget); // 'en' preserved on original screen
    expect(state.hasSavedLocale, isTrue);
    expect(state.currentUser, isNull);

    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorAuthScreen), findsOneWidget);
  });

  testWidgets('Returning valid vendor with no store (404) shows LanguageSelection then routes to VendorOnboardingWizard without OTP',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    final fake = _FakeVendorApiClient(
      delay: const Duration(milliseconds: 250),
      onGetMyStore: () => ApiResponse(isSuccess: false, errorMessage: 'Not found', statusCode: 404),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Continue'));
    await tester.pumpAndSettle();

    expect(find.byType(VendorOnboardingWizard), findsOneWidget);
    expect(state.authToken, equals('valid_jwt'));
  });

  testWidgets('Returning valid vendor with unapproved store shows LanguageSelection then routes to VendorPendingApprovalScreen',
      (tester) async {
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
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'आगे बढ़ें'));
    await tester.pumpAndSettle();

    expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
    expect(state.authToken, equals('valid_jwt'));
  });

  testWidgets('Returning valid approved vendor waits for slow init, shows LanguageSelection without logging out, then opens VendorDashboardScreen',
      (tester) async {
    final store = _sampleStore(approved: true);
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    // Exceeds 2200ms splash duration while session hydration completes
    final fake = _FakeVendorApiClient(
      delay: const Duration(milliseconds: 1100),
      onGetMyStore: () => ApiResponse(isSuccess: true, data: store, statusCode: 200),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    // Still waiting for splash / slow session validation
    expect(find.byType(VendorSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
    // Switch language to Hindi while keeping authenticated session intact
    await tester.tap(find.text('हिंदी'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'आगे बढ़ें'));
    await tester.pumpAndSettle();

    expect(find.byType(VendorDashboardScreen), findsOneWidget);
    expect(state.currentLocale, equals('hi'));
    expect(state.authToken, equals('valid_jwt'));
    expect(state.isStoreApproved, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_vendor_store'), isNotNull);
    expect(prefs.getString('gb_vendor_locale'), equals('hi'));
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
  });

  testWidgets('Expired 401 token clears auth cache, preserves saved locale, shows LanguageSelection, then routes to VendorAuthScreen',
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
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Continue'));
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
