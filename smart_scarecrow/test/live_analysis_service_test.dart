import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_scarecrow/models/crop_analysis.dart';
import 'package:smart_scarecrow/services/live_analysis_service.dart';

Map<String, dynamic> livePayload() => {
  'analysis_id': 'live-001',
  'is_rice_field': true,
  'classification': 'HARVESTING',
  'confidence': 96,
  'reason': 'Golden mature rice is visible.',
  'visible_evidence': ['Full bent grain heads'],
  'image_path': 'images/live-001.jpg',
  'source': 'Raspberry Pi · Gemini Vision',
  'analyzed_at': '2026-09-15T10:00:00Z',
};

void main() {
  test('only the requested upload stays selected across camera updates', () async {
    var response = livePayload();
    var requestId = 'my-upload';
    final service = LiveAnalysisService(
      baseUrl: 'http://pi:8080',
      client: MockClient((request) async {
        final body = switch (request.url.path) {
          '/api/upload' => {'ok': true, 'upload_id': requestId},
          '/history.json' => [],
          '/latest.json' => response,
          _ => <String, dynamic>{},
        };
        return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
      }),
    );
    addTearDown(service.dispose);
    Future<String> upload() => service.uploadImageForAnalysis(
      Uint8List(10), filename: 'rice.jpg', mimeType: 'image/jpeg',
    );
    await upload();
    await service.refresh();
    expect(service.awaitingUpload, isTrue);
    response = livePayload()..['upload_id'] = 'another-client';
    await service.refresh();
    expect(service.uploadResult, isNull);
    response = livePayload()..['upload_id'] = requestId;
    await service.refresh();
    response = livePayload()..['analysis_id'] = 'camera';
    await service.refresh();
    expect(service.value.analysisId, 'camera');
    expect(service.uploadResult?.uploadId, 'my-upload');
    requestId = 'second';
    await upload();
    expect(service.awaitingUpload, isTrue);
    expect(service.uploadResult, isNull);
    service.showLatestReport();
    expect(service.awaitingUpload, isFalse);
    expect(service.uploadName, isNull);
  });
  test('loads saved history without invoking an AI endpoint', () async {
    final old = livePayload()..['analysis_id'] = 'old-001';
    final client = MockClient((request) async {
      final body = switch (request.url.path) {
        '/history.json' => [old],
        '/firebase_status.json' => {
          'connected': true,
          'project_id': 'scarecrowapi-9d4ad',
        },
        _ => livePayload(),
      };
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final service = LiveAnalysisService(
      baseUrl: 'http://pi:8080',
      client: client,
    );
    await service.refresh();
    expect(service.hasPersistentHistory, isTrue);
    expect(
      service.analysisHistory.map((item) => item.analysisId),
      containsAll(['old-001', 'live-001']),
    );
    expect(service.firebaseStatus['project_id'], 'scarecrowapi-9d4ad');
    service.dispose();
  });
  test('parses a valid live analysis and resolves its image URL', () {
    final analysis = CropAnalysis.fromLiveJson(
      livePayload(),
      baseUrl: 'http://192.168.1.41:8080',
    );

    expect(analysis.classification, 'HARVESTING');
    expect(analysis.confidence, 96);
    expect(analysis.isLive, isTrue);
    expect(analysis.imageUrl, 'http://192.168.1.41:8080/images/live-001.jpg');
  });

  test('rejects a contradictory invalid-image response', () {
    final payload = livePayload()
      ..['classification'] = 'INVALID_IMAGE'
      ..['is_rice_field'] = true;

    expect(
      () => CropAnalysis.fromLiveJson(
        payload,
        baseUrl: 'http://192.168.1.41:8080',
      ),
      throwsFormatException,
    );
  });

  test('refresh updates the notifier from the Pi HTTP response', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode(livePayload()),
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    final service = LiveAnalysisService(
      baseUrl: 'http://192.168.1.41:8080',
      client: client,
    );

    await service.refresh();

    expect(service.isConnected, isTrue);
    expect(service.value.analysisId, 'live-001');
    service.dispose();
  });
}
