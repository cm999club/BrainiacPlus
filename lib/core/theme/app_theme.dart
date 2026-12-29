import 'package:material_ui/material_ui.dart';
import '../widgets/bar/rail_frame.dart' show BarPageTransitionsBuilder;
import 'colors.dart';

class AppTheme {
  /// Il carattere di tutta l'interfaccia: Inter, disegnato per lo schermo
  /// (lettere aperte, `I`/`l`/`1` distinte, cifre tabellari), dentro l'app
  /// (`assets/fonts/inter/`, SIL OFL 1.1). Prima non c'era un carattere
  /// scelto e ogni macchina mostrava il suo predefinito. Il testo a spaziatura
  /// fissa resta `monospace`; cinese ed emoji li prende il sistema.
  static const String fontFamily = 'Inter';

  /// One switch for the whole app: white thumb on a coral track when on.
  /// Without it Material 3 painted the selected thumb with `onPrimary`,
  /// which a coral primary turns black, while one tab overrode it to a
  /// coral thumb — three different switches on the same screens.
  static SwitchThemeData switchTheme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : (dark ? Colors.white70 : Colors.grey.shade600),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.brandCoral
            : (dark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.grey.shade300),
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : (dark
                  ? Colors.white.withValues(alpha: 0.25)
                  : Colors.grey.shade500),
      ),
    );
  }

  /// The pages of the computer come in with the Binario beside them
  /// ([BarPageTransitionsBuilder]); on a phone nothing changes.
  static final PageTransitionsTheme pageTransitions = PageTransitionsTheme(
    builders: {
      ...const PageTransitionsTheme().builders,
      TargetPlatform.linux: const BarPageTransitionsBuilder(),
      TargetPlatform.macOS: const BarPageTransitionsBuilder(),
      TargetPlatform.windows: const BarPageTransitionsBuilder(),
    },
  );

  /// Every button of the app that does not say its own shape: Material's are
  /// half circles at the ends, ours are soft corners like the glass around
  /// them (the user, 2026-12-29: at least 30 % less round).
  static const double buttonCorner = 12;
  static final _buttonStyle = ButtonStyle(
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(buttonCorner)),
    ),
  );
  static final _filled = FilledButtonThemeData(style: _buttonStyle);
  static final _elevated = ElevatedButtonThemeData(style: _buttonStyle);
  static final _outlined = OutlinedButtonThemeData(style: _buttonStyle);
  static final _text = TextButtonThemeData(style: _buttonStyle);
  static final _segmented = SegmentedButtonThemeData(style: _buttonStyle);

  /// Windows that open over a page, and sheets that rise from the bottom:
  /// Material draws both at 28.
  static const double dialogCorner = 18;
  static final _dialog = DialogThemeData(
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(dialogCorner),
    ),
  );
  static const _sheet = BottomSheetThemeData(
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(dialogCorner)),
    ),
  );

  // Light Theme
  static ThemeData lightTheme = ThemeData(
    brightness: Brightness.light,
    fontFamily: fontFamily,
    pageTransitionsTheme: pageTransitions,
    useMaterial3: true,
    switchTheme: switchTheme(Brightness.light),
    filledButtonTheme: _filled,
    elevatedButtonTheme: _elevated,
    outlinedButtonTheme: _outlined,
    textButtonTheme: _text,
    segmentedButtonTheme: _segmented,
    dialogTheme: _dialog,
    bottomSheetTheme: _sheet,
    colorScheme: ColorScheme.light(
      primary: AppColors.brandCoral,
      secondary: AppColors.brandViolet,
      surface: AppColors.systemGray6,
      error: AppColors.systemRed,
    ),
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      iconTheme: IconThemeData(color: AppColors.textPrimary),
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: AppColors.textPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.glassBg,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    ),
    textTheme: const TextTheme(
      displayLarge: TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.bold,
        color: AppColors.textPrimary,
      ),
      displayMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      displaySmall: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      bodyLarge: TextStyle(fontSize: 17, color: AppColors.textPrimary),
      bodyMedium: TextStyle(fontSize: 15, color: AppColors.textSecondary),
      bodySmall: TextStyle(fontSize: 13, color: AppColors.textTertiary),
    ),
  );

  // Dark Theme
  static ThemeData darkTheme = ThemeData(
    brightness: Brightness.dark,
    fontFamily: fontFamily,
    pageTransitionsTheme: pageTransitions,
    useMaterial3: true,
    switchTheme: switchTheme(Brightness.dark),
    filledButtonTheme: _filled,
    elevatedButtonTheme: _elevated,
    outlinedButtonTheme: _outlined,
    textButtonTheme: _text,
    segmentedButtonTheme: _segmented,
    dialogTheme: _dialog,
    bottomSheetTheme: _sheet,
    colorScheme: ColorScheme.dark(
      primary: AppColors.brandCoral,
      secondary: AppColors.brandViolet,
      // Vetro del crepuscolo, non grigio neutro: le superfici stanno nello
      // stesso mondo del logo.
      surface: AppColors.brandGlass,
      error: AppColors.systemRed,
    ),
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      iconTheme: IconThemeData(color: AppColors.textPrimaryDark),
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: AppColors.textPrimaryDark,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.glassBgDark,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    ),
    textTheme: const TextTheme(
      displayLarge: TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.bold,
        color: AppColors.textPrimaryDark,
      ),
      displayMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimaryDark,
      ),
      displaySmall: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimaryDark,
      ),
      bodyLarge: TextStyle(fontSize: 17, color: AppColors.textPrimaryDark),
      bodyMedium: TextStyle(fontSize: 15, color: AppColors.textSecondaryDark),
      bodySmall: TextStyle(fontSize: 13, color: AppColors.textTertiaryDark),
    ),
  );

  // Gradient Background
  static BoxDecoration backgroundGradient(bool isDark) {
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [AppColors.gradientDarkStart, AppColors.gradientDarkEnd]
            : [AppColors.gradientStart, AppColors.gradientEnd],
      ),
    );
  }
}
