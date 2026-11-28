import 'package:firebase_database/firebase_database.dart';

class FirebaseService {
  final FirebaseDatabase _database = FirebaseDatabase.instance;

  DatabaseReference get sensorsRef => _database.ref('sensors');

  DatabaseReference get systemStatusRef => _database.ref('systemStatus');

  DatabaseReference get pestDetectionRef => _database.ref('pestDetection');

  DatabaseReference get commandsRef => _database.ref('commands');

  DatabaseReference get historyRef => _database.ref('history');

  DatabaseReference get settingsRef => _database.ref('settings');

  Stream<DatabaseEvent> get sensorsStream => sensorsRef.onValue;

  Stream<DatabaseEvent> get systemStatusStream => systemStatusRef.onValue;

  Stream<DatabaseEvent> get pestDetectionStream => pestDetectionRef.onValue;

  Stream<DatabaseEvent> get historyStream => historyRef.onValue;

  Stream<DatabaseEvent> get settingsStream => settingsRef.onValue;

  Future<void> setHeadAngle(dynamic angle) async {
    await commandsRef.update({
      'headAngle': angle,
      'lastCommand': 'headAngle',
      'commandTimestamp': DateTime.now().toIso8601String(),
    });
  }

  Future<void> spray() async {
    await commandsRef.update({
      'spray': true,
      'lastCommand': 'spray',
      'commandTimestamp': DateTime.now().toIso8601String(),
    });
  }

  Future<void> updateNotificationSetting(String setting, bool value) async {
    await settingsRef.child('notifications').child(setting).set(value);
  }

  Future<void> updateTheme(String theme) async {
    await settingsRef.child('appearance').child('theme').set(theme);
  }
}
