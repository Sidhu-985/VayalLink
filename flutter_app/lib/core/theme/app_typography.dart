import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_colors.dart';

/// Typography tokens.
///
/// Latin glyphs render in Manrope; Malayalam glyphs fall through to
/// Noto Sans Malayalam via [fontFamilyFallback], so mixed
/// Malayalam–English strings ("നാളെ ഒരു tractor") always render in the
/// correct script font — Malayalam is never forced into a Latin font.
abstract final class AppTypography {
  static String get _latin => GoogleFonts.manrope().fontFamily!;
  static String get _malayalam => GoogleFonts.notoSansMalayalam().fontFamily!;

  static TextStyle _base(double size, FontWeight weight, double height,
          {Color color = AppColors.textPrimary}) =>
      TextStyle(
        fontFamily: _latin,
        fontFamilyFallback: [_malayalam],
        fontSize: size,
        fontWeight: weight,
        height: height, // generous: Malayalam has tall conjuncts
        color: color,
        letterSpacing: 0,
      );

  static TextStyle get display => _base(36, FontWeight.w700, 1.25);
  static TextStyle get h1 => _base(28, FontWeight.w700, 1.3);
  static TextStyle get h2 => _base(24, FontWeight.w600, 1.35);
  static TextStyle get h3 => _base(20, FontWeight.w600, 1.4);
  static TextStyle get bodyLarge => _base(18, FontWeight.w400, 1.55);
  static TextStyle get body => _base(16, FontWeight.w400, 1.55);
  static TextStyle get supporting =>
      _base(14, FontWeight.w400, 1.5, color: AppColors.textSecondary);
  static TextStyle get caption =>
      _base(12, FontWeight.w500, 1.45, color: AppColors.textSecondary);
  static TextStyle get label => _base(16, FontWeight.w600, 1.3);
  static TextStyle get labelSmall => _base(14, FontWeight.w600, 1.3);

  static TextTheme get textTheme => TextTheme(
        displayLarge: display,
        displayMedium: display,
        headlineLarge: h1,
        headlineMedium: h2,
        headlineSmall: h3,
        titleLarge: h3,
        titleMedium: label,
        titleSmall: labelSmall,
        bodyLarge: bodyLarge,
        bodyMedium: body,
        bodySmall: supporting,
        labelLarge: label,
        labelMedium: labelSmall,
        labelSmall: caption,
      );
}
