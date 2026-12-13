import 'package:flutter/material.dart';

/// The colors of the interface, borrowed from workplace safety signs: black,
/// white and safety yellow, with the green of "safe condition" signs for
/// SafeDoc and the blue of "mandatory action" signs for MaintiDoc.
/// Read them with `context.colors`.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.line,
    required this.lineStrong,
    required this.edge,
    required this.text,
    required this.textSoft,
    required this.muted,
    required this.faint,
    required this.ink,
    required this.onInk,
    required this.danger,
    required this.sidebarLine,
  });

  static const light = AppPalette(
    isDark: false,
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF2F2F2),
    surfaceHigh: Color(0xFFE6E6E6),
    line: Color(0xFFDADADA),
    lineStrong: Color(0xFF8A8A8A),
    edge: Color(0xFF000000),
    text: Color(0xFF000000),
    textSoft: Color(0xFF222222),
    muted: Color(0xFF555555),
    faint: Color(0xFF8A8A8A),
    ink: Color(0xFF000000),
    onInk: Color(0xFFFFFFFF),
    danger: Color(0xFFC8102E),
    sidebarLine: Color(0xFF000000),
  );

  static const dark = AppPalette(
    isDark: true,
    background: Color(0xFF000000),
    surface: Color(0xFF1A1A1A),
    surfaceHigh: Color(0xFF262626),
    line: Color(0xFF2C2C2C),
    lineStrong: Color(0xFF6E6E6E),
    edge: Color(0xFFE6E6E6),
    text: Color(0xFFFFFFFF),
    textSoft: Color(0xFFE0E0E0),
    muted: Color(0xFFA8A8A8),
    faint: Color(0xFF6E6E6E),
    ink: Color(0xFFFFC400),
    onInk: Color(0xFF000000),
    danger: Color(0xFFFF5A5F),
    sidebarLine: Color(0xFF2E2E2E),
  );

  /// Safety yellow, the same in both themes.
  static const yellow = Color(0xFFFFC400);
  static const onYellow = Color(0xFF000000);

  /// Green of "safe condition" signs.
  static const safe = Color(0xFF00843D);

  /// Blue of "mandatory action" signs.
  static const mandatory = Color(0xFF005EB8);

  /// The sidebar and the phone top bar stay black in both themes.
  static const sidebar = Color(0xFF000000);
  static const onSidebar = Color(0xFFFFFFFF);
  static const onSidebarMuted = Color(0xFFC9C9C9);

  final bool isDark;

  final Color background;

  /// Fill of chips, fields and pressed rows.
  final Color surface;
  final Color surfaceHigh;
  final Color line;
  final Color lineStrong;

  /// The thick frame around signs, cards and the robot cell.
  final Color edge;

  final Color text;
  final Color textSoft;
  final Color muted;
  final Color faint;

  /// Main actions: black on white, yellow on black.
  final Color ink;
  final Color onInk;
  final Color danger;
  final Color sidebarLine;

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      background: mix(background, other.background),
      surface: mix(surface, other.surface),
      surfaceHigh: mix(surfaceHigh, other.surfaceHigh),
      line: mix(line, other.line),
      lineStrong: mix(lineStrong, other.lineStrong),
      edge: mix(edge, other.edge),
      text: mix(text, other.text),
      textSoft: mix(textSoft, other.textSoft),
      muted: mix(muted, other.muted),
      faint: mix(faint, other.faint),
      ink: mix(ink, other.ink),
      onInk: mix(onInk, other.onInk),
      danger: mix(danger, other.danger),
      sidebarLine: mix(sidebarLine, other.sidebarLine),
    );
  }
}

extension AppPaletteOf on BuildContext {
  AppPalette get colors => Theme.of(this).extension<AppPalette>() ?? AppPalette.light;
}

class AppFonts {
  AppFonts._();

  /// Barlow, drawn after the lettering of road and industrial signs.
  static const sans = 'Barlow';

  /// The narrow cut of Barlow, for titles, menus and buttons.
  static const condensed = 'BarlowCondensed';

  /// Only for literal data such as joint angles.
  static const mono = 'JetBrainsMono';
}

/// Shortcut for monospaced text. Without a color, it takes the color of the text around it.
TextStyle mono({double size = 12.5, Color? color, FontWeight? weight}) =>
    TextStyle(fontFamily: AppFonts.mono, fontSize: size, color: color, fontWeight: weight, height: 1.6);

