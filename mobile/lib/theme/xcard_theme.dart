import 'package:material_ui/material_ui.dart';

/// Anime Minimalist (二次元·偏简约) design tokens matching static/css/styles.css & atelier.css.
class XCardColors {
  static const bg = Color(0xFFF4F7FD);
  static const bgTopTint = Color(0xFFDDE9FF);
  static const bgBlushTint = Color(0xFFFFEAF3);
  static const panel = Color(0xE8FFFFFF);
  static const panelSolid = Color(0xFFFFFFFF);
  static const line = Color(0xFFDFE7F6);
  static const lineStrong = Color(0xFFBCC9E6);

  static const text = Color(0xFF1E2640);
  static const muted = Color(0xFF647192);
  static const secondary = Color(0xFF515F80);

  static const sky = Color(0xFF4F6EF7);
  static const accent = Color(0xFF354BB9);
  static const accentDeep = Color(0xFF5547C5);
  static const ice = Color(0xFFEEF3FF);

  static const gold = Color(0xFFE89C24);
  static const amber = Color(0xFF8A5400);
  static const cream = Color(0xFFFFF7E2);
  static const goldBorder = Color(0xFFF3D38C);

  static const coral = Color(0xFFF04474);
  static const danger = Color(0xFFAD214E);
  static const blush = Color(0xFFFFF0F5);
  static const dangerBorder = Color(0xFFF9B7CA);

  static const mint = Color(0xFF138F69);
  static const valid = Color(0xFF09694F);
  static const foam = Color(0xFFEBFBF5);
  static const mintBorder = Color(0xFFA5E7D2);

  static const arenaStart = Color(0xFFE7EFFC);
  static const arenaMid = Color(0xFFDCE7FA);
  static const arenaEnd = Color(0xFFECEFFC);

  static const cardBorder = Color(0xFFC1CDE5);
  static const cardBack = Color(0xFF26325B);

  static const primaryGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF405ED7), Color(0xFF5547C5)],
  );

  static const arenaGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [arenaStart, arenaMid, arenaEnd],
    stops: [0.0, 0.52, 1.0],
  );
}

ThemeData buildXCardTheme() {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: XCardColors.sky,
    brightness: Brightness.light,
    primary: XCardColors.accent,
    onPrimary: Colors.white,
    secondary: XCardColors.coral,
    onSecondary: Colors.white,
    surface: XCardColors.panelSolid,
    onSurface: XCardColors.text,
    error: XCardColors.danger,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: XCardColors.bg,
    fontFamilyFallback: const [
      'PingFang SC',
      'Noto Sans CJK SC',
      'MiSans',
      'Roboto',
      'sans-serif',
    ],
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: XCardColors.text,
        letterSpacing: 0.2,
      ),
      titleLarge: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: XCardColors.text,
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: XCardColors.text,
      ),
      bodyMedium: TextStyle(
        fontSize: 13.5,
        height: 1.5,
        color: XCardColors.text,
      ),
      bodySmall: TextStyle(
        fontSize: 12,
        height: 1.45,
        color: XCardColors.secondary,
      ),
      labelMedium: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: XCardColors.secondary,
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: XCardColors.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: XCardColors.panelSolid,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: XCardColors.line),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      hintStyle: const TextStyle(color: XCardColors.muted, fontSize: 13),
      labelStyle: const TextStyle(color: XCardColors.secondary, fontSize: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: XCardColors.lineStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: XCardColors.lineStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: XCardColors.sky, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: XCardColors.coral),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: XCardColors.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: XCardColors.accent,
        backgroundColor: Colors.white,
        side: const BorderSide(color: XCardColors.lineStrong),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: XCardColors.accent,
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xF5FFFFFF),
      surfaceTintColor: Colors.transparent,
      indicatorColor: XCardColors.ice,
      elevation: 0,
      height: 64,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? XCardColors.accent : XCardColors.secondary,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 22,
          color: selected ? XCardColors.accent : XCardColors.muted,
        );
      }),
    ),
    dividerTheme: const DividerThemeData(
      color: XCardColors.line,
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Colors.white,
      contentTextStyle: const TextStyle(color: XCardColors.text, fontSize: 13),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: XCardColors.lineStrong),
      ),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Subtle anime minimalist porcelain-sky backdrop with soft sky & sakura aura.
