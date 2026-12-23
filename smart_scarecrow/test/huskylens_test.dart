import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/services/live_analysis_service.dart';
import 'package:smart_scarecrow/widgets/huskylens_card.dart';

void main() {
  testWidgets(
    'IDs need labels, unknown objects and stale results stay separate',
    (tester) async {
      final service = LiveAnalysisService()..isConnected = true;
      service.telemetry = {
        'huskylens_online': true,
        'huskylens_readings_at': DateTime.now().toUtc().toIso8601String(),
        'huskylens_learned': 1,
        'huskylens_ids': [1, 1, 0],
      };
      Future<void> draw() => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: HuskyLensCard(service: service)),
        ),
      );
      await draw();
      expect(find.textContaining('ID 1 × 2'), findsOneWidget);
      expect(find.textContaining('Unmarked object'), findsOneWidget);
      expect(find.textContaining('Person ·'), findsNothing);
      await tester.tap(find.text('Match IDs to labels'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unassigned'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bird').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Bird · ID 1 × 2'), findsOneWidget);
      service.telemetry['huskylens_readings_at'] = '2020-01-01T00:00:00Z';
      await draw();
      expect(find.textContaining('Bird ·'), findsNothing);
      expect(find.text('Waiting'), findsOneWidget);
    },
  );
}
