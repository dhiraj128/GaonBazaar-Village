import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runner/main.dart';
import 'package:runner/screens/runner_language_selection_screen.dart';

void main() {
  testWidgets('Runner app boots to Gaon Mitra splash with distinct color and opens language selection',
      (WidgetTester tester) async {
    await tester.pumpWidget(const GaonBazaarRunnerApp());
    expect(find.text('गाँव मित्र'), findsOneWidget);
    expect(find.text('Gaon Mitra'), findsOneWidget);
    expect(find.text('GaonBazaar Delivery Partner'), findsOneWidget);
    expect(find.byIcon(Icons.two_wheeler_rounded), findsOneWidget);

    final splashScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(splashScaffold.backgroundColor, isNotNull);
    expect(splashScaffold.backgroundColor, isNot(equals(GBColors.primary)));
    expect(splashScaffold.backgroundColor, isNot(equals(GBColors.primaryDark)));
    expect(splashScaffold.backgroundColor, isNot(equals(const Color(0xFFB45309))));

    await tester.pump(const Duration(milliseconds: 2300));
    expect(find.text('Gaon Mitra'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.byType(RunnerLanguageSelectionScreen), findsOneWidget);
  });
}
