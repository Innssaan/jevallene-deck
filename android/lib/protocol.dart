// Phone side of ../PROTOCOL.md. Everything parsed here comes from outside, so it throws on anything unexpected.
import 'dart:convert';

const protocolVersion = 1;

const messageTypes = {
  'pair', 'pair.ok', 'auth', 'auth.ok', 'command', 'ack', 'error', 'ping', 'pong',
};

Map<String, dynamic> _object(String raw) {
  final value = jsonDecode(raw);
  if (value is! Map<String, dynamic>) throw const FormatException('not a JSON object');
  if (value['v'] != protocolVersion) throw const FormatException('unsupported protocol version');
  return value;
}

String _text(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.isEmpty) throw FormatException('missing "$key"');
  return value;
}

/// Accepts "AA:BB:..." or plain hex and returns 64 lowercase hex characters.
String normalizeFingerprint(String input) {
  final hex = input.replaceAll(RegExp(r'[:\s]'), '').toLowerCase();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) throw const FormatException('bad fingerprint');
  return hex;
}

class PairingQr {
  final String host, fingerprint, token;
  final int port;

  PairingQr._(this.host, this.port, this.fingerprint, this.token);

  factory PairingQr.parse(String raw) {
    final map = _object(raw);
    final port = map['port'];
    if (port is! int || port < 1 || port > 65535) throw const FormatException('bad port');
    return PairingQr._(
        _text(map, 'host'), port, normalizeFingerprint(_text(map, 'fp')), _text(map, 'token'));
  }
}

class Message {
  final String id, type;
  final Map<String, dynamic> payload;

  Message(this.id, this.type, [this.payload = const {}]);

  factory Message.decode(String raw) {
    final map = _object(raw);
    final type = _text(map, 'type');
    if (!messageTypes.contains(type)) throw FormatException('unknown type "$type"');
    final payload = map['payload'];
    if (payload is! Map<String, dynamic>) throw const FormatException('missing "payload"');
    return Message(_text(map, 'id'), type, payload);
  }

  String encode() =>
      jsonEncode({'v': protocolVersion, 'id': id, 'type': type, 'payload': payload});
}
