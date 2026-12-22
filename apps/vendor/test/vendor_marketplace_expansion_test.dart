import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/add_product_sheet.dart';
import 'package:vendor/screens/vendor_inventory_screen.dart';
import 'package:vendor/state/vendor_state.dart';
import 'package:api_client/api_client.dart';

class _PricingMockVendorApi extends GBApiClient {
  @override
  Future<void> probeAndSelectHost() async {}

  @override
  Future<ApiResponse<List<Map<String, dynamic>>>> searchGlobalCatalog(String query, {String? category}) async {
    return ApiResponse(isSuccess: true, statusCode: 200, data: []);
  }
}

VendorAppState _makeState({required String locale}) {
  final state = VendorAppState(apiClient: _PricingMockVendorApi(), skipHostProbe: true)
    ..currentLocale = locale
    ..hasSavedLocale = true
    ..authToken = 'tok'
    ..currentUser = GBUser(id: 'v1', phone: '9800000001', name: 'Test Vendor', role: 'vendor')
    ..categories = const [
      GBCategory(id: 'Snacks', nameEn: 'Snacks', nameHi: 'स्नैक्स', mrpMode: 'required'),
      GBCategory(id: 'Vegetables', nameEn: 'Vegetables', nameHi: 'सब्ज़ियाँ', mrpMode: 'hidden'),
      GBCategory(id: 'Fashion', nameEn: 'Fashion', nameHi: 'कपड़े', mrpMode: 'optional'),
    ]
    ..myProducts = [
      GBProduct(
        id: 'p_veg',
        storeId: 's1',
        nameEn: 'Aloo',
        nameHi: 'आलू',
        category: 'Vegetables',
        unit: '1 kg',
        price: 28,
        vendorPrice: 28,
        approvalStatus: 'approved',
        imageUrl: '',
        inStock: true,
        stockQuantity: 10,
      ),
      GBProduct(
        id: 'p_fmcg',
        storeId: 's1',
        nameEn: 'Biscuit Tin',
        nameHi: 'बिस्किट टिन',
        category: 'Snacks',
        unit: '500 g',
        price: 250,
        vendorPrice: 250,
        mrp: 300,
        approvalStatus: 'pending_review',
        imageUrl: '',
        inStock: true,
        stockQuantity: 5,
      ),
      GBProduct(
        id: 'p_rej',
        storeId: 's1',
        nameEn: 'Rejected Cap',
        nameHi: 'अस्वीकृत टोपी',
        category: 'Fashion',
        unit: '1 pc',
        price: 150,
        vendorPrice: 150,
        approvalStatus: 'rejected',
        rejectionReason: 'Photo blurry',
        imageUrl: '',
        inStock: false,
        stockQuantity: 0,
      ),
    ];
  return state;
}

