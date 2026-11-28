import 'package:flutter/material.dart';
import '../models/treatment.dart';

/// Markers show elapsed time, not proof of recovery or completed assessments.
class TreatmentDays extends StatelessWidget {
  const TreatmentDays({this.treatment, required this.now, super.key});
  final Treatment? treatment;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final completed = treatment?.elapsedDays(now) ?? 0;
    final started = treatment != null && !now.isBefore(treatment!.sprayedAt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '7-day observation',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Row(
          children: List.generate(7, (index) {
            final day = index + 1;
            final elapsed = started && day <= completed;
            final current = started && day == completed + 1;
            return Expanded(
              child: Semantics(
                label:
                    'Day $day: ${elapsed
                        ? "elapsed"
                        : current
                        ? "current"
                        : "pending"}',
                child: Column(
                  children: [
                    Container(
                      key: Key('treatment-day-$day'),
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: elapsed
                            ? Colors.green.shade700
                            : current
                            ? Colors.amber.shade100
                            : Colors.grey.shade200,
                        border: Border.all(
                          color: current
                              ? Colors.amber.shade800
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$day',
                        style: TextStyle(
                          color: elapsed ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text('Day $day', style: const TextStyle(fontSize: 10)),
                  ],
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 12),
        const Text(
          'Green: elapsed • Amber: current • Gray: pending',
          style: TextStyle(fontSize: 11),
        ),
        const Text(
          'Time progress only; recovery requires a new same-area assessment.',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }
}
