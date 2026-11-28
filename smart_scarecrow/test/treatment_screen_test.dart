import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/screens/monitoring_screen.dart';

void main() {
  testWidgets(
    'sample expands with seven markers and no treatment spray button',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: MonitoringScreen(tab: 2)),
      );
      await tester.tap(find.text('DEMO — Pest-infested sample'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('treatment-day-7')), findsOneWidget);
      expect(find.text('Manual Spray'), findsNothing);
      expect(find.text('Sprayer Control'), findsNothing);
    },
  );
}
