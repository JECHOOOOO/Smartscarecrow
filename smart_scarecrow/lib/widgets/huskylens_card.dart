import 'dart:async';
import 'package:flutter/material.dart';
import '../services/live_analysis_service.dart';

class HuskyLensCard extends StatefulWidget {
  const HuskyLensCard({required this.service, super.key});
  final LiveAnalysisService service;

  @override
  State<HuskyLensCard> createState() => _HuskyLensCardState();
}

class _HuskyLensCardState extends State<HuskyLensCard> {
  Timer? _expiry;
  DateTime? _shown;

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final data = service.telemetry;
    final now = DateTime.now();
    bool bird(dynamic ids) => ids is List && ids.contains(1);
    final current = bird(data['huskylens_ids']);
    final last = bird(data['huskylens_last_ids']);
    // A single Pi-issued timestamp identifies the same alarm across LAN and cloud.
    final raw = data.containsKey('bird_alert_at')
        ? data['bird_alert_at']
        : current
        ? data['huskylens_readings_at']
        : last
        ? data['huskylens_last_at']
        : null;
    final stamp = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    final ageLimit = Duration(seconds: service.isConnected ? 6 : 25);
    if (!service.isEffectivelyConnected ||
        data['esp32_online'] == false ||
        data['huskylens_online'] != true ||
        data['huskylens_learned'] == 0 ||
        stamp == null ||
        stamp.isAfter(now.add(const Duration(seconds: 2))) ||
        now.difference(stamp) >= ageLimit) {
      _expiry?.cancel();
      return const SizedBox.shrink();
    }
    if (_shown == null || stamp.difference(_shown!) >= const Duration(seconds: 15)) {
      _expiry?.cancel();
      _shown = stamp;
      _expiry = Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() {});
      });
    }
    if (_expiry?.isActive != true) return const SizedBox.shrink();

    final rawZone = data['huskylens_zone'];
    final zone = rawZone is String ? rawZone.trim() : '';
    final hasZone = !{
      '',
      'unknown',
      'unassigned',
      'none',
      'n/a',
      'null',
      '-',
    }.contains(zone.toLowerCase());
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF7E5),
          border: Border.all(color: const Color(0xFFE8BE67)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.notifications_active_rounded,
              color: Color(0xFF935100),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                hasZone ? 'Bird detected · $zone' : 'Bird detected',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF573300),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _shown!.toString().substring(11, 19),
              style: const TextStyle(color: Color(0xFF704B19)),
            ),
          ],
        ),
      ),
    );
  }
}
