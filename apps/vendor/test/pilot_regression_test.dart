import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:localization/localization.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/screens/vendor_dashboard_screen.dart';
import 'package:vendor/screens/vendor_pending_approval_screen.dart';
import 'package:vendor/state/vendor_state.dart';

Widget _wrapVendor(VendorAppState state, Widget child) {
  return VendorStateProvider(
    notifier: state,
    child: MaterialApp(
      locale: const Locale('en'),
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
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'gb_vendor_locale': 'en'});
  });

  testWidgets('VendorPendingApprovalScreen preserves Check Approval Status & pan-India details without logout', (tester) async {
    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async => http.Response(jsonEncode({}), 200)),
    );

    final state = VendorAppState(apiClient: client, skipHostProbe: true)
      ..currentLocale = 'en'
      ..authToken = 'tok_pending_v'
      ..currentUser = GBUser(
        id: 'u_pend_v',
        phone: '9876543210',
        name: 'Pending Merchant',
        role: 'vendor',
        preferredLanguage: 'en',
        isActive: true,
        aadhaarVerified: true,
      )
      ..myStore = GBStore(
        id: 'st_pend_v',
        ownerId: 'u_pend_v',
        shopName: 'Pune Pilot Mart',
        ownerName: 'Pending Merchant',
        category: 'Grocery',
        latitude: 18.5204,
        longitude: 73.8567,
        village: 'Shivajinagar',
        isApproved: false,
        onboardingSubmitted: true,
        deliveryRadiusKm: 10.0,
      );

    await tester.pumpWidget(_wrapVendor(state, const VendorPendingApprovalScreen()));
    await tester.pump();

    expect(find.text('Pune Pilot Mart'), findsOneWidget);
    expect(find.byIcon(Icons.logout_rounded), findsNothing);
    expect(find.byIcon(Icons.logout), findsNothing);
    expect(find.textContaining('Check Approval Status'), findsOneWidget);
  });

  testWidgets('VendorDashboardScreen includes READY_FOR_PICKUP orders in Ready sub-tab', (tester) async {
    final now = DateTime.now();
    final readyOrderJson = {
      'id': 'ord_ready_food_1',
      'customer_id': 'c1',
      'customer_name': 'Aarav',
      'store_id': 'st_v1',
      'store_name': 'Sahyadri Rasoi',
      'delivery_address': 'Deccan, Pune',
      'status': 'READY_FOR_PICKUP',
      'subtotal': 120.0,
      'delivery_fee': 20.0,
      'platform_fee': 3.0,
      'total_amount': 143.0,
      'payment_method': 'COD',
      'payment_status': 'PENDING',
      'delivery_otp': '4321',
      'placed_at': now.toIso8601String(),
      'cancel_until': now.toIso8601String(),
      'can_cancel': false,
      'cancel_seconds_remaining': 0,
      'items': [
        {
          'id': 'oi_1',
          'product_id': 'p1',
          'name_en': 'Veg Thali',
          'name_hi': 'वेज थाली',
          'unit': '1 plate',
          'unit_price': 120.0,
          'quantity': 1,
          'total_price': 120.0,
          'category': 'Food',
        },
      ],
      'timeline': [],
    };
    final storeJson = {
      'id': 'st_v1',
      'owner_id': 'u_v1',
      'shop_name': 'Sahyadri Rasoi',
      'owner_name': 'Suresh',
      'category': 'Food',
      'latitude': 18.5204,
      'longitude': 73.8567,
      'village': 'Deccan',
      'block': 'Pune City',
      'district': 'Pune',
      'state': 'Maharashtra',
      'is_approved': true,
      'is_online': true,
      'onboarding_submitted': true,
      'delivery_radius_km': 8.0,
    };

    final client = GBApiClient(
      customBaseUrl: 'https://gaonbazaar-village.onrender.com/api/v1',
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/vendor/orders')) {
          return http.Response(jsonEncode([readyOrderJson]), 200);
        }
        if (path.endsWith('/stores/me')) {
          return http.Response(jsonEncode(storeJson), 200);
        }
        if (path.endsWith('/vendor/finances')) {
          return http.Response(jsonEncode({'today_earnings': 0.0}), 200);
        }
        return http.Response(jsonEncode([]), 200);
      }),
    );

    final state = VendorAppState(apiClient: client, skipHostProbe: true)
      ..currentLocale = 'en'
      ..authToken = 'tok_live_v'
      ..isStoreApproved = true
      ..isStoreOnline = true
      ..currentUser = GBUser(
        id: 'u_v1',
        phone: '9876543211',
        name: 'Suresh',
        role: 'vendor',
        preferredLanguage: 'en',
        isActive: true,
        aadhaarVerified: true,
      )
      ..myStore = GBStore.fromJson(storeJson)
      ..storeOrders = [GBOrder.fromJson(readyOrderJson)];

    await tester.pumpWidget(_wrapVendor(state, const VendorDashboardScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Ready (1)'), findsOneWidget);
    await tester.tap(find.text('Ready (1)'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Veg Thali'), findsWidgets);
  });
}
