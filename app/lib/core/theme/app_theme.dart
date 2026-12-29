import 'package:flutter/material.dart';

/// Paleta editorial escura para leitura de quadrinhos e mangás.
class AppTheme {
  const AppTheme._();

  static const Color defaultAccent = Color(0xFFE62429);
  static const Color bgInk = Color(0xFF0A0B0E);
  static const Color surfaceCard = Color(0xFF14161D);
  static const Color surfaceElevated = Color(0xFF1C1F29);
  static const Color borderHairline = Color(0xFF262A36);
  static const Color textPrimary = Color(0xFFF5F6FA);
  static const Color textMuted = Color(0xFFA3AABD);

  static Color parseHexColor(String? hex) {
    if (hex == null || hex.trim().isEmpty) return defaultAccent;
    final clean = hex.trim().replaceFirst('#', '');
    final normalized = clean.length == 6 ? 'FF$clean' : clean;
    final value = int.tryParse(normalized, radix: 16);
    if (value == null) return defaultAccent;
    return Color(value);
  }

  static ThemeData dark({Color accentColor = defaultAccent}) {
    final scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: accentColor,
      onPrimary: Colors.white,
      primaryContainer: accentColor.withValues(alpha: 0.18),
      onPrimaryContainer: textPrimary,
      secondary: accentColor,
      onSecondary: Colors.white,
      secondaryContainer: surfaceElevated,
      onSecondaryContainer: textPrimary,
      surface: bgInk,
      onSurface: textPrimary,
      surfaceContainerLowest: bgInk,
      surfaceContainerLow: surfaceCard,
      surfaceContainer: surfaceCard,
      surfaceContainerHigh: surfaceElevated,
      surfaceContainerHighest: const Color(0xFF232734),
      onSurfaceVariant: textMuted,
      outline: borderHairline,
      outlineVariant: borderHairline,
      error: const Color(0xFFFF5C5C),
      onError: Colors.white,
    );

    // Barlow e a versão estreita dela, que lembra letreiro de capa. Vão no app
    // para funcionar também sem internet.
    const bodyFont = 'Barlow';
    const displayFont = 'BarlowCondensed';

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bgInk,
      fontFamily: bodyFont,
      textTheme: ThemeData.dark().textTheme
          .apply(
            fontFamily: bodyFont,
            bodyColor: textPrimary,
            displayColor: textPrimary,
          )
          .copyWith(
            headlineLarge: const TextStyle(
              fontFamily: displayFont,
              color: textPrimary,
              fontSize: 36,
              fontWeight: FontWeight.w700,
            ),
            headlineMedium: const TextStyle(
              fontFamily: displayFont,
              color: textPrimary,
              fontSize: 29,
              fontWeight: FontWeight.w700,
            ),
            headlineSmall: const TextStyle(
              fontFamily: displayFont,
              color: textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w700,
            ),
            titleLarge: const TextStyle(
              fontFamily: displayFont,
              color: textPrimary,
              fontSize: 23,
              fontWeight: FontWeight.w700,
            ),
            titleMedium: const TextStyle(
              fontFamily: displayFont,
              color: textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
      appBarTheme: AppBarTheme(
        backgroundColor: bgInk,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: const TextStyle(
          fontFamily: displayFont,
          color: textPrimary,
          fontSize: 23,
          fontWeight: FontWeight.w700,
        ),
      ),
      cardTheme: CardThemeData(
        color: surfaceCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: textPrimary,
        actionTextColor: bgInk,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? bgInk : textMuted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.selected) ? textPrimary : surfaceElevated,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Color(0xFF6B7390)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: const Color(0xFF0F1117),
        surfaceTintColor: Colors.transparent,
        indicatorColor: accentColor,
        height: 68,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? textPrimary : textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? Colors.white : textMuted,
            size: 23,
          );
        }),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accentColor,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontFamily: bodyFont,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: textPrimary,
          textStyle: const TextStyle(
            fontFamily: bodyFont,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceCard,
        hintStyle: const TextStyle(color: textMuted, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderHairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderHairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accentColor, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceElevated,
        selectedColor: accentColor.withValues(alpha: 0.2),
        side: const BorderSide(color: borderHairline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: const TextStyle(fontSize: 12, color: textPrimary),
      ),
    );
  }
}
