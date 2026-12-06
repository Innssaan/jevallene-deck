import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/actions.dart';
import 'package:jevallene_deck/deck.dart';
import 'package:jevallene_deck/deck_key.dart';
import 'package:jevallene_deck/live.dart';
import 'package:jevallene_deck/presets.dart';

void main() {
  final start = DateTime(2026, 1, 1, 8, 5);
  DateTime after(int seconds) => start.add(Duration(seconds: seconds));
  DeckButton button(String action, [Map<String, dynamic> args = const {}]) => DeckButton('x', action, args);

  test('a timer counts down, stops, resets, and never goes below zero', () {
    final timer = button('timer', {'seconds': 90});
    final run = KeyRuntime();
    expect(look(timer, {}, run, start).value, '01:30');
    run.cycle(start);
    expect(look(timer, {}, run, after(30)).value, '01:00');
    expect(look(timer, {}, run, after(500)).value, '00:00');
    run.cycle(after(30));
    expect((run.running, look(timer, {}, run, after(500)).value), (false, '01:00'));
    run.cycle(after(40));
    expect(look(timer, {}, run, after(40)).value, '01:30');
    expect(clockText(const Duration(seconds: 3725)), '1:02:05');
  });

  test('keys light up from the PC state and ask only for what they need', () {
    final mic = button('audio.set', {'target': 'mic', 'mute': 'toggle'});
    final app = button('dial', {'target': 'app', 'app': 'Spotify.exe'});
    final scene = button('obs.scene', {'name': 'Main'});
    final state = <String, Map<String, dynamic>>{
      'audio.get': {
        'mic': {'volume': 80, 'muted': true},
        'apps': [
          {'app': 'spotify.exe', 'volume': 45, 'muted': false}
        ],
      },
      'obs.status': {'scene': 'Main'},
    };
    expect(look(mic, state, null, start).active, isTrue);
    expect(look(app, state, null, start).value, '45%');
    expect(look(scene, state, null, start).active, isTrue);
    expect(look(scene, {}, null, start).active, isFalse);
    expect(queriesFor([mic, app, scene]).keys, ['audio.get', 'obs.status']);
    expect(queriesFor([button('key'), button('clock')]), isEmpty);
  });

  test('a sound key lights while its sound plays', () {
    final pad = button('sound.play', {'id': 'a'});
    final state = {'sound.status': {'playing': [{'id': 'a'}]}};
    expect(look(pad, state, null, start).active, isTrue);
    expect(look(button('sound.play', {'id': 'b'}), state, null, start).active, isFalse);
    expect(queriesFor([pad]).keys, ['sound.status']);
  });

  test('every ready-made button is complete and has a real icon', () {
    for (final preset in presets().values.expand((e) => e)) {
      expect(missing(preset.action, preset.args), isNull, reason: preset.label);
      expect(buttonActions, contains(preset.action), reason: preset.label);
      expect(deckIcons, contains(preset.icon), reason: preset.label);
    }
  });

  test('double tap and hold macros survive saving and copying', () {
    final extra = {
      'long': [
        {'action': 'key', 'args': {'keys': 'a'}}
      ]
    };
    final key = DeckButton('x', 'key', {'keys': 'a'}, alt: extra);
    expect(DeckButton.fromJson(key.toJson()).alt, extra);
    expect(key.copy().alt, extra);
    expect(button('key').toJson().containsKey('alt'), isFalse);
    expect(missing('random', {}), isNotNull);
  });

  test('every app page has its buttons', () {
    for (final name in appPages) {
      expect(presets()[name], isNotEmpty, reason: name);
    }
  });

  test('phone-only keys cannot be put inside a macro', () {
    for (final id in ['toggle', 'dial', 'profile', 'monitor', 'nowplaying', 'random', 'page.step', 'screen.off', ...widgetActions]) {
      expect(macroActions, isNot(contains(id)), reason: id);
    }
    expect(macroActions.keys, containsAll(['text.type', 'system.power']));
    expect(missing('toggle', {'on': <dynamic>[], 'off': <dynamic>[]}), isNotNull);
    expect(missing('timer', {'seconds': 0}), isNotNull);
  });
}
