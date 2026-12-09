import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/ui_prefs.dart';

@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.border,
    required this.borderSoft,
    required this.accent,
    required this.overviewGradient,
    this.brightness = Brightness.dark,
    this.onAccent = Colors.black,
    this.text1 = T.text1,
    this.text2 = T.text2,
    this.text3 = T.text3,
    this.up = T.up,
    this.down = T.down,
    this.warning = T.warning,
    this.trendFrom = T.trendFrom,
    this.cardBg1 = const Color(0xFF1F2B38),
    this.cardBg2 = const Color(0xFF2D3B4A),
    this.cardBg3 = const Color(0xFF1A2027),
    this.cardGlow1 = const Color(0x3DD5B276),
    this.cardGlow2 = const Color(0x339BAFC3),
    this.cardBorder = const Color(0x73D5B276),
    this.cardDivider = const Color(0x24E6E8EB),
    this.cardText1 = const Color(0xFFF3F5F7),
    this.cardText2 = const Color(0xB8E6E8EB),
    this.cardText3 = const Color(0x80E6E8EB),
    this.cardUp = const Color(0xFFFF9C98),
    this.cardDown = const Color(0xFF7ED4B8),
    this.cardAccent = const Color(0xFFE5C487),
  });

  static const graphite = AppPalette(
    bg: T.bg,
    surface: T.surface,
    surface2: T.surface2,
    border: T.border,
    borderSoft: T.borderSoft,
    accent: T.accent,
    overviewGradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF1F2B38), Color(0xFF2D3B4A), Color(0xFF1A2027)],
    ),
  );

  static const ivoryPaper = AppPalette(
    brightness: Brightness.light,
    bg: Color(0xFFF2EDE3),
    surface: Color(0xFFFFFCF6),
    surface2: Color(0xFFEFE9DC),
    border: Color(0xFFAAA292),
    borderSoft: Color(0xFFE0DACD),
    accent: Color(0xFF384F86),
    text1: Color(0xFF24292D),
    text2: Color(0xFF645E55),
    text3: Color(0xFF6C655B),
    up: Color(0xFFAC393D),
    down: Color(0xFF176950),
    warning: Color(0xFF795112),
    onAccent: Colors.white,
    trendFrom: Color(0xFF384F86),
    overviewGradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF1E2E52), Color(0xFF2D4578), Color(0xFF17233D)],
    ),
    cardBg1: Color(0xFF1E2E52),
    cardBg2: Color(0xFF2D4578),
    cardBg3: Color(0xFF17233D),
    cardGlow1: Color(0x47E2BD78),
    cardGlow2: Color(0x427298E0),
    cardBorder: Color(0x85C4A872),
    cardDivider: Color(0x26FFFCF6),
    cardText1: Color(0xFFFFFDF8),
    cardText2: Color(0xC2FFFCF6),
    cardText3: Color(0x85FFFCF6),
    cardUp: Color(0xFFFFA6A2),
    cardDown: Color(0xFF82DFC1),
    cardAccent: Color(0xFFE8C784),
  );

  static const deepSeaAmber = AppPalette(
    bg: Color(0xFF0D1A27),
    surface: Color(0xFF172A3A),
    surface2: Color(0xFF203447),
    border: Color(0xFF506377),
    borderSoft: Color(0xFF334658),
    accent: Color(0xFFEBB971),
    text1: Color(0xFFF7F2E8),
    text2: Color(0xFFB6C6D0),
    text3: Color(0xFFA3B2BE),
    up: Color(0xFFFF9D97),
    down: Color(0xFF77D4AF),
    warning: Color(0xFFF8CC87),
    onAccent: Color(0xFF0D1A27),
    trendFrom: Color(0xFFEBB971),
    overviewGradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF0E2336), Color(0xFF1D3E59), Color(0xFF102030)],
    ),
    cardBg1: Color(0xFF0E2336),
    cardBg2: Color(0xFF1D3E59),
    cardBg3: Color(0xFF102030),
    cardGlow1: Color(0x52EBB971),
    cardGlow2: Color(0x3D4194C6),
    cardBorder: Color(0x8AEBB971),
    cardDivider: Color(0x26F7F2E8),
    cardText1: Color(0xFFFAF5EC),
    cardText2: Color(0xC2F7F2E8),
    cardText3: Color(0x85F7F2E8),
    cardUp: Color(0xFFFFA69F),
    cardDown: Color(0xFF7DE0B9),
    cardAccent: Color(0xFFF4C77E),
  );

  static const porcelainIris = AppPalette(
    brightness: Brightness.light,
    bg: Color(0xFFF1EEF8),
    surface: Color(0xFFFDFCFF),
    surface2: Color(0xFFEDE7F5),
    border: Color(0xFFADA4BD),
    borderSoft: Color(0xFFDFD8E9),
    accent: Color(0xFF7354AF),
    text1: Color(0xFF29243A),
    text2: Color(0xFF655D76),
    text3: Color(0xFF6D637A),
    up: Color(0xFFA63A52),
    down: Color(0xFF236A59),
    warning: Color(0xFF795112),
    onAccent: Colors.white,
    trendFrom: Color(0xFF7354AF),
    overviewGradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF37255A), Color(0xFF543984), Color(0xFF281B42)],
    ),
    cardBg1: Color(0xFF37255A),
    cardBg2: Color(0xFF543984),
    cardBg3: Color(0xFF281B42),
    cardGlow1: Color(0x4DD4B6FF),
    cardGlow2: Color(0x38F2BEDA),
    cardBorder: Color(0x85C4ACF2),
    cardDivider: Color(0x29FDFCFF),
    cardText1: Color(0xFFFDFCFF),
    cardText2: Color(0xC7FDFCFF),
    cardText3: Color(0x8AFDFCFF),
    cardUp: Color(0xFFFFAEBF),
    cardDown: Color(0xFF8EE2CA),
    cardAccent: Color(0xFFDFC9FF),
  );

  static const cocoaMoonlight = AppPalette(
    bg: Color(0xFF211C1B),
    surface: Color(0xFF302929),
    surface2: Color(0xFF3C3332),
    border: Color(0xFF70615C),
    borderSoft: Color(0xFF504441),
    // Warm moonlight champagne gold (harmonized with cocoa — no cold blue).
    accent: Color(0xFFE2C59B),
    text1: Color(0xFFFAEEE4),
    text2: Color(0xFFCEC1B9),
    text3: Color(0xFFB7A8A1),
    up: Color(0xFFFFA29E),
    down: Color(0xFF91D4AA),
    warning: Color(0xFFEDC481),
    onAccent: Color(0xFF211C1B),
    trendFrom: Color(0xFFE2C59B),
    overviewGradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF3A2A24), Color(0xFF543D33), Color(0xFF291E1B)],
    ),
    cardBg1: Color(0xFF3A2A24),
    cardBg2: Color(0xFF543D33),
    cardBg3: Color(0xFF291E1B),
    cardGlow1: Color(0x4DEDC481),
    cardGlow2: Color(0x3DD9A58E),
    cardBorder: Color(0x85E2C59B),
    cardDivider: Color(0x26FAEEE4),
    cardText1: Color(0xFFFDF5EE),
    cardText2: Color(0xC2FAEEE4),
    cardText3: Color(0x85FAEEE4),
    cardUp: Color(0xFFFFADA8),
    cardDown: Color(0xFF9BE0B4),
    cardAccent: Color(0xFFF0D2A4),
  );

  static AppPalette forPreset(AppColorPreset preset) => switch (preset) {
    AppColorPreset.graphite => graphite,
    AppColorPreset.ivoryPaper => ivoryPaper,
    AppColorPreset.deepSeaAmber => deepSeaAmber,
    AppColorPreset.porcelainIris => porcelainIris,
    AppColorPreset.cocoaMoonlight => cocoaMoonlight,
  };

  final Color bg;
  final Color surface;
  final Color surface2;
  final Color border;
  final Color borderSoft;
  final Color accent;
  final LinearGradient overviewGradient;
  final Brightness brightness;
  final Color onAccent;
  final Color text1;
  final Color text2;
  final Color text3;
  final Color up;
  final Color down;
  final Color warning;
  final Color trendFrom;
  final Color cardBg1;
  final Color cardBg2;
  final Color cardBg3;
  final Color cardGlow1;
  final Color cardGlow2;
  final Color cardBorder;
  final Color cardDivider;
  final Color cardText1;
  final Color cardText2;
  final Color cardText3;
  final Color cardUp;
  final Color cardDown;
  final Color cardAccent;

  bool get isLight => brightness == Brightness.light;
  Color get trendTo => trendFrom;
  LinearGradient get trendGradient =>
      LinearGradient(colors: [trendFrom, trendTo]);
  LinearGradient get trendAreaGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [trendFrom.withValues(alpha: 0.10), trendFrom.withValues(alpha: 0)],
  );

  /// Error notification background, used with the default snackbar text.
  Color get errorFill =>
      isLight ? Color.alphaBlend(up.withValues(alpha: 0.09), surface) : up;

  /// Keep categorical and comparison marks distinguishable on light panels.
  Color dataColor(Color color) =>
      isLight ? Color.lerp(color, text1, 0.42)! : color;

  /// Monospace is reserved for measurements and instrument codes.
  TextStyle mono({
    double size = 14,
    Color? color,
    FontWeight weight = FontWeight.w400,
  }) => TextStyle(
    fontSize: size,
    color: color ?? text1,
    fontWeight: weight,
    fontFamily: 'Consolas',
    fontFamilyFallback: const [
      'monospace',
      'Menlo',
      'Droid Sans Mono',
      'Courier New',
    ],
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  TextStyle label({double size = 11, Color? color}) => TextStyle(
    fontSize: size,
    color: color ?? text2,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.1,
  );

  /// Red for positive, green for negative (China convention).
  Color changeColor(double value) =>
      value == 0 ? text2 : (value > 0 ? up : down);

  Color heat(double value, double min, double max) {
    final scale = math.max(min.abs(), max.abs());
    if (value == 0 || !value.isFinite || !scale.isFinite || scale == 0) {
      return Colors.transparent;
    }
    final intensity = (value.abs() / scale).clamp(0.0, 1.0);
    return (value > 0 ? up : down).withValues(alpha: 0.12 + 0.22 * intensity);
  }

  @override
  AppPalette copyWith({
    Color? bg,
    Color? surface,
    Color? surface2,
    Color? border,
    Color? borderSoft,
    Color? accent,
    LinearGradient? overviewGradient,
    Brightness? brightness,
    Color? onAccent,
    Color? text1,
    Color? text2,
    Color? text3,
    Color? up,
    Color? down,
    Color? warning,
    Color? trendFrom,
    Color? cardBg1,
    Color? cardBg2,
    Color? cardBg3,
    Color? cardGlow1,
    Color? cardGlow2,
    Color? cardBorder,
    Color? cardDivider,
    Color? cardText1,
    Color? cardText2,
    Color? cardText3,
    Color? cardUp,
    Color? cardDown,
    Color? cardAccent,
  }) => AppPalette(
    bg: bg ?? this.bg,
    surface: surface ?? this.surface,
    surface2: surface2 ?? this.surface2,
    border: border ?? this.border,
    borderSoft: borderSoft ?? this.borderSoft,
    accent: accent ?? this.accent,
    overviewGradient: overviewGradient ?? this.overviewGradient,
    brightness: brightness ?? this.brightness,
    onAccent: onAccent ?? this.onAccent,
    text1: text1 ?? this.text1,
    text2: text2 ?? this.text2,
    text3: text3 ?? this.text3,
    up: up ?? this.up,
    down: down ?? this.down,
    warning: warning ?? this.warning,
    trendFrom: trendFrom ?? this.trendFrom,
    cardBg1: cardBg1 ?? this.cardBg1,
    cardBg2: cardBg2 ?? this.cardBg2,
    cardBg3: cardBg3 ?? this.cardBg3,
    cardGlow1: cardGlow1 ?? this.cardGlow1,
    cardGlow2: cardGlow2 ?? this.cardGlow2,
    cardBorder: cardBorder ?? this.cardBorder,
    cardDivider: cardDivider ?? this.cardDivider,
    cardText1: cardText1 ?? this.cardText1,
    cardText2: cardText2 ?? this.cardText2,
    cardText3: cardText3 ?? this.cardText3,
    cardUp: cardUp ?? this.cardUp,
    cardDown: cardDown ?? this.cardDown,
    cardAccent: cardAccent ?? this.cardAccent,
  );

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    return AppPalette(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderSoft: Color.lerp(borderSoft, other.borderSoft, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      brightness: t < 0.5 ? brightness : other.brightness,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      text1: Color.lerp(text1, other.text1, t)!,
      text2: Color.lerp(text2, other.text2, t)!,
      text3: Color.lerp(text3, other.text3, t)!,
      up: Color.lerp(up, other.up, t)!,
      down: Color.lerp(down, other.down, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      trendFrom: Color.lerp(trendFrom, other.trendFrom, t)!,
      overviewGradient: LinearGradient.lerp(
        overviewGradient,
        other.overviewGradient,
        t,
      )!,
      cardBg1: Color.lerp(cardBg1, other.cardBg1, t)!,
      cardBg2: Color.lerp(cardBg2, other.cardBg2, t)!,
      cardBg3: Color.lerp(cardBg3, other.cardBg3, t)!,
      cardGlow1: Color.lerp(cardGlow1, other.cardGlow1, t)!,
      cardGlow2: Color.lerp(cardGlow2, other.cardGlow2, t)!,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
      cardDivider: Color.lerp(cardDivider, other.cardDivider, t)!,
      cardText1: Color.lerp(cardText1, other.cardText1, t)!,
      cardText2: Color.lerp(cardText2, other.cardText2, t)!,
      cardText3: Color.lerp(cardText3, other.cardText3, t)!,
      cardUp: Color.lerp(cardUp, other.cardUp, t)!,
      cardDown: Color.lerp(cardDown, other.cardDown, t)!,
      cardAccent: Color.lerp(cardAccent, other.cardAccent, t)!,
    );
  }
}

extension AppPaletteContext on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.graphite;
}

/// Layout constants and the original graphite colors.
class T {
  T._();

  static const Color bg = Color(0xFF131517);
  static const Color surface = Color(0xFF1B1E22);
  static const Color surface2 = Color(0xFF25292E);
  static const Color border = Color(0xFF3A4047);
  static const Color borderSoft = Color(0xFF2C3137);
  static const Color text1 = Color(0xFFE6E8EB);
  static const Color text2 = Color(0xFFADB3BB);

  /// Faint text / disabled. Bright enough for WCAG AA (≥4.5:1) on [bg].
  static const Color text3 = Color(0xFF8B929B);
  static const Color up = Color(0xFFE48282);
  static const Color down = Color(0xFF73B9A2);
  static const Color accent = Color(0xFFD5B276);

  /// Muted steel line for measurements; red/green is reserved for P&L.
  static const Color trendFrom = Color(0xFF9BAFC3);
  static const Color warning = Color(0xFFD29922);

  static const double rCard = 4;
  static const double rInput = 3;
  static const double rPill = 999;

  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 24;

  static Color heat(double value, double min, double max) =>
      AppPalette.graphite.heat(value, min, max);
}
