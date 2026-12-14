import 'package:flutter/material.dart';

/// Colours that carry meaning in the monitor, beyond Material's scheme.
@immutable
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({
    required this.ok,
    required this.warn,
    required this.bad,
    required this.idle,
    required this.surfaceRaised,
    required this.hairline,
    required this.chrome,
    required this.floating,
  });

  final Color ok;
  final Color warn;
  final Color bad;
  final Color idle;
  final Color surfaceRaised;
  final Color hairline;

  /// The frame around the page: sidebar and top bar.
  final Color chrome;

  /// Menus, dropdowns and dialogs: a step above the cards.
  final Color floating;

  // Cool greys: deep ink in dark, white cards on a cool page in light.
  static const dark = StatusColors(
    ok: Color(0xFF4CC38A),
    warn: Color(0xFFE5A93C),
    bad: Color(0xFFFF8F86),
    idle: Color(0xFFA1A1AA),
    // A cool, deep ink page; cards a step lighter; menus lighter again.
    surfaceRaised: Color(0xFF121419),
    hairline: Color(0x1AFFFFFF), // white at 10%
    chrome: Color(0xFF0D0F13),
    floating: Color(0xFF1A1D23),
  );

  static const light = StatusColors(
    ok: Color(0xFF15703F),
    warn: Color(0xFF8F5F00),
    bad: Color(0xFFA32A2A),
    idle: Color(0xFF4C5564),
    surfaceRaised: Color(0xFFFFFFFF),
    // Navy at 9%: a crisp edge that holds on white and on the page tone.
    hairline: Color(0x170F1830),
    // Pure white frame around a cool page, so cards float between them.
    chrome: Color(0xFFFFFFFF),
    floating: Color(0xFFFFFFFF),
  );

  @override
  StatusColors copyWith({
    Color? ok,
    Color? warn,
    Color? bad,
    Color? idle,
    Color? surfaceRaised,
    Color? hairline,
    Color? chrome,
    Color? floating,
  }) => StatusColors(
    ok: ok ?? this.ok,
    warn: warn ?? this.warn,
    bad: bad ?? this.bad,
    idle: idle ?? this.idle,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    hairline: hairline ?? this.hairline,
    chrome: chrome ?? this.chrome,
    floating: floating ?? this.floating,
  );

  @override
  StatusColors lerp(StatusColors? other, double t) => this;
}

extension ThemeX on BuildContext {
  StatusColors get status => Theme.of(this).extension<StatusColors>()!;

  /// Accent for text and links: the darker teal on light, lighter on dark.
  Color get accentText => Theme.of(this).brightness == Brightness.dark
      ? const Color(0xFF5CD0E8)
      : const Color(0xFF06667E);
  ColorScheme get scheme => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
}

const sansFamily = 'Geist';

/// Primary monospace face; set with the fallback list or Flutter keeps Geist.
const monoFont = 'Geist Mono';
const monoFamilies = [
  'Geist Mono',
  'JetBrains Mono',
  'Menlo',
  'Consolas',
  'DejaVu Sans Mono',
  'monospace',
];

const tabular = [FontFeature.tabularFigures()];

