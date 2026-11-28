import 'package:flutter/material.dart';

import '../models/crop_analysis.dart';
import '../services/live_analysis_service.dart';
import '../widgets/analysis_image.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CropAnalysis>(
      valueListenable: liveAnalysisService,
      builder: (context, analysis, _) => _HistoryContent(analysis: analysis),
    );
  }
}

class _HistoryContent extends StatelessWidget {
  const _HistoryContent({required this.analysis});

  final CropAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Gemini Analysis',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: const Color(0xFFF7F9F5),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: AnalysisImage(analysis: analysis),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CLASSIFICATION',
                      style: TextStyle(
                        color: Color(0xFF7B867F),
                        fontSize: 11,
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      analysis.classification.replaceAll('_', ' '),
                      style: const TextStyle(
                        color: Color(0xFFD63C35),
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFE8E5),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  '${analysis.confidence}%',
                  style: const TextStyle(
                    color: Color(0xFFD63C35),
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const SizedBox(height: 12),
          _DetailCard(
            icon: Icons.info_outline_rounded,
            title: 'Analysis details',
            child: Column(
              children: [
                _DetailRow(
                  label: 'Rice field detected',
                  value: analysis.isRiceField ? 'Yes' : 'No',
                ),
                _DetailRow(label: 'Source', value: analysis.source),
                _DetailRow(
                  label: 'Analysis ID',
                  value: analysis.displayAnalysisId,
                ),
                _DetailRow(
                  label: 'Data mode',
                  value: analysis.isLive ? 'Live from Pi' : 'Saved fallback',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailCard extends StatelessWidget {
  const _DetailCard({
    required this.icon,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: const Color(0xFF267A4B), size: 20),
                const SizedBox(width: 9),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 13),
            child,
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFF738077), fontSize: 12),
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
