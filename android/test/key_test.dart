import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/deck_key.dart';

void main() {
  testWidgets('tap, double tap and hold on one key each do only their own thing', (tester) async {
    final done = <String>[];
    Future<bool?> note(String what) async {
      done.add(what);
      return null;
    }

    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox.square(
          dimension: 100,
          child: DeckKey(
            label: 'k',
            icon: 'star',
            color: 0xFF2A2D33,
            onPressed: () => note('tap'),
            onDouble: () => note('double'),
            onLong: () => note('long'),
          ),
        ),
      ),
    ));
    final key = find.byType(DeckKey);

    await tester.tap(key);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(key);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(key);
    await tester.pump(const Duration(seconds: 1));
    await tester.longPress(key);
    await tester.pump(const Duration(seconds: 1));

    expect(done, ['tap', 'double', 'long']);
  });
}