Widget _wrap(VendorAppState state, Widget home) {
  return VendorStateProvider(
    notifier: state,
    child: MaterialApp(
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
  );
}

void main() {
  test('GBProduct and GBCategory read backend display_price and mrp_mode with zero client markup math', () {
    final cat = GBCategory.fromJson({
      'id': 'Vegetables',
      'name_en': 'Vegetables',
      'name_hi': 'सब्ज़ियाँ',
      'mrp_mode': 'hidden',
    });
    expect(cat.mrpMode, 'hidden');

    final prod = GBProduct.fromJson({
      'id': 'p1',
      'store_id': 's1',
      'name_en': 'Aloo',
      'name_hi': 'आलू',
      'category': 'Vegetables',
      'unit': '1 kg',
      'price': 31,
      'display_price': 31,
      'vendor_price': 28,
      'platform_markup': 3,
    });
    expect(prod.price, 31.0);
    expect(prod.displayPrice, 31.0);
    expect(prod.vendorPrice, 28.0);
    expect(prod.platformMarkup, 3.0);
  });

  testWidgets('Vendor Inventory list shows only vendor_price, MRP & localized status chips (EN & HI) with rejection reason only on rejected',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final enState = _makeState(locale: 'en');
    await tester.pumpWidget(_wrap(enState, const VendorInventoryScreen()));
    await tester.pumpAndSettle();

    expect(find.textContaining('₹28'), findsOneWidget);
    expect(find.textContaining('₹250 • MRP ₹300'), findsOneWidget);
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('In Review'), findsOneWidget);
    expect(find.text('Needs Fix'), findsOneWidget);
    expect(find.text('Photo blurry'), findsOneWidget);
    expect(find.textContaining('₹31'), findsNothing);
    expect(find.textContaining('₹252'), findsNothing);
    expect(find.textContaining('Customer Sees'), findsNothing);
    expect(find.textContaining('Customer will see'), findsNothing);

    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'hi'});
    final hiState = _makeState(locale: 'hi');
    await tester.pumpWidget(_wrap(hiState, const VendorInventoryScreen()));
    await tester.pumpAndSettle();

    expect(find.textContaining('₹28'), findsOneWidget);
    expect(find.text('लाइव'), findsOneWidget);
    expect(find.text('समीक्षा में'), findsOneWidget);
    expect(find.text('सुधार आवश्यक'), findsOneWidget);
    expect(find.text('Live'), findsNothing);
    expect(find.text('In Review'), findsNothing);
    expect(find.text('Needs Fix'), findsNothing);
    expect(find.textContaining('ग्राहक मूल्य'), findsNothing);
    expect(find.textContaining('Customer'), findsNothing);
  });

  testWidgets('Add/Edit sheet enforces required, hidden, optional MRP modes with zero Customer sees or Yes/No toggle',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
    final state = _makeState(locale: 'en');

    // 1. hidden mode (Vegetables)
    await tester.pumpWidget(
      _wrap(
        state,
        Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showVendorAddProductSheet(
                ctx,
                state,
                editingProduct: state.myProducts[0],
              ),
              child: const Text('Open Veg'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Veg'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('vendor_price_field')), findsOneWidget);
    expect(find.byKey(const Key('vendor_mrp_field')), findsNothing);
    expect(find.textContaining('Your Price'), findsOneWidget);
    expect(find.textContaining('Customer Sees'), findsNothing);
    expect(find.textContaining('Customer will see'), findsNothing);
    expect(find.textContaining('You Receive'), findsNothing);
    expect(find.textContaining('Yes'), findsNothing);

    Navigator.of(tester.element(find.byKey(const Key('vendor_price_field')))).pop();
    await tester.pumpAndSettle();

    // 2. required mode (Snacks)
    await tester.pumpWidget(
      _wrap(
        state,
        Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showVendorAddProductSheet(
                ctx,
                state,
                editingProduct: state.myProducts[1],
              ),
              child: const Text('Open Snack'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Snack'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('vendor_mrp_field')), findsOneWidget);
    expect(find.byKey(const Key('vendor_price_field')), findsOneWidget);
    expect(find.textContaining('Printed MRP'), findsOneWidget);
    expect(find.textContaining('Customer Sees'), findsNothing);
    expect(find.byKey(const Key('pack_chip_1 pack')), findsOneWidget);

    Navigator.of(tester.element(find.byKey(const Key('vendor_price_field')))).pop();
    await tester.pumpAndSettle();

    // 3. optional mode (Fashion) in Hindi
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'hi'});
    final hiState = _makeState(locale: 'hi');
    final fashionItem = GBProduct(
      id: 'p_fash',
      storeId: 's1',
      nameEn: 'Shirt',
      nameHi: 'शर्ट',
      category: 'Fashion',
      unit: '1 pc',
      price: 370,
      vendorPrice: 350,
      displayPrice: 370,
      platformMarkup: 20,
      imageUrl: '',
      inStock: true,
      stockQuantity: 4,
    );
    await tester.pumpWidget(
      _wrap(
        hiState,
        Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showVendorAddProductSheet(
                ctx,
                hiState,
                editingProduct: fashionItem,
              ),
              child: const Text('Open Fashion'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Fashion'));
    await tester.pumpAndSettle();

    expect(find.text('MRP (वैकल्पिक)'), findsOneWidget);
    expect(find.textContaining('आपका बिक्री मूल्य'), findsOneWidget);
    expect(find.textContaining('ग्राहक मूल्य'), findsNothing);
    expect(find.textContaining('Optional'), findsNothing);
    expect(find.byKey(const Key('vendor_search_by_name_btn')), findsOneWidget);
    expect(find.text('नाम से खोजें'), findsOneWidget);
  });

  test('normalizeBarcode and formatPackSizeLabel work cleanly', () {
    expect(normalizeBarcode(' 890-1491 367219 '), '8901491367219');
    expect(formatPackSizeLabel('22g'), '1 pack (22 g)');
    expect(formatPackSizeLabel(''), '1 pack');
    expect(formatPackSizeLabel('1 kg'), '1 kg');
  });
}
