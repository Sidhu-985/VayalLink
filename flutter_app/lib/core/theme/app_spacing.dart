import 'package:flutter/material.dart';

/// 8px spacing system with a 4px micro unit.
/// Allowed values: 4, 8, 12, 16, 24, 32, 40, 48, 64.
abstract final class AppSpacing {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 24.0;
  static const xl = 32.0;
  static const xxl = 40.0;
  static const xxxl = 48.0;
  static const huge = 64.0;

  /// Standard horizontal page gutter.
  static const page = EdgeInsets.symmetric(horizontal: md);

  /// Minimum touch target (accessibility).
  static const minTouch = 48.0;

  /// Minimum button / input height.
  static const controlHeight = 52.0;

  static const gapXxs = SizedBox(width: xxs, height: xxs);
  static const gapXs = SizedBox(width: xs, height: xs);
  static const gapSm = SizedBox(width: sm, height: sm);
  static const gapMd = SizedBox(width: md, height: md);
  static const gapLg = SizedBox(width: lg, height: lg);
  static const gapXl = SizedBox(width: xl, height: xl);
}

abstract final class AppRadius {
  static const small = 8.0; // chips, compact controls
  static const medium = 12.0; // inputs, buttons
  static const large = 20.0; // cards, containers
  static const xLarge = 28.0; // voice panels
  static const full = 9999.0;

  static final smallAll = BorderRadius.circular(small);
  static final mediumAll = BorderRadius.circular(medium);
  static final largeAll = BorderRadius.circular(large);
  static final xLargeAll = BorderRadius.circular(xLarge);
  static final fullAll = BorderRadius.circular(full);
}

abstract final class AppShadows {
  static const subtle = [
    BoxShadow(color: Color(0x0D174D35), blurRadius: 6, offset: Offset(0, 2)),
  ];
  static const medium = [
    BoxShadow(color: Color(0x14174D35), blurRadius: 18, offset: Offset(0, 6)),
  ];
  static const strong = [
    BoxShadow(color: Color(0x1F174D35), blurRadius: 32, offset: Offset(0, 12)),
  ];
}

abstract final class AppMotion {
  static const fast = Duration(milliseconds: 150);
  static const normal = Duration(milliseconds: 250);
  static const slow = Duration(milliseconds: 400);
  static const curve = Curves.easeOutCubic;
}
