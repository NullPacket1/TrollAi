import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  static const background = Color(0xFF1E1E1E);
  static const surface = Color(0xFF2A2A2C);
  static const elevated = Color(0xFF3A3A3C);
  static const accent = Color(0xFF0A84FF);
  static const muted = Color(0xFF98989D);

  static List<String> get persianFallback => [GoogleFonts.vazirmatn().fontFamily!];

  static ThemeData get dark => _build(Brightness.dark);
  static ThemeData get light => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final bg = isDark ? background : const Color(0xFFF5F5F7);
    final panel = isDark ? surface : Colors.white;
    final raised = isDark ? elevated : const Color(0xFFE8E8ED);
    final textMuted = isDark ? muted : const Color(0xFF6D6D79);
    const primary = accent;
    return ThemeData(
      brightness: brightness,
      visualDensity: VisualDensity.compact,
      textTheme: GoogleFonts.interTextTheme(ThemeData(brightness: brightness).textTheme)
          .apply(fontFamilyFallback: persianFallback),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
      }),
      dialogTheme: DialogThemeData(
        backgroundColor: panel.withValues(alpha: .94),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: panel.withValues(alpha: .96),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        brightness: brightness,
        surface: panel,
        primary: isDark ? primary : const Color(0xFF007AFF),
        secondary: isDark ? primary : const Color(0xFF007AFF),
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
