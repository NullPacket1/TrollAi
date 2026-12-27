import 'package:flutter/material.dart';

class AppTheme {
  static const background = Color(0xFF18181C);
  static const surface = Color(0xFF222228);
  static const elevated = Color(0xFF2C2C34);
  static const accent = Color(0xFFB7A2FF);
  static const muted = Color(0xFF9B9AA6);

  static ThemeData get dark => _build(Brightness.dark);
  static ThemeData get light => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final bg = isDark ? background : const Color(0xFFFAFAFC);
    final panel = isDark ? surface : Colors.white;
    final raised = isDark ? elevated : const Color(0xFFEDEDF3);
    final textMuted = isDark ? muted : const Color(0xFF6D6D79);
    const primary = accent;
    return ThemeData(
      brightness: brightness,
      visualDensity: VisualDensity.compact,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        brightness: brightness,
        surface: panel,
        primary: isDark ? primary : const Color(0xFF6950C8),
        secondary: isDark ? primary : const Color(0xFF6950C8),
      ),
      useMaterial3: true,
      fontFamily: 'Roboto',
      appBarTheme: AppBarTheme(backgroundColor: bg, surfaceTintColor: Colors.transparent, elevation: 0, centerTitle: false),
      dividerColor: isDark ? Colors.white.withValues(alpha: 0.07) : Colors.black.withValues(alpha: 0.08),
      cardColor: panel,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panel,
        hintStyle: TextStyle(color: textMuted),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: isDark ? Colors.white.withValues(alpha: 0.07) : Colors.black.withValues(alpha: 0.08))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: primary, width: 1.2)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: panel,
        indicatorColor: raised,
        labelTextStyle: WidgetStatePropertyAll(TextStyle(color: textMuted, fontSize: 11)),
      ),
    );
  }
}
