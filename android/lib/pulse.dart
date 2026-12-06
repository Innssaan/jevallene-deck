// One heartbeat for the whole app, so every lit key and playing pad breathes in step.
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

class _Pulse extends ChangeNotifier implements TickerProvider {
  static const period = Duration(milliseconds: 1400);
  Ticker? _ticker;
  var _phase = 0.0;
  var _listeners = 0;

  /// 0..1, repeating every [period].
  double get phase => _phase;

  /// Smooth 0..1..0, for a glow that swells and settles.
  double get breath => 0.5 - 0.5 * cos(_phase * 2 * pi);

  @override
  Ticker createTicker(TickerCallback onTick) => Ticker(onTick);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    // Nothing runs while nothing is lit, which saves the battery.
    if (_listeners++ == 0) {
      _ticker = createTicker((elapsed) {
        _phase = (elapsed.inMicroseconds % period.inMicroseconds) / period.inMicroseconds;
        notifyListeners();
      })..start();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (--_listeners == 0) {
      _ticker?.dispose();
      _ticker = null;
    }
  }
}

final pulse = _Pulse();

/// A listenable that never fires, for things that are not lit.
final Listenable still = ChangeNotifier();