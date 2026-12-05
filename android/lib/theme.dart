// The glass look: a soft colour field behind everything, and translucent panels with a lit edge.
import 'dart:ui';

import 'package:flutter/material.dart';

const accent = Color(0xFF9DB8FF);
const lit = Color(0xFF7CF5C4);
const _base = Color(0xFF0A0D14);
const _sheet = Color(0xEB151A26);

Color frost(double opacity) => Colors.white.withValues(alpha: opacity);

final _edge = BorderSide(color: frost(0.12));

class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Radial gradients fade out by themselves, so no blur pass is needed back here.
    Widget glow(Alignment at, Color color, double radius) => Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(center: at, radius: radius, colors: [color, color.withValues(alpha: 0)]),
            ),
          ),
        );
    return ColoredBox(
      color: _base,
      child: Stack(children: [
        glow(const Alignment(-1.1, -0.9), const Color(0x664C5BD4), 1.1),
        glow(const Alignment(1.2, -0.1), const Color(0x4D1F9E93), 1.0),
        glow(const Alignment(-0.4, 1.1), const Color(0x407A3F9D), 1.0),
        Positioned.fill(child: child),
      ]),
    );
  }
}

/// A frosted panel. Turn [blur] off for long lists, where one blur per row would cost frames.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding = EdgeInsets.zero, this.radius = 18, this.blur = true});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    final panel = Material(
      color: frost(0.06),
      shape: RoundedRectangleBorder(borderRadius: corners, side: _edge),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
    if (!blur) return panel;
    return ClipRRect(
      borderRadius: corners,
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: panel),
    );
  }
}

/// Gives every pushed screen its own background, so screens stay transparent.
class _GlassTransitions extends PageTransitionsBuilder {
  const _GlassTransitions();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      FadeTransition(opacity: animation, child: GlassBackground(child: child));
}

ThemeData appTheme() {
  final colors = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark, surface: _base);
  RoundedRectangleBorder rounded(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: _edge);
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: Colors.transparent,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.android: _GlassTransitions()}),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, letterSpacing: 0.2),
    ),
    dialogTheme: DialogThemeData(backgroundColor: _sheet, shape: rounded(24)),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: _sheet, shape: rounded(24)),
    popupMenuTheme: PopupMenuThemeData(color: _sheet, shape: rounded(16)),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: _sheet,
      contentTextStyle: const TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: rounded(14),
    ),
    bannerTheme: MaterialBannerThemeData(backgroundColor: frost(0.06), dividerColor: Colors.transparent),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: frost(0.05),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: _edge),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: _edge),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: accent)),
    ),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            side: _edge, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)))),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: frost(0.12), foregroundColor: Colors.white, elevation: 0, shape: rounded(18)),
    dividerTheme: DividerThemeData(color: frost(0.1)),
    sliderTheme: SliderThemeData(trackHeight: 3, inactiveTrackColor: frost(0.14)),
  );
}
