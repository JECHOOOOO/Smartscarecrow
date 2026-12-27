import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/services/live_analysis_service.dart';
import 'package:smart_scarecrow/widgets/huskylens_card.dart';

void main() {
  late LiveAnalysisService service;
  Future<void> draw(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: HuskyLensCard(service: service)),
    ),
  );
  setUp(() {
    service = LiveAnalysisService()..isConnected = true;
    service.telemetry = {
      'huskylens_online': true,
      'esp32_online': true,
      'huskylens_readings_at': DateTime.now().toUtc().toIso8601String(),
      'huskylens_learned': 2,
      'huskylens_ids': [0, 2],
    };
  });
  testWidgets('Quiet without birds, offline, and for stale or other IDs', (
    tester,
  ) async {
    await draw(tester);
    expect(find.byType(Text), findsNothing);
    service.telemetry['huskylens_ids'] = [1];
    service.telemetry['huskylens_online'] = false;
    await draw(tester);
    expect(find.byType(Text), findsNothing);
    service.telemetry['huskylens_online'] = true;
    service.telemetry['huskylens_readings_at'] = '2020-01-01T00:00:00Z';
    await draw(tester);
    expect(find.byType(Text), findsNothing);
  });
  testWidgets('One notification, no placeholder zone or ID controls, expires', (
    tester,
  ) async {
    service.telemetry['huskylens_ids'] = [1, 1];
    service.telemetry['huskylens_zone'] = 'Unassigned';
    await draw(tester);
    expect(find.text('Bird detected'), findsOneWidget);
    expect(find.byType(Text), findsNWidgets(2));
    expect(find.byType(ExpansionTile), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await draw(tester);
    expect(find.byType(Text), findsNothing);
  });
  testWidgets('A single ID1 alert survives a cleared frame and does not replay', (tester) async {
    service.telemetry['huskylens_ids'] = [];
    service.telemetry['huskylens_last_ids'] = [1];
    service.telemetry['huskylens_last_at'] = '2020-01-01T00:00:00Z';
    service.telemetry['bird_alert_at'] = DateTime.now().toUtc().toIso8601String();
    await draw(tester);
    expect(find.text('Bird detected'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    service.telemetry['huskylens_ids'] = [1];
    await draw(tester);
    expect(find.text('Bird detected'), findsNothing);
  });
  testWidgets('Brief recent cloud sighting includes assigned zone', (
    tester,
  ) async {
    service.isConnected = false;
    service.isCloudPiOnline = true;
    service.telemetry.addAll({
      'huskylens_ids': [],
      'huskylens_last_ids': [1],
      'huskylens_last_at': DateTime.now()
          .subtract(const Duration(seconds: 14))
          .toUtc()
          .toIso8601String(),
      'huskylens_zone': 'Zone 2',
    });
    await draw(tester);
    expect(find.text('Bird detected · Zone 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(find.byType(Text), findsNothing);
  });
}
