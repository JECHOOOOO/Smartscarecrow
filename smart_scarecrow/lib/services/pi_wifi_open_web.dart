// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

Future<bool> openPiWifi(String url) async {
  web.window.open(url, '_blank', 'noopener,noreferrer');
  return true;
}
