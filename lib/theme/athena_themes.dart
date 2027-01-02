import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

class AthenaThemePalette {
  final String id;
  final String name;
  final String subtitle;
  final Brightness brightness;
  final Color background;
  final Color card;
  final Color elevated;
  final Color bar;
  final Color accent;
  final Color secondaryAccent;
  final Color text;
  final Color mutedText;
  final Color separator;
  final Color upvote;
  final Color downvote;
  final Color save;

  const AthenaThemePalette({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.brightness,
    required this.background,
    required this.card,
    required this.elevated,
    required this.bar,
    required this.accent,
    required this.secondaryAccent,
    required this.text,
    required this.mutedText,
    required this.separator,
    this.upvote = const Color(0xFFFF6B35),
    this.downvote = const Color(0xFF7C8BFF),
    this.save = const Color(0xFF34C759),
  });

  ThemeData toThemeData({bool voteArrowsUseAccent = false}) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: isDark ? const Color(0xFF0A0C16) : Colors.white,
      secondary: secondaryAccent,
      onSecondary: Colors.white,
      error: const Color(0xFFFF5A5F),
      onError: Colors.white,
      surface: card,
      onSurface: text,
      surfaceContainerHighest: elevated,
      outline: separator,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      canvasColor: background,
      cardColor: card,
      dividerColor: separator,
      // Native iOS-style interactive edge-swipe back transitions on Android!
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bar,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0.4,
        centerTitle: true,
        titleTextStyle: TextStyle(
          color: text,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.35,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: bar,
        indicatorColor: accent.withValues(alpha: 0.16),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? accent : mutedText,
            size: 24,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            color: selected ? accent : mutedText,
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          );
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: elevated,
        contentTextStyle: TextStyle(color: text, fontWeight: FontWeight.w500),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: separator.withValues(alpha: 0.65), width: 0.7),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevated,
        hintStyle: TextStyle(color: mutedText),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: separator),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: separator),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? accent : mutedText,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? accent.withValues(alpha: 0.35)
              : separator,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: accent,
        foregroundColor: isDark ? const Color(0xFF0A0C16) : Colors.white,
        shape: const CircleBorder(),
      ),
      dividerTheme: DividerThemeData(
        color: separator,
        thickness: 0.7,
        space: 1,
      ),
    );
  }
}

/// Selectable comment thread depth color themes (iOS-style vibrant vertical bars).
class CommentThreadColorTheme {
  final String id;
  final String name;
  final List<Color> colors;

  const CommentThreadColorTheme({
    required this.id,
    required this.name,
    required this.colors,
  });
}

const List<CommentThreadColorTheme> kCommentThreadThemes = [
  CommentThreadColorTheme(
    id: 'rainbow',
    name: 'Rainbow',
    colors: [
      Color(0xFF0A84FF), // iOS Blue
      Color(0xFF30D158), // iOS Green
      Color(0xFFFFD60A), // iOS Yellow
      Color(0xFFFF9F0A), // iOS Orange
      Color(0xFFFF453A), // iOS Red
      Color(0xFFBF5AF2), // iOS Purple
    ],
  ),
  CommentThreadColorTheme(
    id: 'ocean',
    name: 'Ocean',
    colors: [
      Color(0xFF0A84FF),
      Color(0xFF32ADE6),
      Color(0xFF5AC8FA),
      Color(0xFF64D2FF),
      Color(0xFF2CD4BF),
      Color(0xFF5E5CE6),
    ],
  ),
  CommentThreadColorTheme(
    id: 'sunset',
    name: 'Sunset',
    colors: [
      Color(0xFFFF6B35),
      Color(0xFFFF9F0A),
      Color(0xFFFFD60A),
      Color(0xFFFF453A),
      Color(0xFFFF375F),
      Color(0xFFBF5AF2),
    ],
  ),
  CommentThreadColorTheme(
    id: 'monochrome',
    name: 'Monochrome',
    colors: [
      Color(0xFF8E8E93),
      Color(0xFF636366),
      Color(0xFF98989D),
      Color(0xFF48484A),
      Color(0xFFAEAEB2),
      Color(0xFF636366),
    ],
  ),
];

List<Color> resolveThreadDepthColors(String themeId) {
  return kCommentThreadThemes
      .firstWhere(
        (t) => t.id == themeId,
        orElse: () => kCommentThreadThemes.first,
      )
      .colors;
}

/// Default Rainbow thread depth colors for nested comment threads.
const List<Color> kThreadDepthColors = [
  Color(0xFF0A84FF), // iOS Blue
  Color(0xFF30D158), // iOS Green
  Color(0xFFFFD60A), // iOS Yellow
  Color(0xFFFF9F0A), // iOS Orange
  Color(0xFFFF453A), // iOS Red
  Color(0xFFBF5AF2), // iOS Purple
];

