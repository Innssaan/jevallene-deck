import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/deck.dart';

DeckButton button(String label, [int slot = -1]) =>
    DeckButton(label, 'key', {'keys': 'a'}, slot: slot);

void main() {
  test('an older deck gets the newer pages once, and a deleted one stays deleted', () {
    final deck = Deck.fromJson({
      'pages': [
        {'id': 'home', 'name': 'Utama', 'buttons': <dynamic>[]}
      ]
    });
    expect([for (final p in deck.pages) if (p.kind != 'grid') p.kind], pageKinds.keys.skip(1));
    expect([for (final p in deck.pages) p.name], containsAll(['Discord', 'Spotify', 'YouTube']));
    // A deck from the build that only had panel pages gets the app pages, not a second set of panels.
    final second = Deck.fromJson({'v': 2, 'pages': deck.toJson()['pages']!});
    expect(second.pages.where((p) => p.kind == 'mic').length, 1);
    deck.pages.removeWhere((p) => p.kind == 'obs');
    final again = Deck.fromJson(deck.toJson());
    expect(again.toJson(), deck.toJson());
    expect(again.pages.any((p) => p.kind == 'obs'), isFalse);
  });

  test('keys saved with a look-alike icon get the right one, a chosen icon stays', () {
    Map<String, dynamic> key(String label, String keys, String icon) =>
        {'label': label, 'action': 'key', 'args': {'keys': keys}, 'color': 0, 'icon': icon};
    final deck = Deck.fromJson({
      'v': 3,
      'pages': [
        {
          'id': 'a',
          'name': 'a',
          'buttons': [key('Acak', 'ctrl+s', 'refresh'), key('Ulangi', 'ctrl+y', 'redo'), key('Deafen', 'ctrl+shift+d', 'star')]
        }
      ]
    });
    expect([for (final b in deck.pages.first.buttons) b.icon], ['shuffle', 'redo', 'star']);
  });

  test('the starter keys leave the home page once, other keys stay and close up', () {
    Map<String, dynamic> key(String label, String keys, int slot) =>
        {'label': label, 'action': 'key', 'args': {'keys': keys}, 'color': 0, 'slot': slot};
    final deck = Deck.fromJson({
      'v': 4,
      'pages': [
        {
          'id': 'home',
          'name': 'Utama',
          'buttons': [
            key('Salin', 'ctrl+c', 0), key('Urungkan', 'ctrl+z', 1), key('Simpan', 'ctrl+shift+s', 2),
            key('Berikutnya', 'nexttrack', 3), key('Vol +', 'volumeup', 4)
          ]
        }
      ]
    });
    final home = deck.pages.first.buttons;
    expect({for (final b in home) b.label: b.slot}, {'Urungkan': 1, 'Vol +': 0, 'Simpan': 2, 'Volume': 3});
    expect([for (final b in Deck.initial().pages.first.buttons) b.label], ['Vol -', 'Vol +', 'Bisu', 'Urungkan', 'Desktop', 'Volume']);
  });

  test('an earlier Discord page gets the new keys, and the old chat page is gone', () {
    final deck = Deck.fromJson({
      'v': 5, // the old key presses become direct Discord actions
      'pages': [
        {
          'id': 'app-discord',
          'name': 'Discord',
          'buttons': [
            {'label': 'Bisu mic', 'action': 'key', 'args': {'keys': 'ctrl+shift+m'}, 'color': 0, 'slot': 0},
            {'label': 'Tolak telepon', 'action': 'key', 'args': {'keys': 'esc'}, 'color': 0, 'slot': 1}
          ]
        },
        {'id': 'app-discord-chat', 'name': 'Discord chat', 'buttons': []}
      ]
    });
    expect([for (final p in deck.pages) p.name], ['Discord']);
    expect(deck.pages.first.buttons.where((b) => b.label == 'Bisu mic').length, 1);
    expect(deck.pages.first.buttons.firstWhere((b) => b.label == 'Bisu mic').action, 'discord.mute');
    expect(deck.pages.first.buttons.map((b) => b.slot).toSet().length, deck.pages.first.buttons.length);
    expect(deck.pages.first.buttons.where((b) => b.action == 'discord.leave').length, 1);
    expect(deck.pages.first.buttons.length, 15);
    expect(Deck.fromJson(deck.toJson()).toJson(), deck.toJson());
  });

  test('a layout saved before slots existed keeps every button, in order', () {
    final deck = Deck.fromJson({
      'pages': [
        {
          'id': 'home',
          'name': 'Utama',
          'buttons': [
            for (final l in ['a', 'b'])
              {'label': l, 'action': 'key', 'args': {'keys': l}, 'color': 0}
          ]
        }
      ]
    });
    expect([for (final b in deck.pages.first.buttons) b.slot], [0, 1, 2]); // 2 is the volume knob added since
    expect(deck.layout, '5x3');
  });

  test('clashing slots are separated and moving swaps', () {
    final a = button('a', 2), b = button('b', 2);
    final page = DeckPage('p', 'p', [a, b]);
    expect((a.slot, b.slot), (2, 0));
    page.move(a, 0);
    expect((a.slot, b.slot), (0, 2));
    page.move(a, 7);
    expect(page.at(0), isNull);
    expect(page.firstFree(), 0);
  });

  test('slot 0 of a folder stays free for the back key', () {
    final a = button('a', 0);
    final folder = DeckPage('f', 'f', [a], parent: 'home');
    expect(a.slot, 1);
    folder.move(a, 0);
    expect(a.slot, 1);
    expect(folder.firstFree(), 2);
  });

  test('removing the last folder button removes nested folders, a duplicate keeps them', () {
    DeckButton open(String id) => DeckButton(id, 'folder', {'page': id});
    final first = open('f1'), second = open('f1');
    final deck = Deck([
      DeckPage('home', 'Utama', [first, second]),
      DeckPage('f1', 'f1', [open('f2')], parent: 'home'),
      DeckPage('f2', 'f2', [button('x')], parent: 'f1'),
    ]);
    final home = deck.pages.first;
    deck.remove(home, first);
    expect(deck.pages.length, 3);
    deck.remove(home, second);
    expect([for (final p in deck.pages) p.id], ['home']);
    expect(Deck.fromJson(deck.toJson()).toJson(), deck.toJson());
  });
}
