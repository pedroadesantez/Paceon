import 'package:material_ui/material_ui.dart';

import 'sport.dart';

/// Colour tokens. See docs/DESIGN_SYSTEM.md.
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.ground,
    required this.surface,
    required this.raised,
    required this.line,
    required this.ink,
    required this.muted,
    required this.voltInk,
    required this.danger,
    required this.ride,
    required this.walk,
    required this.hike,
  });

  final Color ground, surface, raised, line, ink, muted, voltInk, danger, ride, walk, hike;

  /// Fill colours that do not change with the theme. Text on volt is always [onVolt].
  static const volt = Color(0xFFC8F031), onVolt = Color(0xFF121614);

  static const dark = Palette(
    ground: Color(0xFF0E1110),
    surface: Color(0xFF171B19),
    raised: Color(0xFF212724),
    line: Color(0xFF2E3531),
    ink: Color(0xFFF2F5EF),
    muted: Color(0xFF9AA59E),
    voltInk: volt,
    danger: Color(0xFFFF6B5E),
    ride: Color(0xFF4DB5FF),
    walk: Color(0xFFFFB443),
    hike: Color(0xFFC79BFF),
  );
  static const light = Palette(
    ground: Color(0xFFF6F7F4),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFECEFE9),
    line: Color(0xFFDADFD6),
    ink: Color(0xFF121614),
    muted: Color(0xFF5A655E),
    voltInk: Color(0xFF4A6100),
    danger: Color(0xFFC2321F),
    ride: Color(0xFF0B6BB0),
    walk: Color(0xFF945600),
    hike: Color(0xFF7440B8),
  );

  Color sport(Sport s) => switch (s) {
    Sport.run => voltInk,
    Sport.ride => ride,
    Sport.walk => walk,
    Sport.hike => hike,
  };

  /// Large chart fills. The bright dark-theme accents are stepped down so bars do not glare;
  /// both sets pass the colour-blindness and contrast checks.
  Color chart(Sport s) => identical(this, light)
      ? sport(s)
      : switch (s) {
          Sport.run => const Color(0xFF85A21C),
          Sport.ride => const Color(0xFF3795DB),
          Sport.walk => const Color(0xFFCC8226),
          Sport.hike => const Color(0xFFA679E3),
        };

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      ground: c(ground, other.ground),
      surface: c(surface, other.surface),
      raised: c(raised, other.raised),
      line: c(line, other.line),
      ink: c(ink, other.ink),
      muted: c(muted, other.muted),
      voltInk: c(voltInk, other.voltInk),
      danger: c(danger, other.danger),
      ride: c(ride, other.ride),
      walk: c(walk, other.walk),
      hike: c(hike, other.hike),
    );
  }
}

const _tabular = [FontFeature.tabularFigures()];

/// Condensed figures and titles. Digits share one width, so running clocks do not jitter.
TextStyle display(double size, {Color? color, FontWeight weight = FontWeight.w700, double height = 1}) => TextStyle(
  fontFamily: 'Barlow Condensed',
  fontSize: size,
  fontWeight: weight,
  height: height,
  color: color,
  fontFeatures: _tabular,
);

/// A route to follow. Unlike the line being recorded, and readable on every map type.
const plannedRouteColor = Color(0xFF3D8BFF);

extension ThemeX on BuildContext {
  Palette get colors => Theme.of(this).extension<Palette>()!;
  TextTheme get text => Theme.of(this).textTheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  /// Zero when the system asks for reduced motion.
  Duration motion(int ms) => MediaQuery.disableAnimationsOf(this) ? Duration.zero : Duration(milliseconds: ms);
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  TextStyle body(double size, FontWeight w, [Color? c, double height = 1.4]) => TextStyle(
    fontFamily: 'Barlow',
    fontSize: size,
    fontWeight: w,
    color: c ?? p.ink,
    height: height,
    letterSpacing: 0,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  // An underline border keeps the floating label inside the filled field.
  UnderlineInputBorder border(Color c, [double w = 1]) => UnderlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide(color: c, width: w),
  );

