import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../models/connection_alert.dart';
import '../models/crop_analysis.dart';
import '../models/spray_event.dart';
import 'cloud_firestore_service.dart';

const _configuredScarecrowApiUrl = String.fromEnvironment(
  'SCARECROW_API_URL',
  defaultValue: '',
);

const defaultScarecrowApiUrl = String.fromEnvironment(
  'SCARECROW_API_URL',
  defaultValue: 'http://192.168.1.41:8080',
);

String resolveDefaultScarecrowApiUrl({Uri? webBaseUri}) {
  if (_configuredScarecrowApiUrl.isNotEmpty) {
    return _configuredScarecrowApiUrl;
  }
  final base = webBaseUri ?? (kIsWeb ? Uri.base : null);
  if (base != null) {
    final queryApi = base.queryParameters['api']?.trim();
    if (queryApi != null && queryApi.isNotEmpty) {
      final parsed = Uri.tryParse(queryApi);
      if (parsed != null &&
          (parsed.scheme == 'http' || parsed.scheme == 'https') &&
          parsed.host.isNotEmpty) {
        return queryApi.endsWith('/')
            ? queryApi.substring(0, queryApi.length - 1)
            : queryApi;
      }
    }
    if ((base.scheme == 'http' || base.scheme == 'https') &&
        base.port == 8080 &&
        base.host.isNotEmpty) {
      return base.origin;
    }
  }
  return defaultScarecrowApiUrl;
}

class LiveAnalysisService extends ValueNotifier<CropAnalysis> {
  LiveAnalysisService({String? baseUrl, http.Client? client})
    : baseUrl = baseUrl ?? resolveDefaultScarecrowApiUrl(),
      _client = client ?? http.Client(),
      super(CropAnalysis.sample);

  static final instance = LiveAnalysisService();

  String baseUrl;
  final http.Client _client;
  Timer? _timer;
  StreamSubscription<List<CropAnalysis>>? _analysesSub;
  StreamSubscription<Map<String, dynamic>?>? _deviceStateSub;

  bool isConnected = false;
  bool hasCheckedConnection = false;
  bool cloudModeActive = false;
  bool isCloudPiOnline = false;
  DateTime? cloudHeartbeatAt;
  Uint8List? cloudLiveFrameBytes;
  DateTime? cloudLiveFrameAt;

  bool get isEffectivelyConnected => isConnected || isCloudPiOnline;

  Set<String> _alarmedComponents = {};
  List<ConnectionAlert> get connectionAlerts => connectionHealth(
    viaCloud: !isConnected,
    checked: hasCheckedConnection || cloudModeActive,
    piOnline: isEffectivelyConnected,
    telemetry: telemetry,
    firebase: firebaseStatus,
    now: DateTime.now(),
  );
  DateTime? get dhtTimestamp =>
      DateTime.tryParse(telemetry['dht22_readings_at']?.toString() ?? '');

  bool get hasDhtReading =>
      isEffectivelyConnected &&
      telemetry['dht22_online'] == true &&
      telemetry['esp32_online'] != false &&
      sensorIsFresh(
        telemetry['dht22_readings_at'], DateTime.now(), viaCloud: !isConnected,
      );

  String? lastError;
  final List<CropAnalysis> analysisHistory = [];
  String? _uploadId;
  CropAnalysis? _uploadResult;
  String? uploadName;
  bool get awaitingUpload => _uploadId != null && _uploadResult == null;
  CropAnalysis? get uploadResult => _uploadResult;

  void _matchUpload(Iterable<CropAnalysis> reports) {
    if (_uploadId == null) return;
    for (final report in reports) {
      if (report.uploadId == _uploadId) {
        if (_uploadResult == null || report.imageBytes != null) {
          _uploadResult = report;
        }
        break;
      }
    }
  }

  void _selectUpload(String id, String name) {
    _uploadId = id;
    uploadName = name;
    _uploadResult = null;
    _matchUpload(analysisHistory);
    notifyListeners();
  }

  void showLatestReport() {
    _uploadId = null;
    uploadName = null;
    _uploadResult = null;
    notifyListeners();
  }
  final List<Map<String, dynamic>> monitoringHistory = [];
  Map<String, dynamic> telemetry = {};
  DateTime? lastSeen;
  DateTime? _lastSnapshot;
  bool _refreshing = false;
  bool hasPersistentHistory = false;
  Map<String, dynamic> firebaseStatus = {};
  List<SprayEvent> sprayHistory = [];
  bool sprayHistoryConfigured = false;
  DateTime? _lastCloudRefresh;

