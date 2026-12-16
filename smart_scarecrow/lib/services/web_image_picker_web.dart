// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'picked_upload_image.dart';

bool get isWebImageUploadSupported => true;

Future<PickedUploadImage?> pickImageForUpload() {
  final completer = Completer<PickedUploadImage?>();
  void finish(PickedUploadImage? value) {
    if (!completer.isCompleted) completer.complete(value);
  }

  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/jpeg,image/png,image/webp';

  input.oncancel = ((web.Event _) => finish(null)).toJS;
  input.onchange = ((web.Event _) {
    final files = input.files;
    if (files == null || files.length == 0) {
      finish(null);
      return;
    }
    final file = files.item(0);
    if (file == null) {
      finish(null);
      return;
    }
    final reader = web.FileReader();
    reader.onerror = ((web.Event _) => finish(null)).toJS;
    reader.onload = ((web.Event _) {
      final result = reader.result;
      if (result == null) {
        finish(null);
        return;
      }
      final buffer = (result as JSArrayBuffer).toDart;
      final bytes = Uint8List.view(buffer);
      final mime = file.type.isNotEmpty
          ? file.type
          : 'application/octet-stream';
      finish(
        PickedUploadImage(filename: file.name, bytes: bytes, mimeType: mime),
      );
    }).toJS;
    reader.readAsArrayBuffer(file);
  }).toJS;

  input.click();
  return completer.future;
}
