import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/account_subpages.dart';
import 'package:vendor/screens/add_product_sheet.dart';
import 'package:vendor/screens/vendor_dashboard_screen.dart';
import 'package:vendor/state/vendor_state.dart';
import 'package:vendor/widgets/vendor_media_tools.dart';

class _MockVendorOverhaulApi extends GBApiClient {
  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<List<Map<String, dynamic>>>> getGlobalCatalog({
    String? query,
    String? category,
  }) async {
    return ApiResponse(
      isSuccess: true,
      statusCode: 200,
      data: [
        {
          'id': 'cat_potato',
          'name_en': 'Fresh Desi Potato',
          'name_hi': 'ताज़ा देसी आलू',
          'category': 'Vegetables',
          'brand': null,
          'default_unit': '1 kg',
          'permitted_variants': ['500 g', '1 kg', '2 kg', '5 kg'],
          'image_url': '/product-images/cat_potato.jpg',
        },
        {
          'id': 'cat_parleg',
          'name_en': 'Parle-G Gold Biscuits',
          'name_hi': 'पारले-जी गोल्ड बिस्किट',
          'category': 'Snacks',
          'brand': 'Parle',
          'default_unit': '100 g',
          'suggested_mrp': 10,
          'permitted_variants': ['100 g'],
          'sku_barcode': '8901719125416',
          'image_url': '/product-images/cat_biscuits.jpg',
        },
      ],
    );
  }
}

