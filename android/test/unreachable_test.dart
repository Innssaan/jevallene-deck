import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/client.dart';

void main() {
  test('an unreachable PC says which address failed and why', () async {
    final closed = await ServerSocket.bind('127.0.0.1', 0);
    final port = closed.port;
    await closed.close();
    final explains = throwsA(isA<DeckError>()
        .having((e) => e.code, 'code', 'unreachable')
        .having((e) => e.message, 'message', allOf(contains('127.0.0.1:$port'), contains('Sebab:'))));
    await expectLater(probeFingerprint('127.0.0.1', port), explains);
    await expectLater(pair('127.0.0.1', port, '0' * 64, 'x', 't'), explains);
  });
}
