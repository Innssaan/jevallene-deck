import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/actions.dart';
import 'package:jevallene_deck/deck.dart';
import 'package:jevallene_deck/live.dart';
import 'package:jevallene_deck/wheel.dart';

void main() {
  testWidgets('the wheel returns the choice that was tapped', (tester) async {
    int? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
            onPressed: () async => picked =
                await showWheel(context, 'Roda', [('satu', Icons.star), ('dua', Icons.star), ('tiga', Icons.star)]),
            child: const Text('buka')),
      ),
    ));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dua'));
    await tester.pumpAndSettle();
    expect(picked, 1);
  });

  test('a wheel needs two to eight choices and names apps and shortcuts', () {
    List<Map<String, dynamic>> steps(int n) =>
        [for (var i = 0; i < n; i++) {'action': 'key', 'args': {'keys': 'a'}}];
    expect([for (final n in [1, 2, 8, 9]) missing('wheel', {'steps': steps(n)}) == null], [false, true, true, false]);
    expect(wheelChoice({'action': 'launch', 'args': {'appId': '1'}}, {'1': 'Discord'}, {}).$1, 'Discord');
    expect(wheelChoice(steps(1).first, {}, {}).$1, 'a');
  });

  test('pinned keys survive saving, fill at most five places, and go back to a page', () {
    final page = DeckPage('home', 'Utama', [for (var i = 0; i < 6; i++) DeckButton('$i', 'key', {'keys': 'a'})]);
    final deck = Deck([page]);
    expect(deck.pin(page, DeckButton('f', 'folder', {'page': 'x'})), isFalse);
    for (final b in page.buttons.take(5).toList()) {
      expect(deck.pin(page, b), isTrue);
    }
    expect(deck.pin(page, page.buttons.single), isFalse);
    final saved = Deck.fromJson(deck.toJson());
    expect([for (final b in saved.pinned) b.label], ['0', '1', '2', '3', '4']);
    saved.unpin(saved.pages.first, saved.pinned.first);
    expect([saved.pinned.length, saved.pages.first.buttons.any((b) => b.label == '0')], [4, true]);
  });

  test('a launch key lights its dot only while its program is open', () {
    final key = DeckButton('x', 'launch', {'appId': '7'});
    expect(queriesFor([key]).keys, ['apps.running']);
    bool running(List<String> ids) => look(key, {'apps.running': {'ids': ids}}, null, DateTime(2026)).running;
    expect([running(['7']), running(['8'])], [true, false]);
  });
}