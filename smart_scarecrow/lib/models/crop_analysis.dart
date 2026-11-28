class CropAnalysis {
  const CropAnalysis({
    required this.analysisId,
    this.imageAsset,
    this.imageUrl,
    required this.isRiceField,
    required this.classification,
    required this.confidence,
    required this.reason,
    required this.visibleEvidence,
    required this.source,
    required this.analyzedAt,
    this.isLive = false,
  });

  final String analysisId;
  String get displayAnalysisId => readableId(analysisId);

  static String readableId(String id) {
    if (id.length < 10) return id.toUpperCase();
    final compact = id.substring(0, 10).toUpperCase();
    return '${compact.substring(0, 4)}-${compact.substring(4, 8)}-${compact.substring(8)}';
  }

  final String? imageAsset;
  final String? imageUrl;
  final bool isRiceField;
  final String classification;
  final int confidence;
  final String reason;
  final List<String> visibleEvidence;
  final String source;
  final DateTime analyzedAt;
  final bool isLive;

  factory CropAnalysis.fromLiveJson(
    Map<String, dynamic> json, {
    required String baseUrl,
  }) {
    const classifications = {
      'HEALTHY',
      'PEST_INFESTED',
      'HARVESTING',
      'INVALID_IMAGE',
    };
    final classification = json['classification'];
    final confidence = json['confidence'];
    final isRiceField = json['is_rice_field'];
    final evidence = json['visible_evidence'];
    final imagePath = json['image_path'];
    if (json['analysis_id'] is! String ||
        classification is! String ||
        !classifications.contains(classification) ||
        confidence is! int ||
        confidence < 0 ||
        confidence > 100 ||
        isRiceField is! bool ||
        evidence is! List ||
        imagePath is! String ||
        json['reason'] is! String) {
      throw const FormatException('Invalid live crop-analysis response.');
    }
    if ((classification == 'INVALID_IMAGE') == isRiceField) {
      throw const FormatException('Contradictory rice-field classification.');
    }
    final base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    return CropAnalysis(
      analysisId: json['analysis_id'] as String,
      imageUrl: Uri.parse(base).resolve(imagePath).toString(),
      isRiceField: isRiceField,
      classification: classification,
      confidence: confidence,
      reason: json['reason'] as String,
      visibleEvidence: evidence.map((item) => item.toString()).toList(),
      source: json['source']?.toString() ?? 'Raspberry Pi · Gemini Vision',
      analyzedAt:
          DateTime.tryParse(json['analyzed_at']?.toString() ?? '') ??
          DateTime.now(),
      isLive: true,
    );
  }

  static final sample = CropAnalysis(
    analysisId: 'local-gemini-test-001',
    imageAsset: 'assets/images/iloiloantique-damage-13-02-24-1.jpg',
    isRiceField: true,
    classification: 'PEST_INFESTED',
    confidence: 95,
    reason:
        'The rice field has a large, irregular brown and damaged area that contrasts with the healthier green crop around it.',
    visibleEvidence: const [
      'Large irregular brown patch among standing rice plants',
      'Uneven crop discoloration compared with the greener field edge',
    ],
    source: 'Raspberry Pi · Gemini Vision',
    analyzedAt: DateTime(2026, 9, 15, 10, 40),
  );
}
