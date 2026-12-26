import 'package:flutter/services.dart';

Future<bool> openPiWifi(String url) async {
  try {
    return await const MethodChannel(
          'smart_scarecrow/pi_wifi',
        ).invokeMethod<bool>('open') ??
        false;
  } catch (_) {
    return false;
  }
}
