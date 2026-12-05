import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/knob.dart';

void main() {
  test('turning clockwise raises, counterclockwise lowers, also across the left side', () {
    const c = Offset.zero;
    expect(turned(c, const Offset(0, -10), const Offset(10, 0)), closeTo(1 / 3, 1e-9));
    expect(turned(c, const Offset(10, 0), const Offset(0, -10)), closeTo(-1 / 3, 1e-9));
    expect(turned(c, const Offset(-10, 1), const Offset(-10, -1)), greaterThan(0));
    expect(turned(c, const Offset(-10, 1), const Offset(-10, -1)), lessThan(0.1));
  });

  testWidgets('a turn sends one volume when the finger lifts, a tap mutes', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Knob(name: 'Volume', volume: 50, muted: false, change: sent.add)),
    ));
    final center = tester.getCenter(find.byType(Knob));
    final finger = await tester.startGesture(center + const Offset(0, -55));
    for (final point in const [Offset(23, -50), Offset(39, -39), Offset(50, -23), Offset(55, 0)]) {
      await finger.moveTo(center + point);
      await tester.pump();
    }
    expect(sent, isEmpty);
    await finger.up();
    await tester.pumpAndSettle();
    expect(sent.single['volume'], greaterThan(55));

    await tester.tapAt(center);
    expect(sent.last, {'mute': true});
  });
}
