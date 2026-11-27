import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Meaningful icon for each equipment type (the backend provides no photos,
/// so we use consistent iconography rather than invented imagery).
IconData equipmentIcon(String? type) => switch (type) {
      'tractor' => Icons.agriculture_rounded,
      'power_tiller' => Icons.yard_rounded,
      'harvester' => Icons.grass_rounded,
      'irrigation_pump' => Icons.water_drop_rounded,
      'sprayer' => Icons.shower_rounded,
      _ => Icons.handyman_rounded,
    };

/// Square tile showing the equipment icon on a soft field-green surface,
/// with a thin "furrow" stripe motif — a subtle nod to paddy fields.
class EquipmentVisual extends StatelessWidget {
  const EquipmentVisual({super.key, required this.type, this.size = 64, this.inverted = false});

  final String? type;
  final double size;
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    final bg = inverted ? AppColors.primary : AppColors.primaryLight;
    final fg = inverted ? AppColors.onPrimary : AppColors.primary;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: bg, borderRadius: AppRadius.mediumAll),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _FurrowPainter(
                  color: (inverted ? AppColors.secondary : AppColors.secondary).withValues(alpha: inverted ? 0.25 : 0.45),
                ),
              ),
            ),
            Center(child: Icon(equipmentIcon(type), size: size * 0.5, color: fg)),
          ],
        ),
      ),
    );
  }
}

class _FurrowPainter extends CustomPainter {
  _FurrowPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    // Gentle curved rows along the bottom third, like field furrows.
    for (var i = 0; i < 3; i++) {
      final y = size.height * (0.72 + i * 0.1);
      final path = Path()
        ..moveTo(0, y)
        ..quadraticBezierTo(size.width / 2, y - size.height * 0.08, size.width, y);
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _FurrowPainter old) => old.color != color;
}
