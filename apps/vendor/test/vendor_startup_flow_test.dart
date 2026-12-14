import 'dart:convert';
import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
import 'package:vendor/theme/vendor_theme.dart';
import 'package:vendor/widgets/vendor_branding.dart';

class _FakeVendorApiClient extends GBApiClient {
  final ApiResponse<GBUser> Function()? onGetCurrentUser;
  final ApiResponse<GBStore> Function()? onGetMyStore;
  final Duration delay;
  bool logoutCalled = false;

  _FakeVendorApiClient({
    this.onGetCurrentUser,
    this.onGetMyStore,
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

GBUser _sampleVendorUser({bool isActive = true}) => GBUser(
      id: 'u_v1',
      phone: '9800000001',
      name: 'Raju Shopkeeper',
      role: 'vendor',
      isActive: isActive,
    );

GBStore _sampleStore({
  required bool approved,
  bool onboardingSubmitted = true,
  String? rejectionReason,
  bool isSuspended = false,
}) =>
    GBStore(
      id: 'str_1',
      ownerId: 'u_v1',
      shopName: 'Maa Sharda Kirana',
      ownerName: 'Raju Shopkeeper',
      category: 'Grocery',
      latitude: 26.22,
      longitude: 85.35,
      village: 'Rampur',
      block: 'Block A',
      district: 'Muzaffarpur',
      isOnline: approved,
      isApproved: approved,
      onboardingSubmitted: onboardingSubmitted,
      rejectionReason: rejectionReason,
      isSuspended: isSuspended,
      upiId: 'raju@oksbi',
      payoutMethod: 'upi',
    );

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
      'Vendor splash branding uses Gaon Dukaan forest-green color, Gaon Dukaan title, centered emblem, and >=2.5s duration',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, equals(VendorPalette.forestDeep));
    expect(scaffold.backgroundColor, isNot(equals(GBColors.primary)));
    expect(find.text('गाँव दुकान'), findsOneWidget);
    expect(find.text('Gaon Dukaan'), findsOneWidget);
    expect(find.byType(VendorShopEmblem), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2400));
    expect(find.byType(VendorSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
  });

  testWidgets('Fresh install routes Splash -> LanguageSelection -> persists locale -> VendorAuthScreen (no Register button)',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsOneWidget);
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

    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(state.currentLocale, equals('en'));
    expect(state.hasSavedLocale, isTrue);
    expect(find.text('Register New Store'), findsNothing);
    expect(find.text('Mobile Number Verification'), findsOneWidget);
  });

  testWidgets('Saved locale without session skips LanguageSelection and opens VendorAuthScreen directly',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = VendorAppState(apiClient: _FakeVendorApiClient(), skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsNothing);
    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(state.currentLocale, equals('en'));
  });

  testWidgets('Returning valid vendor with no store (404) routes directly from Splash to VendorOnboardingWizard',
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
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsNothing);
    expect(find.byType(VendorOnboardingWizard), findsOneWidget);
    expect(state.authToken, equals('valid_jwt'));
  });

  testWidgets('Returning unapproved vendor skips LanguageSelection and lands on Pending Admin Review screen',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    final fake = _FakeVendorApiClient(
      onGetMyStore: () => ApiResponse(isSuccess: true, data: _sampleStore(approved: false), statusCode: 200),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
    expect(find.text('Registration Submitted Successfully'), findsOneWidget);
    expect(find.textContaining('1–2 working days'), findsOneWidget);
  });

  testWidgets('Rejected vendor sees Admin Correction Note and Edit & Resubmit launches prefilled Wizard',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    final fake = _FakeVendorApiClient(
      onGetMyStore: () => ApiResponse(
        isSuccess: true,
        data: _sampleStore(approved: false, rejectionReason: 'Upload valid shop landmark'),
        statusCode: 200,
      ),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
    expect(find.text('Correction Needed'), findsWidgets);
    expect(find.textContaining('Upload valid shop landmark'), findsOneWidget);

    await tester.tap(find.widgetWithText(GBPrimaryButton, 'Edit & Resubmit'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorOnboardingWizard), findsOneWidget);
    expect(find.text('Maa Sharda Kirana'), findsOneWidget);
  });

  testWidgets('Suspended vendor session (403) routes directly to Account Restricted screen and blocks Dashboard',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'susp_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    final fake = _FakeVendorApiClient(
      onGetCurrentUser: () => ApiResponse(
        isSuccess: false,
        errorMessage: 'Account has been suspended by administration.',
        statusCode: 403,
      ),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorDashboardScreen), findsNothing);
    expect(find.byType(VendorPendingApprovalScreen), findsOneWidget);
    expect(find.text('Account Restricted'), findsOneWidget);
  });

  testWidgets('Returning approved vendor skips LanguageSelection & OTP and lands directly on VendorDashboardScreen',
      (tester) async {
    final store = _sampleStore(approved: true);
    SharedPreferences.setMockInitialValues({
      'gb_vendor_locale': 'en',
      'gb_vendor_token': 'valid_jwt',
      'gb_vendor_user': jsonEncode(_sampleVendorUser().toJson()),
    });
    final fake = _FakeVendorApiClient(
      delay: const Duration(milliseconds: 1100),
      onGetMyStore: () => ApiResponse(isSuccess: true, data: store, statusCode: 200),
    );
    final state = VendorAppState(apiClient: fake, skipHostProbe: true);
    state.init();

    await tester.pumpWidget(_buildVendorHarness(state, const VendorSplashScreen()));
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.byType(VendorSplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsNothing);
    expect(find.byType(VendorDashboardScreen), findsOneWidget);
    expect(state.currentLocale, equals('en'));
    expect(state.authToken, equals('valid_jwt'));
    expect(state.isStoreApproved, isTrue);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
  });

  testWidgets('Expired 401 token clears auth cache, preserves saved locale, and routes directly to VendorAuthScreen',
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
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.byType(VendorLanguageSelectionScreen), findsNothing);
    expect(find.byType(VendorAuthScreen), findsOneWidget);
    expect(state.currentUser, isNull);
    expect(state.authToken, isNull);
    expect(state.myStore, isNull);
    expect(state.hasSavedLocale, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gb_vendor_token'), isNull);
    expect(prefs.getString('gb_vendor_locale'), equals('en'));
  });
}
