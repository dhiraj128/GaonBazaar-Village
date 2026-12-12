import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:customer/screens/checkout_screen.dart';
import 'package:customer/screens/orders_tab.dart';
import 'package:customer/screens/product_details_screen.dart';
import 'package:customer/state/app_state.dart';

Widget _wrapWithState(CustomerAppState state, Widget child) {
  return AppStateProvider(
    notifier: state,
    child: AnimatedBuilder(
      animation: state,
      builder: (_, __) => MaterialApp(
        locale: Locale(state.currentLocale),
        supportedLocales: const [Locale('en'), Locale('hi')],
        localizationsDelegates: const [
          GBLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: child,
      ),
    ),
  );
}

void main() {
  testWidgets(
      'OrdersTab 4 filters (All, Active, Delivered, Cancelled), thumbnails, live Buy Again, and zero delete',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(820, 1700);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    http.Response jsonUtf8(Object data) => http.Response.bytes(
          utf8.encode(jsonEncode(data)),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );

    final mockHttp = MockClient((request) async {
      if (request.url.path.contains('/stores/s1/products')) {
        return jsonUtf8([
          {
            'id': 'prd_atta',
            'store_id': 's1',
            'name_en': 'Chakki Atta',
            'name_hi': 'चक्की आटा',
            'category': 'Grocery',
            'unit': '5 kg',
            'price': 215.0,
            'customer_price': 215.0,
            'in_stock': true,
            'stock_quantity': 6,
          }
        ]);
      }
      if (request.url.path.contains('/orders')) {
        return jsonUtf8([
            {
              'id': 'ord_act_111',
              'customer_id': 'c1',
              'store_id': 's1',
              'store_name': 'Kisan Kirana',
              'delivery_address': 'Minapur',
              'status': 'OUT_FOR_DELIVERY',
              'subtotal': 210,
              'delivery_fee': 15,
              'platform_fee': 3,
              'total_amount': 228,
              'payment_method': 'COD',
              'payment_status': 'PENDING',
              'delivery_otp': '1234',
              'placed_at': DateTime.now().toIso8601String(),
              'cancel_until': DateTime.now().add(const Duration(seconds: 90)).toIso8601String(),
              'can_cancel': true,
              'cancel_seconds_remaining': 90,
              'items': [
                {
                  'id': 'oi1',
                  'product_id': 'prd_atta',
                  'name_en': 'Chakki Atta',
                  'name_hi': 'चक्की आटा',
                  'unit': '5 kg',
                  'unit_price': 210,
                  'quantity': 1,
                  'total_price': 210,
                }
              ],
            },
            {
              'id': 'ord_del_222',
              'customer_id': 'c1',
              'store_id': 's1',
              'store_name': 'Kisan Kirana',
              'delivery_address': 'Minapur',
              'status': 'DELIVERED',
              'subtotal': 210,
              'delivery_fee': 15,
              'platform_fee': 3,
              'total_amount': 228,
              'payment_method': 'ONLINE',
              'payment_status': 'PAID',
              'delivery_otp': '5678',
              'placed_at': DateTime.now().subtract(const Duration(hours: 3)).toIso8601String(),
              'delivered_at': DateTime.now().subtract(const Duration(hours: 2)).toIso8601String(),
              'cancel_until': DateTime.now().subtract(const Duration(hours: 3)).toIso8601String(),
              'can_cancel': false,
              'cancel_seconds_remaining': 0,
              'items': [
                {
                  'id': 'oi1',
                  'product_id': 'prd_atta',
                  'name_en': 'Chakki Atta',
                  'name_hi': 'चक्की आटा',
                  'unit': '5 kg',
                  'unit_price': 210,
                  'quantity': 1,
                  'total_price': 210,
                }
              ],
            },
            {
              'id': 'ord_can_333',
              'customer_id': 'c1',
              'store_id': 's1',
              'store_name': 'Kisan Kirana',
              'delivery_address': 'Minapur',
              'status': 'CANCELLED',
              'subtotal': 100,
              'delivery_fee': 15,
              'platform_fee': 3,
              'total_amount': 118,
              'payment_method': 'ONLINE',
              'payment_status': 'REFUNDED',
              'delivery_otp': '9999',
              'refund_method': 'ORIGINAL_PAYMENT_SOURCE',
              'refund_timeline': '5-7 business days',
              'placed_at': DateTime.now().subtract(const Duration(days: 1)).toIso8601String(),
              'cancel_until': DateTime.now().subtract(const Duration(days: 1)).toIso8601String(),
              'can_cancel': false,
              'cancel_seconds_remaining': 0,
              'items': [
                {
                  'id': 'oi1',
                  'product_id': 'prd_atta',
                  'name_en': 'Chakki Atta',
                  'name_hi': 'चक्की आटा',
                  'unit': '5 kg',
                  'unit_price': 100,
                  'quantity': 1,
                  'total_price': 100,
                }
              ],
            }
          ]);
      }
      if (request.url.path.contains('pending-verification')) {
        return jsonUtf8([]);
      }
      return jsonUtf8({});
    });

    final apiClient = GBApiClient(httpClient: mockHttp);
    final state = CustomerAppState(apiClient: apiClient, skipHostProbe: true)
      ..currentLocale = 'en'
      ..authToken = 'tok-orders';

    final activeOrder = GBOrder(
      id: 'ord_act_111',
      customerId: 'c1',
      storeId: 's1',
      storeName: 'Kisan Kirana',
      deliveryAddress: 'Minapur',
      status: 'OUT_FOR_DELIVERY',
      subtotal: 210,
      deliveryFee: 15,
      platformFee: 3,
      totalAmount: 228,
      paymentMethod: 'COD',
      paymentStatus: 'PENDING',
      deliveryOtp: '1234',
      placedAt: DateTime.now(),
      cancelUntil: DateTime.now().add(const Duration(seconds: 90)),
      canCancel: true,
      cancelSecondsRemaining: 90,
      items: [
        GBOrderItem(
          id: 'oi1',
          productId: 'prd_atta',
          nameEn: 'Chakki Atta',
          nameHi: 'चक्की आटा',
          unit: '5 kg',
          unitPrice: 210,
          quantity: 1,
          totalPrice: 210,
        ),
      ],
      timeline: const [],
    );

    final deliveredOrder = GBOrder(
      id: 'ord_del_222',
      customerId: 'c1',
      storeId: 's1',
      storeName: 'Kisan Kirana',
      deliveryAddress: 'Minapur',
      status: 'DELIVERED',
      subtotal: 210,
      deliveryFee: 15,
      platformFee: 3,
      totalAmount: 228,
      paymentMethod: 'ONLINE',
      paymentStatus: 'PAID',
      deliveryOtp: '5678',
      placedAt: DateTime.now().subtract(const Duration(hours: 3)),
      deliveredAt: DateTime.now().subtract(const Duration(hours: 2)),
      cancelUntil: DateTime.now().subtract(const Duration(hours: 3)),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: activeOrder.items,
      timeline: const [],
    );

    final cancelledOrder = GBOrder(
      id: 'ord_can_333',
      customerId: 'c1',
      storeId: 's1',
      storeName: 'Kisan Kirana',
      deliveryAddress: 'Minapur',
      status: 'CANCELLED',
      subtotal: 100,
      deliveryFee: 15,
      platformFee: 3,
      totalAmount: 118,
      paymentMethod: 'ONLINE',
      paymentStatus: 'REFUNDED',
      deliveryOtp: '9999',
      refundMethod: 'ORIGINAL_PAYMENT_SOURCE',
      refundTimeline: '5-7 business days',
      placedAt: DateTime.now().subtract(const Duration(days: 1)),
      cancelUntil: DateTime.now().subtract(const Duration(days: 1)),
      canCancel: false,
      cancelSecondsRemaining: 0,
      items: activeOrder.items,
      timeline: const [],
    );

    state.upsertOrder(activeOrder);
    state.upsertOrder(deliveredOrder);
    state.upsertOrder(cancelledOrder);

    await tester.pumpWidget(_wrapWithState(state, OrdersTab(onTabChange: (_) {})));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('orders_filter_all')), findsOneWidget);
    expect(find.byKey(const Key('orders_filter_active')), findsOneWidget);
    expect(find.byKey(const Key('orders_filter_delivered')), findsOneWidget);
    expect(find.byKey(const Key('orders_filter_cancelled')), findsOneWidget);
    expect(find.text('All (3)'), findsOneWidget);
    expect(find.text('Active (1)'), findsOneWidget);
    expect(find.text('Delivered (1)'), findsOneWidget);
    expect(find.text('Cancelled (1)'), findsOneWidget);
    expect(find.text('Delete Order'), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);

    await tester.tap(find.byKey(const Key('orders_filter_delivered')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('order_card_ord_del_222')), findsOneWidget);
    expect(find.byKey(const Key('order_card_ord_act_111')), findsNothing);
    expect(find.text('Buy Again'), findsOneWidget);
    expect(find.text('View Details'), findsOneWidget);
    expect(find.text('View Receipt'), findsNothing);

    // Tapping Buy Again checks live price (₹215 from mock store) and adds to cart
    await tester.tap(find.text('Buy Again'));
    await tester.pumpAndSettle();
    expect(state.cartItems.length, 1);
    expect(state.cartItems.first.product.price, 215.0);
  });

  testWidgets(
      'ProductDetailsScreen renders Similar Products & You May Also Like horizontally below Details, plus bottom Add to Cart & Buy Now',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 1700);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = CustomerAppState(skipHostProbe: true)..currentLocale = 'en';
    final store = GBStore.fromJson({
      'id': 's1',
      'shop_name': 'Kisan Store',
      'latitude': 26.223,
      'longitude': 85.352,
      'village': 'Minapur',
      'category': 'Fashion',
    });
    final teaMain = GBProduct(
      id: 'p_tea_1',
      storeId: 's1',
      nameEn: 'Assam Gold Tea',
      nameHi: 'असम चाय',
      category: 'Grocery',
      subcategory: 'Tea & Coffee',
      unit: '250 g',
      price: 120,
      imageUrl: '',
      inStock: true,
      stockQuantity: 5,
    );
    final teaSim = GBProduct(
      id: 'p_tea_2',
      storeId: 's1',
      nameEn: 'Tata Agni Tea',
      nameHi: 'टाटा चाय',
      category: 'Grocery',
      subcategory: 'Tea & Coffee',
      unit: '250 g',
      price: 110,
      imageUrl: '',
      inStock: true,
      stockQuantity: 4,
    );
    final biscuitComp = GBProduct(
      id: 'p_biscuit_1',
      storeId: 's1',
      nameEn: 'Parle-G Biscuits',
      nameHi: 'पार्ले-जी बिस्कुट',
      category: 'Snacks',
      subcategory: 'Biscuits',
      unit: '200 g',
      price: 20,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );
    state.cacheBrowseCatalog([store], {'s1': [teaMain, teaSim, biscuitComp]});

    await tester.pumpWidget(
      _wrapWithState(
        state,
        ProductDetailsScreen(
          product: teaMain,
          storeName: 'Kisan Store',
          storeLatitude: 26.223,
          storeLongitude: 85.352,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pdp_main_add_to_cart_card')), findsOneWidget);
    expect(find.byKey(const Key('btn_pdp_add_to_cart')), findsOneWidget);
    expect(find.text('Add to Cart'), findsOneWidget);
    expect(find.byKey(const Key('btn_pdp_buy_now')), findsOneWidget);
    expect(find.text('Buy Now'), findsOneWidget);

    await tester.dragUntilVisible(
      find.byKey(const Key('section_you_may_also_like')),
      find.byType(ListView).first,
      const Offset(0, -250),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('section_similar_products')), findsOneWidget);
    expect(find.byKey(const Key('section_you_may_also_like')), findsOneWidget);
    expect(find.text('Similar Products'), findsOneWidget);
    expect(find.text('You May Also Like'), findsOneWidget);
    expect(find.text('Tata Agni Tea'), findsOneWidget);
    expect(find.text('Parle-G Biscuits'), findsOneWidget);
  });

  testWidgets(
      'CheckoutScreen Card inputs + Pay Securely, NetBanking Search->Popular->All->Continue, and EMI min-amount gate',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1000, 2100);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const upiChannel = MethodChannel('com.gaonbazaar.customer/upi_apps');
    const rzpCustomChannel = MethodChannel('razorpay_flutter_customui');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(upiChannel, (_) async => <dynamic>[]);
    messenger.setMockMethodCallHandler(rzpCustomChannel, (_) async => <String, String>{});

    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/payments/capabilities')) {
        return http.Response(
          jsonEncode({
            'online_enabled': true,
            'cod_enabled': true,
            'cards_enabled': true,
            'credit_card_enabled': true,
            'debit_card_enabled': true,
            'netbanking_enabled': true,
            'emi_enabled': true,
            'credit_card_emi_enabled': true,
            'emi_min_amount_inr': 3000,
            'saved_cards_enabled': false,
            'saved_cards_status': 'PENDING_PROVIDER_ACTIVATION',
            'netbanking_banks': [
              {'code': 'SBIN', 'name': 'State Bank of India (SBI)'},
              {'code': 'HDFC', 'name': 'HDFC Bank'},
              {'code': 'ICIC', 'name': 'ICICI Bank'},
              {'code': 'CNRB', 'name': 'Canara Bank'},
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({}), 200);
    });

    final state = CustomerAppState(apiClient: GBApiClient(httpClient: mockHttp), skipHostProbe: true)
      ..currentLocale = 'en'
      ..authToken = 'tok-pay'
      ..currentUser = GBUser(id: 'u1', phone: '9911111111', role: 'customer')
      ..selectedAddress = GBAddress.fromJson({
        'id': 'a1',
        'latitude': 26.223,
        'longitude': 85.352,
        'village': 'Minapur',
      });

    state.addToCart(
      GBProduct(
        id: 'p_rice',
        storeId: 's1',
        nameEn: 'Sonam Rice',
        nameHi: 'सोनम चावल',
        category: 'Grocery',
        unit: '1 kg',
        price: 80,
        imageUrl: '',
        inStock: true,
        stockQuantity: 10,
      ),
      'Kisan Store',
      storeLatitude: 26.223,
      storeLongitude: 85.352,
    );

    await tester.pumpWidget(_wrapWithState(state, const CheckoutScreen()));
    await tester.pumpAndSettle();

    // Under ₹3000 without cardless EMI -> EMI section stays cleanly hidden
    expect(find.byKey(const Key('accordion_emi')), findsNothing);

    // Expand Credit / Debit Card -> verify transient Card fields + Pay Securely and NO pending tokenization banner
    await tester.tap(find.byKey(const Key('accordion_card')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('input_checkout_card_number')), findsOneWidget);
    expect(find.byKey(const Key('input_checkout_card_expiry')), findsOneWidget);
    expect(find.byKey(const Key('input_checkout_card_cvv')), findsOneWidget);
    expect(find.byKey(const Key('input_checkout_card_name')), findsOneWidget);
    expect(find.byKey(const Key('btn_checkout_card_pay')), findsOneWidget);
    expect(find.text('Pay Securely'), findsOneWidget);
    expect(find.textContaining('PENDING_PROVIDER_ACTIVATION'), findsNothing);

    // Expand Net Banking -> verify Search Bank at top above Popular Banks above All Banks + Continue
    await tester.tap(find.byKey(const Key('accordion_netbanking')));
    await tester.pumpAndSettle();
    final searchY = tester.getTopLeft(find.byKey(const Key('input_checkout_search_bank'))).dy;
    final popularY = tester.getTopLeft(find.text('Popular Banks')).dy;
    final allBanksY = tester.getTopLeft(find.textContaining('All Banks')).dy;
    expect(searchY, lessThan(popularY));
    expect(popularY, lessThan(allBanksY));
    expect(find.byKey(const Key('btn_checkout_netbanking_pay')), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });
}