  void setBaseUrl(String newUrl) {
    final trimmed = newUrl.trim();
    if (trimmed.isEmpty) return;
    final normalized = trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
    if (normalized == baseUrl) return;
    baseUrl = normalized;
    isConnected = false;
    hasCheckedConnection = false;
    lastError = null;
    telemetry = {};
    liveDetections = {};
    _lastCloudRefresh = null;
    notifyListeners();
    unawaited(refresh());
  }

  void start() {
    if (_timer != null) return;
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(refresh());
    });
  }

  void startCloudSync() {
    if (cloudModeActive) return;
    cloudModeActive = true;
    _analysesSub = cloudFirestoreService.streamAnalyses().listen(
      (records) {
        firebaseStatus = {
          'connected': true,
          'project_id': 'scarecrowapi-9d4ad',
          'synced_records': records.length,
          'checked_at': DateTime.now().toIso8601String(),
        };
        if (records.isNotEmpty) {
          _matchUpload(records);
          final merged =
              <String, CropAnalysis>{
                  for (final item in analysisHistory) item.analysisId: item,
                  for (final item in records) item.analysisId: item,
                }.values.toList()
                ..sort((a, b) => b.analyzedAt.compareTo(a.analyzedAt));
          analysisHistory
            ..clear()
            ..addAll(merged.take(500));
          hasPersistentHistory = true;
          final newest = analysisHistory.first;
          if (!value.isLive ||
              newest.analyzedAt.isAfter(value.analyzedAt) ||
              (newest.analysisId == value.analysisId &&
                  value.imageBytes == null &&
                  newest.imageBytes != null)) {
            value = newest;
          }
        }
        notifyListeners();
      },
      onError: (_) {
        firebaseStatus = {
          'connected': false,
          'project_id': 'scarecrowapi-9d4ad',
          'checked_at': DateTime.now().toIso8601String(),
        };
        notifyListeners();
      },
    );

    _deviceStateSub = cloudFirestoreService.streamDeviceState().listen(
      (data) {
        if (data == null) return;
        DateTime? hb;
        final rawTs = data['heartbeat_at'];
        if (rawTs is Timestamp) {
          hb = rawTs.toDate();
        } else if (data['heartbeat_iso'] is String) {
          hb = DateTime.tryParse(data['heartbeat_iso'] as String);
        }
        cloudHeartbeatAt = hb;
        final now = DateTime.now();
        isCloudPiOnline =
            hb != null &&
            !hb.isAfter(now.add(const Duration(minutes: 1))) &&
            now.difference(hb) < const Duration(minutes: 3);
        if (hb != null && (lastSeen == null || hb.isAfter(lastSeen!))) {
          lastSeen = hb;
        }

        if (!isConnected) {
          final rawTelemetry = data['telemetry'];
          if (rawTelemetry is Map) {
            telemetry = Map<String, dynamic>.from(rawTelemetry);
          }
          final rawDet = data['detections'];
          if (rawDet is Map) {
            liveDetections = Map<String, dynamic>.from(rawDet);
          }
        }

        final frameB64 = data['live_frame_jpeg_base64'];
        if (frameB64 is String && frameB64.isNotEmpty) {
          try {
            cloudLiveFrameBytes = base64Decode(frameB64);
            cloudLiveFrameAt = DateTime.tryParse(
              data['live_frame_at']?.toString() ?? '',
            );
          } catch (_) {
            // Keep previous valid frame if decode fails.
          }
        }

        firebaseStatus = {
          ...firebaseStatus,
          'connected': true,
          'project_id': 'scarecrowapi-9d4ad',
          'checked_at': DateTime.now().toIso8601String(),
        };
        notifyListeners();
      },
      onError: (_) {
        isCloudPiOnline = false;
        notifyListeners();
      },
    );
  }

  void stopCloudSync() {
    cloudModeActive = false;
    isCloudPiOnline = false;
    cloudLiveFrameBytes = null;
    cloudLiveFrameAt = null;
    _analysesSub?.cancel();
    _analysesSub = null;
    _deviceStateSub?.cancel();
    _deviceStateSub = null;
    notifyListeners();
  }

  Future<void> requestCloudLiveBoost() async {
    if (!cloudModeActive) return;
    await cloudFirestoreService.sendCommand(type: 'cloud_stream_ping');
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      // Refresh cloud heartbeat freshness even if LAN polling fails.
      if (cloudHeartbeatAt != null) {
        final now = DateTime.now();
        isCloudPiOnline =
            !cloudHeartbeatAt!.isAfter(now.add(const Duration(minutes: 1))) &&
            now.difference(cloudHeartbeatAt!) < const Duration(minutes: 3);
      }

      final separator = baseUrl.contains('?') ? '&' : '?';
      final uri = Uri.parse(
        '$baseUrl/latest.json${separator}t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final response = await _client
          .get(uri)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw StateError('Live feed returned HTTP ${response.statusCode}.');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Live feed is not a JSON object.');
      }
      final result = CropAnalysis.fromLiveJson(decoded, baseUrl: baseUrl);
      _matchUpload([result]);
      isConnected = true;
      lastError = null;
      lastSeen = DateTime.now();
      if (_lastCloudRefresh == null ||
          DateTime.now().difference(_lastCloudRefresh!) >=
              const Duration(seconds: 30)) {
        _lastCloudRefresh = DateTime.now();
        await refreshCloudHistory();
      }
      if (!analysisHistory.any(
        (item) => item.analysisId == result.analysisId,
      )) {
        analysisHistory.insert(0, result);
        if (analysisHistory.length > 500) analysisHistory.removeLast();
      }
      try {
        final response = await _client
            .get(
              Uri.parse(
                '$baseUrl/telemetry.json${separator}t=${DateTime.now().millisecondsSinceEpoch}',
              ),
            )
            .timeout(const Duration(seconds: 3));
        if (response.statusCode == 200) {
          final payload = jsonDecode(utf8.decode(response.bodyBytes));
          if (payload is Map<String, dynamic>) telemetry = payload;
        }
      } catch (_) {
        // Keep last known component configuration; an old heartbeat becomes stale.
      }
      if (_lastSnapshot == null ||
          DateTime.now().difference(_lastSnapshot!) >=
              const Duration(minutes: 30)) {
        _lastSnapshot = DateTime.now();
        final dhtFresh = hasDhtReading;
        monitoringHistory.insert(0, {
          'recorded_at': _lastSnapshot!.toIso8601String(),
          'classification': result.classification,
          'analysis_id': result.analysisId,
          'temperature': dhtFresh ? telemetry['temperature'] : null,
          'humidity': dhtFresh ? telemetry['humidity'] : null,
          'readings_at': dhtFresh ? telemetry['dht22_readings_at'] : null,
        });
        if (monitoringHistory.length > 500) monitoringHistory.removeLast();
      }
      value = result;
    } catch (error) {
      isConnected = false;
      lastError = error.toString();
      notifyListeners();
    } finally {
      _refreshing = false;
      hasCheckedConnection = true;
      final failures = connectionAlerts
          .where((item) => item.requiresAttention)
          .map((item) => item.component)
          .toSet();
      if (failures.difference(_alarmedComponents).isNotEmpty) {
        // Foreground system sound only; no background push notification claim.
        unawaited(SystemSound.play(SystemSoundType.alert).catchError((_) {}));
      }
      _alarmedComponents = failures;
      notifyListeners();
    }
  }

  bool get isCameraOnline {
    if (!isEffectivelyConnected) return false;
    final readingsAt = DateTime.tryParse(
      telemetry['readings_at']?.toString() ?? '',
    );
    if (readingsAt == null) return false;
    final now = DateTime.now();
    final fresh =
        !readingsAt.isAfter(now.add(const Duration(minutes: 1))) &&
        now.difference(readingsAt) < const Duration(minutes: 5);
    return fresh && telemetry['camera_online'] == true;
  }

  String liveCameraUrl(int tick) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return '$base/camera/live.jpg?t=$tick';
  }

  String liveCameraStreamUrl(int tick) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return '$base/camera/stream?t=$tick';
  }

  Map<String, dynamic> liveDetections = {};

  Future<Map<String, dynamic>?> fetchLiveDetections() async {
    if (!isConnected) {
      return liveDetections.isNotEmpty ? liveDetections : null;
    }
    try {
      final base = baseUrl.endsWith('/')
          ? baseUrl.substring(0, baseUrl.length - 1)
          : baseUrl;
      final response = await _client
          .get(
            Uri.parse(
              '$base/camera/detections.json?t=${DateTime.now().millisecondsSinceEpoch}',
            ),
          )
          .timeout(const Duration(seconds: 2));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) {
          liveDetections = decoded;
          return decoded;
        }
      }
    } catch (_) {
      // Optional detector feed; ignore transient timeouts.
    }
    return null;
  }

  Future<String> triggerCameraCapture() async {
    if (!isConnected && cloudModeActive) {
      await cloudFirestoreService.sendCommand(type: 'capture_analyze');
      return 'Capture request sent via Cloud Firestore.';
    }
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final response = await _client
        .post(Uri.parse('$base/api/capture'))
        .timeout(const Duration(seconds: 8));
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode == 200 &&
        decoded is Map<String, dynamic> &&
        decoded['ok'] == true) {
      return decoded['message']?.toString() ??
          'Captured frame queued for Gemini analysis.';
    }
    final error = decoded is Map<String, dynamic>
        ? decoded['error']?.toString()
        : null;
    throw StateError(error ?? 'Capture failed (HTTP ${response.statusCode}).');
  }

  Future<String> uploadImageForAnalysis(
    Uint8List bytes, {
    required String filename,
    required String mimeType,
  }) async {
    if (!isConnected && cloudModeActive) {
      if (bytes.length > 500 * 1024) {
        throw StateError(
          'Cloud upload limit is 500 KB per image (use a smaller/compressed JPG on Mobile Data).',
        );
      }
      final b64 = base64Encode(bytes);
      final id = await cloudFirestoreService.sendCommand(
        type: 'upload_analyze',
        imageBase64: b64,
        filename: filename,
      );
      _selectUpload(id, filename);
      return 'Image queued for analysis.';
    }
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final response = await _client
        .post(
          Uri.parse('$base/api/upload'),
          headers: {'Content-Type': mimeType},
          body: bytes,
        )
        .timeout(const Duration(seconds: 20));
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode == 200 &&
        decoded is Map<String, dynamic> &&
        decoded['ok'] == true) {
      final id = decoded['upload_id'];
      if (id is! String || id.isEmpty) {
        throw StateError('Upload received without a tracking ID. Check History.');
      }
      _selectUpload(id, filename);
      return decoded['message']?.toString() ??
          'Image ($filename) uploaded for Gemini analysis.';
    }
    final error = decoded is Map<String, dynamic>
        ? decoded['error']?.toString()
        : null;
    throw StateError(error ?? 'Upload failed (HTTP ${response.statusCode}).');
  }

  @override
  void dispose() {
    _timer?.cancel();
    _analysesSub?.cancel();
    _deviceStateSub?.cancel();
    _client.close();
    super.dispose();
  }

  Future<void> refreshCloudHistory() async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/spray_history.json'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        final payload = jsonDecode(utf8.decode(response.bodyBytes));
        if (payload is! List) {
          throw const FormatException('Invalid spray history');
        }
        final events = payload
            .map(
              (item) =>
                  SprayEvent.fromJson(Map<String, dynamic>.from(item as Map)),
            )
            .toList();
        final unique =
            {for (final event in events) event.id: event}.values.toList()
              ..sort((a, b) => b.completedAt.compareTo(a.completedAt));
        sprayHistory = unique.take(500).toList();
        sprayHistoryConfigured = true;
      }
    } catch (_) {
      // Never fabricate completion from a request, timeout, or malformed event.
    }
    try {
      final response = await _client
          .get(
            Uri.parse(
              '$baseUrl/history.json?t=${DateTime.now().millisecondsSinceEpoch}',
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final payload = jsonDecode(utf8.decode(response.bodyBytes));
        if (payload is List) {
          final records = payload
              .map(
                (item) => CropAnalysis.fromLiveJson(
                  Map<String, dynamic>.from(item as Map),
                  baseUrl: baseUrl,
                ),
              )
              .toList();
          _matchUpload(records);
          final merged =
              <String, CropAnalysis>{
                  for (final item in analysisHistory) item.analysisId: item,
                  for (final item in records) item.analysisId: item,
                }.values.toList()
                ..sort((a, b) => b.analyzedAt.compareTo(a.analyzedAt));
          analysisHistory
            ..clear()
            ..addAll(merged.take(500));
          hasPersistentHistory = true;
        }
      }
      final status = await _client
          .get(
            Uri.parse(
              '$baseUrl/firebase_status.json?t=${DateTime.now().millisecondsSinceEpoch}',
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (status.statusCode == 200) {
        final payload = jsonDecode(utf8.decode(status.bodyBytes));
        if (payload is Map<String, dynamic>) firebaseStatus = payload;
      }
    } catch (_) {
      // Cloud-history availability does not invalidate a valid latest Pi result.
    }
  }
}

final liveAnalysisService = LiveAnalysisService.instance;
