import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/crop_analysis.dart';

class CloudFirestoreService {
  CloudFirestoreService._();

  static final instance = CloudFirestoreService._();

  static const defaultDeviceId = 'raspberry-pi-scarecrow-01';

  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  Stream<User?> get authStateChanges => _auth.authStateChanges();
  User? get currentUser => _auth.currentUser;

  Future<UserCredential> signInWithEmailPassword(
    String email,
    String password,
  ) {
    return _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<UserCredential> registerWithEmailPassword(
    String email,
    String password,
  ) {
    return _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<void> signOut() => _auth.signOut();

  Stream<List<CropAnalysis>> streamAnalyses({int limit = 100}) {
    return _db
        .collection('rice_field_analyses')
        .orderBy('analyzed_at', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) {
          final results = <CropAnalysis>[];
          for (final doc in snapshot.docs) {
            try {
              results.add(
                CropAnalysis.fromFirestoreMap(doc.data(), docId: doc.id),
              );
            } catch (_) {
              // Skip malformed documents without breaking the stream.
            }
          }
          return results;
        });
  }

  Stream<Map<String, dynamic>?> streamDeviceState({
    String deviceId = defaultDeviceId,
  }) {
    return _db
        .collection('device_state')
        .doc(deviceId)
        .snapshots()
        .map((snapshot) => snapshot.exists ? snapshot.data() : null);
  }

  Future<String> sendCommand({
    required String type,
    String? imageBase64,
    String? filename,
    String deviceId = defaultDeviceId,
  }) async {
    final user = currentUser;
    if (user == null) {
      throw StateError('Please sign in first.');
    }
    const allowed = {'capture_analyze', 'upload_analyze', 'cloud_stream_ping'};
    if (!allowed.contains(type)) {
      throw StateError('Unsupported remote command.');
    }
    final payload = <String, dynamic>{
      'device_id': deviceId,
      'type': type,
      'status': 'pending',
      'requested_by': user.uid,
      'created_at': FieldValue.serverTimestamp(),
    };
    if (type == 'upload_analyze') {
      if (imageBase64 == null || imageBase64.isEmpty) {
        throw StateError('Missing image data.');
      }
      payload['image_base64'] = imageBase64;
      if (filename != null && filename.isNotEmpty) {
        payload['filename'] = filename.length > 120
            ? filename.substring(0, 120)
            : filename;
      }
    }
    final docRef = await _db.collection('device_commands').add(payload);
    return docRef.id;
  }

  Future<String> createWebRtcOffer({
    required String offerSdp,
    String offerType = 'offer',
    String deviceId = defaultDeviceId,
  }) async {
    final user = currentUser;
    if (user == null) {
      throw StateError('Please sign in first.');
    }
    final payload = <String, dynamic>{
      'device_id': deviceId,
      'requested_by': user.uid,
      'status': 'offer',
      'offer_sdp': offerSdp,
      'offer_type': offerType,
      'created_at': FieldValue.serverTimestamp(),
    };
    final docRef = await _db.collection('webrtc_sessions').add(payload);
    return docRef.id;
  }

  Stream<Map<String, dynamic>?> streamWebRtcSession(String sessionId) {
    return _db
        .collection('webrtc_sessions')
        .doc(sessionId)
        .snapshots()
        .map((snapshot) => snapshot.exists ? snapshot.data() : null);
  }

  Future<void> deleteWebRtcSession(String sessionId) async {
    try {
      await _db.collection('webrtc_sessions').doc(sessionId).delete();
    } catch (_) {
      // Ignore cleanup errors if Pi already deleted the signaling document.
    }
  }
}

final cloudFirestoreService = CloudFirestoreService.instance;
