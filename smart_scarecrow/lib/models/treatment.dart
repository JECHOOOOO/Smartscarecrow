/// A treatment starts only from a confirmed spray event, never from an AI alert.
class Treatment {
  const Treatment({required this.area, required this.sprayedAt, this.days = 7})
    : assert(days > 0);
  final String area;
  final DateTime sprayedAt;
  final int days;

  int elapsedDays(DateTime now) =>
      (now.difference(sprayedAt).inHours ~/ 24).clamp(0, days);
  int daysRemaining(DateTime now) => days - elapsedDays(now);
  double progress(DateTime now) => elapsedDays(now) / days;
  String status(DateTime now) =>
      daysRemaining(now) == 0 ? 'Ready for Reassessment' : 'Monitoring';
  bool blocksRepeat(String detectedArea, DateTime now) =>
      detectedArea == area && daysRemaining(now) > 0;
}
