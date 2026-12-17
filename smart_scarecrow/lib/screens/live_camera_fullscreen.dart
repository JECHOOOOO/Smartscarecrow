import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/live_analysis_service.dart';
import '../widgets/mjpeg_stream_view_stub.dart'
    if (dart.library.js_interop) '../widgets/mjpeg_stream_view_web.dart';
import '../widgets/webrtc_stream_view_stub.dart'
    if (dart.library.js_interop) '../widgets/webrtc_stream_view_web.dart';

class LiveCameraFullscreenPage extends StatefulWidget {
  const LiveCameraFullscreenPage({
    super.key,
    this.initialDetections = const {},
    this.initialCloudBoostActive = false,
  });

  final Map<String, dynamic> initialDetections;
  final bool initialCloudBoostActive;

  @override
  State<LiveCameraFullscreenPage> createState() =>
      _LiveCameraFullscreenPageState();
}

class _LiveCameraFullscreenPageState extends State<LiveCameraFullscreenPage> {
  Timer? _timer;
  Timer? _detectionTimer;
  Timer? _cloudBoostTimer;
  DateTime? _cloudBoostEndsAt;
  int _tick = DateTime.now().millisecondsSinceEpoch;
  bool _paused = false;
  bool _capturing = false;
  bool _frameError = false;
  late bool _cloudBoostActive;
  late Map<String, dynamic> _detections;
  bool _preferWebRtc = true;
  String _webRtcState = 'idle';
  int _webRtcAttempt = 0;

  @override
  void initState() {
    super.initState();
    _detections = Map<String, dynamic>.from(widget.initialDetections);
    _cloudBoostActive = widget.initialCloudBoostActive;
    liveAnalysisService.addListener(_onServiceUpdate);
    _syncTimers();
    if (!liveAnalysisService.isConnected &&
        liveAnalysisService.isCloudPiOnline &&
        !kIsWeb &&
        !_cloudBoostActive) {
      unawaited(_startCloudBoost());
    }
  }

  @override
  void dispose() {
    liveAnalysisService.removeListener(_onServiceUpdate);
    _timer?.cancel();
    _detectionTimer?.cancel();
    _cloudBoostTimer?.cancel();
    super.dispose();
  }

  void _onServiceUpdate() {
    if (!mounted) return;
    _syncTimers();
    setState(() {
      if (!liveAnalysisService.isConnected &&
          liveAnalysisService.liveDetections.isNotEmpty) {
        _detections = liveAnalysisService.liveDetections;
      }
      if (liveAnalysisService.isConnected &&
          liveAnalysisService.isCameraOnline &&
          _frameError) {
        _frameError = false;
        _tick = DateTime.now().millisecondsSinceEpoch;
      }
    });
  }

