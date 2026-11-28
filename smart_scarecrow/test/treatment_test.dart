import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/models/treatment.dart';

void main() {
  test('same-area detection does not restart a confirmed treatment', () {
    final start = DateTime(2026, 9, 17, 10);
    final treatment = Treatment(area: 'A', sprayedAt: start);
    final yesterday = start.add(const Duration(days: 1));
    expect(treatment.elapsedDays(yesterday), 1);
    expect(treatment.daysRemaining(yesterday), 6);
    expect(treatment.status(yesterday), 'Monitoring');
    expect(treatment.blocksRepeat('A', yesterday), isTrue);
    expect(treatment.blocksRepeat('B', yesterday), isFalse);
    expect(
      treatment.status(start.add(const Duration(days: 7))),
      'Ready for Reassessment',
    );
    expect(
      treatment.blocksRepeat('A', start.add(const Duration(days: 7))),
      isFalse,
    );
  });
  test(
    'seven-day progress has exact 24-hour boundaries and no protected state',
    () {
      final start = DateTime(2026, 9, 17, 10);
      final treatment = Treatment(area: 'A', sprayedAt: start);
      expect(treatment.elapsedDays(start.subtract(const Duration(days: 1))), 0);
      expect(treatment.elapsedDays(start.add(const Duration(hours: 23))), 0);
      for (var day = 1; day <= 7; day++) {
        expect(treatment.elapsedDays(start.add(Duration(days: day))), day);
        expect(
          treatment.daysRemaining(start.add(Duration(days: day))),
          7 - day,
        );
      }
      expect(treatment.progress(start.add(const Duration(days: 8))), 1);
      expect(
        treatment.status(start.add(const Duration(days: 8))),
        'Ready for Reassessment',
      );
    },
  );
}