const List<AthenaThemePalette> kAthenaThemes = [
  AthenaThemePalette(
    id: 'athena_midnight',
    name: 'Athena Midnight',
    subtitle: 'Deep midnight-indigo & burnished owl gold',
    brightness: Brightness.dark,
    background: Color(0xFF080A14),
    card: Color(0xFF101325),
    elevated: Color(0xFF181C34),
    bar: Color(0xFF0B0E1D),
    accent: Color(0xFFF2B649),
    secondaryAccent: Color(0xFF6B7CFF),
    text: Color(0xFFF4F6FC),
    mutedText: Color(0xFF949BB8),
    separator: Color(0xFF232844),
  ),
  AthenaThemePalette(
    id: 'pure_black',
    name: 'Pure Black',
    subtitle: 'True AMOLED black with crisp sapphire blue',
    brightness: Brightness.dark,
    background: Color(0xFF000000),
    card: Color(0xFF0D0D0F),
    elevated: Color(0xFF1A1A1E),
    bar: Color(0xFF050507),
    accent: Color(0xFF3B9EFF),
    secondaryAccent: Color(0xFF5AC8FA),
    text: Color(0xFFFFFFFF),
    mutedText: Color(0xFF8E8E93),
    separator: Color(0xFF222226),
  ),
  AthenaThemePalette(
    id: 'outrun',
    name: 'Outrun',
    subtitle: 'Synthwave violet & neon magenta',
    brightness: Brightness.dark,
    background: Color(0xFF110921),
    card: Color(0xFF1B1033),
    elevated: Color(0xFF27184A),
    bar: Color(0xFF140B29),
    accent: Color(0xFFFF4DA6),
    secondaryAccent: Color(0xFF3EE6FF),
    text: Color(0xFFFDF6FF),
    mutedText: Color(0xFFB5A4D4),
    separator: Color(0xFF33215C),
  ),
  AthenaThemePalette(
    id: 'sunset',
    name: 'Sunset',
    subtitle: 'Warm charcoal with golden-coral accents',
    brightness: Brightness.dark,
    background: Color(0xFF141114),
    card: Color(0xFF1F1A1E),
    elevated: Color(0xFF2B2329),
    bar: Color(0xFF181418),
    accent: Color(0xFFFF8856),
    secondaryAccent: Color(0xFFFFC266),
    text: Color(0xFFFAF3EE),
    mutedText: Color(0xFFAFA09A),
    separator: Color(0xFF362C33),
  ),
  AthenaThemePalette(
    id: 'athena_light',
    name: 'Athena Light',
    subtitle: 'Crisp daytime light with cobalt accents',
    brightness: Brightness.light,
    background: Color(0xFFF2F3F7),
    card: Color(0xFFFFFFFF),
    elevated: Color(0xFFE9ECF2),
    bar: Color(0xFFFFFFFF),
    accent: Color(0xFF007AFF),
    secondaryAccent: Color(0xFF5856D6),
    text: Color(0xFF12141C),
    mutedText: Color(0xFF63687A),
    separator: Color(0xFFDDE1EA),
  ),
  AthenaThemePalette(
    id: 'sepia_paper',
    name: 'Sepia Paper',
    subtitle: 'Warm book-paper daylight reading mode',
    brightness: Brightness.light,
    background: Color(0xFFF4EFE4),
    card: Color(0xFFFAF6EC),
    elevated: Color(0xFFECE4D2),
    bar: Color(0xFFF8F3E7),
    accent: Color(0xFFB96420),
    secondaryAccent: Color(0xFF7B5EA7),
    text: Color(0xFF261F17),
    mutedText: Color(0xFF746858),
    separator: Color(0xFFDFD5C2),
  ),
];

/// Legacy theme IDs from earlier Athena builds mapped to current canonical IDs
/// so existing users never lose their selected theme across updates.
const Map<String, String> kLegacyThemeIdAliases = {
  'apollo_pure_black': 'pure_black',
  'apollo_outrun': 'outrun',
  'apollo_sunset': 'sunset',
  'apollo_light': 'athena_light',
  'apollo_sepia': 'sepia_paper',
};

String normalizeThemeId(String id) => kLegacyThemeIdAliases[id] ?? id;

AthenaThemePalette resolveThemePalette(String id) {
  final normalized = normalizeThemeId(id);
  return kAthenaThemes.firstWhere(
    (t) => t.id == normalized,
    orElse: () => kAthenaThemes.first,
  );
}