  void _syncTimers() {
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
      _detectionTimer = Timer.periodic(const Duration(milliseconds: 350), (_) {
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

  Future<void> _startCloudBoost() async {
    if (!mounted) return;
    setState(() {
      _cloudBoostActive = true;
      _cloudBoostEndsAt = DateTime.now().add(const Duration(minutes: 5));
    });
    try {
      await liveAnalysisService.requestCloudLiveBoost();
    } catch (_) {}
    _cloudBoostTimer?.cancel();
    _cloudBoostTimer = Timer.periodic(const Duration(seconds: 45), (_) async {
      if (!mounted ||
          !_cloudBoostActive ||
          _cloudBoostEndsAt == null ||
          DateTime.now().isAfter(_cloudBoostEndsAt!)) {
        _cloudBoostTimer?.cancel();
        _cloudBoostTimer = null;
        if (mounted) {
          setState(() {
            _cloudBoostActive = false;
            _cloudBoostEndsAt = null;
          });
        }
        return;
      }
      try {
        await liveAnalysisService.requestCloudLiveBoost();
      } catch (_) {}
    });
  }

  Future<void> _toggleCloudBoost() async {
    if (_cloudBoostActive) {
      _cloudBoostTimer?.cancel();
      _cloudBoostTimer = null;
      setState(() {
        _cloudBoostActive = false;
        _cloudBoostEndsAt = null;
      });
      return;
    }
    await _startCloudBoost();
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

  void _retryWebRtc() {
    setState(() {
      _preferWebRtc = true;
      _paused = false;
      _webRtcState = 'connecting';
      _webRtcAttempt++;
    });
  }

  Widget _buildFeed(LiveAnalysisService service) {
    final lanConnected = service.isConnected;
    final cloudOnline = service.isCloudPiOnline;
    if (!lanConnected && !cloudOnline) {
      return const _FullscreenPlaceholder(
        icon: Icons.videocam_off_outlined,
        message: 'Waiting for Raspberry Pi connection…',
      );
    }
    if (_paused) {
      return const _FullscreenPlaceholder(
        icon: Icons.pause_circle_outline_rounded,
        message: 'Live preview paused. Press Resume to continue.',
      );
    }
    if (!lanConnected && cloudOnline) {
      final cameraExplicitlyOffline =
          service.telemetry.containsKey('camera_online') &&
          !service.isCameraOnline;
      if (cameraExplicitlyOffline) {
        return const _FullscreenPlaceholder(
          icon: Icons.videocam_off_outlined,
          message:
              'Raspberry Pi is online, but USB camera (/dev/video0) is offline. Check the webcam USB cable or reboot the Pi.',
        );
      }
      final cloudFrame = service.cloudLiveFrameBytes;
      final snapshotView = (cloudFrame != null && cloudFrame.isNotEmpty)
          ? Center(
              child: Image.memory(
                cloudFrame,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                width: double.infinity,
                height: double.infinity,
              ),
            )
          : const _FullscreenPlaceholder(
              icon: Icons.cloud_sync_rounded,
              message: 'Pi is online. Connecting Live HD video…',
            );
      if (kIsWeb && _preferWebRtc && _webRtcState != 'failed') {
        final rtcView = buildWebRtcView(
          key: ValueKey('fullscreen-webrtc-$_webRtcAttempt'),
          objectFit: 'contain',
          onStateChanged: (state) {
            if (!mounted) return;
            setState(() => _webRtcState = state);
            if (state == 'failed' && !_cloudBoostActive) {
              unawaited(_startCloudBoost());
            }
          },
          onDetections: (det) {
            if (!mounted) return;
            setState(() => _detections = det);
          },
        );
        if (rtcView != null) {
          return InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: Stack(
              fit: StackFit.expand,
              children: [snapshotView, rtcView],
            ),
          );
        }
      }
      return InteractiveViewer(
        minScale: 1.0,
        maxScale: 4.0,
        child: snapshotView,
      );
    }
    if (_frameError) {
      return const _FullscreenPlaceholder(
        icon: Icons.videocam_off_outlined,
        message: 'USB camera offline or not configured on the Pi.',
      );
    }
    final webView = buildWebMjpegView(
      streamUrl: service.liveCameraStreamUrl(_tick),
      objectFit: 'contain',
      onError: () {
        if (mounted && !_frameError) {
          setState(() => _frameError = true);
        }
      },
    );
    if (webView != null) {
      return InteractiveViewer(
        minScale: 1.0,
        maxScale: 4.0,
        child: SizedBox.expand(child: webView),
      );
    }
    return InteractiveViewer(
      minScale: 1.0,
      maxScale: 4.0,
      child: Center(
        child: Image.network(
          service.liveCameraUrl(_tick),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          width: double.infinity,
          height: double.infinity,
          errorBuilder: (_, _, _) {
            if (!_frameError) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) setState(() => _frameError = true);
              });
            }
            return const _FullscreenPlaceholder(
              icon: Icons.videocam_off_outlined,
              message: 'USB camera feed unavailable.',
            );
          },
        ),
      ),
    );
  }

  Widget _buildDetectionPill(bool effectiveConnected) {
    if (!effectiveConnected) return const SizedBox.shrink();
    final active = _detections.isNotEmpty
        ? _detections
        : liveAnalysisService.liveDetections;
    if (active.isEmpty || active['detector_ready'] != true) {
      return const SizedBox.shrink();
    }
    final topLabel = active['top_label']?.toString() ?? 'FIELD';
    final topConf = active['top_confidence'] ?? 0;
    final scores = active['scores'] is Map
        ? Map<String, dynamic>.from(active['scores'] as Map)
        : <String, dynamic>{};

    int scoreOf(String key) {
      final val = scores[key];
      return val is num ? val.round() : 0;
    }

    final animalsBirds = scores.containsKey('animals_birds')
        ? scoreOf('animals_birds')
        : (scoreOf('bird') > scoreOf('animal')
              ? scoreOf('bird')
              : scoreOf('animal'));

    final (pillColor, pillIcon) = switch (topLabel) {
      'HUMAN' => (const Color(0xFF3B82F6), Icons.person_rounded),
      'ANIMALS/BIRDS' || 'BIRD' || 'ANIMAL' => (
        const Color(0xFFF97316),
        Icons.pets_rounded,
      ),
      'NO FIELD' => (Colors.blueGrey.shade300, Icons.crop_free_rounded),
      _ => (const Color(0xFF10B981), Icons.grass_rounded),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: pillColor.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(pillIcon, size: 16, color: pillColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '$topLabel $topConf%  •  H ${scoreOf('human')}%  A/B $animalsBirds%  F ${scoreOf('field')}%${active['eagle_eye_active'] == true ? '  •  AI' : (active['motion_active'] == true ? '  •  ZOOM' : '')}',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = liveAnalysisService;
    final lanConnected = service.isConnected;
    final cloudOnline = service.isCloudPiOnline;
    final effectiveConnected = service.isEffectivelyConnected;
    final cameraOnline = service.isCameraOnline;
    final cameraExplicitlyOffline =
        effectiveConnected &&
        service.telemetry.containsKey('camera_online') &&
        !cameraOnline;

    final isWebRtcConnected =
        !lanConnected &&
        cloudOnline &&
        !cameraExplicitlyOffline &&
        kIsWeb &&
        _preferWebRtc &&
        _webRtcState == 'connected';
    final isWebRtcConnecting =
        !lanConnected &&
        cloudOnline &&
        !cameraExplicitlyOffline &&
        kIsWeb &&
        _preferWebRtc &&
        (_webRtcState == 'connecting' || _webRtcState == 'idle');

    final badgeText = !effectiveConnected
        ? 'PI OFFLINE'
        : _paused
        ? 'PAUSED'
        : cameraExplicitlyOffline
        ? 'CAMERA OFFLINE'
        : lanConnected
        ? (cameraOnline || !_frameError ? 'LIVE LAN' : 'CAMERA OFFLINE')
        : isWebRtcConnected
        ? 'LIVE HD'
        : isWebRtcConnecting
        ? 'CONNECTING HD'
        : (_cloudBoostActive ? 'CLOUD 2.5s' : 'CLOUD LIVE');
    final badgeColor =
        !effectiveConnected ||
            cameraExplicitlyOffline ||
            (lanConnected && !cameraOnline && _frameError)
        ? Colors.blueGrey
        : _paused
        ? Colors.amber.shade600
        : (lanConnected || isWebRtcConnected)
        ? Colors.red.shade500
        : const Color(0xFF10B981);

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildFeed(service),
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.68),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: badgeColor.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.circle, size: 8, color: badgeColor),
                        const SizedBox(width: 6),
                        Text(
                          badgeText,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _buildDetectionPill(effectiveConnected),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: Colors.black.withValues(alpha: 0.68),
                    shape: const CircleBorder(),
                    child: IconButton(
                      key: const Key('camera-exit-fullscreen-button'),
                      tooltip: 'Exit fullscreen',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.fullscreen_exit_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: 16,
              left: 16,
              right: 16,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed:
                            effectiveConnected &&
                                !cameraExplicitlyOffline &&
                                !_capturing &&
                                (!lanConnected || !_frameError)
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
                        label: Text(
                          _capturing ? 'Capturing…' : 'Capture & Analyze',
                        ),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white54),
                        ),
                        onPressed: effectiveConnected
                            ? () {
                                setState(() {
                                  _paused = !_paused;
                                  if (!_paused) {
                                    _frameError = false;
                                    _tick = DateTime.now()
                                        .millisecondsSinceEpoch;
                                    if (!lanConnected &&
                                        cloudOnline &&
                                        _preferWebRtc) {
                                      _webRtcState = 'connecting';
                                      _webRtcAttempt++;
                                    }
                                  }
                                });
                                _syncTimers();
                              }
                            : null,
                        icon: Icon(
                          _paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                        ),
                        label: Text(_paused ? 'Resume' : 'Pause'),
                      ),
                      if (!lanConnected && cloudOnline && kIsWeb)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                          onPressed: (!_preferWebRtc || _webRtcState == 'failed')
                              ? _retryWebRtc
                              : () {
                                  setState(() {
                                    _preferWebRtc = false;
                                    _webRtcState = 'idle';
                                  });
                                  if (!_cloudBoostActive) {
                                    unawaited(_startCloudBoost());
                                  }
                                },
                          icon: Icon(
                            (!_preferWebRtc || _webRtcState == 'failed')
                                ? Icons.hd_rounded
                                : Icons.photo_camera_back_rounded,
                          ),
                          label: Text(
                            (!_preferWebRtc || _webRtcState == 'failed')
                                ? 'Live HD (WebRTC)'
                                : 'Snapshot (2.5s)',
                          ),
                        )
                      else if (!lanConnected && cloudOnline)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                          onPressed: _toggleCloudBoost,
                          icon: Icon(
                            _cloudBoostActive
                                ? Icons.bolt_rounded
                                : Icons.cloud_sync_rounded,
                          ),
                          label: Text(
                            _cloudBoostActive
                                ? 'Stop Cloud Live'
                                : 'Cloud Live (2.5s)',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FullscreenPlaceholder extends StatelessWidget {
  const _FullscreenPlaceholder({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Colors.white70),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
