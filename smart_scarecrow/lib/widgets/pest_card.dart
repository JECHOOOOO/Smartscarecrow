import 'package:flutter/material.dart';

class PestCard extends StatelessWidget {
  final bool detected;
  final String pestType;
  final dynamic confidence;
  final dynamic angle;

  const PestCard({
    super.key,
    required this.detected,
    required this.pestType,
    required this.confidence,
    required this.angle,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Pest Detection',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text(
              detected ? 'Pest Detected' : 'No Pest Detected',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            if (detected) ...[
              const SizedBox(height: 8),
              Text('Type: ${pestType.isEmpty ? 'Unknown' : pestType}'),
              Text('Confidence: ${confidence ?? 'Unknown'}'),
              Text('Angle: ${angle ?? 'Unknown'}°'),
            ],
          ],
        ),
      ),
    );
  }
}