class XCardBackdrop extends StatelessWidget {
  final Widget child;
  const XCardBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFEAF1FF),
            XCardColors.bg,
            Color(0xFFFFF4F9),
          ],
          stops: [0.0, 0.56, 1.0],
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: child,
      ),
    );
  }
}

/// Frosted white Anime Minimalist panel card with subtle sky shadow.
class XCardPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? borderColor;
  final double borderRadius;
  final Gradient? gradient;
  final List<BoxShadow>? shadows;

  const XCardPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color,
    this.borderColor,
    this.borderRadius = 16,
    this.gradient,
    this.shadows,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? (color ?? const Color(0xEBFFFFFF)) : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor ?? XCardColors.line),
        boxShadow: shadows ??
            const [
              BoxShadow(
                color: Color(0x1222305C),
                blurRadius: 22,
                offset: Offset(0, 8),
              ),
            ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: child,
      ),
    );
  }
}

enum XBadgeTone { neutral, accent, gold, success, danger }

/// Pill badge mirroring `.badge` / `.badge.gold` / `.badge.success` / `.badge.danger`.
class XCardBadge extends StatelessWidget {
  final String label;
  final XBadgeTone tone;
  final IconData? icon;
  final bool compact;

  const XCardBadge(
    this.label, {
    super.key,
    this.tone = XBadgeTone.neutral,
    this.icon,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (tone) {
      XBadgeTone.neutral => (
        XCardColors.ice,
        XCardColors.secondary,
        XCardColors.lineStrong,
      ),
      XBadgeTone.accent => (
        XCardColors.ice,
        XCardColors.accent,
        const Color(0xFFA9BAFA),
      ),
      XBadgeTone.gold => (
        XCardColors.cream,
        XCardColors.amber,
        XCardColors.goldBorder,
      ),
      XBadgeTone.success => (
        XCardColors.foam,
        XCardColors.valid,
        XCardColors.mintBorder,
      ),
      XBadgeTone.danger => (
        XCardColors.blush,
        XCardColors.danger,
        XCardColors.dangerBorder,
      ),
    };
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2 : 3.5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 11 : 12.5, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 10.5 : 11.5,
                fontWeight: FontWeight.w600,
                color: fg,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Editorial uppercase eyebrow with leading hairline bar.
class XCardEyebrow extends StatelessWidget {
  final String text;
  const XCardEyebrow(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 18, height: 1.5, color: XCardColors.accent),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.8,
              color: XCardColors.accent,
            ),
          ),
        ),
      ],
    );
  }
}

/// Gradient primary CTA button matching `.btn-gold`.
class XPrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool loading;
  final bool expand;
  final bool compact;

  const XPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.loading = false,
    this.expand = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null || loading;
    final child = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: disabled ? null : onPressed,
        borderRadius: BorderRadius.circular(11),
        child: Ink(
          height: compact ? 36 : 44,
          padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 18),
          decoration: BoxDecoration(
            gradient: disabled ? null : XCardColors.primaryGradient,
            color: disabled ? const Color(0xFFEDF1FA) : null,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: disabled ? XCardColors.line : XCardColors.accent,
            ),
            boxShadow: disabled
                ? null
                : const [
                    BoxShadow(
                      color: Color(0xFF33429E),
                      offset: Offset(0, 2),
                      blurRadius: 0,
                    ),
                    BoxShadow(
                      color: Color(0x2E405ED7),
                      offset: Offset(0, 6),
                      blurRadius: 14,
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (loading) ...[
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
              ] else if (icon != null) ...[
                Icon(
                  icon,
                  size: compact ? 15 : 17,
                  color: disabled ? XCardColors.secondary : Colors.white,
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 12.5 : 13.5,
                    fontWeight: FontWeight.w700,
                    color: disabled ? XCardColors.secondary : Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return expand ? SizedBox(width: double.infinity, child: child) : child;
  }
}
