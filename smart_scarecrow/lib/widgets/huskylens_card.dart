import 'package:flutter/material.dart';
import '../models/connection_alert.dart';
import '../services/husky_labels.dart'
    if (dart.library.js_interop) '../services/husky_labels_web.dart';
import '../services/live_analysis_service.dart';

class HuskyLensCard extends StatefulWidget {
  const HuskyLensCard({required this.service, super.key});
  final LiveAnalysisService service;

  @override
  State<HuskyLensCard> createState() => _HuskyLensCardState();
}

class _HuskyLensCardState extends State<HuskyLensCard> {
  static const classes = [
    'Unassigned',
    'Person',
    'Bird',
    'Cat',
    'Dog',
    'Cow',
    'Horse',
    'Sheep',
    'Other',
  ];
  final _labels = <String, String>{};
  bool _persistent = true;

  String keyFor(int id) => 'husky.object.${widget.service.baseUrl}.$id';

  String label(int id) {
    if (id == 0) return 'Unmarked object';
    final key = keyFor(id);
    final value = _labels[key] ?? loadLabel(key);
    return classes.contains(value) && value != classes.first
        ? '$value · ID $id'
        : 'ID $id';
  }

  String summary(List<int> ids) => ids
      .toSet()
      .map((id) {
        final n = ids.where((i) => id == i).length;
        return n == 1 ? label(id) : '${label(id)} × $n';
      })
      .join('    ');

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final data = service.telemetry;
    final now = DateTime.now();
    final stamp = DateTime.tryParse(
      '${data['huskylens_readings_at']}',
    )?.toLocal();
    final online =
        service.isEffectivelyConnected &&
        data['esp32_online'] != false &&
        data['huskylens_online'] == true &&
        sensorIsFresh(stamp, now, viaCloud: !service.isConnected);
    final count = data['huskylens_learned'];
    final learned = count is int && count >= 0 && count <= 20 ? count : 0;
    List<int> ids(String field) {
      final raw = data[field];
      return raw is List
          ? raw
                .whereType<int>()
                .where((id) => id >= 0 && id <= learned)
                .take(32)
                .toList()
          : [];
    }

    final current = ids('huskylens_ids');
    final last = ids('huskylens_last_ids');
    final lastAt = DateTime.tryParse('${data['huskylens_last_at']}')?.toLocal();
    final recent =
        online &&
        stamp != null &&
        now.difference(stamp) < const Duration(seconds: 12);
    final small = Theme.of(context).textTheme.bodySmall;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.center_focus_strong,
                  color: online ? Colors.green.shade800 : Colors.blueGrey,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'HuskyLens',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                Text(online ? 'Connected' : 'Waiting', style: small),
              ],
            ),
            const SizedBox(height: 8),
            if (!online)
              Text(
                data['huskylens_online'] == false &&
                        service.isEffectivelyConnected
                    ? 'No signal. Check I2C mode and the ESP32 connection.'
                    : 'Waiting for a fresh reading from the ESP32.',
              )
            else ...[
              Text(
                'Object Recognition  ·  ${stamp.toString().substring(11, 19)}  ·  ${service.isConnected ? "Pi" : "Cloud"}',
                style: small,
              ),
              const SizedBox(height: 6),
              Text(
                !recent
                    ? 'Waiting for the next update'
                    : current.isEmpty
                    ? 'No objects in view'
                    : summary(current),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if ((!recent || !current.any((id) => id > 0)) &&
                  last.isNotEmpty &&
                  lastAt != null)
                Text(
                  'Last marked object  ·  ${summary(last)}  ·  ${lastAt.toString().split(".").first}',
                  style: small,
                ),
              if (learned == 0 || current.contains(0)) ...[
                const SizedBox(height: 8),
                const Text(
                  'Center the target on the HuskyLens and press Learn. Match its ID to the name shown on the screen.',
                ),
              ],
              if (learned > 0)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Match IDs to labels'),
                  children: [
                    Text(
                      _persistent
                          ? 'Labels are local to this browser. Check them again after relearning objects.'
                          : 'Labels are available in this session only.',
                      style: small,
                    ),
                    for (int id = 1; id <= learned; id++)
                      Row(
                        children: [
                          Expanded(child: Text('ID $id')),
                          DropdownButton<String>(
                            value: classes.firstWhere(
                              (c) => label(id) == '$c · ID $id',
                              orElse: () => classes.first,
                            ),
                            items: [
                              for (final name in classes)
                                DropdownMenuItem(
                                  value: name,
                                  child: Text(name),
                                ),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() {
                                _labels[keyFor(id)] = value;
                                _persistent = saveLabel(keyFor(id), value);
                              });
                            },
                          ),
                        ],
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
