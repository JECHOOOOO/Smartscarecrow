import '../models/connection_alert.dart';
import 'package:flutter/material.dart';
import '../models/crop_analysis.dart';
import '../services/live_analysis_service.dart';
import '../widgets/analysis_image.dart';
import '../widgets/huskylens_card.dart';
import '../widgets/treatment_days.dart';
import '../models/treatment.dart';
import '../widgets/nature_scaffold.dart';

class MonitoringScreen extends StatelessWidget {
  const MonitoringScreen({required this.tab, super.key});
  final int tab;

  String time(DateTime date) => date.toLocal().toString().split('.').first;
  Color color(String condition) => switch (condition) {
    'HEALTHY' => const Color(0xFF267A4B),
    'PEST_INFESTED' => const Color(0xFFC83D38),
    'HARVESTING' => const Color(0xFFAA7413),
    _ => Colors.blueGrey,
  };

  Widget section(String title, List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 14),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    ),
  );

  Widget row(String label, String value, {IconData? icon}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 20, color: const Color(0xFF267A4B)),
          const SizedBox(width: 10),
        ],
        Expanded(child: Text(label)),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  Widget analysisCard(CropAnalysis a) => section('AI Analysis Result', [
    Text(
      a.classification.replaceAll('_', ' '),
      key: const Key('analysis-classification'),
      style: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w900,
        color: color(a.classification),
      ),
    ),
    row('Confidence', '${a.confidence}%'),
    if (a.capturedAt != null) row(a.captureLabel, time(a.capturedAt!)),
    row('Analysis time', time(a.analyzedAt)),
    row('Analysis ID', a.displayAnalysisId),
  ]);

  Widget sprayControl(BuildContext context) => section('Sprayer Control', [
    const Text(
      'Hardware command transport and spray acknowledgement are not configured.',
    ),
    const SizedBox(height: 12),
    FilledButton.icon(
      onPressed: null,
      icon: const Icon(Icons.water_drop),
      label: const Text('Manual Spray'),
    ),
    row('Command status', 'Not configured'),
    row('Last confirmed spray', 'No confirmed event'),
    const Text(
      'AI detection alone never starts a spray or treatment timer.',
      style: TextStyle(fontSize: 12, color: Colors.blueGrey),
    ),
  ]);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<CropAnalysis>(
    valueListenable: liveAnalysisService,
    builder: (context, analysis, _) {
      final service = liveAnalysisService;
      final readingsAt = DateTime.tryParse(
        service.telemetry['readings_at']?.toString() ?? '',
      );
      final fresh =
          service.isConnected &&
          readingsAt != null &&
          DateTime.now().difference(readingsAt).inSeconds >= 0 &&
          DateTime.now().difference(readingsAt) < const Duration(minutes: 5);
      final dhtFresh = service.hasDhtReading;
      final sensorTime = service.dhtTimestamp;
      String reading(String key, String unit) =>
          ((key == 'temperature' || key == 'humidity') ? dhtFresh : fresh) && service.telemetry[key] is num
          ? '${service.telemetry[key]}$unit'
          : 'Unavailable';
      final hasAnalysis = analysis.isLive;
      final children = <Widget>[];
      if (tab == 0) {
        children.add(
          section('System Status', [
            row(
              'Overall monitoring',
              service.isConnected ? 'Online' : 'Offline',
              icon: Icons.wifi,
            ),
            row(
              'Raspberry Pi',
              service.isConnected ? 'Connected' : 'Not reachable',
            ),
            row(
              'ESP32',
              service.isEffectivelyConnected &&
                      service.telemetry['esp32_online'] == true &&
                      sensorIsFresh(service.telemetry['esp32_readings_at'], DateTime.now(), viaCloud: !service.isConnected)
                  ? 'Connected'
                  : 'Not connected',
            ),
            row(
              'Camera',
              hasAnalysis ? 'Image feed available' : 'No image received',
            ),
            const Text(
              'Physical camera health is not yet reported by hardware.',
              style: TextStyle(fontSize: 12),
            ),
            row(
              'AI monitoring',
              hasAnalysis
                  ? 'Validated result available'
                  : 'Waiting for analysis',
            ),
            row(
              'Firebase sync',
              service.firebaseStatus['connected'] == true
                  ? 'Last sync successful'
                  : 'Pending / unavailable',
            ),
            if (service.firebaseStatus['project_id'] != null)
              row(
                'Firebase project',
                service.firebaseStatus['project_id'].toString(),
              ),
            if (service.firebaseStatus['synced_records'] != null)
              row(
                'Saved reports',
                service.firebaseStatus['synced_records'].toString(),
              ),
            if (service.lastSeen != null)
              row('Pi last seen', time(service.lastSeen!)),
            if (!service.isConnected)
              const Text(
                'Check Raspberry Pi power and same-Wi-Fi connection. Last result may be stale.',
              ),
          ]),
        );
        children.add(
          section('Environmental Monitoring', [
            row(
              'Temperature',
              reading('temperature', ' °C'),
              icon: Icons.thermostat,
            ),
            row(
              'Humidity',
              reading('humidity', ' %'),
              icon: Icons.water_drop_outlined,
            ),
            row(
              'Reading timestamp',
              sensorTime == null ? 'Not reported' : time(sensorTime),
            ),
            row(
              'Environmental status',
              dhtFresh ? 'Recent readings' : 'No fresh sensor readings',
            ),
          ]),
        );
        children.add(
          section('Solar Power Status', [
            row(
              'Battery',
              reading('battery_percent', ' %'),
              icon: Icons.battery_charging_full,
            ),
            row(
              'Solar generation',
              reading('solar_watts', ' W'),
              icon: Icons.solar_power,
            ),
          ]),
        );
        children.add(
          section('Latest Camera Image', [
            if (hasAnalysis)
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: 4 / 3,
                  child: AnalysisImage(analysis: analysis),
                ),
              )
            else
              const Text(
                'Waiting for a real Raspberry Pi analysis. No sample report is shown.',
              ),
            if (hasAnalysis)
              row(
                'Rice Field Condition',
                analysis.classification.replaceAll('_', ' '),
              ),
          ]),
        );
        if (hasAnalysis) children.add(analysisCard(analysis));
        children.add(HuskyLensCard(service: service));
        children.add(
          section('Bird Deterrence', [
            row('Bird deterrent', 'Not reported'),
            row('Rotating head', 'Not reported'),
            row('Head angle', reading('head_angle', '°')),
          ]),
        );
      } else if (tab == 1) {
        final pests = service.analysisHistory
            .where((a) => a.classification == 'PEST_INFESTED')
            .toList();
        children.add(
          section('Pest Detection Alerts', [
            const Text(
              'Visual crop damage classification is not a confirmed pest species diagnosis.',
            ),
            if (pests.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 14),
                child: Text('No pest alerts in the available history.'),
              ),
          ]),
        );
        for (final pest in pests) {
          children.add(
            section('Pest detected • area unassigned', [
              row('Detection time', time(pest.analyzedAt)),
              AspectRatio(
                aspectRatio: 4 / 3,
                child: AnalysisImage(analysis: pest),
              ),
              const SizedBox(height: 12),
              row('AI result', '${pest.classification} • ${pest.confidence}%'),
              row('Same-area check', 'Requires a verified monitoring-area ID'),
              const Text(
                'Spray requires operator confirmation and a hardware completion event.',
              ),
            ]),
          );
        }
        children.add(sprayControl(context));
      } else if (tab == 2) {
        children.add(
          section('Pest Treatment', [
            const Text(
              'Tap a detection to expand its image, analysis and treatment details.',
            ),
            const Text(
              'Area matching: Not configured. Different images may show the same area.',
            ),
          ]),
        );
        final detections = {
          for (final a in service.analysisHistory.where(
            (a) => a.isLive && a.classification == 'PEST_INFESTED',
          ))
            a.analysisId: a,
        }.values.toList();
        for (final a in detections) {
          final matching = service.sprayHistory
              .where((e) => e.analysisId == a.analysisId)
              .toList();
          final event = matching.isEmpty ? null : matching.first;
          final treatment = event == null
              ? null
              : Treatment(area: event.area, sprayedAt: event.completedAt);
          children.add(treatmentCard(a, treatment: treatment));
        }
        children.add(treatmentCard(CropAnalysis.sample, demo: true));
      } else {
        children.add(
          section('Treatment spray history', [
            Text(
              service.sprayHistoryConfigured
                  ? 'Confirmed completion records'
                  : 'Spray-event integration: Not configured',
            ),
            if (service.sprayHistory.isEmpty)
              const Text(
                'No confirmed spraying events. Demo cards are not saved here.',
              ),
            for (final event in service.sprayHistory)
              ExpansionTile(
                title: Text('Spraying completed • ${event.area}'),
                subtitle: Text(time(event.completedAt)),
                children: [
                  row('Event ID', event.id),
                  row(
                    'Analysis ID',
                    CropAnalysis.readableId(event.analysisId),
                  ),
                  row('Confirmation', 'Hardware confirmed'),
                  row('Observation period', '7 days'),
                ],
              ),
          ]),
        );
        children.add(
          section('History', [
            Text(
              service.hasPersistentHistory
                  ? 'AI reports saved in Firestore; retrieved through the Raspberry Pi. Images remain on the Pi.'
                  : 'Waiting for saved history. Currently showing available session records.',
            ),
            const Text(
              'Environmental snapshots remain session-only; hardware telemetry and permanent snapshot saving are not configured.',
            ),
            row('AI analysis events', '${service.analysisHistory.length}'),
            row(
              'Monitoring snapshots',
              '${service.monitoringHistory.length} • every 30 minutes',
            ),
            const Text(
              'Snapshots reuse existing results; they do not call Gemini. No values are invented when sensors are unavailable.',
            ),
          ]),
        );
        for (final a in service.analysisHistory) {
          children.add(
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: ExpansionTile(
                leading: Icon(Icons.grass, color: color(a.classification)),
                title: Text(a.classification.replaceAll('_', ' ')),
                subtitle: Text('${time(a.analyzedAt)} • ${a.confidence}%'),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        AspectRatio(
                          aspectRatio: 4 / 3,
                          child: AnalysisImage(analysis: a),
                        ),
                        const SizedBox(height: 12),
                        row('Analysis ID', a.displayAnalysisId),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        for (final snapshot in service.monitoringHistory) {
          children.add(
            section('30-minute monitoring record', [
              row(
                'Recorded at',
                time(DateTime.parse(snapshot['recorded_at'] as String)),
              ),
              row('Rice condition', snapshot['classification'].toString()),
              row(
                'Temperature',
                snapshot['temperature']?.toString() ?? 'Unavailable',
              ),
              row(
                'Humidity',
                snapshot['humidity']?.toString() ?? 'Unavailable',
              ),
            ]),
          );
        }
      }
      return NatureScaffold(
        title: [
          'Rice Field Dashboard',
          'Pest Alerts',
          'Treatment',
          'History',
        ][tab],
        actions: [
          IconButton(
            onPressed: () => service.refresh(),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Pi data • no Gemini request',
          ),
        ],
        body: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: children,
        ),
      );
    },
  );

  Widget treatmentCard(
    CropAnalysis a, {
    bool demo = false,
    Treatment? treatment,
  }) {
    final now = DateTime.now();
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: ExpansionTile(
        key: PageStorageKey('treatment-${demo ? "demo" : a.analysisId}'),
        leading: Icon(
          demo ? Icons.science_outlined : Icons.warning_amber,
          color: Colors.orange,
        ),
        title: Text(
          demo ? 'DEMO — Pest-infested sample' : 'Pest-infested detection',
        ),
        subtitle: Text(
          demo
              ? 'Sample only • no real spray or alert'
              : '${time(a.analyzedAt)} • ${a.confidence}%',
        ),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 4 / 3,
                  child: AnalysisImage(analysis: a),
                ),
                const SizedBox(height: 12),
                row('Area', treatment?.area ?? 'Not configured'),
                row(
                  'Spray confirmation',
                  treatment == null
                      ? 'Not configured'
                      : time(treatment.sprayedAt),
                ),
                TreatmentDays(treatment: treatment, now: now),
                row(
                  'Treatment status',
                  treatment?.status(now) ?? 'Awaiting confirmed spray',
                ),
                row(
                  'Days remaining',
                  treatment == null
                      ? 'Not started'
                      : '${treatment.daysRemaining(now)}',
                ),
                row('Daily same-area assessment', 'Not configured'),
                row('Improvement notification', 'Not configured'),
                const Text(
                  'Day 7 means reassessment, not Protected. The observation window is not permission to spray again.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
