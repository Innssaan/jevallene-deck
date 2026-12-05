// One Stream Deck style key: gradient face, sheen, rim, glyph and caption.
import 'dart:convert';

import 'package:flutter/material.dart';

import 'deck.dart';
import 'theme.dart';

/// An icon value starting with this is the user's own picture, base64 encoded.
const imageIconPrefix = 'data:';

/// A const map so Flutter can still strip unused glyphs from the font.
const deckIcons = <String, IconData>{
  'copy': Icons.content_copy_rounded, 'paste': Icons.content_paste_rounded,
  'cut': Icons.content_cut_rounded, 'undo': Icons.undo_rounded, 'redo': Icons.redo_rounded,
  'save': Icons.save_rounded, 'search': Icons.search_rounded, 'close': Icons.close_rounded,
  'desktop': Icons.desktop_windows_rounded, 'window': Icons.web_asset_rounded,
  'screenshot': Icons.screenshot_monitor_rounded, 'lock': Icons.lock_rounded,
  'play': Icons.play_arrow_rounded, 'previous': Icons.skip_previous_rounded,
  'next': Icons.skip_next_rounded, 'volume_up': Icons.volume_up_rounded,
  'volume_down': Icons.volume_down_rounded, 'mute': Icons.volume_off_rounded,
  'mic': Icons.mic_rounded, 'camera': Icons.videocam_rounded, 'record': Icons.fiber_manual_record_rounded,
  'app': Icons.rocket_launch_rounded, 'folder': Icons.folder_rounded, 'web': Icons.public_rounded,
  'code': Icons.code_rounded, 'game': Icons.sports_esports_rounded, 'chat': Icons.forum_rounded,
  'music': Icons.music_note_rounded, 'mouse': Icons.mouse_rounded, 'scroll': Icons.swap_vert_rounded,
  'page': Icons.dashboard_rounded, 'keyboard': Icons.keyboard_rounded, 'star': Icons.star_rounded,
  'back': Icons.arrow_back_rounded,
  'timer': Icons.timer_rounded, 'clock': Icons.schedule_rounded, 'power': Icons.power_settings_new_rounded,
  'sleep': Icons.bedtime_rounded, 'text': Icons.text_fields_rounded, 'chip': Icons.memory_rounded,
  'tab': Icons.tab_rounded, 'refresh': Icons.refresh_rounded, 'toggle': Icons.toggle_on_rounded,
  'profile': Icons.layers_rounded,
  'mic_off': Icons.mic_off_rounded, 'talk': Icons.record_voice_over_rounded,
  'deafen': Icons.headset_off_rounded, 'up': Icons.keyboard_arrow_up_rounded,
  'down': Icons.keyboard_arrow_down_rounded, 'left': Icons.arrow_back_ios_new_rounded,
  'right': Icons.arrow_forward_ios_rounded, 'replay10': Icons.replay_10_rounded,
  'forward10': Icons.forward_10_rounded, 'shuffle': Icons.shuffle_rounded, 'repeat': Icons.repeat_rounded,
  'heart': Icons.favorite_rounded, 'fullscreen': Icons.fullscreen_rounded, 'theater': Icons.crop_16_9_rounded,
  'pip': Icons.picture_in_picture_alt_rounded, 'minimize': Icons.minimize_rounded,
  'slower': Icons.fast_rewind_rounded, 'faster': Icons.fast_forward_rounded,
  'zoom_in': Icons.zoom_in_rounded, 'zoom_out': Icons.zoom_out_rounded,
  'hand': Icons.back_hand_rounded, 'share': Icons.screen_share_rounded, 'call_end': Icons.call_end_rounded,
};

String defaultIcon(String action) => switch (action) {
      'key' => 'keyboard',
      'mouse.click' => 'mouse',
      'mouse.scroll' => 'scroll',
      'launch' => 'app',
      'folder' => 'folder',
      'key.hold' => 'keyboard',
      'mouse.hold' || 'mouse.move' || 'trackpad' => 'mouse',
      'app.close' => 'close',
      'audio.set' || 'audio.device' => 'volume_up',
      'sound.play' || 'sound.hold' || 'sound.queue' => 'music',
      'sound.pause' || 'media.control' => 'play',
      'sound.stop' => 'mute',
      'obs.stream' || 'obs.record' => 'record',
      'obs.scene' || 'obs.source' => 'camera',
      'obs.mute' => 'mic',
      'macro.run' => 'star',
      'macro.stop' => 'close',
      'text.type' => 'text',
      'system.power' => 'power',
      'toggle' => 'toggle',
      'dial' => 'volume_up',
      'nowplaying' => 'music',
      'monitor' => 'chip',
      'clock' => 'clock',
      'timer' || 'stopwatch' => 'timer',
      'counter' => 'star',
      'profile' => 'profile',
      'random' => 'star',
      'page.step' => 'next',
      'screen.off' => 'sleep',
      _ => 'page',
    };

class DeckKey extends StatefulWidget {
  const DeckKey({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
    this.onHold,
    this.onDial,
    this.onDouble,
    this.onLong,
    this.active = false,
    this.value,
  });

  /// When set, dragging up or down turns the key like a knob: +1 or -1 per notch.
  final void Function(int direction)? onDial;

  /// Extra gestures. Setting [onDouble] delays a single tap until it is clear no second one follows.
  final Future<bool?> Function()? onDouble, onLong;

