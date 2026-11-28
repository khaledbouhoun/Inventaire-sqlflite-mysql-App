import 'package:flutter/material.dart';
import 'package:invontaire_local/constant/color.dart';

class AppRadius {
  static const double card = 16;
  static const double field = 12;
  static const double pill = 999;
}

class AppText {
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static const TextStyle title = TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColor.black, letterSpacing: -0.2);
  static const TextStyle heading = TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColor.black);
  static const TextStyle body = TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColor.black);
  static const TextStyle muted = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColor.textMuted);
  static const TextStyle code = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColor.primaryDark, fontFeatures: tabular);
  static const TextStyle number = TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColor.black, fontFeatures: tabular);
}

class AppTheme {
  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColor.primaryColor,
      primary: AppColor.primaryColor,
      surface: AppColor.surface,
      error: AppColor.danger,
      brightness: Brightness.light,
    );

    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.field),
      borderSide: const BorderSide(color: AppColor.border),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColor.background,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColor.background,
        foregroundColor: AppColor.black,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: AppText.title,
      ),
      cardTheme: CardThemeData(
        color: AppColor.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
          side: const BorderSide(color: AppColor.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColor.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: AppColor.primaryColor, width: 2)),
        errorBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: AppColor.danger)),
        focusedErrorBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: AppColor.danger, width: 2)),
        labelStyle: AppText.muted,
        hintStyle: const TextStyle(color: AppColor.grey),
        prefixIconColor: AppColor.textMuted,
        suffixIconColor: AppColor.textMuted,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColor.primaryColor,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColor.black,
          minimumSize: const Size(48, 52),
          side: const BorderSide(color: AppColor.border),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field)),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColor.primaryColor,
        foregroundColor: Colors.white,
        elevation: 2,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColor.background,
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColor.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          side: const BorderSide(color: AppColor.border),
        ),
      ),
      dividerTheme: const DividerThemeData(color: AppColor.border, thickness: 1, space: 1),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColor.primaryColor),
    );
  }
}
