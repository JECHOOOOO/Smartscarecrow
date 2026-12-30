import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

class CropAnalysis {
  const CropAnalysis({
    required this.analysisId,
    this.uploadId,
    this.zone,
    this.imageAsset,
    this.imageUrl,
    this.imageBytes,
    required this.isRiceField,
    required this.classification,
    required this.confidence,
    required this.reason,
    required this.visibleEvidence,
    required this.source,
    required this.analyzedAt,
    this.capturedAt,
    this.captureClock,
    this.hybrid = const {},
    this.isLive = false,
  });

  final String analysisId;
  final String? uploadId;
  final String? zone;
  String get displayAnalysisId => readableId(analysisId);

  static String readableId(String id) {
    if (id.length < 10) return id.toUpperCase();
    final compact = id.substring(0, 10).toUpperCase();
    return '${compact.substring(0, 4)}-${compact.substring(4, 8)}-${compact.substring(8)}';
  }

  final String? imageAsset;
  final String? imageUrl;
  final Uint8List? imageBytes;
  final bool isRiceField;
  final String classification;
  final int confidence;
  final String reason;
  final List<String> visibleEvidence;
  final String source;
  final DateTime analyzedAt;
  final DateTime? capturedAt;
  final Map<String, dynamic> hybrid;
  final String? captureClock;
  String get captureLabel => captureClock == 'unverified'
      ? 'Captured (time unverified)'
      : captureClock == 'estimated'
      ? 'Captured (estimated)'
      : 'Captured';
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
      zone: json['zone']?.toString(),
      uploadId: json['upload_id'] as String?,
      imageUrl: Uri.parse(base).resolve(imagePath).toString(),
      isRiceField: isRiceField,
      classification: classification,
      confidence: confidence,
      reason: json['reason'] as String,
      visibleEvidence: evidence.map((item) => item.toString()).toList(),
      source: json['source']?.toString() ?? 'Raspberry Pi · Gemini Vision',
      capturedAt: DateTime.tryParse(json['captured_at']?.toString() ?? ''),
      hybrid: json['hybrid'] is Map
          ? Map<String, dynamic>.from(json['hybrid'])
          : const {},
      captureClock: json['capture_clock'] as String?,
      analyzedAt:
          DateTime.tryParse(json['analyzed_at']?.toString() ?? '') ??
          DateTime.now(),
      isLive: true,
    );
  }

  factory CropAnalysis.fromFirestoreMap(
    Map<String, dynamic> data, {
    required String docId,
  }) {
    const classifications = {
      'HEALTHY',
      'PEST_INFESTED',
      'HARVESTING',
      'INVALID_IMAGE',
    };
    final classification = data['classification']?.toString() ?? '';
    final rawConf = data['confidence'];
    final confidence = rawConf is num ? rawConf.round() : -1;
    final isRiceField = data['is_rice_field'];
    final evidence = data['visible_evidence'];
    if (!classifications.contains(classification) ||
        confidence < 0 ||
        confidence > 100 ||
        isRiceField is! bool ||
        evidence is! List ||
        data['reason'] is! String) {
      throw const FormatException('Invalid Firestore crop-analysis document.');
    }
    if ((classification == 'INVALID_IMAGE') == isRiceField) {
      throw const FormatException('Contradictory rice-field classification.');
    }

    DateTime analyzedAt = DateTime.now();
    final rawDate = data['analyzed_at'];
    if (rawDate is Timestamp) {
      analyzedAt = rawDate.toDate();
    } else if (rawDate is String) {
      analyzedAt = DateTime.tryParse(rawDate) ?? DateTime.now();
    }

    Uint8List? previewBytes;
    final b64 = data['preview_jpeg_base64'];
    if (b64 is String && b64.isNotEmpty) {
      try {
        previewBytes = base64Decode(b64);
      } catch (_) {
        previewBytes = null;
      }
    }

    return CropAnalysis(
      analysisId: data['analysis_id']?.toString() ?? docId,
      zone: data['zone']?.toString(),
      uploadId: data['upload_id'] as String?,
      imageBytes: previewBytes,
      isRiceField: isRiceField,
      classification: classification,
      confidence: confidence,
      reason: data['reason'] as String,
      visibleEvidence: evidence.map((item) => item.toString()).toList(),
      source: 'Cloud Firestore · Gemini Vision',
      capturedAt: data['captured_at'] is Timestamp
          ? (data['captured_at'] as Timestamp).toDate()
          : DateTime.tryParse(data['captured_at']?.toString() ?? ''),
      hybrid: data['hybrid'] is Map
          ? Map<String, dynamic>.from(data['hybrid'])
          : const {},
      captureClock: data['capture_clock'] as String?,
      analyzedAt: analyzedAt,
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
