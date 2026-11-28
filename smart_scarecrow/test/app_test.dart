import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/main.dart';
import 'package:smart_scarecrow/models/crop_analysis.dart';
import 'package:smart_scarecrow/services/live_analysis_service.dart';

void main() {
  test('sample Gemini result has valid crop-analysis values', () {
    final analysis = CropAnalysis.sample;

    expect(analysis.isRiceField, isTrue);
    expect(analysis.classification, 'PEST_INFESTED');
    expect(analysis.confidence, inInclusiveRange(0, 100));
    expect(analysis.visibleEvidence, isNotEmpty);
  });

  testWidgets('dashboard hides sample data and opens alerts', (tester) async {
    await tester.pumpWidget(const SmartScarecrowApp());

    expect(find.text('Rice Field Dashboard'), findsOneWidget);
    expect(find.text('PEST INFESTED'), findsNothing);

    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();

    expect(find.text('Connection Alerts'), findsOneWidget);
    expect(find.text('Manual Spray'), findsNothing);
  });

  testWidgets('dashboard badge follows the live classification', (
    tester,
  ) async {
    liveAnalysisService.value = CropAnalysis(
      analysisId: 'healthy-test',
      isRiceField: true,
      classification: 'HEALTHY',
      confidence: 98,
      reason: 'Young green rice plants are upright and undamaged.',
      visibleEvidence: const ['Young green rice seedlings'],
      source: 'Test',
      analyzedAt: DateTime(2026, 9, 15),
      isLive: true,
    );
    addTearDown(() => liveAnalysisService.value = CropAnalysis.sample);

    await tester.pumpWidget(const SmartScarecrowApp());
    await tester.scrollUntilVisible(
      find.byKey(const Key('analysis-classification')),
      400,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('HEALTHY'), findsWidgets);
    expect(find.text('PEST INFESTED'), findsNothing);
  });
}
