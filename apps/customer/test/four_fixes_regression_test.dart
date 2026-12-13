import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:customer/screens/ai_assistant_tab.dart';
import 'package:customer/screens/cart_tab.dart';
import 'package:customer/screens/home_tab.dart';
import 'package:customer/screens/store_details_screen.dart';
import 'package:customer/services/verified_product_images.dart';
import 'package:customer/state/app_state.dart';

Widget _wrapCustomer(CustomerAppState state, Widget child) {
  return AppStateProvider(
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

GBApiClient _buildInstantMockClient() {
  return GBApiClient(
    httpClient: MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/ai/conversation')) {
        return http.Response(
          jsonEncode({
            'action': 'conversation',
            'reply': 'Hello! How can I help you today?',
            'catalog_query': '',
            'detected_language': 'en',
          }),
          200,
        );
      }
      if (path.endsWith('/stores/nearby')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'str_01',
              'owner_id': 'own_01',
              'owner_name': 'Ramesh',
              'shop_name': 'Sharda Kirana',
              'category': 'Grocery',
              'village': 'Minapur',
              'latitude': 26.1215,
              'longitude': 85.3652,
              'is_approved': true,
              'is_online': true,
            }
          ]),
          200,
        );
      }
      if (path.endsWith('/products')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'p_milk',
              'store_id': 'str_01',
              'name_en': 'Cow Milk',
              'name_hi': 'गाय का दूध',
              'category': 'Dairy',
              'unit': '1 L',
              'price': 56,
              'mrp': 60,
              'image_url': '',
              'in_stock': true,
              'stock_quantity': 12,
            }
          ]),
          200,
        );
      }
      if (path.endsWith('/categories')) {
        return http.Response(jsonEncode([]), 200);
      }
      if (path.endsWith('/cart/sync')) {
        return http.Response(jsonEncode({'is_serviceable': true, 'distance_km': 0.5}), 200);
      }
      return http.Response(jsonEncode({}), 200);
    }),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Cow Milk and Buffalo Milk resolve to distinct local studio assets', () {
    final cow = GBProduct(
      id: 'p_cow',
      storeId: 's_dairy',
      nameEn: 'Cow Milk',
      nameHi: 'गाय का दूध',
      category: 'Dairy',
      unit: '1 L',
      price: 56,
      mrp: 60,
      imageUrl: 'https://www.apnagaonbazaar.in/images/products/cow_milk.jpg',
      inStock: true,
      stockQuantity: 10,
    );
    final buffalo = GBProduct(
      id: 'p_buff',
      storeId: 's_dairy',
      nameEn: 'Buffalo Milk',
      nameHi: 'भैंस का दूध',
      category: 'Dairy',
      unit: '1 L',
      price: 68,
      mrp: 72,
      imageUrl: 'https://www.apnagaonbazaar.in/images/products/buffalo_milk.jpg',
      inStock: true,
      stockQuantity: 10,
    );

    final cowAsset = VerifiedProductImages.resolveImageUrl(cow);
    final buffaloAsset = VerifiedProductImages.resolveImageUrl(buffalo);

    expect(cowAsset, 'assets/images/products/cow_milk.jpg');
    expect(buffaloAsset, 'assets/images/products/buffalo_milk.jpg');
    expect(cowAsset, isNot(equals(buffaloAsset)));
  });

  testWidgets('HomeTab renders cached catalog immediately without blocking spinner', (tester) async {
    final state = CustomerAppState(apiClient: _buildInstantMockClient());
    state.currentLocale = 'en';
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'usr_1',
      recipientName: 'Tester',
      phone: '9800000001',
      title: 'Home',
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
      state: 'Bihar',
      pinCode: '843128',
      latitude: 26.1209,
      longitude: 85.3647,
    );
    final store = GBStore(
      id: 'str_01',
      ownerId: 'own_01',
      ownerName: 'Ramesh',
      shopName: 'Sharda Kirana',
      category: 'Grocery',
      village: 'Minapur',
      latitude: 26.1215,
      longitude: 85.3652,
      isApproved: true,
      isOnline: true,
    );
    final milk = GBProduct(
      id: 'p_milk',
      storeId: 'str_01',
      nameEn: 'Cow Milk',
      nameHi: 'गाय का दूध',
      category: 'Dairy',
      unit: '1 L',
      price: 56,
      mrp: 60,
      imageUrl: '',
      inStock: true,
      stockQuantity: 12,
    );
    state.cacheBrowseCatalog([store], {'str_01': [milk]});

    await tester.pumpWidget(_wrapCustomer(state, HomeTab(onTabChange: (_) {})));
    await tester.pump();
    expect(find.byType(HomeTab), findsOneWidget);
    expect(find.byType(GBLoadingState), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('StoreDetailsScreen renders cached products immediately without blocking spinner', (tester) async {
    final state = CustomerAppState(apiClient: _buildInstantMockClient());
    state.currentLocale = 'en';
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'usr_1',
      recipientName: 'Tester',
      phone: '9800000001',
      title: 'Home',
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
      state: 'Bihar',
      pinCode: '843128',
      latitude: 26.1209,
      longitude: 85.3647,
    );
    final store = GBStore(
      id: 'str_01',
      ownerId: 'own_01',
      ownerName: 'Ramesh',
      shopName: 'Sharda Kirana',
      category: 'Grocery',
      village: 'Minapur',
      latitude: 26.1215,
      longitude: 85.3652,
      isApproved: true,
      isOnline: true,
    );
    final milk = GBProduct(
      id: 'p_milk',
      storeId: 'str_01',
      nameEn: 'Cow Milk',
      nameHi: 'गाय का दूध',
      category: 'Dairy',
      unit: '1 L',
      price: 56,
      mrp: 60,
      imageUrl: '',
      inStock: true,
      stockQuantity: 12,
    );
    state.cacheBrowseCatalog([store], {'str_01': [milk]});

    await tester.pumpWidget(_wrapCustomer(state, StoreDetailsScreen(store: store)));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Cow Milk'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('Multi-store CartTab groups stores separately and checks out one store cleanly', (tester) async {
    final state = CustomerAppState(apiClient: _buildInstantMockClient());
    state.selectedAddress = GBAddress(
      id: 'addr_1',
      userId: 'usr_1',
      recipientName: 'Tester',
      phone: '9800000001',
      title: 'Home',
      village: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
      state: 'Bihar',
      pinCode: '843128',
      latitude: 26.1209,
      longitude: 85.3647,
    );
    final prodA = GBProduct(
      id: 'p_a',
      storeId: 'store_a',
      nameEn: 'Cow Milk',
      nameHi: 'गाय का दूध',
      category: 'Dairy',
      unit: '1 L',
      price: 56,
      mrp: 60,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );
    final prodB = GBProduct(
      id: 'p_b',
      storeId: 'store_b',
      nameEn: 'Potato',
      nameHi: 'आलू',
      category: 'Vegetables',
      unit: '1 kg',
      price: 25,
      mrp: 30,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );

    state.addToCart(prodA, 'Dairy Store', storeLatitude: 26.1210, storeLongitude: 85.3648);
    state.addToCart(prodB, 'Sabzi Store', storeLatitude: 26.1220, storeLongitude: 85.3660);

    await tester.pumpWidget(_wrapCustomer(state, CartTab(onTabChange: (_) {})));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cart_store_group_store_a')), findsOneWidget);
    expect(find.byKey(const Key('cart_store_group_store_b')), findsOneWidget);
    expect(find.byKey(const Key('btn_checkout_store_store_a')), findsOneWidget);
    expect(find.byKey(const Key('btn_checkout_store_store_b')), findsOneWidget);

    state.clearStoreCart('store_a');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cart_store_group_store_a')), findsNothing);
    expect(state.getItemQuantity('p_b'), 1);
  });

  testWidgets('Bolo screen displays welcome card and ignores silence turns without stopping continuous loop', (tester) async {
    int listenCount = 0;
    Completer<Map<String, dynamic>?>? activeListen;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugin.csdcorp.com/speech_to_text'),
      (call) async => true,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.gaonbazaar.customer/tts'),
      (MethodCall call) async {
        if (call.method == 'speak') return true;
        if (call.method == 'assistantCancel') {
          if (activeListen != null && !activeListen!.isCompleted) {
            activeListen!.complete(null);
          }
          return null;
        }
        if (call.method == 'assistantListen') {
          listenCount += 1;
          if (listenCount == 1) return <String, dynamic>{'text': 'umm'};
          if (listenCount == 2) return null;
          final c = Completer<Map<String, dynamic>?>();
          activeListen = c;
          return c.future;
        }
        return null;
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugin.csdcorp.com/speech_to_text'),
        null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.gaonbazaar.customer/tts'),
        null,
      );
    });

    final state = CustomerAppState(apiClient: _buildInstantMockClient());
    await tester.pumpWidget(_wrapCustomer(state, AiAssistantTab(onTabChange: (_) {})));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('bolo_welcome_card')), findsOneWidget);
    await tester.tap(find.byKey(const Key('btn_assistant_mic')));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byKey(const Key('assistant_end')), findsOneWidget);
    expect(listenCount, greaterThanOrEqualTo(3));

    await tester.tap(find.byKey(const Key('assistant_end')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant_end')), findsNothing);
  });
}
