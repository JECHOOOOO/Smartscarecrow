// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../services/cloud_firestore_service.dart';

@JS('scarecrowWebRTC.createSession')
external JSPromise<JSString> _jsCreateSession(
  JSString sessionKey,
  web.HTMLVideoElement videoEl,
  JSFunction onStateChange,
  JSFunction onDetections,
);

@JS('scarecrowWebRTC.applyAnswer')
external JSPromise<JSAny?> _jsApplyAnswer(
  JSString sessionKey,
  JSString answerSdp,
  JSString answerType,
);

@JS('scarecrowWebRTC.closeSession')
external void _jsCloseSession(JSString sessionKey);

int _nextWebRtcViewId = 0;

Widget? buildWebRtcView({
  required ValueChanged<String> onStateChanged,
  ValueChanged<Map<String, dynamic>>? onDetections,
  String objectFit = 'cover',
  Key? key,
}) {
  return _WebRtcVideoView(
    key: key,
    onStateChanged: onStateChanged,
    onDetections: onDetections,
    objectFit: objectFit,
  );
}

class _WebRtcVideoView extends StatefulWidget {
  const _WebRtcVideoView({
    required this.onStateChanged,
    this.onDetections,
    this.objectFit = 'cover',
    super.key,
  });

  final ValueChanged<String> onStateChanged;
  final ValueChanged<Map<String, dynamic>>? onDetections;
  final String objectFit;

  @override
  State<_WebRtcVideoView> createState() => _WebRtcVideoViewState();
}

class _WebRtcVideoViewState extends State<_WebRtcVideoView> {
  late final String _viewType;
  late final String _sessionKey;
  StreamSubscription<Map<String, dynamic>?>? _sessionSub;
  Timer? _connectTimeout;
  String? _firestoreSessionId;
  bool _answerApplied = false;
  bool _disposed = false;
  String _lastState = 'idle';

  void _reportState(String state) {
    if (_disposed || state == _lastState) return;
    _lastState = state;
    if (state == 'connected') {
      _connectTimeout?.cancel();
      _connectTimeout = null;
    }
    scheduleMicrotask(() {
      if (!_disposed && mounted) {
        widget.onStateChanged(state);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    final id = _nextWebRtcViewId++;
    _viewType = 'scarecrow-webrtc-$id';
    _sessionKey = 'webrtc-session-$id';

    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) {
      final video = web.HTMLVideoElement()
        ..autoplay = true
        ..muted = true
        ..playsInline = true
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.objectFit = widget.objectFit
        ..style.display = 'block'
        ..style.backgroundColor = 'transparent';
      unawaited(_startNegotiation(video));
      return video;
    });
  }

  Future<void> _startNegotiation(web.HTMLVideoElement video) async {
    _reportState('connecting');
    _connectTimeout?.cancel();
    _connectTimeout = Timer(const Duration(seconds: 15), () {
      if (!_disposed && _lastState != 'connected') {
        _reportState('failed');
      }
    });

    try {
      final onStateJs = ((JSString rawState) {
        final state = rawState.toDart;
        if (state == 'connected') {
          _reportState('connected');
        } else if (state == 'failed' || state == 'closed') {
          _reportState('failed');
        }
      }).toJS;

      final onDetectionsJs = ((JSString rawJson) {
        if (_disposed || widget.onDetections == null) return;
        try {
          final decoded = jsonDecode(rawJson.toDart);
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            scheduleMicrotask(() {
              if (!_disposed && mounted) {
                widget.onDetections?.call(map);
              }
            });
          }
        } catch (_) {}
      }).toJS;

      final offerJsonStr = (await _jsCreateSession(
        _sessionKey.toJS,
        video,
        onStateJs,
        onDetectionsJs,
      ).toDart).toDart;
      if (_disposed) return;

      final offerMap = jsonDecode(offerJsonStr) as Map<String, dynamic>;
      final offerSdp = offerMap['sdp']?.toString() ?? '';
      final offerType = offerMap['type']?.toString() ?? 'offer';
      if (offerSdp.isEmpty) {
        _reportState('failed');
        return;
      }

      final docId = await cloudFirestoreService.createWebRtcOffer(
        offerSdp: offerSdp,
        offerType: offerType,
      );
      if (_disposed) {
        unawaited(cloudFirestoreService.deleteWebRtcSession(docId));
        return;
      }
      _firestoreSessionId = docId;

      _sessionSub = cloudFirestoreService.streamWebRtcSession(docId).listen(
        (data) async {
          if (_disposed || data == null) return;
          final status = data['status']?.toString() ?? '';
          if (status == 'error') {
            _reportState('failed');
            return;
          }
          if (status == 'answer' && !_answerApplied) {
            final answerSdp = data['answer_sdp']?.toString() ?? '';
            final answerType = data['answer_type']?.toString() ?? 'answer';
            if (answerSdp.isNotEmpty) {
              _answerApplied = true;
              try {
                await _jsApplyAnswer(
                  _sessionKey.toJS,
                  answerSdp.toJS,
                  answerType.toJS,
                ).toDart;
              } catch (_) {
                _reportState('failed');
              }
            }
          }
        },
        onError: (_) {
          _reportState('failed');
        },
      );
    } catch (_) {
      _reportState('failed');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _connectTimeout?.cancel();
    _connectTimeout = null;
    _sessionSub?.cancel();
    _sessionSub = null;
    try {
      _jsCloseSession(_sessionKey.toJS);
    } catch (_) {}
    final docId = _firestoreSessionId;
    _firestoreSessionId = null;
    if (docId != null) {
      unawaited(cloudFirestoreService.deleteWebRtcSession(docId));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
