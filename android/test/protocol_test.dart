import 'package:flutter_test/flutter_test.dart' show test;
import 'package:jevallene_deck/protocol.dart';

void check(bool ok, String name) {
  if (!ok) throw StateError('FAILED: $name');
}

void rejects(void Function() action, String name) {
  try {
    action();
  } on FormatException {
    return;
  }
  throw StateError('FAILED (accepted): $name');
}

void main() => test('protocol parsing', () {
  final fp = 'AB' * 32;
  String qr({Object v = 1, Object port = 47800, String? print, String token = 't'}) =>
      '{"v":$v,"host":"192.168.1.10","port":$port,"fp":"${print ?? fp}","token":"$token"}';

  final parsed = PairingQr.parse(qr());
  check(parsed.fingerprint == 'ab' * 32 && parsed.port == 47800, 'valid QR');
  check(normalizeFingerprint(List.filled(32, 'AB').join(':')) == 'ab' * 32, 'colon fingerprint');
  rejects(() => PairingQr.parse(qr(v: 2)), 'wrong version');
  rejects(() => PairingQr.parse(qr(port: 0)), 'port 0');
  rejects(() => PairingQr.parse(qr(port: '"80"')), 'port as text');
  rejects(() => PairingQr.parse(qr(print: 'abcd')), 'short fingerprint');
  rejects(() => PairingQr.parse(qr(token: '')), 'empty token');
  rejects(() => PairingQr.parse('not json'), 'garbage');
  rejects(() => PairingQr.parse('[]'), 'array');

  final sent = Message('1', 'command', {'action': 'key', 'args': {'keys': 'ctrl+c'}});
  final back = Message.decode(sent.encode());
  check(back.id == '1' && back.type == 'command' && back.payload['action'] == 'key', 'round trip');
  rejects(() => Message.decode('{"v":1,"id":"1","type":"shell","payload":{}}'), 'unknown type');
  rejects(() => Message.decode('{"v":1,"type":"ping","payload":{}}'), 'missing id');
  rejects(() => Message.decode('{"v":1,"id":"1","type":"ping"}'), 'missing payload');

});
