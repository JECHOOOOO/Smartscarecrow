// ignore_for_file: depend_on_referenced_packages
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

int _nextViewId = 0;

Widget? buildWebMjpegView({
  required String streamUrl,
  required VoidCallback onError,
  String objectFit = 'cover',
}) {
  return _WebMjpegView(
    key: ValueKey('$streamUrl|$objectFit'),
    streamUrl: streamUrl,
    onError: onError,
    objectFit: objectFit,
  );
}

class _WebMjpegView extends StatefulWidget {
  const _WebMjpegView({
    required this.streamUrl,
    required this.onError,
    this.objectFit = 'cover',
    super.key,
  });

  final String streamUrl;
  final VoidCallback onError;
  final String objectFit;

  @override
  State<_WebMjpegView> createState() => _WebMjpegViewState();
}

class _WebMjpegViewState extends State<_WebMjpegView> {
  late final String _viewType;
  web.HTMLImageElement? _img;

  @override
  void initState() {
    super.initState();
    _viewType = 'scarecrow-mjpeg-${_nextViewId++}';
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) {
      final img = web.HTMLImageElement()
        ..src = widget.streamUrl
        ..alt = 'Live USB camera feed'
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.objectFit = widget.objectFit
        ..style.display = 'block';
      img.onerror = ((web.Event _) {
        widget.onError();
      }).toJS;
      _img = img;
      return img;
    });
  }

  @override
  void dispose() {
    // Clearing src stops the browser's persistent MJPEG HTTP connection.
    _img?.src = '';
    _img = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
