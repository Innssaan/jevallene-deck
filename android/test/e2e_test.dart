// Phone code against the real Windows agent (headless, no keystrokes are sent).
// First: cargo build --example headless   (in ../windows)
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jevallene_deck/client.dart';
import 'package:jevallene_deck/deck.dart';
import 'package:jevallene_deck/library.dart';
import 'package:jevallene_deck/protocol.dart';

const _exe = '../windows/target/debug/examples/headless.exe';

Future<void> until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue);
}

void main() {
  test('pair, run commands, save deck, refuse a wrong certificate', () async {
    final server = await Process.start(_exe, const []);
    final lines = <String>[];
    server.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(lines.add);
    addTearDown(server.kill);
    await until(() => lines.isNotEmpty);
    final qr = PairingQr.parse(lines.first);

    expect(await probeFingerprint(qr.host, qr.port), qr.fingerprint);
    await expectLater(pair(qr.host, qr.port, '0' * 64, qr.token, 't'),
        throwsA(isA<DeckError>().having((e) => e.code, 'code', 'certificate')));

    final credentials = await pair(qr.host, qr.port, qr.fingerprint, qr.token, 't');
    await expectLater(
        pair(qr.host, qr.port, qr.fingerprint, qr.token, 't'), throwsA(isA<DeckError>()));

    final client = DeckClient(credentials);
    addTearDown(client.dispose);
    await client.connect();
    expect(client.state, LinkState.online);

    await client.command('key', {'keys': 'ctrl+c'});
    await until(() => lines.any((l) => l.startsWith('RUN key')));

    final apps = (await client.command('apps.list'))['apps'] as List;
    expect(apps.single, isNot(contains('path')));
    await client.command('launch', {'appId': apps.single['id']});
    await expectLater(client.command('launch', {'appId': 'cmd.exe'}), throwsA(isA<DeckError>()));

    expect((await client.command('deck.get'))['deck'], isNull);
    await client.command('deck.set', {'deck': Deck.initial().toJson()});
    final saved = (await client.command('deck.get'))['deck'] as Map<String, dynamic>;
    expect(Deck.fromJson(saved).toJson(), Deck.initial().toJson());

    // Profiles travel through the same store.
    final library = Library.fromJson(saved)..auto = true;
    await client.command('deck.set', {'deck': library.toJson()});
    final stored = (await client.command('deck.get'))['deck'] as Map<String, dynamic>;
    expect(Library.fromJson(stored).toJson(), library.toJson());

    // Holding, a macro with control words, and the status poll.
    await client.command('key.hold', {'keys': 'w', 'down': true});
    await client.command('key.hold', {'keys': 'w', 'down': false});
    await client.command('macro.run', {
      'steps': [
        {
          'action': 'repeat',
          'args': {
            'times': 2,
            'steps': [
              {'action': 'media.control', 'args': {'op': 'next'}}
            ]
          }
        }
      ]
    });
    await until(() => lines.where((l) => l.startsWith('RUN media.control')).length == 2);
    expect(await client.command('status'), containsPair('macros', 0));
    expect(((await client.command('sound.list'))['sounds'] as List).single, isNot(contains('path')));
    await expectLater(client.command('sound.play', {'id': 'x', 'path': r'C:\evil'}), throwsA(isA<DeckError>()));

    expect(await client.command('system.status'), containsPair('cpu', 23));
    await client.command('text.type', {'text': 'halo'});
    // Power is refused until the PC owner allows it.
    await expectLater(client.command('system.power', {'op': 'lock'}), throwsA(isA<DeckError>()));

    final stranger = DeckClient(Credentials(
        qr.host, qr.port, qr.fingerprint, credentials.deviceId, 'wrong'));
    addTearDown(stranger.dispose);
    await stranger.connect();
    expect(stranger.state, LinkState.rejected);

    server.kill();
    await until(() => client.state != LinkState.online);
    await expectLater(client.command('key', {'keys': 'a'}), throwsA(isA<DeckError>()));
  });
}
