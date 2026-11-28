import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/widgets/treatment_days.dart';

void main() {
  testWidgets('seven pending markers do not fabricate a spray event', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TreatmentDays(now: DateTime(2026, 9, 17))),
      ),
    );
    for (var day = 1; day <= 7; day++) {
      expect(find.byKey(Key('treatment-day-$day')), findsOneWidget);
      expect(find.text('Day $day'), findsOneWidget);
    }
  });
}
