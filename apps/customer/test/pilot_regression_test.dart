import 'package:customer/screens/order_tracking_screen.dart';
import 'package:customer/screens/phone_auth_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(CustomerAppState state, Widget child, {String locale = 'en'}) {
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
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'gb_locale': 'en'});
  });

  test('GBStore parses dynamic deliveryRadiusKm without Minapur/Bihar defaults', () {
    final store = GBStore.fromJson({
      'id': 'st_pune',
      'owner_id': 'u_pune',
      'shop_name': 'Sahyadri Mart',
      'owner_name': 'Suresh',
      'category': 'Grocery',
      'latitude': 18.5204,
      'longitude': 73.8567,
      'village': 'Shivajinagar',
      'delivery_radius_km': 12.5,
    });
    expect(store.deliveryRadiusKm, 12.5);
    expect(store.block, isEmpty);
    expect(store.district, isEmpty);
    expect(store.state, isEmpty);

    final defaultRadiusStore = GBStore.fromJson({
      'id': 'st_def',
      'owner_id': 'u_def',
      'shop_name': 'Default Kirana',
      'owner_name': 'Amit',
      'category': 'Grocery',
      'latitude': 25.5941,
      'longitude': 85.1376,
      'village': 'Kankarbagh',
    });
    expect(defaultRadiusStore.deliveryRadiusKm, 8.0);
  });

  test('CustomerAppState enforces store-level dynamic radius and exact variant+addon cart keys', () {
    final state = CustomerAppState();
    state.setAddress(
      GBAddress(
        id: 'addr_mid',
        userId: 'usr_1',
        recipientName: 'Buyer',
        phone: '9876543210',
        latitude: 28.7021, // ~9.81 km north of CP New Delhi (28.6139, 77.2090)
        longitude: 77.2090,
        village: 'Civil Lines',
        block: 'North Delhi',
        district: 'New Delhi',
        state: 'Delhi',
      ),
    );

    final storeDefault8 = GBStore(
      id: 'st_delhi',
      ownerId: 'vend_1',
      shopName: 'CP Kirana',
      ownerName: 'Raj',
      category: 'Grocery',
      latitude: 28.6139,
      longitude: 77.2090,
      village: 'CP',
      deliveryRadiusKm: 8.0,
    );
    state.cacheStores([storeDefault8]);

    final drink = GBProduct(
      id: 'prod_drink',
      storeId: 'st_delhi',
      nameEn: 'Masala Chai',
      nameHi: 'मसाला चाय',
      category: 'Food',
      unit: '1 cup',
      price: 20.0,
      imageUrl: '/product-images/cat_tea.jpg',
      stockQuantity: 20,
      variants: [
        const GBProductVariant(id: 'v_small', label: 'Small', vendorPrice: 18, customerPrice: 20, stockQuantity: 10),
        const GBProductVariant(id: 'v_large', label: 'Large', vendorPrice: 28, customerPrice: 30, stockQuantity: 10),
      ],
    );

    expect(
      state.addToCart(
        drink,
        'CP Kirana',
        storeLatitude: 28.6139,
        storeLongitude: 77.2090,
        variant: drink.variants.first,
        addons: const [
          {'name': 'Extra Ginger', 'price': 5.0},
        ],
      ),
      isTrue,
    );
    expect(state.getConfiguredCartQuantity('prod_drink', 'v_small', const [{'name': 'Extra Ginger', 'price': 5.0}]), 1);
    expect(state.getConfiguredCartQuantity('prod_drink', 'v_small', const []), 0);
    expect(state.getConfiguredCartQuantity('prod_drink', 'v_large', const [{'name': 'Extra Ginger', 'price': 5.0}]), 0);

    // At 9.81 km with 8.0 km store radius -> blocked; expanding store radius to 12.0 km -> allowed!
    expect(state.activeCartDeliveryRadiusKm, 8.0);
    expect(state.canCheckoutWithCalculatedFee, isFalse);

    state.cacheStores([
      GBStore(
        id: 'st_delhi',
        ownerId: 'vend_1',
        shopName: 'CP Kirana',
        ownerName: 'Raj',
        category: 'Grocery',
        latitude: 28.6139,
        longitude: 77.2090,
        village: 'CP',
        deliveryRadiusKm: 12.0,
      ),
    ]);
    expect(state.activeCartDeliveryRadiusKm, 12.0);
    expect(state.canCheckoutWithCalculatedFee, isTrue);
  });

  testWidgets('PhoneAuthScreen hides AppBar back arrow when launched at root route', (tester) async {
    final state = CustomerAppState();
    await tester.pumpWidget(_wrap(state, const PhoneAuthScreen()));
    await tester.pump();
    expect(find.byIcon(Icons.arrow_back), findsNothing);
  });

  testWidgets('OrderTrackingScreen queries hasManifestApiKey via maps_config channel', (tester) async {
    final calls = <String>[];
    const channel = MethodChannel('com.gaonbazaar.customer/maps_config');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall call) async {
        calls.add(call.method);
        return true;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    final state = CustomerAppState();
    final now = DateTime.now();
    final order = GBOrder(
      id: 'ord_track_1',
      customerId: 'cust_1',
      storeId: 'st_1',
      storeName: 'Pilot Store',
      deliveryAddress: 'Mumbai, Maharashtra',
      status: 'DELIVERED',
      subtotal: 100.0,
      deliveryFee: 20.0,
      platformFee: 3.0,
      totalAmount: 123.0,
      paymentMethod: 'COD',
      paymentStatus: 'PAID',
      deliveryOtp: '1234',
      placedAt: now,
      cancelUntil: now,
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: const [],
      timeline: const [],
    );

    await tester.pumpWidget(_wrap(state, OrderTrackingScreen(order: order)));
    await tester.pump();

    expect(calls, contains('hasManifestApiKey'));
    expect(calls, isNot(contains('hasGoogleMapsApiKey')));
  });
}
