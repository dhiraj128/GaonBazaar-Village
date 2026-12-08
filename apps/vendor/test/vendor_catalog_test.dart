import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/vendor_inventory_screen.dart';
import 'package:vendor/state/vendor_state.dart';

Widget _wrapVendor(VendorAppState state, Widget child, {String locale = 'en'}) {
  return VendorStateProvider(
    notifier: state,
    child: MaterialApp(
      locale: Locale(locale),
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

void main() {
  testWidgets('VendorInventoryScreen displays approval and missing photo badges and opens unified Add Product sheet',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = VendorAppState();
    state.myProducts = [
      GBProduct(
        id: 'sp_colgate',
        storeId: 'str_test',
        globalProductId: 'cat_colgate',
        nameEn: 'Colgate Strong Teeth 100g',
        nameHi: 'कोलगेट 100g',
        category: 'PersonalCare',
        brand: 'Colgate',
        unit: '100 g',
        price: 58,
        mrp: 60,
        imageUrl: '',
        inStock: true,
        stockQuantity: 15,
        approvalStatus: 'APPROVED',
        imageStatus: 'VERIFIED',
        isMasterLinked: true,
      ),
      GBProduct(
        id: 'sp_custom_pending',
        storeId: 'str_test',
        nameEn: 'Desi Mustard Pickle Jar',
        nameHi: 'देशी आम का अचार',
        category: 'Grocery',
        unit: '500 g',
        price: 120,
        imageUrl: '',
        inStock: true,
        stockQuantity: 8,
        approvalStatus: 'PENDING_APPROVAL',
        imageStatus: 'MISSING_IMAGE',
        isMasterLinked: false,
      ),
    ];

    await tester.pumpWidget(_wrapVendor(state, const VendorInventoryScreen()));
    await tester.pump();

    expect(find.text('Colgate Strong Teeth 100g'), findsOneWidget);
    expect(find.text('Desi Mustard Pickle Jar'), findsOneWidget);
    expect(find.text('Pending Approval'), findsOneWidget);
    expect(find.text('No Photo'), findsOneWidget);
    expect(find.byType(GBProductImage), findsNWidgets(2));

    // Open unified Add Product sheet
    await tester.tap(find.text('Add Product'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Add Product to Store'), findsOneWidget);
    expect(find.text('Search Catalog'), findsOneWidget);
    expect(find.text('Scan Barcode'), findsOneWidget);
    expect(find.text('Voice Search'), findsOneWidget);
    expect(find.text('Add Manually'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
