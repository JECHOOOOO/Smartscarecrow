import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/live_analysis_service.dart';
import 'mjpeg_stream_view_stub.dart'
    if (dart.library.js_interop) 'mjpeg_stream_view_web.dart';

class LiveCameraCard extends StatefulWidget {
  const LiveCameraCard({super.key});

  @override
  State<LiveCameraCard> createState() => _LiveCameraCardState();
}

class _LiveCameraCardState extends State<LiveCameraCard> {
  Timer? _timer;
  Timer? _detectionTimer;
  int _tick = DateTime.now().millisecondsSinceEpoch;
  bool _paused = false;
  bool _capturing = false;
  bool _frameError = false;
  Map<String, dynamic> _detections = {};

  void _syncTimer() {
    // On Web, the native MJPEG <img> streams continuously with zero polling timer.
    final shouldPoll = !kIsWeb && liveAnalysisService.isConnected && !_paused;
    if (shouldPoll && _timer == null) {
      _timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
        if (!mounted || _paused || !liveAnalysisService.isConnected) return;
        setState(() {
          _tick = DateTime.now().millisecondsSinceEpoch;
        });
      });
    } else if (!shouldPoll && _timer != null) {
      _timer?.cancel();
      _timer = null;
    }

    final shouldPollDetections = liveAnalysisService.isConnected && !_paused;
    if (shouldPollDetections && _detectionTimer == null) {
      unawaited(_refreshDetections());
      _detectionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _paused || !liveAnalysisService.isConnected) return;
        unawaited(_refreshDetections());
      });
    } else if (!shouldPollDetections && _detectionTimer != null) {
      _detectionTimer?.cancel();
      _detectionTimer = null;
    }
  }

  Future<void> _refreshDetections() async {
    final result = await liveAnalysisService.fetchLiveDetections();
    if (!mounted || result == null) return;
    setState(() => _detections = result);
  }

  @override
  void initState() {
    super.initState();
    liveAnalysisService.addListener(_onServiceUpdate);
    _syncTimer();
  }

  void _onServiceUpdate() {
    if (!mounted) return;
    _syncTimer();
    setState(() {
      if (liveAnalysisService.isConnected &&
          liveAnalysisService.isCameraOnline &&
          _frameError) {
        _frameError = false;
        _tick = DateTime.now().millisecondsSinceEpoch;
      }
    });
  }

  @override
  void dispose() {
    liveAnalysisService.removeListener(_onServiceUpdate);
    _timer?.cancel();
    _detectionTimer?.cancel();
    super.dispose();
  }

  Future<void> _captureNow() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final message = await liveAnalysisService.triggerCameraCapture();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Widget _buildViewport(LiveAnalysisService service, bool connected) {
    if (!connected) {
      return const _CameraOfflineView(
        message: 'Waiting for Raspberry Pi connection…',
      );
    }
    if (_paused) {
      return const _CameraOfflineView(
        icon: Icons.pause_circle_outline_rounded,
        message: 'Live preview paused. Press Resume to continue streaming.',
      );
    }
    if (_frameError) {
      return const _CameraOfflineView(
        message: 'USB camera offline or not configured on the Pi.',
      );
    }
    final webView = buildWebMjpegView(
      streamUrl: service.liveCameraStreamUrl(_tick),
      onError: () {
        if (mounted && !_frameError) {
          setState(() => _frameError = true);
        }
      },
    );
    if (webView != null) return webView;
    return Image.network(
      service.liveCameraUrl(_tick),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) {
        if (!_frameError) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _frameError = true);
          });
        }
        return const _CameraOfflineView(
          message: 'USB camera feed unavailable. Check Pi camera service.',
        );
      },
    );
  }

  Widget _buildDetectionBar(bool connected) {
    if (!connected) return const SizedBox.shrink();
    if (_detections.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 10),
        child: Text(
          'Realtime AI detector: waiting for Pi detector feed…',
          style: TextStyle(fontSize: 12, color: Colors.blueGrey),
        ),
      );
    }
    final ready = _detections['detector_ready'] == true;
    if (!ready) {
      final msg =
          _detections['status_message']?.toString() ?? 'Detector not ready';
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          'Realtime AI detector: $msg',
          style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
        ),
      );
    }
    final topLabel = _detections['top_label']?.toString() ?? 'FIELD';
    final topConf = _detections['top_confidence'] ?? 0;
    final scores = _detections['scores'] is Map
        ? Map<String, dynamic>.from(_detections['scores'] as Map)
        : <String, dynamic>{};

    final (topColor, topIcon) = switch (topLabel) {
      'HUMAN' => (const Color(0xFF1E6EDC), Icons.person_rounded),
      'ANIMALS/BIRDS' || 'BIRD' || 'ANIMAL' => (
        const Color(0xFFD65A1E),
        Icons.pets_rounded,
      ),
      _ => (const Color(0xFF147D61), Icons.grass_rounded),
    };

    Widget scoreChip(String label, int pct, Color color, bool active) =>
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? color.withValues(alpha: 0.16)
                : const Color(0xFFF1F5F2),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active ? color : const Color(0xFFDCE6DF),
            ),
          ),
          child: Text(
            '$label $pct%',
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              color: active ? color : Colors.blueGrey.shade700,
            ),
          ),
        );

    int scoreOf(String key) {
      final val = scores[key];
      return val is num ? val.round() : 0;
    }

    final animalsBirdsScore = scores.containsKey('animals_birds')
        ? scoreOf('animals_birds')
        : (scoreOf('bird') > scoreOf('animal')
              ? scoreOf('bird')
              : scoreOf('animal'));

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(topIcon, size: 18, color: topColor),
              const SizedBox(width: 6),
              Text(
                'Realtime View: $topLabel • $topConf%',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: topColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              scoreChip(
                'Human',
                scoreOf('human'),
                const Color(0xFF1E6EDC),
                topLabel == 'HUMAN',
              ),
              scoreChip(
                'Animals / Birds',
                animalsBirdsScore,
                const Color(0xFFD65A1E),
                topLabel == 'ANIMALS/BIRDS' ||
                    topLabel == 'BIRD' ||
                    topLabel == 'ANIMAL',
              ),
              scoreChip(
                'Field',
                scoreOf('field'),
                const Color(0xFF147D61),
                topLabel == 'FIELD',
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = liveAnalysisService;
    final connected = service.isConnected;
    final cameraOnline = service.isCameraOnline;
    final badgeText = !connected
        ? 'PI OFFLINE'
        : _paused
        ? 'PAUSED'
        : cameraOnline || !_frameError
        ? 'LIVE'
        : 'CAMERA OFFLINE';
    final badgeColor = !connected || (!cameraOnline && _frameError)
        ? Colors.blueGrey
        : _paused
        ? Colors.amber.shade800
        : Colors.red.shade700;

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.videocam_rounded,
                  color: Color(0xFF147D61),
                  size: 22,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Live Camera',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 8, color: badgeColor),
                      const SizedBox(width: 5),
                      Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: badgeColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _buildViewport(service, connected),
              ),
            ),
            _buildDetectionBar(connected),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('camera-capture-button'),
                  onPressed: connected && !_capturing && !_frameError
                      ? _captureNow
                      : null,
                  icon: _capturing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.camera_alt_rounded),
                  label: Text(_capturing ? 'Capturing…' : 'Capture & Analyze'),
                ),
                OutlinedButton.icon(
                  onPressed: connected
                      ? () {
                          setState(() {
                            _paused = !_paused;
                            if (!_paused) {
                              _frameError = false;
                              _tick = DateTime.now().millisecondsSinceEpoch;
                            }
                          });
                          _syncTimer();
                        }
                      : null,
                  icon: Icon(
                    _paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  ),
                  label: Text(_paused ? 'Resume' : 'Pause'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Realtime AI detection runs locally on the Pi (zero Gemini quota). Press Capture & Analyze for rice-field health scan.',
              style: TextStyle(fontSize: 12, color: Colors.blueGrey),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraOfflineView extends StatelessWidget {
  const _CameraOfflineView({
    required this.message,
    this.icon = Icons.videocam_off_outlined,
  });

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFE7EFEA),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 38, color: Colors.blueGrey),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.blueGrey, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
