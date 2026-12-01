import 'package:customer/screens/account_tab.dart';
import 'package:customer/screens/payment_settings_screen.dart';
import 'package:customer/screens/support_hub_screen.dart';
import 'package:customer/state/app_state.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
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
  test('GBAddress and CustomerAppState do not default to hardcoded Chaturshi or Minapur Hub', () {
    final emptyAddr = GBAddress.fromJson({});
    expect(emptyAddr.village, isEmpty);
    expect(emptyAddr.latitude, 0.0);
    expect(emptyAddr.longitude, 0.0);

    final state = CustomerAppState();
    expect(state.hasConfirmedAddress, isFalse);
    expect(state.selectedAddress.village, isEmpty);

    final realAddr = GBAddress(
      id: 'addr_1',
      userId: 'usr_1',
      recipientName: 'Asha',
      phone: '9876543210',
      latitude: 25.6000,
      longitude: 85.1000,
      village: 'Kanti',
      block: 'Kanti',
      district: 'Muzaffarpur',
      state: 'Bihar',
    );
    state.setAddress(realAddr);
    expect(state.hasConfirmedAddress, isTrue);

    state.logout();
    expect(state.hasConfirmedAddress, isFalse);
    expect(state.selectedAddress.village, isEmpty);
  });

  test('GBUser parses preferredPaymentMethod and masked savedUpiId', () {
    final user = GBUser.fromJson({
      'id': 'u1',
      'phone': '9876543210',
      'role': 'customer',
      'preferred_language': 'hi',
      'preferred_payment_method': 'UPI_GPAY',
      'saved_upi_id': 'dh*****ar@okaxis',
      'is_active': true,
    });
    expect(user.preferredPaymentMethod, 'UPI_GPAY');
    expect(user.savedUpiId, 'dh*****ar@okaxis');
  });

  testWidgets('AccountTab exposes organized items including Monthly Ration List and Saved Payment Methods', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';
    state.currentUser = GBUser(id: 'u1', phone: '9876543210', name: 'Asha', role: 'customer');
    state.authToken = 'tok_test';

    await tester.pumpWidget(_wrap(state, AccountTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Saved Payment Methods'), findsOneWidget);
    expect(find.text('Monthly Ration List'), findsOneWidget);
    expect(find.text('My Orders'), findsOneWidget);
  });

  testWidgets('PaymentSettingsScreen shows Saved Payment Methods without internal gateway diagnostics', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';
    state.currentUser = GBUser(
      id: 'u1',
      phone: '9876543210',
      role: 'customer',
      preferredPaymentMethod: 'CARD',
      savedUpiId: 'dh*****ar@okaxis',
    );

    await tester.pumpWidget(_wrap(state, const PaymentSettingsScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Saved Payment Methods'), findsOneWidget);
    expect(find.text('Saved UPI ID (VPA)'), findsOneWidget);
    expect(find.text('dh*****ar@okaxis'), findsOneWidget);
    expect(find.textContaining('Gateway Active'), findsNothing);
    expect(find.textContaining('Live Mode'), findsNothing);
  });

  testWidgets('SupportHubScreen shows Apna GaonBazaar Customer Support and official email only', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, const SupportHubScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Apna GaonBazaar Customer Support'), findsOneWidget);
    expect(find.textContaining('contact@apnagaonbazaar.in'), findsWidgets);
    expect(find.textContaining('Minapur Operational Support Hub'), findsNothing);
    expect(find.textContaining('98000 00000'), findsNothing);
    expect(find.textContaining('support@gaonbazaar.in'), findsNothing);
  });
}