  return ThemeData(
    brightness: brightness,
    fontFamily: 'Barlow',
    scaffoldBackgroundColor: p.ground,
    splashFactory: InkSparkle.splashFactory,
    extensions: [p],
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: p.voltInk,
      onPrimary: brightness == Brightness.dark ? Palette.onVolt : Colors.white,
      secondary: p.ink,
      onSecondary: p.ground,
      error: p.danger,
      onError: p.ground,
      surface: p.surface,
      onSurface: p.ink,
      onSurfaceVariant: p.muted,
      outline: p.line,
      outlineVariant: p.line,
      surfaceContainerHighest: p.raised,
    ),
    textTheme: TextTheme(
      displaySmall: display(40, color: p.ink),
      headlineMedium: display(30, color: p.ink, height: 1.1),
      headlineSmall: display(24, color: p.ink, height: 1.15),
      titleLarge: display(22, color: p.ink, height: 1.2),
      titleMedium: body(16, FontWeight.w600),
      titleSmall: body(14, FontWeight.w600),
      bodyLarge: body(16, FontWeight.w400),
      bodyMedium: body(15, FontWeight.w400),
      bodySmall: body(13, FontWeight.w400, p.muted),
      labelLarge: body(15, FontWeight.w600),
      labelMedium: body(13, FontWeight.w500, p.muted),
      labelSmall: body(12, FontWeight.w500, p.muted),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.ground,
      surfaceTintColor: Colors.transparent,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: display(24, color: p.ink),
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.raised,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      labelStyle: body(15, FontWeight.w400, p.muted),
      hintStyle: body(15, FontWeight.w400, p.muted),
      helperStyle: body(13, FontWeight.w400, p.muted),
      helperMaxLines: 3,
      errorMaxLines: 3,
      border: border(p.raised),
      enabledBorder: border(p.raised),
      focusedBorder: border(p.voltInk, 2),
      errorBorder: border(p.danger),
      focusedErrorBorder: border(p.danger, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Palette.volt,
        foregroundColor: Palette.onVolt,
        disabledBackgroundColor: p.raised,
        disabledForegroundColor: p.muted,
        minimumSize: const Size(64, 48),
        shape: shape,
        textStyle: body(16, FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        side: BorderSide(color: p.line),
        minimumSize: const Size(64, 48),
        shape: shape,
        textStyle: body(15, FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.voltInk,
        minimumSize: const Size(48, 48),
        shape: shape,
        textStyle: body(15, FontWeight.w600),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.surface,
      selectedColor: p.ink,
      side: BorderSide(color: p.line),
      shape: const StadiumBorder(),
      showCheckmark: false,
      labelStyle: body(14, FontWeight.w500),
      secondaryLabelStyle: body(14, FontWeight.w600, p.ground),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: p.line,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titleTextStyle: display(22, color: p.ink, height: 1.2),
      contentTextStyle: body(15, FontWeight.w400, p.muted),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.ink,
      contentTextStyle: body(15, FontWeight.w500, p.ground),
      actionTextColor: brightness == Brightness.dark ? Palette.light.voltInk : Palette.volt,
      shape: shape,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.muted,
      titleTextStyle: body(16, FontWeight.w500),
      subtitleTextStyle: body(13, FontWeight.w400, p.muted),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Palette.onVolt : p.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Palette.volt : p.raised),
      trackOutlineColor: WidgetStatePropertyAll(p.line),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: p.ink,
      unselectedLabelColor: p.muted,
      indicatorColor: p.voltInk,
      dividerColor: p.line,
      labelStyle: body(15, FontWeight.w600),
      unselectedLabelStyle: body(15, FontWeight.w500),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.voltInk, linearTrackColor: p.raised),
  );
}
