import 'package:flutter/material.dart';
import '../models/connection_alert.dart';
import '../models/crop_analysis.dart';
import '../services/cloud_firestore_service.dart';
import '../services/live_analysis_service.dart';
import '../widgets/analysis_image.dart';
import '../widgets/live_camera_card.dart';
import '../widgets/huskylens_card.dart';
import '../widgets/pi_wifi_button.dart';
import '../widgets/upload_analysis_button.dart';
import 'monitoring_screen.dart';
import '../widgets/nature_scaffold.dart';

class CompactMonitoringScreen extends StatelessWidget {
  const CompactMonitoringScreen({required this.tab, super.key});
  final int tab;

  String label(ConnectionStateKind state) => switch (state) {
    ConnectionStateKind.online => 'Online',
    ConnectionStateKind.disconnected => 'Disconnected',
    ConnectionStateKind.stale => 'Heartbeat stale',
    ConnectionStateKind.unknown => 'Unknown',
    ConnectionStateKind.notConfigured => 'Not configured',
  };

  Widget card(Widget child) => Card(
    margin: const EdgeInsets.only(bottom: 14),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );

  Widget healthTile(ConnectionAlert item) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      item.requiresAttention
          ? Icons.warning_amber_rounded
          : item.state == ConnectionStateKind.online
          ? Icons.check_circle_outline
          : Icons.info_outline,
      color: item.requiresAttention
          ? Colors.red.shade700
          : item.state == ConnectionStateKind.online
          ? Colors.green.shade700
          : Colors.blueGrey,
    ),
    title: Text(
      '${item.component} • ${label(item.state)}',
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
    subtitle: Text(item.message),
  );

  void details(BuildContext context, Widget child) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .8,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: child,
            ),
          ),
        ),
      );

  void _openServerUrlDialog(BuildContext context) {
    final controller = TextEditingController(text: liveAnalysisService.baseUrl);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Raspberry Pi Server URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter your Raspberry Pi local URL or HTTPS Cloudflare Tunnel URL:',
              style: TextStyle(fontSize: 12, color: Colors.blueGrey),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                hintText: 'https://xxxx.trycloudflare.com',
                labelText: 'Server URL',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final raw = controller.text.trim();
              final parsed = Uri.tryParse(raw);
              if (parsed != null &&
                  (parsed.scheme == 'http' || parsed.scheme == 'https') &&
                  parsed.host.isNotEmpty) {
                liveAnalysisService.setBaseUrl(raw);
                Navigator.of(dialogContext).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Connecting to $raw…')),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Enter a valid http:// or https:// URL.',
                    ),
                  ),
                );
              }
            },
            child: const Text('Connect'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (tab > 1) return MonitoringScreen(tab: tab);
    return ValueListenableBuilder<CropAnalysis>(
      valueListenable: liveAnalysisService,
      builder: (context, latest, _) {
        final service = liveAnalysisService;
        final analysis = service.uploadResult ?? latest;
        final health = service.connectionAlerts;
        final failures = health
            .where((item) => item.requiresAttention)
            .toList();
        final dhtFresh = service.hasDhtReading;
        final sampleTime = service.dhtTimestamp?.toLocal();
        String reading(String key, String unit) {
          final raw = service.telemetry[key];
          if (!dhtFresh || raw is! num) return 'Unavailable';
          final value = raw.toDouble();
          final formatted = value == value.roundToDouble()
              ? value.round().toString()
              : value.toStringAsFixed(1);
          return '$formatted$unit';
        }
        final widgets = <Widget>[];
        if (tab == 0) {
          widgets.add(
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        service.isEffectivelyConnected
                            ? (service.isConnected
                                  ? Icons.wifi
                                  : Icons.cloud_done_rounded)
                            : Icons.wifi_off,
                        color: service.isEffectivelyConnected
                            ? Colors.green.shade700
                            : Colors.blueGrey,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          service.isConnected
                              ? 'Raspberry Pi online'
                              : service.isCloudPiOnline
                              ? 'Raspberry Pi online • Cloud'
                              : (service.hasCheckedConnection ||
                                    service.cloudModeActive)
                              ? 'Raspberry Pi offline'
                              : 'Checking Raspberry Pi…',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                          ),
                        ),
                      ),
                      if (failures.isNotEmpty)
                        Text(
                          '${failures.length} alert(s)',
                          style: TextStyle(color: Colors.red.shade700),
                        ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => details(
                      context,
                      Column(children: health.map(healthTile).toList()),
                    ),
                    child: const Text('Component status'),
                  ),
                ],
              ),
            ),
          );
          widgets.add(
            Row(
              children: [
                Expanded(
                  child: card(
                    Column(
                      children: [
                        const Icon(Icons.thermostat, color: Colors.orange),
                        const SizedBox(height: 6),
                        const Text('Temperature'),
                        Text(
                          reading('temperature', ' °C'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: card(
                    Column(
                      children: [
                        const Icon(
                          Icons.water_drop_outlined,
                          color: Colors.blue,
                        ),
                        const SizedBox(height: 6),
                        const Text('Humidity'),
                        Text(
                          reading('humidity', ' %'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
          widgets.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(
                dhtFresh && sampleTime != null
                    ? 'DHT22 via ESP32  ·  ${sampleTime.toString().substring(11, 19)}'
                    : 'DHT22 via ESP32  ·  Waiting for a reading',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          );
          widgets.add(HuskyLensCard(service: service));
          widgets.add(const LiveCameraCard());
          widgets.add(
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Rice Condition',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  if (service.uploadName != null) ...[
                    Row(
                      children: [
                        const Icon(Icons.upload_file, size: 18),
                        const SizedBox(width: 8),
                        Expanded(child: Text(service.uploadName!,
                            maxLines: 1, overflow: TextOverflow.ellipsis)),
                        TextButton(
                          onPressed: service.showLatestReport,
                          child: const Text('Show latest'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (service.awaitingUpload) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(service.isEffectivelyConnected
                        ? 'Waiting for analysis of your upload…'
                        : 'Waiting for the Pi to reconnect…'),
                    const SizedBox(height: 12),
                    UploadAnalysisButton(connected: service.isEffectivelyConnected),
                  ] else if (analysis.isLive) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: AnalysisImage(analysis: analysis),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      analysis.classification.replaceAll('_', ' '),
                      key: const Key('analysis-classification'),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: const MonitoringScreen(
                          tab: 0,
                        ).color(analysis.classification),
                      ),
                    ),
                    Text(
                      switch (analysis.classification) {
                        'HEALTHY' => 'Status: Good (Healthy rice crop)',
                        'PEST_INFESTED' =>
                          'Status: Bad (Pest-infested / crop damage)',
                        'HARVESTING' =>
                          'Status: Ready for harvest / Harvesting',
                        _ => 'Status: Not a valid rice-field image',
                      },
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text('Confidence: ${analysis.confidence}%'),
                    const SizedBox(height: 6),
                    Text(
                      '${analysis.capturedAt == null ? "" : "${analysis.captureLabel}: ${analysis.capturedAt!.toLocal().toString().split('.').first}\n"}'
                      'Analyzed: ${analysis.analyzedAt.toLocal().toString().split('.').first}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.blueGrey,
                      ),
                    ),
                    if (!service.isEffectivelyConnected)
                      const Text(
                        'Last received result • Pi is offline',
                        style: TextStyle(color: Colors.red),
                      ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        UploadAnalysisButton(
                          connected: service.isEffectivelyConnected,
                        ),
                        OutlinedButton.icon(
                          onPressed: () => details(
                            context,
                            Column(
                              children: [
                                AspectRatio(
                                  aspectRatio: 4 / 3,
                                  child: AnalysisImage(analysis: analysis, fit: BoxFit.contain),
                                ),
                                const SizedBox(height: 16),
                                const MonitoringScreen(
                                  tab: 0,
                                ).analysisCard(analysis),
                              ],
                            ),
                          ),
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('View image & analysis'),
                        ),
                      ],
                    ),
                  ] else ...[
                    const Text('Waiting for a validated Raspberry Pi report.'),
                    const SizedBox(height: 12),
                    UploadAnalysisButton(
                      connected: service.isEffectivelyConnected,
                    ),
                  ],
                ],
              ),
            ),
          );
          widgets.add(
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Spray',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    latest.isLive &&
                            latest.classification == 'PEST_INFESTED'
                        ? 'AI crop-damage result available'
                        : 'No current AI crop-damage target',
                  ),
                  const Text('Target coordinates: Not configured'),
                  const Text('Sprayer control: Not configured'),
                  const Text('Spray completion confirmation: Not configured'),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: Key('dashboard-spray'),
                    onPressed: null,
                    icon: Icon(Icons.water_drop),
                    label: Text('Spray'),
                  ),
                  const Text(
                    'Owner authorizes the AI target. Spraying stays disabled until target calibration and hardware acknowledgement are configured.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          );
          // No detailed hardware lists, raw IDs, pest alerts or spray controls on the Dashboard.
        } else {
          widgets.add(
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    failures.isEmpty
                        ? 'No confirmed connection failures'
                        : '${failures.length} connection warning(s)',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: failures.isEmpty
                          ? Colors.green.shade700
                          : Colors.red.shade700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'A system alert sound plays once for a new failure while the app is open. Device sound settings may silence it.',
                  ),
                  const Text(
                    'Unknown and not-configured components are not counted as disconnected.',
                  ),
                ],
              ),
            ),
          );
          for (final item in failures) {
            widgets.add(
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: item.state == ConnectionStateKind.stale
                      ? Colors.amber.shade50
                      : Colors.red.shade50,
                  border: Border.all(
                    color: item.state == ConnectionStateKind.stale
                        ? Colors.amber.shade300
                        : Colors.red.shade200,
                  ),
                ),
                child: healthTile(item),
              ),
            );
          }
          widgets.add(
            card(
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('All component statuses'),
                initiallyExpanded: failures.isEmpty,
                children: health.map(healthTile).toList(),
              ),
            ),
          );
        }
        return NatureScaffold(
          title: tab == 0 ? 'Rice Field Dashboard' : 'Connection Alerts',
          actions: tab == 0
              ? [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: TextButtonTheme(
                      data: TextButtonThemeData(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          iconColor: Colors.white,
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      ),
                      child: const PiWifiButton(),
                    ),
                  ),
                ]
              : [
                  IconButton(
                    onPressed: () => _openServerUrlDialog(context),
                    icon: const Icon(Icons.settings_ethernet_rounded),
                    tooltip: 'Set Raspberry Pi / Tunnel URL',
                  ),
                  IconButton(
                    onPressed: service.refresh,
                    icon: const Icon(Icons.refresh),
                    tooltip: 'Refresh status • no Gemini request',
                  ),
                  if (service.cloudModeActive)
                    IconButton(
                      onPressed: () async {
                        service.stopCloudSync();
                        await cloudFirestoreService.signOut();
                      },
                      icon: const Icon(Icons.logout_rounded),
                      tooltip: 'Sign out',
                    ),
                ],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
            children: widgets,
          ),
        );
      },
    );
  }
}
