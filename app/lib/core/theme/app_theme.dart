import 'package:flutter/material.dart';

/// Gera o tema Material 3 escuro do leitor com cor de destaque dinâmica por editora.
class AppTheme {
  const AppTheme._();

  static const Color defaultAccent = Color(0xFFE62429);

  static Color parseHexColor(String? hex) {
    if (hex == null || hex.trim().isEmpty) return defaultAccent;
    final clean = hex.trim().replaceFirst('#', '');
    final normalized = clean.length == 6 ? 'FF$clean' : clean;
    final value = int.tryParse(normalized, radix: 16);
    if (value == null) return defaultAccent;
    return Color(value);
  }

  static ThemeData dark({Color accentColor = defaultAccent}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: accentColor,
      brightness: Brightness.dark,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: const Color(0xFF0E0F12),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF181A20),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
