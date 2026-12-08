import 'package:flutter_test/flutter_test.dart';
import 'package:customer/main.dart';

void main() {
  testWidgets('Customer app boots to splash and renders GaonBazaar brand', (WidgetTester tester) async {
    await tester.pumpWidget(const GaonBazaarCustomerApp());
    expect(find.text('गाँव बाज़ार'), findsOneWidget);
    expect(find.text('GaonBazaar'), findsOneWidget);
    
    // Verify Splash remains visible at 2.3s, then transitions cleanly at >= 2.5s
    await tester.pump(const Duration(milliseconds: 2300));
    expect(find.text('गाँव बाज़ार'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  });
}
