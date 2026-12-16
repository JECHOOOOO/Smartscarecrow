import 'dart:typed_data';

class PickedUploadImage {
  const PickedUploadImage({
    required this.filename,
    required this.bytes,
    required this.mimeType,
  });

  final String filename;
  final Uint8List bytes;
  final String mimeType;
}