  /// Lights the key up (muted, recording, running).
  final bool active;

  /// Large text drawn in place of the icon.
  final String? value;

  /// When set, the key acts while it is held down instead of on tap.
  final void Function(bool down)? onHold;

  final String label, icon;
  final int color;

  /// Returns whether it worked; null shows no feedback (navigation).
  final Future<bool?> Function() onPressed;

  @override
  State<DeckKey> createState() => _DeckKeyState();
}

class _DeckKeyState extends State<DeckKey> {
  var _down = false;
  bool? _result;
  var _press = 0;

  var _holding = false;
  var _dragged = 0.0;

  void _drag(DragUpdateDetails details) {
    const notch = 22.0;
    _dragged -= details.delta.dy;
    // One notch per event at most, so a flick cannot flood the PC.
    if (_dragged.abs() < notch) return;
    widget.onDial!(_dragged.sign.toInt());
    _dragged = 0;
  }

  void _hold(bool down) {
    if (down == _holding) return;
    _holding = down;
    widget.onHold?.call(down);
    if (mounted) setState(() => _down = down);
  }

  @override
  void dispose() {
    // Leaving the page with a finger still down must let go on the PC.
    if (_holding) widget.onHold?.call(false);
    super.dispose();
  }

  Future<void> _tap() async {
    if (widget.onHold == null) await _fire(widget.onPressed);
  }

  Future<void> _fire(Future<bool?> Function() act) async {
    final press = ++_press;
    final ok = await act();
    if (!mounted || ok == null || press != _press) return;
    setState(() => _result = ok);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (mounted && press == _press) setState(() => _result = null);
  }

  @override
  Widget build(BuildContext context) {
    final base = Color(widget.color);
    final face = Semantics(
      button: true,
      label: widget.label,
      value: widget.value,
      toggled: widget.active ? true : null,
      onIncrease: widget.onDial == null ? null : () => widget.onDial!(1),
      onDecrease: widget.onDial == null ? null : () => widget.onDial!(-1),
      excludeSemantics: true,
      onTap: _tap,
      onLongPress: widget.onLong == null ? null : () => _fire(widget.onLong!),
      child: Listener(
        onPointerDown: widget.onHold == null ? null : (_) => _hold(true),
        onPointerUp: widget.onHold == null ? null : (_) => _hold(false),
        onPointerCancel: widget.onHold == null ? null : (_) => _hold(false),
        child: AnimatedScale(
        scale: _down ? 0.92 : 1,
        duration: const Duration(milliseconds: 70),
        child: LayoutBuilder(builder: (context, box) {
          final side = box.biggest.shortestSide;
          final radius = BorderRadius.circular(side * 0.18);
          // The default grey is clear glass; the other colours tint it.
          final plain = widget.color == buttonColors.first;
          final tint = plain ? Colors.white : Color.lerp(base, Colors.white, 0.12)!;
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tint.withValues(alpha: plain ? 0.13 : 0.55),
                  tint.withValues(alpha: plain ? 0.045 : 0.22),
                ],
              ),
              border: widget.active
                  ? Border.all(color: lit, width: 2)
                  : Border.all(color: frost(0.16)),
              boxShadow: widget.active
                  ? [BoxShadow(color: lit.withValues(alpha: 0.28), blurRadius: 14)]
                  : null,
            ),
            child: Material(
              type: MaterialType.transparency,
              borderRadius: radius,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _tap,
                onDoubleTap: widget.onDouble == null ? null : () => _fire(widget.onDouble!),
                onLongPress: widget.onLong == null ? null : () => _fire(widget.onLong!),
                onHighlightChanged: (down) {
                  if (widget.onHold == null) setState(() => _down = down);
                },
                child: Stack(fit: StackFit.expand, children: [
                  Padding(
                    padding: EdgeInsets.all(side * 0.07),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      if (widget.value == null)
                        _glyph(side * 0.4)
                      else
                        SizedBox(
                          height: side * 0.4,
                          child: FittedBox(
                              child: Text(widget.value!,
                                  textScaler: TextScaler.noScaling,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w300))),
                        ),
                      SizedBox(height: side * 0.04),
                      Text(widget.label,
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                              color: Colors.white,
                              height: 1.15,
                              fontSize: (side * 0.12).clamp(9, 17),
                              fontWeight: FontWeight.w500)),
                    ]),
                  ),
                  if (_result != null)
                    ColoredBox(
                      color: Colors.black45,
                      child: Icon(_result! ? Icons.check_circle_rounded : Icons.warning_rounded,
                          size: side * 0.45,
                          color: _result! ? Colors.greenAccent : Colors.amberAccent),
                    ),
                ]),
              ),
            ),
          );
        }),
        ),
      ),
    );
    if (widget.onDial == null) return face;
    return GestureDetector(
        onVerticalDragStart: (_) => _dragged = 0, onVerticalDragUpdate: _drag, child: face);
  }

  Widget _glyph(double size) {
    final fallback = Icon(deckIcons[widget.icon] ?? deckIcons['star'],
        size: size, color: Colors.white, shadows: const [Shadow(color: Colors.black26, blurRadius: 8)]);
    if (!widget.icon.startsWith(imageIconPrefix)) return fallback;
    try {
      return Image.memory(base64Decode(widget.icon.substring(imageIconPrefix.length)),
          width: size * 1.2,
          height: size * 1.2,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback);
    } on FormatException {
      return fallback;
    }
  }
}
