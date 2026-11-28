class SprayEvent {
  const SprayEvent({
    required this.id,
    required this.area,
    required this.analysisId,
    required this.completedAt,
  });
  final String id, area, analysisId;
  final DateTime completedAt;
  factory SprayEvent.fromJson(Map<String, dynamic> json) {
    final date = DateTime.tryParse(json['completed_at']?.toString() ?? '');
    if (json['status'] != 'completed' ||
        json['hardware_confirmed'] != true ||
        date == null ||
        date.isAfter(DateTime.now()) ||
        ['event_id', 'area_id', 'analysis_id'].any(
          (key) => json[key] is! String || (json[key] as String).trim().isEmpty,
        )) {
      throw const FormatException('Unconfirmed or invalid spray event');
    }
    return SprayEvent(
      id: json['event_id'],
      area: json['area_id'],
      analysisId: json['analysis_id'],
      completedAt: date,
    );
  }
}
