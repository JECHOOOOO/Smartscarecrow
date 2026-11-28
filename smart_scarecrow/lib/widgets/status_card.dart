import 'package:flutter/material.dart';

class StatusCard extends StatelessWidget {
  final bool online;
  final String mode;

  const StatusCard({super.key, required this.online, required this.mode});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Icon(online ? Icons.cloud_done : Icons.cloud_off, size: 38),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'System Status',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    online ? 'Online' : 'Offline',
                    style: const TextStyle(fontSize: 16),
                  ),
                  Text('Mode: ${mode.isEmpty ? 'Unknown' : mode}'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
