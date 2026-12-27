import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../screens/live_camera_fullscreen.dart';
import '../services/live_analysis_service.dart';
import 'mjpeg_stream_view_stub.dart'
    if (dart.library.js_interop) 'mjpeg_stream_view_web.dart';
import 'webrtc_stream_view_stub.dart'
    if (dart.library.js_interop) 'webrtc_stream_view_web.dart';

class LiveCameraCard extends StatefulWidget {
  const LiveCameraCard({super.key, this.compact = false});
  final bool compact;

  @override
  State<LiveCameraCard> createState() => _LiveCameraCardState();
}

class _LiveCameraCardState extends State<LiveCameraCard> {
  Timer? _timer;
  Timer? _detectionTimer;
  Timer? _cloudBoostTimer;
  DateTime? _cloudBoostEndsAt;
  int _tick = DateTime.now().millisecondsSinceEpoch;
  bool _paused = false;
  bool _capturing = false;
  bool _frameError = false;
  bool _cloudBoostActive = false;
  bool _autoBoostSent = false;
  bool _preferWebRtc = true;
  String _webRtcState = 'idle';
  int _webRtcAttempt = 0;
  bool _fullscreenOpen = false;
  Map<String, dynamic> _detections = {};

  void _syncTimer() {
    // On Web LAN mode, native MJPEG <img> streams continuously with zero polling timer.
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

  void _maybeAutoBoostCloudLive() {
    if (_autoBoostSent) return;
    if (!liveAnalysisService.isConnected &&
        liveAnalysisService.isCloudPiOnline) {
      _autoBoostSent = true;
      unawaited(liveAnalysisService.requestCloudLiveBoost().catchError((_) {}));
    }
  }

  @override
  void initState() {
    super.initState();
    liveAnalysisService.addListener(_onServiceUpdate);
    _syncTimer();
    _maybeAutoBoostCloudLive();
  }

  void _onServiceUpdate() {
    if (!mounted) return;
    _syncTimer();
    _maybeAutoBoostCloudLive();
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

  @override
  void dispose() {
    liveAnalysisService.removeListener(_onServiceUpdate);
    _timer?.cancel();
    _detectionTimer?.cancel();
    _cloudBoostTimer?.cancel();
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

  void _retryWebRtc() {
    setState(() {
      _preferWebRtc = true;
      _paused = false;
      _webRtcState = 'connecting';
      _webRtcAttempt++;
    });
  }

  Widget _buildViewport(LiveAnalysisService service) {
    final lanConnected = service.isConnected;
    final cloudOnline = service.isCloudPiOnline;
    if (!lanConnected && !cloudOnline) {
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
    if (!lanConnected && cloudOnline) {
      final cameraExplicitlyOffline =
          service.telemetry.containsKey('camera_online') &&
          !service.isCameraOnline;
      if (cameraExplicitlyOffline) {
        return const _CameraOfflineView(
          message:
              'Raspberry Pi is online, but USB camera (/dev/video0) is offline. Check the webcam USB cable or reboot the Pi.',
        );
      }
      final cloudFrame = service.cloudLiveFrameBytes;
      final snapshotView = (cloudFrame != null && cloudFrame.isNotEmpty)
          ? Image.memory(cloudFrame, fit: BoxFit.cover, gaplessPlayback: true)
          : const _CameraOfflineView(
              message:
                  'Pi is online via Cloud Firestore. Connecting Live HD video…',
            );
      if (kIsWeb &&
          _preferWebRtc &&
          !_fullscreenOpen &&
          _webRtcState != 'failed') {
        final rtcView = buildWebRtcView(
          key: ValueKey('card-webrtc-$_webRtcAttempt'),
          objectFit: 'cover',
          onStateChanged: (state) {
            if (!mounted) return;
            setState(() => _webRtcState = state);
            if (state == 'failed') {
              _maybeAutoBoostCloudLive();
            }
          },
          onDetections: (det) {
            if (!mounted) return;
            setState(() => _detections = det);
          },
        );
        if (rtcView != null) {
          return Stack(fit: StackFit.expand, children: [snapshotView, rtcView]);
        }
      }
      return snapshotView;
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

  Widget _buildDetectionBar(bool effectiveConnected) {
    if (!effectiveConnected) return const SizedBox.shrink();
    final activeDetections = _detections.isNotEmpty
        ? _detections
        : liveAnalysisService.liveDetections;
    if (activeDetections.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 10),
        child: Text(
          'Realtime AI detector: waiting for Pi detector feed…',
          style: TextStyle(fontSize: 12, color: Colors.blueGrey),
        ),
      );
    }
    final ready = activeDetections['detector_ready'] == true;
    if (!ready) {
      final msg =
          activeDetections['status_message']?.toString() ??
          'Detector not ready';
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          'Realtime AI detector: $msg',
          style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
        ),
      );
    }
    final topLabel = activeDetections['top_label']?.toString() ?? 'FIELD';
    final topConf = activeDetections['top_confidence'] ?? 0;
    final scores = activeDetections['scores'] is Map
        ? Map<String, dynamic>.from(activeDetections['scores'] as Map)
        : <String, dynamic>{};

    final (topColor, topIcon) = switch (topLabel) {
      'HUMAN' => (const Color(0xFF1E6EDC), Icons.person_rounded),
      'ANIMALS/BIRDS' ||
      'BIRD' ||
      'ANIMAL' => (const Color(0xFFD65A1E), Icons.pets_rounded),
      'NO FIELD' => (Colors.blueGrey, Icons.crop_free_rounded),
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
            border: Border.all(color: active ? color : const Color(0xFFDCE6DF)),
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

    final modelName = activeDetections['model']?.toString() ?? '';
    final captureRes = activeDetections['capture_resolution']?.toString() ?? '';
    final motionActive = activeDetections['motion_active'] == true;
    final eagleEyeActive = activeDetections['eagle_eye_active'] == true;
    final autoCaptured = activeDetections['auto_captured'] == true;
    final metaParts = <String>[
      if (captureRes.isNotEmpty) captureRes,
      if (modelName.isNotEmpty)
        eagleEyeActive ? '$modelName + Eagle-Eye' : modelName,
      if (autoCaptured)
        'AUTO-CAPTURED'
      else if (motionActive)
        'ZOOM SCAN'
      else
        'Motion Zoom',
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(topIcon, size: 18, color: topColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  topLabel == 'NO FIELD'
                      ? 'Realtime View: NO FIELD (Indoor / Standby)'
                      : 'Realtime View: $topLabel • $topConf%',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: topColor,
                  ),
                ),
              ),
              if (metaParts.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: motionActive
                        ? const Color(0xFF0E7490).withValues(alpha: 0.14)
                        : const Color(0xFFF1F5F2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    metaParts.join(' • '),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: motionActive
                          ? const Color(0xFF0E7490)
                          : Colors.blueGrey.shade700,
                    ),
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
                scoreOf('human') > 0,
              ),
              scoreChip(
                'Animals / Birds',
                animalsBirdsScore,
                const Color(0xFFD65A1E),
                animalsBirdsScore > 0,
              ),
              scoreChip(
                'Field',
                scoreOf('field'),
                const Color(0xFF147D61),
                scoreOf('field') > 0,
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
        !_fullscreenOpen &&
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
        ? Colors.amber.shade800
        : (lanConnected || isWebRtcConnected)
        ? Colors.red.shade700
        : const Color(0xFF147D61);

    Future<void> enlarge() async {
      setState(() {
        _fullscreenOpen = true;
        if (_webRtcState != 'failed') {
          _webRtcState = 'idle';
        }
      });
      try {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => LiveCameraFullscreenPage(
              initialDetections: _detections.isNotEmpty
                  ? _detections
                  : service.liveDetections,
              initialCloudBoostActive: _cloudBoostActive,
            ),
          ),
        );
      } finally {
        if (mounted) {
          setState(() {
            _fullscreenOpen = false;
            _webRtcAttempt++;
          });
        }
      }
    }

    final controls = <OutlinedButton>[
      OutlinedButton.icon(
        onPressed: effectiveConnected
            ? () {
                setState(() {
                  _paused = !_paused;
                  if (!_paused) {
                    _frameError = false;
                    _tick = DateTime.now().millisecondsSinceEpoch;
                    if (!lanConnected && cloudOnline && _preferWebRtc) {
                      _webRtcState = 'connecting';
                      _webRtcAttempt++;
                    }
                  }
                });
                _syncTimer();
              }
            : null,
        icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
        label: Text(_paused ? 'Resume' : 'Pause'),
      ),
      if (!lanConnected && cloudOnline && kIsWeb)
        OutlinedButton.icon(
          onPressed: (!_preferWebRtc || _webRtcState == 'failed')
              ? _retryWebRtc
              : () {
                  setState(() {
                    _preferWebRtc = false;
                    _webRtcState = 'idle';
                  });
                  if (!_cloudBoostActive) {
                    unawaited(_toggleCloudBoost());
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
          onPressed: _toggleCloudBoost,
          icon: Icon(
            _cloudBoostActive ? Icons.bolt_rounded : Icons.cloud_sync_rounded,
          ),
          label: Text(
            _cloudBoostActive ? 'Stop Cloud Live' : 'Cloud Live (2.5s)',
          ),
        ),
    ];
    if (widget.compact) {
      const glass = Color(0xe010221e);
      final live = badgeText.startsWith('LIVE');
      final hd = live || isWebRtcConnecting;
      final canCapture =
          effectiveConnected &&
          !cameraExplicitlyOffline &&
          !_capturing &&
          (!lanConnected || !_frameError);
      Widget tag(String text, {bool dot = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: glass,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot) ...[
              Icon(
                Icons.circle,
                size: 9,
                color: live ? const Color(0xffbaf880) : badgeColor,
              ),
              const SizedBox(width: 7),
            ],
            Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
      Widget action(
        String key,
        String label,
        IconData icon,
        VoidCallback? tap,
      ) => IconButton(
        key: Key(key),
        tooltip: label,
        onPressed: tap,
        style: IconButton.styleFrom(
          backgroundColor: glass,
          disabledBackgroundColor: glass,
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white38,
          side: const BorderSide(color: Colors.white38),
          fixedSize: const Size.square(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: Icon(icon, size: 21),
      );
      return ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final small = bounds.maxWidth < 380;
            return SizedBox(
              height: (bounds.maxWidth * .60).clamp(235.0, 610.0),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _buildViewport(service),
                  const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black26,
                            Colors.transparent,
                            Colors.transparent,
                            Colors.black87,
                          ],
                          stops: [0, .22, .55, 1],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.all(small ? 10 : 15),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Tooltip(
                              message: 'Stream controls',
                              child: InkWell(
                                onTap: () => showModalBottomSheet<void>(
                                  context: context,
                                  builder: (sheet) => SafeArea(
                                    child: Padding(
                                      padding: const EdgeInsets.all(18),
                                      child: Wrap(
                                        spacing: 10,
                                        runSpacing: 8,
                                        children: controls
                                            .map(
                                              (control) => OutlinedButton(
                                                onPressed:
                                                    control.onPressed == null
                                                    ? null
                                                    : () {
                                                        Navigator.pop(sheet);
                                                        control.onPressed!();
                                                      },
                                                child: control.child,
                                              ),
                                            )
                                            .toList(),
                                      ),
                                    ),
                                  ),
                                ),
                                child: tag(
                                  live ? 'LIVE' : badgeText,
                                  dot: true,
                                ),
                              ),
                            ),
                            if (hd)
                              Tooltip(
                                message: 'Configured stream target',
                                child: tag('HD · 15 FPS'),
                              )
                            else if (effectiveConnected &&
                                !cameraExplicitlyOffline &&
                                !_paused)
                              tag('Snapshot'),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Field camera',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    'Auto capture · 15 min',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: small ? 12 : 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            action(
                              'camera-capture-button',
                              'Capture & Analyze',
                              _capturing
                                  ? Icons.hourglass_top
                                  : Icons.photo_camera_outlined,
                              canCapture ? _captureNow : null,
                            ),
                            const SizedBox(width: 10),
                            action(
                              'camera-maximize-button',
                              'Maximize live view',
                              Icons.fullscreen,
                              enlarge,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }
    return Card(
      margin: widget.compact
          ? EdgeInsets.zero
          : const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: widget.compact
            ? const EdgeInsets.all(12)
            : const EdgeInsets.all(16),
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
                    'Field camera',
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
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildViewport(service),
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.60),
                        shape: const CircleBorder(),
                        child: IconButton(
                          key: const Key('camera-maximize-button'),
                          tooltip: 'Maximize live view',
                          onPressed: enlarge,
                          icon: const Icon(
                            Icons.fullscreen_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!widget.compact) _buildDetectionBar(effectiveConnected),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('camera-capture-button'),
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
                  label: Text(_capturing ? 'Capturing…' : 'Capture & Analyze'),
                ),
                ...controls,
              ],
            ),
            const SizedBox(height: 6),
            if (!widget.compact)
              Text(
                lanConnected
                    ? 'Realtime AI detection runs locally on the Pi (zero Gemini quota). Press Capture & Analyze for rice-field health scan.'
                    : 'Peer-to-peer Live HD video (zero video storage in Firestore). Automatically falls back to snapshots if blocked by network.',
                style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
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
      color: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xff19352f)
          : const Color(0xFFE7EFEA),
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
                style: TextStyle(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.white70
                      : Colors.blueGrey,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
