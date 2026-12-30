import 'package:flutter/material.dart';

/// MarzNet's design tokens. Screens should take colours from
/// `Theme.of(context).colorScheme`, so they work in light and dark mode.
///
/// | Role in ColorScheme  | Used for                          |
/// | -------------------- | --------------------------------- |
/// | primary              | links, chosen things, quiet fills |
/// | secondary            | rings, dots, selected lines       |
/// | tertiary             | likes and alerts (coral)          |
/// | surfaceContainer     | text fields, sheets, placeholders |
/// | onSurfaceVariant     | times, hints, quiet text          |
/// | outlineVariant       | hairline dividers                 |
abstract final class AppColors {
  /// The brand teal, for accents, icons and selected states.
  static const brand = Color(0xFF009688);

  /// The coral of the MarzNet planet: main buttons, the app icon and the
  /// details of icons. Words on it are [crater].
  static const coral = Color(0xFFFC5343);

  /// The dark of its craters, for anything drawn on [coral].
  static const crater = Color(0xFF470112);

  /// A darker teal for anything carrying white text: white on [brand] is too
  /// faint to read at normal sizes.
  static const brandDark = Color(0xFF00796B);

  static const light = ColorScheme(
    brightness: Brightness.light,
    primary: brandDark,
    onPrimary: Colors.white,
    primaryContainer: Color(0xFFCDE5E0),
    onPrimaryContainer: Color(0xFF1F4D46),
    secondary: brand,
    onSecondary: Colors.white,
    tertiary: Color(0xFFE5383B),
    onTertiary: Colors.white,
    error: Color(0xFFC62828),
    onError: Colors.white,
    surface: Colors.white,
    onSurface: Color(0xFF0F1716),
    onSurfaceVariant: Color(0xFF5C6B68),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: Color(0xFFF7FAF9),
    surfaceContainer: Color(0xFFF1F5F4),
    surfaceContainerHigh: Color(0xFFE9EFED),
    surfaceContainerHighest: Color(0xFFE3E9E7),
    outline: Color(0xFFC5CFCC),
    outlineVariant: Color(0xFFE3E9E7),
    inverseSurface: Color(0xFF17201E),
    onInverseSurface: Color(0xFFEEF4F2),
    inversePrimary: Color(0xFF4CC9B8),
  );

  static const dark = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF4CC9B8),
    onPrimary: Color(0xFF06201C),
    primaryContainer: Color(0xFF1F4D46),
    onPrimaryContainer: Color(0xFFCDE5E0),
    secondary: Color(0xFF4CC9B8),
    onSecondary: Color(0xFF06201C),
    tertiary: Color(0xFFFF6B6B),
    onTertiary: Color(0xFF2B0708),
    error: Color(0xFFFF8A8A),
    onError: Color(0xFF2B0708),
    surface: Color(0xFF0B1110),
    onSurface: Color(0xFFEEF4F2),
    onSurfaceVariant: Color(0xFF9AAAA6),
    surfaceContainerLowest: Color(0xFF070B0A),
    surfaceContainerLow: Color(0xFF111917),
    surfaceContainer: Color(0xFF17201E),
    surfaceContainerHigh: Color(0xFF1E2927),
    surfaceContainerHighest: Color(0xFF25302D),
    outline: Color(0xFF3A4744),
    outlineVariant: Color(0xFF25302D),
    inverseSurface: Color(0xFFEEF4F2),
    onInverseSurface: Color(0xFF0F1716),
    inversePrimary: brandDark,
  );
}

abstract final class AppRadius {
  static const control = 12.0;
  static const card = 16.0;
  static const sheet = 24.0;
}

abstract final class AppSpacing {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

abstract final class AppText {
  static const displayFamily = 'Bricolage Grotesque';

