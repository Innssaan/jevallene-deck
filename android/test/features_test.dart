import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/actions.dart';
import 'package:jevallene_deck/library.dart';

void main() {
  test('a layout saved before profiles becomes the first profile and survives a round trip', () {
    final old = {
      'layout': '3x2',
      'pages': [
        {'id': 'home', 'name': 'Utama', 'buttons': <dynamic>[]}
      ]
    };
    final library = Library.fromJson(old);
    expect((library.current.name, library.current.deck.layout, library.auto), ('Utama', '3x2', false));
    expect(Library.fromJson(library.toJson()).toJson(), library.toJson());
  });

  test('automatic switching follows focus changes and respects a manual choice', () {
    final library = Library.fromJson(null);
    final obs = library.current.copy('s', 'Streaming')..apps = ['obs64.exe'];
    library.profiles.add(obs);
    final auto = AutoSwitch();

    expect(auto.apply(library, 'obs64.exe'), isNull, reason: 'auto is off');
    library.auto = true;
    auto.apply(library, 'chrome.exe');
    expect(auto.apply(library, 'OBS64.exe')?.name, 'Streaming');
    library.active = 'default'; // picked by hand
    expect(auto.apply(library, 'OBS64.exe'), isNull);
    expect(library.active, 'default');
    auto.apply(library, 'chrome.exe');
    expect(auto.apply(library, 'obs64.exe')?.name, 'Streaming');
  });

  test('a copied profile shares no buttons with the original', () {
    final library = Library.fromJson(null);
    final copy = library.current.copy('c', 'Salinan');
    copy.deck.pages.first.buttons.clear();
    expect(library.current.deck.pages.first.buttons, isNotEmpty);
  });

  test('forms report what is missing', () {
    expect(missing('key', {}), isNotNull);
    expect(missing('key', {'keys': 'a'}), isNull);
    expect(missing('audio.set', {'target': 'master'}), isNotNull);
    expect(missing('audio.set', {'target': 'app', 'mute': 'toggle'}), isNotNull);
    expect(missing('audio.set', {'target': 'master', 'delta': -5}), isNull);
    expect(missing('macro.run', initialArgs('macro.run')), isNotNull);
    expect(missing('sound.queue', {'op': 'add'}), isNotNull);
    expect(describe({'action': 'delay', 'args': {'ms': 200}}), 'Jeda: 200');
  });
}
