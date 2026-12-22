/// Visual language: plain, mostly black and white ("Graphite"). Separate,
/// rounded buttons; thin lines. Color is only used to show status, and it
/// means the same thing on every screen:
///   local (saved offline)     -> amber
///   accepted by the server    -> green
///   rejected / rolled back    -> red
library;

import 'package:material_ui/material_ui.dart';

abstract final class Palette {
  /// Main color (graphite): selected buttons, the sync button, highlights.
  static const accent = Color(0xFF141518);
  static const local = Color(0xFFC9820A);
  static const accepted = Color(0xFF1E9E5A);
  static const rejected = Color(0xFFD93A3A);
  static const rolledBack = Color(0xFFE5532E);
}

/// Surface tones for the light and dark themes.
class Surfaces {
  final Color background, card, line, selected, onSelected;
  const Surfaces._(this.background, this.card, this.line, this.selected, this.onSelected);
  static const light = Surfaces._(Color(0xFFFFFFFF), Color(0xFFF4F4F6),
      Color(0xFFE6E6E9), Color(0xFF141518), Color(0xFFFFFFFF));
  static const dark = Surfaces._(Color(0xFF0E0F11), Color(0xFF1B1C1F),
      Color(0xFF2C2D32), Color(0xFFF2F2F3), Color(0xFF141518));
  static Surfaces of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

ThemeData buildTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final y = isDark ? Surfaces.dark : Surfaces.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: Palette.accent,
    brightness: brightness,
  ).copyWith(
    primary: y.selected,
    onPrimary: y.onSelected,
    primaryContainer: y.card,
    onPrimaryContainer: y.selected,
    secondaryContainer: isDark ? const Color(0xFF2A2B30) : const Color(0xFFE9E9EC),
    onSecondaryContainer: y.selected,
    surface: y.background,
    surfaceContainerHighest: y.card,
    outline: y.line,
    outlineVariant: y.line,
  );
  const pill = StadiumBorder();
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: y.background,
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: y.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    chipTheme: ChipThemeData(
      shape: pill,
      side: BorderSide(color: y.line),
      backgroundColor: y.background,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.comfortable,
        side: WidgetStatePropertyAll(BorderSide(color: y.line)),
        shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        shape: pill,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: y.background,
      indicatorColor: scheme.secondaryContainer,
      surfaceTintColor: Colors.transparent,
    ),
    dividerTheme: DividerThemeData(color: y.line),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: y.card,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

/// Small colored tag (e.g. "Local", "Accepted", "REJECTED · ALREADY_ON_LOAN").
class Tag extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  const Tag(this.text, this.color, {super.key, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
        ],
        Text(text,
            style: TextStyle(
                color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}
