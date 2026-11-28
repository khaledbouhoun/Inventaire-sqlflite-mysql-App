import 'package:flutter/material.dart';

/// Unified palette shared with the Windows app.
class AppColor {
  // Core surfaces
  static const Color background = Color(0xFFF4F6FA);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color border = Color(0xFFE2E8F0);
  static const Color white = Colors.white;

  // Accent
  static const Color primaryColor = Color(0xFF0EA5E9);
  static const Color primaryDark = Color(0xFF1FA1C9);
  static const Color primarySoft = Color(0xFFE0F2FE);

  // Text
  static const Color black = Color(0xFF0F172A); // dark slate headers / text
  static const Color textMuted = Color(0xFF64748B);
  static const Color grey = Color(0xFF94A3B8);
  static const Color lightGrey = Color(0xFFE2E8F0);
  static const Color grey2 = Color(0xFFCBD5E1);

  // Semantic
  static const Color success = Color(0xFF16A34A);
  static const Color successSoft = Color(0xFFDCFCE7);
  static const Color warning = Color(0xFFD97706);
  static const Color warningSoft = Color(0xFFFEF3C7);
  static const Color danger = Color(0xFFDC2626);
  static const Color dangerSoft = Color(0xFFFEE2E2);

  // Legacy aliases (kept for existing references)
  static const Color redColor = danger;
  static const Color secendcolor = black;
  static const Color thirdColor = dangerSoft;
  static const Color accentColor = primaryColor;
}
