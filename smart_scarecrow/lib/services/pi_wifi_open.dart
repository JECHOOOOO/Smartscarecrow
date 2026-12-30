class WifiPeer {
  bool get connected => false;
  bool get available => false;
  void close() {}
  Future<Map<String, dynamic>> call(String action, Map<String, dynamic> args) =>
      throw UnsupportedError('Use the local Pi connection');
}
void openHotspotPage(String url) => throw UnsupportedError('Web only');
void installWifiBridge() {}

Future<Map<String,dynamic>> requestSeason(Map<String,dynamic> args) async => throw UnsupportedError('Web only');