  /// The one style for screen titles and the wordmark.
  static TextStyle display({required double size, double weight = 700, Color? color}) =>
      TextStyle(
        fontFamily: displayFamily,
        fontSize: size,
        height: 1.15,
        letterSpacing: size * -0.018,
        fontWeight: weight >= 800 ? FontWeight.w800 : FontWeight.w700,
        // The font is variable: ask for its weight, and its cut for this size.
        fontVariations: [
          FontVariation('wght', weight),
          FontVariation('opsz', size.clamp(12, 96).toDouble()),
        ],
        color: color,
      );
}

ThemeData buildAppTheme([Brightness brightness = Brightness.light]) {
  final scheme = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadius.control),
  );
  final base = ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    splashFactory: InkSparkle.splashFactory,
  );
  // Built on the theme's own style, so buttons use the phone's font too.
  final buttonText = base.textTheme.labelLarge!.copyWith(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    letterSpacing: 0,
  );
  OutlineInputBorder fieldBorder(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
        borderSide: BorderSide(color: color, width: width),
      );
  final filled = ButtonStyle(
    elevation: const WidgetStatePropertyAll(0),
    minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
    shape: WidgetStatePropertyAll(controlShape),
    textStyle: WidgetStatePropertyAll(buttonText),
    backgroundColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.disabled) ? scheme.surfaceContainerHighest : AppColors.coral),
    foregroundColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.disabled) ? scheme.onSurfaceVariant : AppColors.crater),
  );

  return base.copyWith(
    // Material adds letter spacing meant for its own font; the phone's font
    // looks loose with it.
    textTheme: _withoutLetterSpacing(base.textTheme),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: AppText.display(size: 22, color: scheme.onSurface),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(style: filled),
    filledButtonTheme: FilledButtonThemeData(style: filled),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.onSurface,
        minimumSize: const Size(64, 44),
        side: BorderSide(color: scheme.outline),
        shape: controlShape,
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(44, 44),
        textStyle: buttonText.copyWith(fontSize: 15),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainer,
      hintStyle: TextStyle(color: scheme.onSurfaceVariant),
      errorMaxLines: 3,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: fieldBorder(scheme.surfaceContainer),
      enabledBorder: fieldBorder(scheme.surfaceContainer),
      focusedBorder: fieldBorder(scheme.secondary, 1.5),
      errorBorder: fieldBorder(scheme.error, 1.5),
      focusedErrorBorder: fieldBorder(scheme.error, 1.5),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: scheme.outline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: controlShape,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sheet)),
      titleTextStyle: AppText.display(size: 21, color: scheme.onSurface),
      contentTextStyle: base.textTheme.bodyLarge!.copyWith(
        fontSize: 16,
        height: 1.4,
        letterSpacing: 0,
        color: scheme.onSurfaceVariant,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: const Color(0x40000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      labelTextStyle: WidgetStatePropertyAll(
        base.textTheme.bodyLarge!.copyWith(fontSize: 16, letterSpacing: 0),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? scheme.onPrimary : scheme.surface),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? scheme.primary : scheme.outline),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      // The same size on or off.
      thumbIcon: const WidgetStatePropertyAll(Icon(null)),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: BorderSide(color: scheme.onSurfaceVariant, width: 1.5),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurface,
      subtitleTextStyle: base.textTheme.bodyMedium!.copyWith(
        fontSize: 14,
        letterSpacing: 0,
        color: scheme.onSurfaceVariant,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: TextStyle(fontSize: 13, color: scheme.onInverseSurface),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.secondary),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      height: 60,
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? scheme.onSurface
                : scheme.onSurfaceVariant,
          )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
        );
      }),
    ),
  );
}

TextTheme _withoutLetterSpacing(TextTheme t) => t.copyWith(
      bodyLarge: t.bodyLarge?.copyWith(letterSpacing: 0),
      bodyMedium: t.bodyMedium?.copyWith(letterSpacing: 0),
      bodySmall: t.bodySmall?.copyWith(letterSpacing: 0),
      titleMedium: t.titleMedium?.copyWith(letterSpacing: 0),
      titleSmall: t.titleSmall?.copyWith(letterSpacing: 0),
      labelLarge: t.labelLarge?.copyWith(letterSpacing: 0),
      labelMedium: t.labelMedium?.copyWith(letterSpacing: 0),
      labelSmall: t.labelSmall?.copyWith(letterSpacing: 0),
    );
