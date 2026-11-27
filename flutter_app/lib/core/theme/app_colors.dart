import 'package:flutter/material.dart';

/// VayalLink colour tokens. This is the ONLY place colours are defined —
/// never introduce a colour outside this palette. Semantic colours
/// (success / warning / error / info) are reserved for their meanings.
abstract final class AppColors {
  // Brand
  static const primary = Color(0xFF174D35); // deep forest green
  static const primaryLight = Color(0xFFE4F0E7); // selected states
  static const secondary = Color(0xFFA8C686); // leaf green accents
  static const accent = Color(0xFFE9AD4A); // harvest gold highlights

  // Surfaces
  static const background = Color(0xFFF7F8F2);
  static const surface = Color(0xFFFFFFFF);
  static const border = Color(0xFFE2E8E1);

  // Text
  static const textPrimary = Color(0xFF1E2922);
  static const textSecondary = Color(0xFF718076);
  static const onPrimary = surface;

  // Semantic
  static const success = Color(0xFF27834D);
  static const warning = Color(0xFFD99A2B);
  static const error = Color(0xFFC84B43);
  static const info = Color(0xFF3478A8);

  /// Tinted background for a semantic/brand colour (chips, banners).
  static Color tint(Color c, [double alpha = 0.12]) => c.withValues(alpha: alpha);
}
