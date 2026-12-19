import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/vendor_dashboard_screen.dart';
import 'package:vendor/state/vendor_state.dart';
import 'package:vendor/theme/vendor_theme.dart';
import 'package:vendor/widgets/vendor_dashboard_banner.dart';

class _BannerTestVendorApi extends GBApiClient {
  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<Map<String, dynamic>>> getVendorStore() async => ApiResponse(
        isSuccess: true,
        statusCode: 200,
        data: {
          'id': 'str_banner_1',
          'owner_id': 'u_ven_b1',
          'shop_name': 'Kisan Kirana Dukaan',
          'owner_name': 'Ramesh Verma',
          'category': 'Grocery',
          'village': 'Minapur',
          'block': 'Minapur',
          'district': 'Muzaffarpur',
          'is_approved': true,
          'is_online': true,
        },
      );

  @override
  Future<ApiResponse<List<GBOrder>>> getVendorOrders() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: const []);

  @override
  Future<ApiResponse<List<GBReturnRequest>>> getVendorReturns() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: const []);

  @override
  Future<ApiResponse<Map<String, dynamic>>> getVendorFinances() async => ApiResponse(
        isSuccess: true,
        statusCode: 200,
        data: {'today_sales': 1250.0, 'completed_orders': 6},
      );

  @override
  Future<ApiResponse<List<GBNotification>>> getNotifications() async =>
      ApiResponse(isSuccess: true, statusCode: 200, data: const []);
}

VendorAppState _buildBannerState({bool isOnline = true}) {
  return VendorAppState(apiClient: _BannerTestVendorApi(), skipHostProbe: true)
    ..currentLocale = 'en'
    ..hasSavedLocale = true
    ..authToken = 'tok_banner'
    ..isStoreApproved = true
    ..isStoreOnline = isOnline
    ..currentUser = GBUser(
      id: 'u_ven_b1',
      phone: '9876543210',
      name: 'Ramesh Verma',
      role: 'vendor',
      aadhaarVerified: true,
    )
    ..myStore = GBStore(
      id: 'str_banner_1',
      ownerId: 'u_ven_b1',
      shopName: 'Kisan Kirana Dukaan',
      ownerName: 'Ramesh Verma',
      category: 'Grocery',
      latitude: 26.22,
      longitude: 85.35,
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
      isApproved: true,
      isOnline: isOnline,
    );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    VendorDashboardBanner.enableAnimationInTests = false;
  });

  testWidgets('VendorDashboardBanner renders cleanly on Orders home at 360x800 and preserves KPI/controls',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_v_pdf_nav': 0, 'gb_v_pdf_orders_sub': 0});
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final state = _buildBannerState(isOnline: true);
    await tester.pumpWidget(
      VendorStateProvider(
        notifier: state,
        child: MaterialApp(
          theme: VendorTheme.lightTheme,
          locale: const Locale('en'),
          supportedLocales: const [Locale('hi'), Locale('en')],
          localizationsDelegates: const [
            GBLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const VendorDashboardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('vendor_orders_banner')), findsOneWidget);
    expect(find.text("Today's Net Earnings"), findsOneWidget);
    expect(find.text('Completed Orders'), findsOneWidget);
    expect(find.text('New (0)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('VendorDashboardBanner paints all 4 scenes & closed state, and pauses on visibility/lifecycle changes',
      (tester) async {
    for (final p in [0.10, 0.35, 0.60, 0.85, 0.92]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: VendorTheme.lightTheme,
          home: Scaffold(
            body: VendorDashboardBanner(
              isStoreOnline: true,
              isHindi: false,
              isVisible: true,
              debugProgress: p,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    // Closed shop stationary view
    await tester.pumpWidget(
      MaterialApp(
        theme: VendorTheme.darkTheme,
        home: const Scaffold(
          body: VendorDashboardBanner(
            isStoreOnline: false,
            isHindi: true,
            isVisible: true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Live animation ticks smoothly when visible and online, and pauses when hidden or backgrounded
    VendorDashboardBanner.enableAnimationInTests = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: VendorTheme.lightTheme,
        home: const Scaffold(
          body: VendorDashboardBanner(
            isStoreOnline: true,
            isHindi: false,
            isVisible: true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.hasRunningAnimations, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        theme: VendorTheme.lightTheme,
        home: const Scaffold(
          body: VendorDashboardBanner(
            isStoreOnline: true,
            isHindi: false,
            isVisible: false,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);

    // Resume visible then simulate OS backgrounding
    await tester.pumpWidget(
      MaterialApp(
        theme: VendorTheme.lightTheme,
        home: const Scaffold(
          body: VendorDashboardBanner(
            isStoreOnline: true,
            isHindi: false,
            isVisible: true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