Widget _wrapVendorApp(VendorAppState state, Widget child) {
  return VendorStateProvider(
    notifier: state,
    child: MaterialApp(
      locale: Locale(state.currentLocale),
      supportedLocales: const [Locale('hi'), Locale('en')],
      localizationsDelegates: const [
        GBLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: GBTheme.lightTheme,
      home: child,
    ),
  );
}

VendorAppState _buildVerifiedState() {
  final state = VendorAppState(apiClient: _MockVendorOverhaulApi(), skipHostProbe: true)
    ..currentLocale = 'en'
    ..hasSavedLocale = true
    ..authToken = 'tok_overhaul'
    ..isStoreApproved = true
    ..isStoreOnline = true
    ..currentUser = GBUser(
      id: 'u_ven_1',
      phone: '9876543210',
      name: 'Ramesh Kirana',
      role: 'vendor',
      aadhaarVerified: true,
      verifiedIdentityName: 'Ramesh Kumar',
    )
    ..myStore = GBStore(
      id: 'str_1',
      ownerId: 'u_ven_1',
      shopName: 'Ramesh Kirana Store',
      ownerName: 'Ramesh Kumar',
      category: 'Grocery',
      latitude: 26.2315,
      longitude: 85.3610,
      village: 'Chaturshi',
      block: 'Minapur',
      district: 'Muzaffarpur',
      isOnline: true,
      isApproved: true,
      onboardingSubmitted: true,
      aadhaarVerified: true,
      payoutMethod: 'bank',
      payoutVerificationStatus: 'VERIFIED',
      payoutAccountSummary: 'A/C ****4321 (SBI)',
      isPayoutVerified: true,
    )
    ..myProducts = [
      GBProduct(
        id: 'sp_1',
        storeId: 'str_1',
        nameEn: 'Fresh Tomato',
        nameHi: 'ताज़ा टमाटर',
        category: 'Vegetables',
        unit: '1 kg',
        price: 30,
        stockQuantity: 12,
        inStock: true,
        imageUrl: '/product-images/cat_tomato.jpg',
      ),
    ];
  return state;
}

void main() {
  test('Vendor pricing rules compute exact ₹5/₹10 MRP zero markup, +₹2 capped, and +₹5 loose', () {
    final p5 = computeVendorPricingPreview(5, 5);
    expect(p5.customerPrice, 5);
    expect(p5.markup, 0);
    expect(p5.valid, isTrue);

    final p10 = computeVendorPricingPreview(9, 10);
    expect(p10.customerPrice, 9);
    expect(p10.markup, 0);

    final pCap = computeVendorPricingPreview(49, 50);
    expect(pCap.customerPrice, 50);
    expect(pCap.markup, 1);

    final pMrpPlus2 = computeVendorPricingPreview(80, 100);
    expect(pMrpPlus2.customerPrice, 82);
    expect(pMrpPlus2.markup, 2);

    final pAtMrp = computeVendorPricingPreview(100, 100);
    expect(pAtMrp.customerPrice, 100);
    expect(pAtMrp.markup, 0);

    final pLoose = computeVendorPricingPreview(40, null);
    expect(pLoose.customerPrice, 45);
    expect(pLoose.markup, 5);

    final pInvalid = computeVendorPricingPreview(60, 50);
    expect(pInvalid.valid, isFalse);
  });

  test('parseSpokenProductQuery splits EN and HI weight units cleanly', () {
    final hi = parseSpokenProductQuery('2 लीटर सरसों तेल');
    expect(hi.productQuery, 'सरसों तेल');
    expect(hi.suggestedUnit, '2 L');

    final en = parseSpokenProductQuery('500 gm onion');
    expect(en.productQuery, 'onion');
    expect(en.suggestedUnit, '500 g');
  });

  testWidgets('Home-only bell & open switch, 8-option unnumbered Profile, contact@ email, Inventory badges & Ledger',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = _buildVerifiedState()
      ..finances = {
        'today_sales': 450.0,
        'weekly_sales': 1950.0,
        'completed_orders': 4,
        'gross_sales': 2100.0,
        'cod_gross_sales': 1100.0,
        'online_gross_sales': 1000.0,
        'online_processing_deduction': 20.0,
        'online_processing_gst': 3.6,
        'refund_adjustments': 0.0,
        'held_amount': 0.0,
        'maturing_amount': 120.0,
        'recovery_pending_amount': 0.0,
        'adjustments_net': 0.0,
        'commission_deducted': 0.0,
        'total_eligible_earnings': 2076.4,
        'total_paid': 1500.0,
        'unpaid_balance': 576.4,
        'available_for_payout': 456.4,
        'payout_history': [],
        'recent_settlements': [],
      };

    await tester.pumpWidget(_wrapVendorApp(state, const VendorDashboardScreen()));
    await tester.pumpAndSettle();

    // Home tab (Orders) shows Notification bell, Store Open switch & Today's Shop Snapshot
    expect(find.byType(GBNotificationBell), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    expect(find.text("Today's Net Earnings"), findsOneWidget);

    // Switch to Inventory -> bell & AppBar Open switch hidden, Green Available badge visible
    await tester.tap(find.text('Inventory'));
    await tester.pumpAndSettle();
    expect(find.byType(GBNotificationBell), findsNothing);
    expect(find.text('Available (12)'), findsOneWidget);

    // Switch to Ledger -> Bank OTP removed, View Details / Payment History / Order-wise Earnings shown
    await tester.tap(find.text('Ledger'));
    await tester.pumpAndSettle();
    expect(find.text('View Details'), findsOneWidget);
    expect(find.text('Bank OTP'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Payment History'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Payment History'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Order-wise Earnings'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Order-wise Earnings'), findsOneWidget);

    // Switch to Profile -> exact 8 unnumbered options, contact@apnagaonbazaar.in, no numbered items or support@
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.byType(GBNotificationBell), findsNothing);
    expect(find.text('My Profile'), findsOneWidget);
    expect(find.text('Store Details'), findsOneWidget);
    expect(find.text('KYC & Payouts'), findsOneWidget);
    expect(find.text('App Preferences'), findsOneWidget);
    expect(find.text('Logout'), findsNothing);
    expect(find.textContaining('1. My Profile'), findsNothing);
    expect(find.textContaining('support@apnagaonbazaar.in'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('About Application'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Help & Support'), findsOneWidget);
    expect(find.text('Legal & Policies'), findsOneWidget);
    expect(find.text('Account Settings'), findsOneWidget);
    expect(find.text('About Application'), findsOneWidget);
    expect(find.text('contact@apnagaonbazaar.in'), findsOneWidget);
  });

  testWidgets('VendorAppPreferencesScreen supports ThemeMode.system & functional notification toggles',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = _buildVerifiedState();

    await tester.pumpWidget(_wrapVendorApp(state, const VendorAppPreferencesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('System Default'), findsOneWidget);
    await tester.tap(find.text('System Default'));
    await tester.pumpAndSettle();
    expect(state.themeMode, ThemeMode.system);

    await tester.scrollUntilVisible(
      find.text('New Orders'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(state.getNotificationPref('newOrders'), isTrue);
    await tester.tap(find.text('New Orders'));
    await tester.pumpAndSettle();
    expect(state.getNotificationPref('newOrders'), isFalse);
  });

  testWidgets('VendorAboutScreen shows dynamic version, contact@ email, and all 25 topics', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = _buildVerifiedState();

    await tester.pumpWidget(_wrapVendorApp(state, const VendorAboutScreen()));
    await tester.pumpAndSettle();

    expect(find.textContaining('Version ${state.appVersion} (Build ${state.appBuildNumber})'), findsOneWidget);
    expect(find.textContaining('contact@apnagaonbazaar.in'), findsAtLeastNWidgets(1));
    expect(find.text('1. Purpose of Gaon Dukaan'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('25. Official Contact & Grievances'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('25. Official Contact & Grievances'), findsOneWidget);
  });

  test('VendorScannerOverlay computes distinct rectangular barcode and square QR scan cutouts', () {
    const viewport = Size(390, 720);
    final barcodeRect = VendorScannerOverlay.computeCutoutRect(viewport, const Size(310, 170));
    final qrRect = VendorScannerOverlay.computeCutoutRect(viewport, const Size(250, 250));
    expect(barcodeRect.width, greaterThan(barcodeRect.height));
    expect(qrRect.width, equals(qrRect.height));
  });

  testWidgets('VendorBusinessVerificationScreen shows Approved for Aadhaar/Bank and Optional for empty GST',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = _buildVerifiedState();

    await tester.pumpWidget(_wrapVendorApp(state, const VendorBusinessVerificationScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Approved Store'), findsOneWidget);
    expect(find.text('Approved'), findsNWidgets(2)); // Aadhaar + Bank/UPI
    expect(find.text('Optional'), findsOneWidget); // Empty GSTIN is NOT pending warning!
    expect(find.text('Pending Verification'), findsNothing);
  });

  testWidgets('Generic catalog product does NOT force 1 kg default or 25 stock', (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = _buildVerifiedState();

    await tester.pumpWidget(
      _wrapVendorApp(
        state,
        Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showVendorAddProductSheet(ctx, state),
                child: const Text('Launch Sheet'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Launch Sheet'));
    await tester.pumpAndSettle();

    // Tap Potato (generic item with multiple variants)
    await tester.tap(find.text('Fresh Desi Potato'));
    await tester.pumpAndSettle();

    // Verify no forced 1 kg / 25 / fabricated MRP is prefilled!
    final textFields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    final filledTexts = textFields.map((tf) => tf.controller?.text ?? '').toList();
    expect(filledTexts.contains('25'), isFalse);
    expect(filledTexts.contains('1 kg'), isFalse);
  });
}
