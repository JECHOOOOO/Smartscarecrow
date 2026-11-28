import 'package:flutter/material.dart';

import '../models/crop_analysis.dart';
import '../services/live_analysis_service.dart';

class AlertsScreen extends StatelessWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CropAnalysis>(
      valueListenable: liveAnalysisService,
      builder: (context, analysis, _) => _AlertsContent(analysis: analysis),
    );
  }
}

class _AlertsContent extends StatelessWidget {
  const _AlertsContent({required this.analysis});

  final CropAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final warning = analysis.classification == 'PEST_INFESTED';
    final harvesting = analysis.classification == 'HARVESTING';
    final color = warning
        ? const Color(0xFFD63C35)
        : harvesting
        ? const Color(0xFFC78A10)
        : const Color(0xFF267A4B);
    final background = warning
        ? const Color(0xFFFFE9E6)
        : harvesting
        ? const Color(0xFFFFF2D2)
        : const Color(0xFFE7F2EA);
    final icon = warning
        ? Icons.bug_report_rounded
        : harvesting
        ? Icons.agriculture_rounded
        : Icons.eco_rounded;
    final time =
        '${analysis.analyzedAt.hour.toString().padLeft(2, '0')}:'
        '${analysis.analyzedAt.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Alerts',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: const Color(0xFFF7F9F5),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: color,
                  foregroundColor: Colors.white,
                  child: Icon(icon),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        analysis.classification.replaceAll('_', ' '),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${analysis.confidence}% confidence · ${analysis.isLive ? 'Live Pi result' : 'Saved result'}',
                        style: const TextStyle(
                          color: Color(0xFF675F59),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const Text(
            'Latest event',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(14),
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color),
              ),
              title: Text(
                '${analysis.classification.replaceAll('_', ' ')} · ${analysis.confidence}%',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              trailing: Text(
                time,
                style: const TextStyle(color: Color(0xFF738077), fontSize: 11),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
