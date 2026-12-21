import 'package:customer/screens/home_tab.dart';
import 'package:customer/screens/product_details_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapCustomer(CustomerAppState state, Widget child, {String locale = 'en'}) {
  return AppStateProvider(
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
  testWidgets('GBProductImage renders neutral placeholder on missing URL without error', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GBProductImage(
            imageUrl: '',
            width: 110,
            height: 110,
            showMissingLabel: true,
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    expect(find.text('No Image'), findsOneWidget);
  });

  testWidgets('HomeTab displays complete data-driven A-to-Z categories strip without overflow', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.categories = [
      const GBCategory(id: 'Vegetables', nameEn: 'Fresh Vegetables', nameHi: 'ताज़ी सब्ज़ी', iconKey: 'eco', sortOrder: 10),
      const GBCategory(id: 'Fruits', nameEn: 'Fresh Fruits', nameHi: 'ताज़े फल', iconKey: 'apple', sortOrder: 20),
      const GBCategory(id: 'Grocery', nameEn: 'Grocery & Ration', nameHi: 'किराना व राशन', iconKey: 'shopping_basket', sortOrder: 30),
      const GBCategory(id: 'Dairy', nameEn: 'Dairy & Milk', nameHi: 'दूध व डेयरी', iconKey: 'water_drop', sortOrder: 40),
      const GBCategory(id: 'Snacks', nameEn: 'Food & Snacks', nameHi: 'नाश्ता व स्नैक्स', iconKey: 'cookie', sortOrder: 50),
      const GBCategory(id: 'Pooja', nameEn: 'Puja & Religious Items', nameHi: 'पूजा सामग्री', iconKey: 'wb_sunny', sortOrder: 60),
      const GBCategory(id: 'Electrical', nameEn: 'Electronics & Electrical', nameHi: 'इलेक्ट्रॉनिक्स व बिजली', iconKey: 'lightbulb', sortOrder: 70),
      const GBCategory(id: 'MobileAccessories', nameEn: 'Mobile Accessories', nameHi: 'मोबाइल एक्सेसरीज़', iconKey: 'cable', sortOrder: 80),
    ];

    await tester.pumpWidget(_wrapCustomer(state, HomeTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('All'), findsOneWidget);
    expect(find.text('Fruits & Vegetables'), findsOneWidget);
    expect(find.text('Grocery & Essentials'), findsOneWidget);
    final categoryScrollable = find.descendant(
      of: find.byKey(const ValueKey('home_category_strip')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Electronics & Electricals'),
      180,
      scrollable: categoryScrollable,
    );
    await tester.ensureVisible(find.text('Electronics & Electricals'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Electronics & Electricals'), findsOneWidget);
    expect(find.text('Fresh Vegetables'), findsNothing);
    expect(find.text('Grocery & Ration'), findsNothing);
    await tester.tap(find.text('Electronics & Electricals'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Electronics & Electrical'), findsWidgets);
    expect(find.text('Mobile Accessories'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('Puja & Religious Items'),
      180,
      scrollable: categoryScrollable,
    );
    expect(find.text('Puja & Religious Items'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProductDetailsScreen enforces stock cap and adds multi-store items without replace prompt', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    final prodA = GBProduct(
      id: 'p_a',
      storeId: 'store_a',
      nameEn: 'Colgate Strong Teeth 100g',
      nameHi: 'कोलगेट टूथपेस्ट 100 ग्राम',
      category: 'PersonalCare',
      brand: 'Colgate',
      variant: '100 g',
      unit: '100 g',
      price: 58,
      mrp: 62,
      imageUrl: '',
      inStock: true,
      stockQuantity: 1,
    );
    final prodB = GBProduct(
      id: 'p_b',
      storeId: 'store_b',
      nameEn: 'Philips 9W LED Bulb',
      nameHi: 'फिलिप्स 9W एलईडी बल्ब',
      category: 'Electrical',
      brand: 'Philips',
      variant: '9W',
      unit: '1 piece',
      price: 99,
      mrp: 120,
      imageUrl: '',
      inStock: true,
      stockQuantity: 5,
    );

    state.addToCart(prodA, 'Kirana Store A');
    expect(state.cartCount, 1);

    await tester.pumpWidget(
      _wrapCustomer(
        state,
        ProductDetailsScreen(product: prodB, storeName: 'Electrical Store B'),
      ),
    );
    // Philips appears in both the header brand badge and the auto-formatted Product Details table
    expect(find.text('Philips'), findsNWidgets(2));
    expect(find.text('9W'), findsOneWidget);

    await tester.tap(find.text('Add to Cart'));
    await tester.pumpAndSettle();

    expect(find.text('Replace Cart Items?'), findsNothing);
    expect(find.text('Keep Existing'), findsNothing);
    expect(state.cartStoreIds, ['store_a', 'store_b']);
    expect(state.getItemQuantity('p_b'), 1);
    expect(state.getItemQuantity('p_a'), 1);
    expect(state.cartCount, 2);
  });
}
