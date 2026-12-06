import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// The Sendme mark: a gradient tile holding the transfer glyph.
///
/// Every size is derived from [size] so the splash, the header and any future
/// surface stay identical.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 46, this.showGlow = true});

  final double size;
  final bool showGlow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: AppTheme.logoGradient,
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: showGlow
            ? [
                BoxShadow(
                  color: AppTheme.primary.withValues(alpha: 0.3),
                  blurRadius: size * 0.26,
                  offset: Offset(0, size * 0.09),
                ),
              ]
            : null,
      ),
      child: Icon(
        Icons.swap_horizontal_circle_outlined,
        color: Colors.white,
        size: size * 0.57,
      ),
    );
  }
}