/// The large, narrow titles of the signs.
TextStyle display(double size, {Color? color}) => TextStyle(
      fontFamily: AppFonts.condensed,
      fontSize: size,
      fontWeight: FontWeight.w800,
      letterSpacing: -size * 0.008,
      height: 0.95,
      color: color,
    );

/// Narrow text for headings, menus and labels.
TextStyle condensed(double size, {FontWeight weight = FontWeight.w700, Color? color}) => TextStyle(
      fontFamily: AppFonts.condensed,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: 0.2,
      height: 1.1,
      color: color,
    );

class AppTheme {
  AppTheme._();

  static final ThemeData light = _build(AppPalette.light);
  static final ThemeData dark = _build(AppPalette.dark);

  static ThemeData _build(AppPalette c) {
    final scheme = ColorScheme(
      brightness: c.isDark ? Brightness.dark : Brightness.light,
      primary: c.ink,
      onPrimary: c.onInk,
      primaryContainer: c.surface,
      onPrimaryContainer: c.text,
      secondary: AppPalette.yellow,
      onSecondary: AppPalette.onYellow,
      secondaryContainer: AppPalette.yellow,
      onSecondaryContainer: AppPalette.onYellow,
      tertiary: AppPalette.yellow,
      onTertiary: AppPalette.onYellow,
      error: c.danger,
      onError: c.isDark ? Colors.black : Colors.white,
      surface: c.background,
      onSurface: c.text,
      onSurfaceVariant: c.muted,
      surfaceContainerLowest: c.background,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.surface,
      surfaceContainerHigh: c.surfaceHigh,
      surfaceContainerHighest: c.surfaceHigh,
      outline: c.lineStrong,
      outlineVariant: c.line,
      inverseSurface: c.text,
      onInverseSurface: c.background,
      shadow: Colors.black,
    );

    final base = ThemeData(
      colorScheme: scheme,
      fontFamily: AppFonts.sans,
      scaffoldBackgroundColor: c.background,
      extensions: [c],
    );
    const square = RoundedRectangleBorder();
    OutlineInputBorder border(Color color, double width) =>
        OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: color, width: width));
    final buttonText = condensed(17);

    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: c.text, displayColor: c.text),
      appBarTheme: AppBarThemeData(
        backgroundColor: c.background,
        foregroundColor: c.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: condensed(23, weight: FontWeight.w800, color: c.text),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        labelStyle: TextStyle(color: c.muted),
        floatingLabelStyle: TextStyle(color: c.text, fontWeight: FontWeight.w600),
        hintStyle: TextStyle(color: c.faint),
        prefixIconColor: c.muted,
        suffixIconColor: c.muted,
        border: border(c.lineStrong, 1.5),
        enabledBorder: border(c.lineStrong, 1.5),
        focusedBorder: border(c.edge, 2.5),
        errorBorder: border(c.danger, 1.5),
        focusedErrorBorder: border(c.danger, 2.5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.ink,
          foregroundColor: c.onInk,
          disabledBackgroundColor: c.ink.withValues(alpha: 0.4),
          disabledForegroundColor: c.onInk,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          shape: square,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.text,
          side: BorderSide(color: c.edge, width: 2.5),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          shape: square,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.text,
          shape: square,
          textStyle: const TextStyle(fontFamily: AppFonts.sans, fontWeight: FontWeight.w700),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(shape: square)),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          foregroundColor: c.muted,
          selectedForegroundColor: AppPalette.onYellow,
          selectedBackgroundColor: AppPalette.yellow,
          side: BorderSide(color: c.edge, width: 2),
          shape: square,
          textStyle: condensed(16, weight: FontWeight.w600),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.ink,
        contentTextStyle: TextStyle(fontFamily: AppFonts.sans, color: c.onInk, fontSize: 15),
        shape: square,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(side: BorderSide(color: c.edge, width: 3)),
        titleTextStyle: condensed(26, weight: FontWeight.w800, color: c.text),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        shape: Border(top: BorderSide(color: c.edge, width: 3)),
        showDragHandle: true,
        dragHandleColor: c.faint,
      ),
      listTileTheme: ListTileThemeData(iconColor: c.text, textColor: c.text),
      dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.ink),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: c.ink),
        textStyle: TextStyle(fontFamily: AppFonts.sans, color: c.onInk, fontSize: 13),
      ),
    );
  }
}
