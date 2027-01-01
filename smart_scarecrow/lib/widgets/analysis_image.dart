import 'package:flutter/material.dart';

import '../models/crop_analysis.dart';

class AnalysisImage extends StatelessWidget {
  const AnalysisImage({
    required this.analysis,
    this.fit = BoxFit.cover,
    this.boxes = const [],
    super.key,
  });

  final List<Rect> boxes;
  Widget _frame(BuildContext context, Widget child, int? frame, bool sync) =>
      frame == null || boxes.isEmpty
      ? child
      : CustomPaint(foregroundPainter: _Regions(boxes), child: child);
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
        frameBuilder: _frame,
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
              frameBuilder: _frame,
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
        frameBuilder: _frame,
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

/// Coordinates are fractions of the uncropped image, independent of preview size.
List<Rect> damageRects(CropAnalysis report) {
  if (!report.isRiceField || report.classification != 'PEST_INFESTED')
    return [];
  final raw = report.hybrid['boxes'];
  if (raw is! List) return [];
  final result = <Rect>[];
  for (final b in raw.whereType<Map>()) {
    final values = [b['left'], b['top'], b['right'], b['bottom']];
    if (!values.every((v) => v is num && v.isFinite && v >= 0 && v <= 1))
      continue;
    final rect = Rect.fromLTRB(
      values[0].toDouble(),
      values[1].toDouble(),
      values[2].toDouble(),
      values[3].toDouble(),
    );
    if (!rect.isEmpty) result.add(rect);
  }
  return result;
}

class DamagePhoto extends StatelessWidget {
  const DamagePhoto(this.report, {super.key});
  final CropAnalysis report;
  @override
  Widget build(BuildContext context) {
    final boxes = damageRects(report);
    // Center loosens the parent constraints. Stack follows the image itself,
    // excluding any letterboxing in both portrait and landscape photos.
    return Center(
      child: Stack(
        children: [
          AnalysisImage(analysis: report, fit: BoxFit.contain, boxes: boxes),
        ],
      ),
    );
  }
}

class _Regions extends CustomPainter {
  const _Regions(this.boxes);
  final List<Rect> boxes;
  @override
  void paint(Canvas canvas, Size size) {
    final thickness = (size.shortestSide * .012).clamp(1.5, 3.0).toDouble();
    final paint = Paint()..style = PaintingStyle.stroke;
    for (final b in boxes) {
      final rect = Rect.fromLTRB(
        b.left * size.width,
        b.top * size.height,
        b.right * size.width,
        b.bottom * size.height,
      );
      canvas.drawRect(
        rect,
        paint
          ..color = Colors.black87
          ..strokeWidth = thickness + 1.8,
      );
      canvas.drawRect(
        rect,
        paint
          ..color = const Color(0xffff593c)
          ..strokeWidth = thickness,
      );
    }
  }

  @override
  bool shouldRepaint(_Regions old) => old.boxes != boxes;
}
