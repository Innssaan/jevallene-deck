// The rotary volume control, the buttons that can stand in for it, and which of the two the user likes.
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'theme.dart';

/// True shows volume as a knob, false as buttons. Remembered on the phone.
final volumeAsKnob = ValueNotifier(true);
const _store = FlutterSecureStorage();

Future<void> loadVolumeStyle() async {
  try {
    volumeAsKnob.value = await _store.read(key: 'volumeStyle') != 'buttons';
  } catch (_) {} // a preference only
}

void setVolumeStyle(bool knob) {
  volumeAsKnob.value = knob;
  _store.write(key: 'volumeStyle', value: knob ? 'knob' : 'buttons').catchError((_) {});
}

/// The arc covers three quarters of the circle, open at the bottom.
const _from = 3 * pi / 4, _sweep = 3 * pi / 2;

/// How much of the arc a finger moving [from] one point [to] another turned, around [center]. Clockwise is positive.
double turned(Offset center, Offset from, Offset to) {
  var angle = (to - center).direction - (from - center).direction;
  // Crossing the left side jumps by a full circle; take the short way round.
  if (angle > pi) angle -= 2 * pi;
  if (angle < -pi) angle += 2 * pi;
  return angle / _sweep;
}

class KnobArc extends CustomPainter {
  const KnobArc(this.level, {this.muted = false, this.width = 6});

  final double level, width;
  final bool muted;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(width / 2);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    canvas.drawArc(rect, _from, _sweep, false, line..color = frost(0.14));
    final colour = muted ? Colors.redAccent : lit;
    if (level > 0) canvas.drawArc(rect, _from, _sweep * level, false, line..color = colour);
    final tip = rect.center + Offset.fromDirection(_from + _sweep * level, rect.width / 2);
    canvas.drawCircle(tip, width * 0.9, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(KnobArc old) => old.level != level || old.muted != muted || old.width != width;
}

/// A large knob: turn it to set the volume (sent when the finger lifts), tap the middle to mute.
class Knob extends StatefulWidget {
  const Knob({super.key, required this.name, required this.volume, required this.muted, required this.change});

  final String name;
  final num volume;
  final bool muted;
  final void Function(Map<String, dynamic>) change;

  @override
  State<Knob> createState() => _KnobState();
}

class _KnobState extends State<Knob> {
  var _size = 180.0; // smaller in landscape, so the page needs no scrolling
  double? _level; // while the finger is down
  var _last = Offset.zero;

  void _start(DragStartDetails d) {
    _last = d.localPosition;
    setState(() => _level = widget.volume / 100);
  }

  void _turn(DragUpdateDetails d) {
    final step = turned(Offset(_size / 2, _size / 2), _last, d.localPosition);
    _last = d.localPosition;
    setState(() => _level = ((_level ?? 0) + step).clamp(0.0, 1.0));
  }

  void _end(DragEndDetails _) {
    final level = _level;
    if (level != null) widget.change({'volume': (level * 100).round()});
    setState(() => _level = null);
  }

  @override
  Widget build(BuildContext context) {
    final level = _level ?? (widget.volume / 100).clamp(0.0, 1.0).toDouble();
    final percent = (level * 100).round();
    _size = MediaQuery.orientationOf(context) == Orientation.landscape ? 136 : 180;
    void nudge(int by) => widget.change({'volume': (percent + by).clamp(0, 100)});
    return Center(
      child: Semantics(
        slider: true,
        label: widget.name,
        value: '$percent%',
        increasedValue: '${min(100, percent + 5)}%',
        decreasedValue: '${max(0, percent - 5)}%',
        onIncrease: () => nudge(5),
        onDecrease: () => nudge(-5),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Both axes, so a turn wins over the page swipe and the list scroll around it.
          onVerticalDragStart: _start,
          onVerticalDragUpdate: _turn,
          onVerticalDragEnd: _end,
          onHorizontalDragStart: _start,
          onHorizontalDragUpdate: _turn,
          onHorizontalDragEnd: _end,
          onTap: () => widget.change({'mute': !widget.muted}),
          child: SizedBox.square(
            dimension: _size,
            child: TweenAnimationBuilder<double>(
              // Follows the finger at once, and glides when the PC reports a change.
              tween: Tween(end: level),
              duration: _level != null || MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              builder: (context, shown, child) =>
                  CustomPaint(painter: KnobArc(shown, muted: widget.muted, width: 10), child: child),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(widget.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: frost(0.7)),
                Text('$percent%', style: TextStyle(fontSize: _size * 0.2, fontWeight: FontWeight.w300)),
                Text(widget.name, style: TextStyle(fontSize: 12, color: frost(0.6))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The same control as three big buttons.
class VolumeButtons extends StatelessWidget {
  const VolumeButtons({super.key, required this.name, required this.volume, required this.muted, required this.change});

  final String name;
  final num volume;
  final bool muted;
  final void Function(Map<String, dynamic>) change;

  @override
  Widget build(BuildContext context) {
    Widget button(String tooltip, IconData icon, Map<String, dynamic> what) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Tooltip(
              message: '$tooltip $name',
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(76)),
                onPressed: () => change(what),
                child: Icon(icon, size: 32),
              ),
            ),
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text('$name · ${volume.round()}%', style: const TextStyle(fontSize: 18)),
      const SizedBox(height: 6),
      Row(children: [
        button('Kecilkan', Icons.volume_down_rounded, {'delta': -5}),
        button(muted ? 'Bunyikan' : 'Bisukan', muted ? Icons.volume_off_rounded : Icons.volume_mute_rounded,
            {'mute': !muted}),
        button('Besarkan', Icons.volume_up_rounded, {'delta': 5}),
      ]),
    ]);
  }
}

/// Knob or buttons, with the switch between them.
class MainVolume extends StatelessWidget {
  const MainVolume({super.key, required this.name, required this.volume, required this.muted, required this.change});

  final String name;
  final num volume;
  final bool muted;
  final void Function(Map<String, dynamic>) change;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: volumeAsKnob,
        builder: (context, knob, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Kenop')),
              ButtonSegment(value: false, label: Text('Tombol')),
            ],
            selected: {knob},
            onSelectionChanged: (v) => setVolumeStyle(v.first),
          ),
          const SizedBox(height: 8),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
            transitionBuilder: (child, animation) =>
                FadeTransition(opacity: animation, child: ScaleTransition(scale: animation, child: child)),
            child: knob
                ? Knob(key: const ValueKey('knob'), name: name, volume: volume, muted: muted, change: change)
                : VolumeButtons(
                    key: const ValueKey('buttons'), name: name, volume: volume, muted: muted, change: change),
          ),
          const SizedBox(height: 8),
        ]),
      );
}
