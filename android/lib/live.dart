// What a key shows right now: PC state (muted, recording, CPU…) and its own timers and counters.
import 'deck.dart';

/// Keys that only exist on the phone and change as time passes or as they are tapped.
const widgetActions = {'clock', 'timer', 'stopwatch', 'counter'};

/// Memory of one timer, stopwatch, counter or two-state key. It lasts while the app is open.
class KeyRuntime {
  DateTime? since;
  Duration banked = Duration.zero;
  var count = 0;
  var on = false;
  var rang = false;

  bool get running => since != null;

  Duration elapsed(DateTime now) => banked + (since == null ? Duration.zero : now.difference(since!));

  /// One tap: start, then stop, then back to zero.
  void cycle(DateTime now) {
    if (running) {
      banked = elapsed(now);
      since = null;
    } else if (banked == Duration.zero) {
      since = now;
    } else {
      reset();
    }
  }

  void reset() {
    since = null;
    banked = Duration.zero;
    count = 0;
    rang = false;
  }
}

/// The PC queries a set of keys needs, each with its arguments.
Map<String, Map<String, dynamic>> queriesFor(Iterable<DeckButton> buttons) {
  final queries = <String, Map<String, dynamic>>{};
  for (final b in buttons) {
    final group = b.action.split('.').first;
    if (group == 'audio' || b.action == 'dial') queries['audio.get'] = {};
    if (group == 'obs') queries['obs.status'] = {};
    if (b.action == 'monitor') queries['system.status'] = {};
    if (b.action == 'sound.play') queries['sound.status'] = {};
    if (b.action == 'launch' || b.action == 'app.close') queries['apps.running'] = {};
    if (b.action == 'nowplaying' || b.action == 'media.control') {
      queries['media.status'] = {if (b.args['app'] != null) 'app': b.args['app']};
    }
  }
  return queries;
}

class KeyLook {
  const KeyLook({this.active = false, this.value, this.caption, this.running = false});

  /// The key's program has a window open on the PC.
  final bool running;

  /// Lit up: muted, recording, running, on.
  final bool active;

  /// Large text shown instead of the icon.
  final String? value;

  /// Replaces the label.
  final String? caption;
}

String clockText(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final seconds = d.inSeconds;
  return seconds >= 3600
      ? '${seconds ~/ 3600}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}'
      : '${two(seconds ~/ 60)}:${two(seconds % 60)}';
}

/// The volume entry a key points at, or null if the PC has not reported it.
Map<String, dynamic>? audioTarget(Map<String, dynamic> args, Map<String, dynamic>? audio) {
  if (audio == null) return null;
  final target = args['target'];
  if (target != 'app') return audio['$target'] as Map<String, dynamic>?;
  final wanted = '${args['app']}'.toLowerCase();
  return (audio['apps'] as List? ?? const [])
      .cast<Map<String, dynamic>>()
      .where((a) => '${a['app']}'.toLowerCase() == wanted)
      .firstOrNull;
}

/// [state] holds the PC's latest answers by query name.
KeyLook look(DeckButton b, Map<String, Map<String, dynamic>> state, KeyRuntime? run, DateTime now) {
  final args = b.args;
  final obs = state['obs.status'];
  bool listed(String list, Object? name, bool Function(Map<String, dynamic>) test) =>
      (obs?[list] as List? ?? const []).cast<Map<String, dynamic>>().any((e) => e['name'] == name && test(e));

  switch (b.action) {
    case 'clock':
      return KeyLook(value: '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}');
    case 'timer':
      final total = Duration(seconds: args['seconds'] as int? ?? 60);
      var left = total - (run?.elapsed(now) ?? Duration.zero);
      if (left.isNegative) left = Duration.zero;
      // Rounded up, so a running timer shows 0 only once it is really done.
      final shown = Duration(seconds: (left.inMilliseconds / 1000).ceil());
      return KeyLook(value: clockText(shown), active: left == Duration.zero || (run?.running ?? false));
    case 'stopwatch':
      return KeyLook(value: clockText(run?.elapsed(now) ?? Duration.zero), active: run?.running ?? false);
    case 'counter':
      return KeyLook(value: '${run?.count ?? 0}');
    case 'toggle':
      return KeyLook(active: run?.on ?? false);
    case 'monitor':
      final value = state['system.status']?['${args['what']}'];
      return KeyLook(value: value == null ? '–' : '$value%');
    case 'dial':
      final entry = audioTarget(args, state['audio.get']);
      return KeyLook(value: entry == null ? '–' : '${entry['volume']}%', active: entry?['muted'] == true);
    case 'nowplaying':
      final media = state['media.status'];
      final title = '${media?['title'] ?? ''}';
      return KeyLook(active: media?['playing'] == true, caption: title.isEmpty ? null : title);
    case 'media.control':
      return KeyLook(active: args['op'] == 'toggle' && state['media.status']?['playing'] == true);
    case 'audio.set':
      return KeyLook(active: args['mute'] != null && audioTarget(args, state['audio.get'])?['muted'] == true);
    case 'audio.device':
      final audio = state['audio.get'];
      final devices = [...?audio?['outputs'] as List?, ...?audio?['inputs'] as List?];
      return KeyLook(active: devices.any((d) => d['id'] == args['id'] && d['default'] == true));
    case 'launch' || 'app.close':
      return KeyLook(running: (state['apps.running']?['ids'] as List?)?.contains(args['appId']) ?? false);
    case 'sound.play':
      final playing = (state['sound.status']?['playing'] as List? ?? const []).any((p) => p['id'] == args['id']);
      return KeyLook(active: playing);
    case 'obs.stream':
      return KeyLook(active: obs?['streaming'] == true);
    case 'obs.record':
      return KeyLook(active: obs?['recording'] == true);
    case 'obs.scene':
      return KeyLook(active: obs != null && obs['scene'] == args['name']);
    case 'obs.source':
      return KeyLook(active: listed('sources', args['source'], (s) => s['visible'] == true));
    case 'obs.mute':
      return KeyLook(active: listed('inputs', args['input'], (i) => i['muted'] == true));
    default:
      return const KeyLook();
  }
}
