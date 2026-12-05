import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/tilt.dart';

void main() {
  testWidgets('it leans while touched, settles back, and still lets the tap through', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox.square(
          dimension: 100,
          child: Tilt(child: GestureDetector(onTap: () => taps++, child: const ColoredBox(color: Colors.blue))),
        ),
      ),
    ));
    double light() => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    final finger = await tester.startGesture(tester.getCenter(find.byType(Tilt)) + const Offset(30, 20));
    await tester.pumpAndSettle();
    expect(light(), 1);
    await finger.up();
    await tester.pumpAndSettle();
    expect(light(), 0);
    expect(taps, 1);
  });
}
