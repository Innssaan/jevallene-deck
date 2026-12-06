// The action wheel: up to eight choices around the middle of the screen.
import 'dart:math';

import 'package:flutter/material.dart';

import 'actions.dart';
import 'deck_key.dart';
import 'theme.dart';

/// Names and icons for the window shortcuts, which mean little as key combinations.
const _windowKeys = {
  'win+up': ('Maksimalkan', 'fullscreen'), 'win+down': ('Minimalkan', 'minimize'),
  'win+left': ('Tempel kiri', 'left'), 'win+right': ('Tempel kanan', 'right'),
  'win+shift+left': ('Monitor kiri', 'previous'), 'win+shift+right': ('Monitor kanan', 'next'),
};
/// How one step looks on the wheel: the app's or sound's own name where there is one.
(String, IconData) wheelChoice(Map<String, dynamic> step, Map<String, String> apps, Map<Object?, Object?> sounds) {
  final action = '${step['action']}';
  final args = step['args'] as Map? ?? const {};
  final text = describe(step);
  final window = _windowKeys[args['keys']];
  final name = apps[args['appId']] ?? sounds[args['id']] ?? window?.$1 ?? text.substring(text.contains(': ') ? text.indexOf(': ') + 2 : 0);
  return ('$name', deckIcons[window?.$2 ?? defaultIcon(action)] ?? deckIcons['star']!);
}

/// The index of the choice that was tapped, or null if the wheel was closed.
Future<int?> showWheel(BuildContext context, String title, List<(String, IconData)> choices) {
  final still = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<int>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Tutup',
    barrierColor: Colors.black87,
    transitionDuration: still ? Duration.zero : const Duration(milliseconds: 220),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
            scale: CurvedAnimation(parent: animation, curve: Curves.easeOutBack).drive(Tween(begin: 0.7, end: 1)),
            child: child)),
    pageBuilder: (context, _, _) {
      final size = min(MediaQuery.sizeOf(context).shortestSide * 0.94, 360.0);
      final item = size * 0.26;
      final radius = (size - item) / 2;
      return Center(
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox.square(
            dimension: size,
            child: Stack(alignment: Alignment.center, children: [
              SizedBox(
                  width: size * 0.4,
                  child: Text(title,
                      textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontSize: 18, color: Colors.white))),
              // Starts at the top and goes clockwise.
              for (final (i, (label, icon)) in choices.indexed)
                Transform.translate(
                  offset: Offset.fromDirection(-pi / 2 + 2 * pi * i / choices.length, radius),
                  child: SizedBox.square(
                    dimension: item,
                    child: Material(
                      color: frost(0.14),
                      shape: CircleBorder(side: BorderSide(color: frost(0.22))),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.pop(context, i),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Icon(icon, color: Colors.white, size: item * 0.34),
                            Text(label,
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                textScaler: TextScaler.noScaling,
                                style: const TextStyle(fontSize: 11, height: 1.15, color: Colors.white)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      );
    },
  );
}