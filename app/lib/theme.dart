import 'package:material_ui/material_ui.dart';

/// Eucalyptus and heather: a quiet grey-green album, with heather kept for
/// faces only, so that colour always means "a person".
class Palette {
  const Palette({
    required this.mist,
    required this.paper,
    required this.ink,
    required this.lichen,
    required this.eucalyptus,
    required this.onEucalyptus,
    required this.heather,
    required this.heatherSoft,
    required this.line,
    required this.alert,
    required this.alertSoft,
  });

  final Color mist; // page background
  final Color paper; // raised surfaces
  final Color ink; // text
  final Color lichen; // secondary text
  final Color eucalyptus; // actions
  final Color onEucalyptus;
  final Color heather; // faces
  final Color heatherSoft; // selection, face backgrounds
  final Color line; // hairlines
  final Color alert;
  final Color alertSoft;

  static const light = Palette(
    mist: Color(0xFFEDF1EF),
    paper: Color(0xFFF8FAF9),
    ink: Color(0xFF26332E),
    lichen: Color(0xFF5E7068),
    eucalyptus: Color(0xFF40705F),
    onEucalyptus: Color(0xFFFFFFFF),
    heather: Color(0xFF8E74B0),
    heatherSoft: Color(0xFFE5DEEF),
    line: Color(0xFFD3DDD8),
    alert: Color(0xFF8A3F37),
    alertSoft: Color(0xFFF4E3E0),
  );

  static const dark = Palette(
    mist: Color(0xFF141B18),
    paper: Color(0xFF1C2521),
    ink: Color(0xFFDDE6E1),
    lichen: Color(0xFF98A8A0),
    eucalyptus: Color(0xFF8DBFAF),
    onEucalyptus: Color(0xFF10201A),
    heather: Color(0xFFC3B2DA),
    heatherSoft: Color(0xFF3A3346),
    line: Color(0xFF2C3833),
    alert: Color(0xFFE8A79E),
    alertSoft: Color(0xFF3C2522),
  );

  static Palette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

/// Literata for names and titles (the album's content), Figtree for controls.
/// Both are variable fonts, so weight and optical size are set as variations.
TextStyle serif(
  double size, {
  double weight = 400,
  Color? color,
  double height = 1.2,
}) => TextStyle(
  fontFamily: 'Literata',
  fontSize: size,
  height: height,
  color: color,
  fontVariations: [
    FontVariation('wght', weight),
    FontVariation('opsz', size.clamp(12, 72)),
  ],
);

TextStyle sans(
  double size, {
  double weight = 400,
  Color? color,
  double height = 1.45,
}) => TextStyle(
  fontFamily: 'Figtree',
  fontSize: size,
  height: height,
  color: color,
  fontVariations: [FontVariation('wght', weight)],
);

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.eucalyptus,
    onPrimary: p.onEucalyptus,
    secondary: p.heather,
    onSecondary: p.paper,
    secondaryContainer: p.heatherSoft,
    onSecondaryContainer: p.ink,
    error: p.alert,
    onError: p.paper,
    errorContainer: p.alertSoft,
    onErrorContainer: p.alert,
    surface: p.mist,
    onSurface: p.ink,
    onSurfaceVariant: p.lichen,
    surfaceContainerLowest: p.paper,
    surfaceContainerLow: p.paper,
    surfaceContainer: p.paper,
    surfaceContainerHigh: p.paper,
    surfaceContainerHighest: p.line,
    outline: p.lichen,
    outlineVariant: p.line,
  );
  final text = TextTheme(
    displaySmall: serif(34, weight: 420, color: p.ink, height: 1.1),
    headlineMedium: serif(28, weight: 430, color: p.ink, height: 1.15),
    headlineSmall: serif(22, weight: 450, color: p.ink),
    titleLarge: serif(20, weight: 460, color: p.ink),
    titleMedium: serif(17, weight: 480, color: p.ink),
    titleSmall: sans(14, weight: 600, color: p.ink),
    bodyLarge: sans(16, color: p.ink),
    bodyMedium: sans(15, color: p.ink),
    bodySmall: sans(13, color: p.lichen),
    labelLarge: sans(15, weight: 600),
    labelMedium: sans(13, weight: 550),
    labelSmall: sans(12, weight: 550),
  );
  const pill = StadiumBorder();
  const buttonSize = Size(0, 52);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 22);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.mist,
    canvasColor: p.mist,
    textTheme: text,
    fontFamily: 'Figtree',
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: p.mist,
      surfaceTintColor: Colors.transparent,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: serif(20, weight: 460, color: p.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: pill,
        textStyle: sans(15, weight: 600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: pill,
        foregroundColor: p.ink,
        side: BorderSide(color: p.line, width: 1.2),
        textStyle: sans(15, weight: 600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: pill,
        foregroundColor: p.eucalyptus,
        textStyle: sans(15, weight: 600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: p.ink),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.paper,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.heatherSoft,
      elevation: 0,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => sans(
          12.5,
          weight: s.contains(WidgetState.selected) ? 650 : 500,
          color: p.ink,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? p.ink : p.lichen,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.paper,
      indicatorColor: p.heatherSoft,
      selectedIconTheme: IconThemeData(color: p.ink),
      unselectedIconTheme: IconThemeData(color: p.lichen),
      selectedLabelTextStyle: sans(12.5, weight: 650, color: p.ink),
      unselectedLabelTextStyle: sans(12.5, weight: 500, color: p.lichen),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(28)),
      titleTextStyle: serif(22, weight: 450, color: p.ink),
      contentTextStyle: sans(15, color: p.lichen),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.mist,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: p.eucalyptus, width: 1.5),
      ),
      hintStyle: sans(16, color: p.lichen),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.ink,
      contentTextStyle: sans(14.5, color: p.mist),
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(18)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.eucalyptus,
      strokeCap: StrokeCap.round,
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
  );
}

/// Page content never gets wider than this, so lines stay readable on the web.
const double contentMaxWidth = 560;
