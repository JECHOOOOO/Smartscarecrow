import 'package:flutter/material.dart';

import '../models/crop_analysis.dart';

class AnalysisImage extends StatelessWidget {
  const AnalysisImage({
    required this.analysis,
    this.fit = BoxFit.cover,
    super.key,
  });

  final CropAnalysis analysis;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final imageUrl = analysis.imageUrl;
    final imageBytes = analysis.imageBytes;
    if (imageUrl != null && imageUrl.isNotEmpty) {
      return Image.network(
        imageUrl,
        key: ValueKey(analysis.analysisId),
        fit: fit,
        gaplessPlayback: true,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return const Center(child: CircularProgressIndicator());
        },
        errorBuilder: (_, _, _) {
          if (imageBytes != null && imageBytes.isNotEmpty) {
            return Image.memory(
              imageBytes,
              key: ValueKey('${analysis.analysisId}-mem'),
              fit: fit,
              gaplessPlayback: true,
            );
          }
          return _FallbackImage(analysis: analysis, fit: fit);
        },
      );
    }
    if (imageBytes != null && imageBytes.isNotEmpty) {
      return Image.memory(
        imageBytes,
        key: ValueKey('${analysis.analysisId}-mem'),
        fit: fit,
        gaplessPlayback: true,
      );
    }
    return _FallbackImage(analysis: analysis, fit: fit);
  }
}

class _FallbackImage extends StatelessWidget {
  const _FallbackImage({required this.analysis, required this.fit});

  final CropAnalysis analysis;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final asset = analysis.imageAsset;
    if (asset != null) return Image.asset(asset, fit: fit);
    return const ColoredBox(
      color: Color(0xFFE7ECE8),
      child: Center(child: Icon(Icons.image_not_supported_outlined, size: 42)),
    );
  }
}
