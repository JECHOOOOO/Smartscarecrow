import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';

import '../models/crop_analysis.dart';
import '../models/connection_alert.dart';
import '../models/spray_event.dart';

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
  Timer? _timer;
  bool isConnected = false;
  bool hasCheckedConnection = false;
  Set<String> _alarmedComponents = {};
  List<ConnectionAlert> get connectionAlerts => connectionHealth(
    checked: hasCheckedConnection,
    piOnline: isConnected,
    telemetry: telemetry,
    firebase: firebaseStatus,
    now: DateTime.now(),
  );
  String? lastError;
  final List<CropAnalysis> analysisHistory = [];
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

  void start() {
    if (_timer != null) return;
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(refresh());
    });
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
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
            .get(Uri.parse('$baseUrl/telemetry.json'))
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
        final readingsAt = DateTime.tryParse(
          telemetry['readings_at']?.toString() ?? '',
        );
        final fresh =
            readingsAt != null &&
            DateTime.now().difference(readingsAt).inSeconds >= 0 &&
            DateTime.now().difference(readingsAt) < const Duration(minutes: 5);
        monitoringHistory.insert(0, {
          'recorded_at': _lastSnapshot!.toIso8601String(),
          'classification': result.classification,
          'analysis_id': result.analysisId,
          'temperature': fresh ? telemetry['temperature'] : null,
          'humidity': fresh ? telemetry['humidity'] : null,
          'readings_at': telemetry['readings_at'],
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
    if (!isConnected) return false;
    final readingsAt = DateTime.tryParse(
      telemetry['readings_at']?.toString() ?? '',
    );
    if (readingsAt == null) return false;
    final now = DateTime.now();
    final fresh =
        !readingsAt.isAfter(now) &&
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
    if (!isConnected) return null;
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
