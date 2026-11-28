class PestDetection {
  final bool detected;
  final String pestType;
  final dynamic confidence;
  final dynamic angle;
  final String imageUrl;
  final String timestamp;

  const PestDetection({
    required this.detected,
    required this.pestType,
    required this.confidence,
    required this.angle,
    required this.imageUrl,
    required this.timestamp,
  });

  factory PestDetection.fromMap(Map<dynamic, dynamic>? data) {
    return PestDetection(
      detected: data?['detected'] == true,
      pestType: data?['pestType']?.toString() ?? '',
      confidence: data?['confidence'],
      angle: data?['angle'],
      imageUrl: data?['imageUrl']?.toString() ?? '',
      timestamp: data?['timestamp']?.toString() ?? '',
    );
  }
}
