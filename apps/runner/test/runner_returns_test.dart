import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:runner/screens/runner_dashboard_screen.dart';
import 'package:runner/state/runner_state.dart';
import 'package:shared_models/shared_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapRunner(RunnerAppState state, Widget child) {
  return RunnerStateProvider(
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
      home: child,
    ),
  );
}

void main() {
  testWidgets('RunnerDashboardScreen renders Return Pickups, Food kitchen status, and Masked serial warning cleanly',
      (tester) async {
    SharedPreferences.setMockInitialValues({'gb_runner_locale': 'en'});
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = RunnerAppState(skipHostProbe: true);
    state.currentLocale = 'en';
    state.isOnline = true;
    state.isApproved = true;
    state.currentUser = GBUser(id: 'u_r_1', phone: '9800000003', role: 'runner', name: 'Raju Runner');
    state.activeJobs = [
      GBOrder(
        id: 'ord_food_1',
        customerId: 'u_c_1',
        storeId: 'str_1',
        storeName: 'Village Kitchen',
        deliveryAddress: 'Minapur Bazaar',
        status: 'PACKED',
        subtotal: 200,
        deliveryFee: 15,
        platformFee: 3,
        totalAmount: 218,
        paymentMethod: 'COD',
        paymentStatus: 'PENDING',
        foodPrepStatus: 'READY_FOR_PICKUP',
        estimatedPrepMinutes: 15,
        deliveryOtp: '4321',
        placedAt: DateTime.now(),
        cancelUntil: DateTime.now().add(const Duration(minutes: 3)),
        canCancel: false,
        cancelSecondsRemaining: 0,
        items: [
          GBOrderItem(
            id: 'oi_1',
            productId: 'p_1',
            nameEn: 'Phone Charger',
            nameHi: 'चार्जर',
            unit: '1 piece',
            unitPrice: 200,
            quantity: 1,
            totalPrice: 200,
            deviceSerialMasked: '****9876',
          ),
        ],
        timeline: [],
      ),
    ];
    state.runnerReturns = [
      GBReturnRequest(
        id: 'ret_1',
        orderId: 'ord_fashion_1',
        customerId: 'u_c_1',
        storeId: 'str_2',
        storeName: 'Village Styles',
        requestType: 'EXCHANGE',
        reason: 'SIZE_MISMATCH',
        requestedSize: 'L',
        status: 'PICKUP_ASSIGNED',
        vendorStatus: 'APPROVED',
        adminStatus: 'APPROVED',
      ),
    ];

    await tester.pumpWidget(_wrapRunner(state, const RunnerDashboardScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('Kitchen: READY_FOR_PICKUP'), findsOneWidget);
    expect(find.textContaining('Serial-Tracked Package'), findsOneWidget);
    expect(find.text('Return Pickups & Exchanges'), findsOneWidget);
    expect(find.textContaining('SIZE_MISMATCH'), findsOneWidget);
    expect(find.text('Accept Return Pickup'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
