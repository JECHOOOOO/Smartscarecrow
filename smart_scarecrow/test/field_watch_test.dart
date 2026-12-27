import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/screens/field_watch.dart';
import 'package:smart_scarecrow/models/crop_analysis.dart';
import 'package:smart_scarecrow/services/live_analysis_service.dart';

void main() {
  testWidgets('real reports, distinct reviews and 5 second bird history', (
    t,
  ) async {
    final s = liveAnalysisService;
    s.analysisHistory.clear();
    for (final id in ['report-a', 'report-b']) {
      s.analysisHistory.add(
        CropAnalysis(
          analysisId: id,
          isRiceField: true,
          classification: 'PEST_INFESTED',
          confidence: 80,
          reason: 'Test',
          visibleEvidence: [],
          source: 'camera',
          analyzedAt: DateTime.now(),
          isLive: true,
        ),
      );
    }
    for (final size in [const Size(320, 740), const Size(1024, 900)]) {
      await t.binding.setSurfaceSize(size);
      await t.pumpWidget(
        MaterialApp(
          home: FieldWatch(owner: size.width.toString(), key: ValueKey(size)),
        ),
      );
      await t.pump();
      expect(find.text('Field overview'), findsOneWidget);
      expect(t.takeException(), isNull);
      for (final label in ['Alerts', 'Crop health']) {
        await t.tap(find.text(label).first);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
      expect(find.text('2 awaiting review · 0 confirmed'), findsOneWidget);
      await t.ensureVisible(find.text('Confirm infestation'));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm infestation'));
      await t.pumpAndSettle();
      expect(find.text('1 awaiting review · 1 confirmed'), findsOneWidget);
      expect(find.text('Record treatment applied'), findsOneWidget);
      await t.tap(find.text('History'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
    s.isCloudPiOnline = true;
    s.telemetry = {
      'huskylens_online': true,
      'bird_alert_at': DateTime.now().toIso8601String(),
      'huskylens_zone': 'A',
    };
    s.value = s.analysisHistory.last;
    await t.pump();
    expect(find.text('Bird detected!'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Bird detected!'), findsNothing);
    expect(find.text('Bird detected'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
