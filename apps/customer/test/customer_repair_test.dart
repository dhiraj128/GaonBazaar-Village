import 'package:customer/screens/account_tab.dart';
import 'package:customer/screens/ai_assistant_tab.dart';
import 'package:customer/screens/home_tab.dart';
import 'package:customer/screens/map_picker_screen.dart';
import 'package:customer/screens/orders_tab.dart';
import 'package:customer/screens/payment_settings_screen.dart';
import 'package:customer/screens/privacy_security_screen.dart';
import 'package:customer/screens/support_chat_screen.dart';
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

  test('GBUser parses preferredPaymentMethod, masked savedUpiId, and savedUpiIds list', () {
    final user = GBUser.fromJson({
      'id': 'u1',
      'phone': '9876543210',
      'role': 'customer',
      'preferred_language': 'hi',
      'preferred_payment_method': 'UPI_GPAY',
      'saved_upi_id': 'dh*****ar@okaxis',
      'saved_upi_ids': [
        {
          'id': 'u1',
          'masked_vpa': 'dh*****ar@okaxis',
          'label': 'Personal',
          'verified': false,
          'is_default': true,
        }
      ],
      'is_active': true,
    });
    expect(user.preferredPaymentMethod, 'UPI_GPAY');
    expect(user.savedUpiId, 'dh*****ar@okaxis');
    expect(user.savedUpiIds.length, 1);
    expect(user.savedUpiIds.first.verified, isFalse);
  });

  testWidgets('AccountTab exposes exact 8 clean navigation items without Monthly Ration or Logout clutter', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';
    state.currentUser = GBUser(id: 'u1', phone: '9876543210', name: 'Asha', role: 'customer');
    state.authToken = 'tok_test';

    await tester.pumpWidget(_wrap(state, AccountTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('My Profile'), findsOneWidget);
    expect(find.text('My Addresses'), findsOneWidget);
    expect(find.text('Saved Payment Methods'), findsOneWidget);
    expect(find.text('My Orders'), findsOneWidget);
    expect(find.text('Help & Support'), findsOneWidget);
    expect(find.text('App Settings'), findsOneWidget);
    expect(find.text('Policies & Terms'), findsOneWidget);
    expect(find.text('Privacy & Security'), findsOneWidget);
    expect(find.text('Monthly Ration List'), findsNothing);
    expect(find.text('Logout'), findsNothing);
  });

  testWidgets('PaymentSettingsScreen shows Saved UPI IDs, Saved Cards empty state, and zero internal diagnostics', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';
    state.currentUser = GBUser(
      id: 'u1',
      phone: '9876543210',
      role: 'customer',
      preferredPaymentMethod: 'CARD',
      savedUpiId: 'dh*****ar@okaxis',
      savedUpiIds: [
        SavedUpiEntry(
          id: 'u1',
          maskedVpa: 'dh*****ar@okaxis',
          label: 'Personal',
          verified: false,
          isDefault: true,
        ),
      ],
    );

    await tester.pumpWidget(_wrap(state, const PaymentSettingsScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Saved Payment Methods'), findsOneWidget);
    expect(find.text('1. Bank Accounts'), findsOneWidget);
    expect(find.text('2. Debit & Credit Cards'), findsOneWidget);
    expect(find.text('3. UPI IDs'), findsOneWidget);
    expect(find.text('dh*****ar@okaxis'), findsOneWidget);
    expect(find.textContaining('Unverified'), findsOneWidget);
    expect(find.textContaining('Gateway Active'), findsNothing);
    expect(find.textContaining('Live Mode'), findsNothing);
    expect(find.textContaining('Merchant API Connected'), findsNothing);
  });

  testWidgets('OrdersTab organizes Current Orders, Past Orders, and Monthly Ration List', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, OrdersTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.textContaining('Current Orders'), findsOneWidget);
    expect(find.textContaining('Past Orders'), findsOneWidget);
    expect(find.text('Monthly Ration List'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomeTab renders categories single-line without Monthly Ration banner or 8.0 km notices', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, HomeTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Monthly Ration List'), findsNothing);
    expect(find.textContaining('8.0 km radius'), findsNothing);
    expect(find.text('Grocery & Ration'), findsOneWidget);
    expect(find.text('Fresh Vegetables'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AiAssistantTab renders centered Tap to Speak microphone and shopping-only guidance', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, AiAssistantTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Smart Shopping Assistant'), findsOneWidget);
    expect(find.text('Tap to Speak'), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    expect(find.textContaining('Where is my order?'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SupportChatScreen renders dedicated support welcome greeting without preloaded spinner', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, const SupportChatScreen()));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Support Chat'), findsOneWidget);
    expect(find.text('Hello! Welcome to Apna GaonBazaar Support. How can I help you today?'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PrivacySecurityScreen separates Privacy info, Logout, and bottom Delete Account', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';
    state.currentUser = GBUser(id: 'u1', phone: '9876543210', role: 'customer');

    await tester.pumpWidget(_wrap(state, const PrivacySecurityScreen()));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Privacy & Security'), findsOneWidget);
    expect(find.text('Privacy Information'), findsOneWidget);
    expect(find.text('Account & Login Security'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Logout'), findsOneWidget);
    expect(find.text('Delete Account & Data'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SupportHubScreen shows Support Chat launcher, Apna GaonBazaar Customer Support, and official email', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, const SupportHubScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Support Chat'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Apna GaonBazaar Customer Support'), findsOneWidget);
    expect(find.textContaining('contact@apnagaonbazaar.in'), findsWidgets);
    expect(find.textContaining('Minapur Operational Support Hub'), findsNothing);
    expect(find.textContaining('98000 00000'), findsNothing);
    expect(find.textContaining('support@gaonbazaar.in'), findsNothing);
  });

  testWidgets('AiAssistantTab keeps centered mic above results area, bottom search input, and removes support-chat clutter', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, AiAssistantTab(onTabChange: (_) {})));
    await tester.pump(const Duration(milliseconds: 250));

    final micFinder = find.byIcon(Icons.mic_rounded);
    final textFieldFinder = find.byType(TextField);
    final sendFinder = find.byIcon(Icons.send_rounded);

    expect(micFinder, findsOneWidget);
    expect(textFieldFinder, findsOneWidget);
    expect(sendFinder, findsOneWidget);
    expect(find.textContaining('Help & Support → Support Chat'), findsNothing);

    final micTop = tester.getTopLeft(micFinder).dy;
    final inputTop = tester.getTopLeft(textFieldFinder).dy;
    final screenHeight = tester.getSize(find.byType(AiAssistantTab)).height;

    expect(micTop, lessThan(inputTop));
    expect(inputTop, greaterThan(screenHeight * 0.55));
    expect(tester.takeException(), isNull);
  });

  test('CustomerAppState persists cart to SharedPreferences and rejects unstocked items', () async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();

    // Unstocked / missing storeId must return false and leave cart empty
    final badProd = GBProduct(
      id: 'p_bad',
      storeId: '',
      nameEn: 'Unstocked Item',
      nameHi: 'बिना दुकान',
      category: 'Grocery',
      unit: '1 kg',
      price: 50.0,
      imageUrl: '',
      inStock: true,
      stockQuantity: 5,
    );
    expect(state.addToCart(badProd, 'Unknown Store'), isFalse);
    expect(state.cartItems, isEmpty);

    // Zero stock must return false
    final oosProd = GBProduct(
      id: 'p_oos',
      storeId: 'store_1',
      nameEn: 'Out of Stock',
      nameHi: 'खत्म',
      category: 'Grocery',
      unit: '1 kg',
      price: 50.0,
      imageUrl: '',
      inStock: false,
      stockQuantity: 0,
    );
    expect(state.addToCart(oosProd, 'Sharma Kirana'), isFalse);
    expect(state.cartItems, isEmpty);

    // Valid item persists and restores across fresh CustomerAppState
    final goodProd = GBProduct(
      id: 'p_milk',
      storeId: 'store_1',
      nameEn: 'Fresh Milk',
      nameHi: 'ताज़ा दूध',
      category: 'Dairy',
      unit: '500 ml',
      price: 30.0,
      imageUrl: '',
      inStock: true,
      stockQuantity: 10,
    );
    expect(state.addToCart(goodProd, 'Sharma Kirana'), isTrue);
    expect(state.addToCart(goodProd, 'Sharma Kirana'), isTrue);
    expect(state.getItemQuantity('p_milk'), 2);

    await Future<void>.delayed(const Duration(milliseconds: 50));

    final restored = CustomerAppState();
    await restored.init();
    expect(restored.cartCount, 2);
    expect(restored.currentCartStoreId, 'store_1');
    expect(restored.currentCartStoreName, 'Sharma Kirana');
    expect(restored.getItemQuantity('p_milk'), 2);
  });

  testWidgets('PaymentSettingsScreen shows 3 vertical payment sections without Google Pay / PhonePe / Paytm promo cards', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, const PaymentSettingsScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('1. Bank Accounts'), findsOneWidget);
    expect(find.text('2. Debit & Credit Cards'), findsOneWidget);
    expect(find.text('3. UPI IDs'), findsOneWidget);
    expect(find.text('Other Installed UPI App'), findsNothing);
    expect(find.text('Google Pay'), findsNothing);
    expect(find.text('PhonePe'), findsNothing);
    expect(find.text('Paytm UPI'), findsNothing);
    expect(tester.takeException(), isNull);
  });


  testWidgets('Fresh address never accepts a hardcoded map center as delivery pin', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    await tester.pumpWidget(_wrap(state, const MapPickerScreen()));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Selected Delivery Location'), findsOneWidget);
    final saveButton = tester.widget<ElevatedButton>(
      find.byKey(const Key('btn_confirm_save_address')),
    );
    expect(saveButton.onPressed, isNull,
        reason: 'Customer must select current GPS or manually place a pin');
    expect(find.textContaining('GPS pinned'), findsNothing);
    expect(find.textContaining('Selected Coordinates'), findsNothing);
  });

  testWidgets('Saved payment methods explain card enrollment via Razorpay', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';
    await tester.pumpWidget(_wrap(state, const PaymentSettingsScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    final action = find.text('How to Save a Card');
    await tester.scrollUntilVisible(action, 150, scrollable: find.byType(Scrollable).first);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('How to save a card securely'), findsOneWidget);
    expect(find.textContaining('Razorpay'), findsWidgets);
  });

  testWidgets('MapPickerScreen shows place search and Tola field without hardcoded Tubanaghara/Tulsi Ganj chips', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = CustomerAppState();
    state.currentLocale = 'en';

    final addr = GBAddress(
      id: 'a_tola',
      userId: 'u1',
      recipientName: 'Ramesh',
      phone: '9876543210',
      latitude: 26.2230,
      longitude: 85.3520,
      village: 'Chaturshi',
      tola: 'Purab Tola',
      landmark: 'Near School',
      panchayat: 'Chaturshi',
      postOffice: 'Minapur',
      block: 'Minapur',
      district: 'Muzaffarpur',
      state: 'Bihar',
      pinCode: '843128',
    );
    expect(addr.readableAddress, contains('Purab Tola'));
    expect(addr.readableAddress, contains('843128'));

    await tester.pumpWidget(_wrap(state, MapPickerScreen(existingAddress: addr)));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('Tubanaghara'), findsNothing);
    expect(find.textContaining('Tulsi Ganj'), findsNothing);
    expect(find.text('Edit Address Manually'), findsOneWidget);

    await tester.tap(find.text('Edit Address Manually'));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.scrollUntilVisible(find.text('Tola / Ward / Mohalla'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Tola / Ward / Mohalla'), findsOneWidget);
    expect(find.text('Purab Tola'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Gram Panchayat'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Gram Panchayat'), findsOneWidget);
    expect(find.text('Post Office'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
