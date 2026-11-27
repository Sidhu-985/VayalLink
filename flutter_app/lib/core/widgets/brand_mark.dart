import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

/// VayalLink logo: a sprout rising over paddy furrows, plus the wordmark.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40, this.showWordmark = true});
  final double size;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'VayalLink',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(size * 0.3)),
            child: CustomPaint(painter: _LogoPainter()),
          ),
          if (showWordmark) ...[
            AppSpacing.gapXs,
            Text.rich(
              TextSpan(children: [
                TextSpan(text: 'Vayal', style: AppTypography.h3.copyWith(fontWeight: FontWeight.w800)),
                TextSpan(
                  text: 'Link',
                  style: AppTypography.h3.copyWith(fontWeight: FontWeight.w800, color: AppColors.success),
                ),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final furrow = Paint()
      ..color = AppColors.secondary
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.width * 0.06
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 2; i++) {
      final y = s.height * (0.72 + i * 0.13);
      canvas.drawPath(
        Path()
          ..moveTo(s.width * 0.18, y)
          ..quadraticBezierTo(s.width * 0.5, y - s.height * 0.1, s.width * 0.82, y),
        furrow,
      );
    }
    final stem = Paint()
      ..color = AppColors.surface
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.width * 0.07
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(s.width * 0.5, s.height * 0.64), Offset(s.width * 0.5, s.height * 0.34), stem);
    final leaf = Paint()..color = AppColors.surface;
    final left = Path()
      ..moveTo(s.width * 0.5, s.height * 0.46)
      ..quadraticBezierTo(s.width * 0.22, s.height * 0.42, s.width * 0.24, s.height * 0.2)
      ..quadraticBezierTo(s.width * 0.46, s.height * 0.24, s.width * 0.5, s.height * 0.46);
    final right = Path()
      ..moveTo(s.width * 0.5, s.height * 0.38)
      ..quadraticBezierTo(s.width * 0.78, s.height * 0.34, s.width * 0.78, s.height * 0.14)
      ..quadraticBezierTo(s.width * 0.54, s.height * 0.16, s.width * 0.5, s.height * 0.38);
    canvas.drawPath(left, leaf);
    canvas.drawPath(right, Paint()..color = AppColors.accent);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
