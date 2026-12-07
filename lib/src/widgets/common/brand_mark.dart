import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// The Sendme mark: an accent tile holding a two-way transfer glyph.
///
/// Every dimension is derived from [size] so the splash and the header always
/// match.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Sendme',
      image: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppColors.accent,
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: CustomPaint(painter: _TransferGlyph(strokeWidth: size * 0.075)),
      ),
    );
  }
}

class _TransferGlyph extends CustomPainter {
  const _TransferGlyph({required this.strokeWidth});

  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final w = size.width;
    final h = size.height;
    final left = w * 0.28;
    final right = w * 0.72;

    // Up arrow on the right.
    canvas.drawLine(Offset(right, h * 0.72), Offset(right, h * 0.3), paint);
    canvas.drawLine(
      Offset(right, h * 0.3),
      Offset(right - w * 0.09, h * 0.39),
      paint,
    );
    canvas.drawLine(
      Offset(right, h * 0.3),
      Offset(right + w * 0.09, h * 0.39),
      paint,
    );

    // Down arrow on the left.
    canvas.drawLine(Offset(left, h * 0.28), Offset(left, h * 0.7), paint);
    canvas.drawLine(
      Offset(left, h * 0.7),
      Offset(left - w * 0.09, h * 0.61),
      paint,
    );
    canvas.drawLine(
      Offset(left, h * 0.7),
      Offset(left + w * 0.09, h * 0.61),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _TransferGlyph oldDelegate) =>
      oldDelegate.strokeWidth != strokeWidth;
}
