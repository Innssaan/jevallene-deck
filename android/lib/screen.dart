// The phone's own screen.
import 'package:flutter/services.dart';

const _channel = MethodChannel('jevallene/screen');

/// 1..100 percent, or -1 to follow the phone again. Applies only while the deck is in front.
Future<void> setBrightness(int level) => _channel.invokeMethod('brightness', level);