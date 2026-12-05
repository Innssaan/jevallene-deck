// The "hover" of a touch screen: a control leans towards the finger and a light follows it.
// With a mouse or stylus it is a real hover, and the control also lifts a little.
import 'package:flutter/material.dart';

class Tilt extends StatefulWidget {
  const Tilt({super.key, required this.child, this.corner = 0.18});

  final Widget child;

  /// Corner radius of the light, as a share of the shorter side. 0.5 is a circle.
  final double corner;

  @override
  State<Tilt> createState() => _TiltState();
}

class _TiltState extends State<Tilt> {
  Offset? _at; // -1..1 from the middle, null when nothing is over the control
  var _light = Offset.zero; // where the light fades out from
  var _hovering = false;

  void _over(Offset local, {bool hovering = false}) {
    final size = context.size;
    if (size == null || size.isEmpty) return;
    setState(() {
      _light = _at = Offset((local.dx / size.width * 2 - 1).clamp(-1.0, 1.0),
          (local.dy / size.height * 2 - 1).clamp(-1.0, 1.0));
      _hovering = hovering;
    });
  }

  void _leave() => setState(() {
        _at = null;
        _hovering = false;
      });

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return MouseRegion(
      onHover: (e) => _over(e.localPosition, hovering: true),
      onExit: (_) => _leave(),
      // A Listener only watches: taps, drags and swipes work as before.
      child: Listener(
        onPointerDown: (e) => _over(e.localPosition),
        onPointerMove: (e) => _over(e.localPosition),
        onPointerUp: (_) => _leave(),
        onPointerCancel: (_) => _leave(),
        child: AnimatedScale(
          scale: _hovering ? 1.04 : 1,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: TweenAnimationBuilder<Offset>(
            tween: Tween(end: _at ?? Offset.zero),
            // Quick to follow, slower and springy on the way back.
            duration: Duration(milliseconds: _at == null ? 380 : 110),
            curve: _at == null ? Curves.easeOutBack : Curves.easeOut,
            builder: (context, lean, child) => Transform(
              alignment: Alignment.center,
              transformHitTests: false,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0014)
                ..rotateX(lean.dy * 0.17)
                ..rotateY(-lean.dx * 0.17),
              child: child,
            ),
            child: Stack(fit: StackFit.passthrough, children: [
              widget.child,
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _at == null ? 0 : 1,
                    duration: Duration(milliseconds: _at == null ? 320 : 90),
                    child: LayoutBuilder(
                      builder: (context, box) => DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(box.biggest.shortestSide * widget.corner),
                          gradient: RadialGradient(
                            center: Alignment(_light.dx, _light.dy),
                            radius: 0.95,
                            colors: [Colors.white.withValues(alpha: 0.18), Colors.white.withValues(alpha: 0)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
