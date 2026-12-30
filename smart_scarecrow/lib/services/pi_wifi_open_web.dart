// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'cloud_firestore_service.dart';

@JS('window.scWifiRequest')
external set _request(JSFunction value);

void installWifiBridge() {
  final peer = WifiPeer();
  String? owner;
  bool busy = false;
  Future<JSString> request(JSString input) async {
    if (busy || !peer.available) throw StateError('Unavailable');
    final user = cloudFirestoreService.currentUser!.uid;
    if (owner != user) peer.close();
    owner = user;
    final body = jsonDecode(input.toDart) as Map<String, dynamic>;
    final action = body['action'] as String;
    if (!const {'scan','status','join','disconnect','toggle','season'}.contains(action)) {
      throw UnsupportedError('Unknown action');
    }
    busy = true;
    try {
      final data = await peer.call(action, body['args'] as Map<String,dynamic>);
      if (cloudFirestoreService.currentUser?.uid != user) {
        peer.close();
        throw StateError('Account changed');
      }
      if (data['accepted'] == true) peer.close();
      return jsonEncode(data).toJS;
    } finally {
      busy = false;
    }
  }
  _request = ((JSString input) => request(input).toJS).toJS;
}

void openHotspotPage(String url) {
  if (url == '/pi-bluetooth.html') {
    web.window.dispatchEvent(web.Event('sc-open-bluetooth'));
    return;
  }
  web.window.location.assign(url);
}

/// Signaling uses the signed-in account. Network selections and passwords
/// travel on a separate WebRTC data channel, never in a Firestore document.
class WifiPeer {
  web.RTCPeerConnection? _pc;
  web.RTCDataChannel? _channel;
  String? _id;
  bool get connected => _channel?.readyState == 'open';
  bool get available =>
      cloudFirestoreService.currentUser != null && web.window.navigator.onLine;

  void close() {
    _channel?.close();
    _pc?.close();
    _pc = null;
    _channel = null;
    final id = _id;
    _id = null;
    if (id != null) unawaited(cloudFirestoreService.deleteWebRtcSession(id));
  }

  Future<void> _connect() async {
    close();
    final pc = web.RTCPeerConnection(
      web.RTCConfiguration(
        iceServers: [
          web.RTCIceServer(urls: 'stun:stun.l.google.com:19302'.toJS),
        ].toJS,
      ),
    );
    _pc = pc;
    final channel = pc.createDataChannel('pi-wifi');
    _channel = channel;
    await pc.setLocalDescription().toDart;
    for (int i = 0; i < 20 && pc.iceGatheringState != 'complete'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (_pc != pc) throw StateError('Closed');
    final service = cloudFirestoreService;
    final id = await service.createWebRtcOffer(
      offerSdp: pc.localDescription!.sdp,
    );
    if (_pc != pc) {
      unawaited(service.deleteWebRtcSession(id));
      throw StateError('Closed');
    }
    _id = id;
    final answer = await service
        .streamWebRtcSession(id)
        .firstWhere((m) => m?['status'] == 'answer' || m?['status'] == 'error')
        .timeout(const Duration(seconds: 14));
    if (answer?['status'] != 'answer') {
      if (answer?['error_message'].toString().contains('owner account') ==
          true) {
        throw UnsupportedError('Pi owner account required');
      }
      throw StateError('Unavailable');
    }
    await pc
        .setRemoteDescription(
          web.RTCSessionDescriptionInit(
            type: 'answer',
            sdp: answer!['answer_sdp'] as String,
          ),
        )
        .toDart;
    for (int i = 0; i < 60 && _pc == pc && !connected; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!connected) throw StateError('No route');
  }

  Future<Map<String, dynamic>> call(
    String action,
    Map<String, dynamic> args,
  ) async {
    try {
      if (!connected) await _connect().timeout(const Duration(seconds: 22));
      final c = _channel!;
      final result = Completer<Map<String, dynamic>>();
      c.onmessage = ((web.MessageEvent e) {
        if (!result.isCompleted)
          result.complete(
            jsonDecode((e.data as JSString).toDart) as Map<String, dynamic>,
          );
      }).toJS;
      c.onclose = ((web.Event _) {
        if (!result.isCompleted)
          result.completeError(StateError('Disconnected'));
      }).toJS;
      c.send(jsonEncode({'action': action, 'args': args}).toJS);
      return await result.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      close();
      rethrow;
    }
  }
}

@JS('window.scSeasonRequest')
external JSPromise<JSString> _season(JSString input);
Future<Map<String,dynamic>> requestSeason(Map<String,dynamic> args) async {
 final reply=await _season(jsonEncode(args).toJS).toDart.timeout(const Duration(seconds:45));
 return Map<String,dynamic>.from(jsonDecode(reply.toDart));
}
