import 'package:flutter/material.dart';

import '../services/live_analysis_service.dart';
import '../services/web_image_picker_stub.dart'
    if (dart.library.js_interop) '../services/web_image_picker_web.dart';

class UploadAnalysisButton extends StatefulWidget {
  const UploadAnalysisButton({
    this.compact = false,
    required this.connected,
    super.key,
  });

  final bool compact;
  final bool connected;

  @override
  State<UploadAnalysisButton> createState() => _UploadAnalysisButtonState();
}

class _UploadAnalysisButtonState extends State<UploadAnalysisButton> {
  static const _maxUploadBytes = 10 * 1024 * 1024;
  bool _uploading = false;

  Future<void> _handleUpload() async {
    if (_uploading) return;
    if (!isWebImageUploadSupported) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Image upload is available in the Web / Vercel site app (or drop photos into Pi test_images/).',
          ),
        ),
      );
      return;
    }

    final picked = await pickImageForUpload();
    if (!mounted || picked == null) return;

    if (picked.bytes.length > _maxUploadBytes) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Image exceeds the 10 MB limit.')),
      );
      return;
    }

    setState(() => _uploading = true);
    try {
      final message = await liveAnalysisService.uploadImageForAnalysis(
        picked.bytes,
        filename: picked.filename,
        mimeType: picked.mimeType,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact)
      return TextButton.icon(
        key: const Key('upload-image-button'),
        onPressed: widget.connected && !_uploading ? _handleUpload : null,
        icon: const Icon(Icons.upload_outlined),
        label: Text(_uploading ? 'Sending' : 'Upload'),
      );
    return FilledButton.tonalIcon(
      key: const Key('upload-image-button'),
      onPressed: widget.connected && !_uploading ? _handleUpload : null,
      icon: _uploading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.upload_file_rounded),
      label: Text(_uploading ? 'Uploading…' : 'Upload Image & Analyze'),
    );
  }
}
