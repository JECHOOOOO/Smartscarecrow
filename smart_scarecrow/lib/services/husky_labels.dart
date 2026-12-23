// Native previews keep test labels for the current app session.
final _labels = <String, String>{};
String? loadLabel(String key) => _labels[key];
bool saveLabel(String key, String value) {
  _labels[key] = value;
  return false;
}
