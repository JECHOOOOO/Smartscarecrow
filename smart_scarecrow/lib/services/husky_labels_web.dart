// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

String? loadLabel(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

bool saveLabel(String key, String value) {
  try {
    web.window.localStorage.setItem(key, value);
    return true;
  } catch (_) {
    return false;
  }
}