const cardRadius = 14.0;
const controlRadius = 8.0;

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final status = dark ? StatusColors.dark : StatusColors.light;
  // Signal teal: the colour of instruments and telemetry, and clear of the
  // status colours (green is healthy, amber warns, red fails). #0A7C97 is the
  // fill (white text on it is 4.8:1); #06667E is the text-weight shade, and
  // dark mode lightens it so it reads on #111113.
  final accent = const Color(0xFF0A7C97);
  const onAccent = Colors.white;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: accent,
    onPrimary: onAccent,
    secondary: status.idle,
    onSecondary: dark ? const Color(0xFF0B0B0B) : Colors.white,
    error: status.bad,
    onError: dark ? const Color(0xFF0B0B0B) : Colors.white,
    // Light: a cool, quiet page and near-black ink with a blue undertone.
    surface: dark ? const Color(0xFF080A0D) : const Color(0xFFF2F4F8),
    onSurface: dark ? const Color(0xFFEDEDEF) : const Color(0xFF0C111B),
    onSurfaceVariant: dark ? const Color(0xFFA1A1AA) : const Color(0xFF586173),
    outline: status.hairline,
    outlineVariant: status.hairline,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [status],
    visualDensity: VisualDensity.compact,
    fontFamily: sansFamily,
  );
  // Form fields get a firmer edge than cards.
  final fieldEdge = dark ? const Color(0xFF46464D) : const Color(0xFF8A94A0);
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(controlRadius),
  );
  InputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(controlRadius),
    borderSide: BorderSide(color: c, width: w),
  );

  return base.copyWith(
    textTheme: base.textTheme
        .apply(
          fontFamily: sansFamily,
          bodyColor: scheme.onSurface,
          displayColor: scheme.onSurface,
        )
        .copyWith(
          // Headings are set a little tighter.
          headlineSmall: base.textTheme.headlineSmall?.copyWith(
            letterSpacing: -0.6,
            fontWeight: FontWeight.w600,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(
            letterSpacing: -0.5,
            fontWeight: FontWeight.w600,
          ),
          titleMedium: base.textTheme.titleMedium?.copyWith(
            letterSpacing: -0.2,
          ),
        ),
    dividerTheme: DividerThemeData(
      color: status.hairline,
      space: 1,
      thickness: 1,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    focusColor: scheme.primary.withValues(alpha: 0.18),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: status.surfaceRaised,
      border: border(fieldEdge),
      enabledBorder: border(fieldEdge),
      focusedBorder: border(scheme.primary, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(44, 40),
        textStyle: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        foregroundColor: scheme.onSurface,
        side: BorderSide(color: status.hairline),
        backgroundColor: status.surfaceRaised,
        minimumSize: const Size(44, 40),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? Colors.transparent : status.surfaceRaised,
      selectedColor: scheme.primary.withValues(alpha: dark ? 0.16 : 0.09),
      labelStyle: base.textTheme.labelLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
      ),
      // Slim, quiet chips: less padding, no check mark, a hairline edge.
      padding: const EdgeInsets.symmetric(horizontal: 4),
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      showCheckmark: false,
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(
          color: s.contains(WidgetState.selected) && !dark
              ? scheme.primary.withValues(alpha: 0.45)
              : status.hairline,
        ),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? onAccent : status.idle,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? scheme.primary : status.hairline,
      ),
      trackOutlineColor: WidgetStatePropertyAll(status.hairline),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: onAccent,
      elevation: 2,
      focusElevation: 2,
      hoverElevation: 3,
      highlightElevation: 2,
      shape: shape,
    ),
    // Toasts: a dark, rounded, floating notice.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFFEDEDEF) : const Color(0xFF12161B),
      contentTextStyle: TextStyle(
        fontFamily: sansFamily,
        fontSize: 13,
        color: dark ? const Color(0xFF12161B) : Colors.white,
      ),
      actionTextColor: dark ? const Color(0xFF06667E) : const Color(0xFF5CD0E8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.all(16),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: status.surfaceRaised,
      indicatorColor: scheme.primary.withValues(alpha: 0.12),
      surfaceTintColor: Colors.transparent,
      labelPadding: EdgeInsets.zero,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 11,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
          color: s.contains(WidgetState.selected)
              ? scheme.onSurface
              : scheme.onSurfaceVariant,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(44, 40)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(44, 40)),
    ),
    // Menus share the dropdown's look: a floating surface, a hairline edge
    // and a deep soft shadow.
    popupMenuTheme: PopupMenuThemeData(
      color: status.floating,
      surfaceTintColor: Colors.transparent,
      elevation: dark ? 12 : 10,
      shadowColor: dark ? Colors.black : const Color(0x660F1830),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: status.hairline),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: status.floating,
      surfaceTintColor: Colors.transparent,
      elevation: dark ? 12 : 16,
      shadowColor: dark ? Colors.black : const Color(0x520F1830),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: status.hairline),
      ),
    ),
  );
}
