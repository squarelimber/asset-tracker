import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../core/ui_prefs.dart';
import '../ui/tokens.dart';

class AppTheme {
  AppTheme._();

  static ThemeData dark([AppColorPreset preset = AppColorPreset.graphite]) =>
      forPreset(preset);

  static ThemeData forPreset(AppColorPreset preset) {
    final palette = AppPalette.forPreset(preset);
    const controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(T.rInput)),
    );
    final controlOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return palette.text1.withValues(alpha: 0.15);
      }
      if (states.contains(WidgetState.focused)) {
        return palette.accent.withValues(alpha: 0.16);
      }
      if (states.contains(WidgetState.hovered)) {
        return palette.text1.withValues(alpha: 0.08);
      }
      return null;
    });
    final focusBorder = WidgetStateBorderSide.fromMap({
      WidgetState.focused: BorderSide(color: palette.accent),
      WidgetState.any: BorderSide.none,
    });
    final scheme = ColorScheme(
      brightness: palette.brightness,
      primary: palette.accent,
      onPrimary: palette.onAccent,
      secondary: palette.accent,
      onSecondary: palette.onAccent,
      surface: palette.surface,
      onSurface: palette.text1,
      error: palette.up,
      onError: palette.onAccent,
      outline: palette.border,
      outlineVariant: palette.borderSoft,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: palette.brightness,
      colorScheme: scheme,
      extensions: [palette],
      fontFamily: 'Segoe UI',
      fontFamilyFallback: const ['Microsoft YaHei', 'Noto Sans SC', 'Arial'],
      scaffoldBackgroundColor: palette.bg,
      // Use FadeForwardsPageTransitionsBuilder on Android instead of Flutter's
      // default PredictiveBackPageTransitionsBuilder: inside GoRouter's
      // ShellRoute, the default predictive back detector checks only the inner
      // shell route's isCurrent flag, so an Android edge back swipe steals the
      // gesture and pops the underlying page while a root-navigator dialog or
      // bottom sheet stays stuck on screen.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        },
      ),
      hoverColor: palette.text1.withValues(alpha: 0.04),
      focusColor: palette.accent.withValues(alpha: 0.12),
      splashFactory: NoSplash.splashFactory,
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return palette.text3.withValues(alpha: 0.55);
            }
            return states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.focused)
                ? palette.text1
                : palette.text2;
          }),
          overlayColor: controlOverlay,
          side: focusBorder,
          shape: const WidgetStatePropertyAll(controlShape),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: palette.accent,
        selectionColor: palette.accent.withValues(alpha: 0.24),
        selectionHandleColor: palette.accent,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.surface,
        selectedColor: palette.surface2,
        side: BorderSide(color: palette.border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(T.rInput),
        ),
        labelStyle: TextStyle(fontSize: 12, color: palette.text2),
        secondaryLabelStyle: TextStyle(fontSize: 12, color: palette.text1),
        checkmarkColor: palette.accent,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: palette.surface2,
          border: Border.all(color: palette.border),
          borderRadius: BorderRadius.circular(T.rInput),
        ),
        textStyle: TextStyle(fontSize: 12, color: palette.text1),
        waitDuration: const Duration(milliseconds: 450),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style:
            FilledButton.styleFrom(
              minimumSize: const Size(48, 44),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: controlShape,
              elevation: 0,
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ).copyWith(
              overlayColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.pressed)) {
                  return Colors.black.withValues(alpha: 0.18);
                }
                if (states.contains(WidgetState.hovered)) {
                  return Colors.white.withValues(alpha: 0.12);
                }
                return Colors.transparent;
              }),
              side: WidgetStateBorderSide.fromMap({
                WidgetState.focused: BorderSide(color: palette.bg, width: 2),
                WidgetState.any: BorderSide.none,
              }),
            ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            OutlinedButton.styleFrom(
              minimumSize: const Size(48, 44),
              foregroundColor: palette.text1,
              shape: controlShape,
            ).copyWith(
              overlayColor: controlOverlay,
              side: WidgetStateBorderSide.fromMap({
                WidgetState.disabled: BorderSide(color: palette.borderSoft),
                WidgetState.focused: BorderSide(color: palette.accent),
                WidgetState.hovered: BorderSide(color: palette.text3),
                WidgetState.any: BorderSide(color: palette.border),
              }),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? palette.text3.withValues(alpha: 0.55)
                : palette.text1,
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          overlayColor: controlOverlay,
          shape: const WidgetStatePropertyAll(controlShape),
          side: focusBorder,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? palette.surface2
                : palette.surface,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? palette.accent
                : palette.text2,
          ),
          textStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 13,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w600
                  : FontWeight.w500,
            ),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: palette.border)),
          shape: const WidgetStatePropertyAll(controlShape),
          overlayColor: controlOverlay,
          visualDensity: VisualDensity.compact,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface2,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        iconColor: palette.text2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(T.rCard)),
          side: BorderSide(color: palette.border),
        ),
      ),
      appBarTheme: AppBarTheme(
        toolbarHeight: 56,
        titleSpacing: 20,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: palette.text1,
        ),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: palette.surface,
        foregroundColor: palette.text1,
        shape: Border(bottom: BorderSide(color: palette.borderSoft)),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(T.rCard),
          side: BorderSide(color: palette.border),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        elevation: 0,
        backgroundColor: palette.surface,
        indicatorColor: palette.surface2,
        indicatorShape: controlShape,
        overlayColor: controlOverlay,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected)
                ? palette.accent
                : palette.text2,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => palette.label(
            size: 11,
            color: states.contains(WidgetState.selected)
                ? palette.text1
                : palette.text2,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: palette.surface,
        indicatorColor: palette.surface2,
        selectedIconTheme: IconThemeData(color: palette.text1),
        unselectedIconTheme: IconThemeData(color: palette.text2),
        selectedLabelTextStyle: palette.label(size: 11, color: palette.text1),
        unselectedLabelTextStyle: palette.label(size: 11, color: palette.text2),
      ),
      dividerTheme: DividerThemeData(color: palette.border, thickness: 1),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surface2,
        contentTextStyle: TextStyle(color: palette.text1, fontSize: 13),
        closeIconColor: palette.text2,
        behavior: SnackBarBehavior.floating,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface2,
        surfaceTintColor: palette.surface2,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(T.rCard)),
          side: BorderSide(color: palette.border),
        ),
        titleTextStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: palette.text1,
        ),
        contentTextStyle: TextStyle(fontSize: 14, color: palette.text1),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface2,
        surfaceTintColor: palette.surface2,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
          side: BorderSide(color: palette.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: palette.surface2,
        labelStyle: TextStyle(color: palette.text2),
        floatingLabelStyle: TextStyle(color: palette.text2),
        hintStyle: TextStyle(color: palette.text3),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(T.rInput),
          borderSide: BorderSide(color: palette.border),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(T.rInput),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(T.rInput),
          borderSide: BorderSide(color: palette.accent),
        ),
      ),
      textTheme: TextTheme(
        headlineMedium: palette.mono(size: 30, weight: FontWeight.w700),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: palette.text1,
        ),
        titleMedium: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: palette.text1,
        ),
        bodyMedium: TextStyle(fontSize: 14, color: palette.text1),
        bodySmall: TextStyle(fontSize: 12, color: palette.text2),
      ),
    );
  }
}

extension UpDownColor on BuildContext {
  Color upColor() => palette.up;
  Color downColor() => palette.down;
  Color changeColor(double value) => palette.changeColor(value);
}
