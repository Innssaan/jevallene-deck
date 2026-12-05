// Pinned TLS WebSocket link to the PC. Pure dart:io so it can be tested against the real agent.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'protocol.dart';

const _timeout = Duration(seconds: 8);

class Credentials {
  final String host, fingerprint, deviceId, credential;
  final int port;
  const Credentials(this.host, this.port, this.fingerprint, this.deviceId, this.credential);

  Credentials withAddress(String host, int port) =>
      Credentials(host, port, fingerprint, deviceId, credential);

  Map<String, dynamic> toJson() => {
        'host': host, 'port': port, 'fp': fingerprint, 'deviceId': deviceId, 'credential': credential,
      };

  factory Credentials.fromJson(Map<String, dynamic> j) => Credentials(
      j['host'] as String, j['port'] as int, j['fp'] as String,
      j['deviceId'] as String, j['credential'] as String);
}

class DeckError implements Exception {
  final String code, message;
  DeckError(this.code, this.message);
  @override
  String toString() => message;
}

String _uri(String host, int port) => Uri(scheme: 'wss', host: host, port: port).toString();

/// Keeps the real cause visible: "refused", "no route" and "timeout" need different fixes.
DeckError _unreachable(String host, int port, Object cause) {
  final why = switch (cause) {
    TimeoutException() => 'tidak ada jawaban (waktu habis)',
    SocketException(:final osError, :final message) => osError?.message ?? message,
    _ => '$cause',
  };
  return DeckError('unreachable',
      'Tidak bisa menyambung ke $host:$port. Sebab: $why. Pastikan HP di Wi-Fi yang sama dengan PC, bukan data seluler, dan VPN mati.');
}

/// No certificate authority is trusted, so every server certificate goes through [accept].
HttpClient _http(bool Function(String fingerprint) accept) =>
    HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = _timeout
      ..badCertificateCallback = (cert, host, port) => accept(sha256.convert(cert.der).toString());

Future<WebSocket> _open(String host, int port, String fingerprint) async {
  final client = _http((seen) => seen == fingerprint);
  try {
    return await WebSocket.connect(_uri(host, port), customClient: client).timeout(_timeout);
  } on HandshakeException {
    throw DeckError('certificate', 'Sertifikat PC tidak cocok. Pasangkan ulang bila PC memang diganti.');
  } catch (e) {
    throw _unreachable(host, port, e);
  }
}

/// Reads the certificate fingerprint without trusting it, for the PIN flow where the user compares it by eye.
Future<String> probeFingerprint(String host, int port) async {
  String? seen;
  final client = _http((fp) {
    seen = fp;
    return false;
  });
  try {
    await client.getUrl(Uri(scheme: 'https', host: host, port: port)).timeout(_timeout);
  } on HandshakeException {
    // Expected: the certificate was refused after we read it.
  } catch (e) {
    throw _unreachable(host, port, e);
  } finally {
    client.close(force: true);
  }
  return seen ?? (throw DeckError('no_certificate', 'PC tidak merespons.'));
}

Future<Credentials> pair(
    String host, int port, String fingerprint, String secret, String deviceName) async {
  final socket = await _open(host, port, fingerprint);
  try {
    socket.add(Message('pair', 'pair', {'secret': secret, 'device': deviceName}).encode());
    final reply = Message.decode(await socket.first.timeout(_timeout) as String);
    if (reply.type != 'pair.ok') {
      throw DeckError(
          '${reply.payload['code']}',
          reply.payload['code'] == 'locked'
              ? 'Terlalu banyak percobaan. Tunggu 10 menit.'
              : 'Kode salah atau kedaluwarsa. Buat QR/PIN baru di PC.');
    }
    return Credentials(host, port, fingerprint, reply.payload['deviceId'] as String,
        reply.payload['credential'] as String);
  } finally {
    unawaited(socket.close());
  }
}

enum LinkState { connecting, online, offline, rejected }

/// Keeps one authenticated connection and reconnects with backoff. Commands are never resent.
class DeckClient {
  DeckClient(this.credentials);

  Credentials credentials;
  LinkState state = LinkState.connecting;
  String? problem;
  void Function()? onChange;

  /// Looks the PC up by its certificate fingerprint after it stops answering.
  Future<(String, int)?> Function(String fingerprint)? locate;
  void Function(Credentials)? onMoved;

  final _pending = <String, Completer<Map<String, dynamic>>>{};
  final _prefix = Random.secure().nextInt(1 << 32).toRadixString(16);
  var _next = 0;
  var _delay = 1;
  var _generation = 0;
  WebSocket? _socket;
  Timer? _retry;
  Timer? _ping;

  void _set(LinkState value, [String? why]) {
    state = value;
    problem = why;
    onChange?.call();
  }

  Future<void> connect() async {
    final generation = ++_generation;
    _drop();
    _set(LinkState.connecting, problem);
    try {
      final socket = await _open(credentials.host, credentials.port, credentials.fingerprint);
      if (generation != _generation) return unawaited(socket.close());
      socket.pingInterval = const Duration(seconds: 10);
      _socket = socket;
      socket.listen(_receive,
          onDone: () => _lost(generation), onError: (_) => _lost(generation));
      await _request('auth',
          {'deviceId': credentials.deviceId, 'credential': credentials.credential});
      if (generation != _generation) return;
      _delay = 1;
      // Application ping lets the PC cut off a device that was revoked while idle.
      _ping = Timer.periodic(const Duration(seconds: 10),
          (_) => _request('ping', const {}).then((_) {}, onError: (_) {}));
      _set(LinkState.online);
    } on DeckError catch (e) {
      if (generation != _generation) return;
      if (e.code == 'unauthorized' || e.code == 'certificate') {
        _generation++;
        _drop();
        _set(LinkState.rejected, e.message);
      } else {
        _lost(generation, e.message);
      }
    } catch (_) {
      _lost(generation, 'PC tidak bisa dijangkau.');
    }
  }

  void _lost(int generation, [String? why]) {
    if (generation != _generation || state == LinkState.rejected) return;
    _generation++;
    _drop();
    _set(LinkState.offline, why ?? 'Koneksi terputus.');
    final searching = _delay >= 4;
    _retry = Timer(Duration(seconds: _delay), () => searching ? _relocate() : connect());
    _delay = min(_delay * 2, 10);
  }

  Future<void> _relocate() async {
    final generation = _generation;
    try {
      final found = await locate?.call(credentials.fingerprint);
      if (generation != _generation) return;
      if (found != null && found != (credentials.host, credentials.port)) {
        // The pinned certificate is unchanged, so a wrong answer here cannot be trusted by mistake.
        credentials = credentials.withAddress(found.$1, found.$2);
        onMoved?.call(credentials);
      }
    } catch (_) {
      // Discovery is a convenience; the stored address is still tried.
    }
    if (generation == _generation) await connect();
  }

  void _drop() {
    _retry?.cancel();
    _ping?.cancel();
    unawaited(_socket?.close() ?? Future.value());
    _socket = null;
    final waiting = _pending.values.toList();
    _pending.clear();
    for (final c in waiting) {
      c.completeError(DeckError('offline', 'Koneksi terputus.'));
    }
  }

  void _receive(dynamic data) {
    final Message message;
    try {
      message = Message.decode(data as String);
    } catch (_) {
      return;
    }
    final waiting = _pending.remove(message.id);
    if (message.type == 'error') {
      final error = DeckError('${message.payload['code']}', '${message.payload['message']}');
      waiting?.completeError(error);
      if (error.code == 'unauthorized' && state == LinkState.online) {
        _generation++;
        _drop();
        _set(LinkState.rejected, 'Akses perangkat ini dicabut di PC.');
      }
    } else {
      waiting?.complete(message.payload);
    }
  }

  Future<Map<String, dynamic>> _request(String type, Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null) return Future.error(DeckError('offline', 'Belum tersambung ke PC.'));
    final id = '$_prefix-${_next++}';
    final completer = _pending[id] = Completer<Map<String, dynamic>>();
    socket.add(Message(id, type, payload).encode());
    return completer.future.timeout(_timeout, onTimeout: () {
      _pending.remove(id);
      throw DeckError('timeout', 'PC tidak menjawab.');
    });
  }

  Future<Map<String, dynamic>> command(String action, [Map<String, dynamic> args = const {}]) {
    if (state != LinkState.online) {
      return Future.error(DeckError('offline', 'Belum tersambung ke PC.'));
    }
    return _request('command', {'action': action, 'args': args});
  }

  void dispose() {
    onChange = null;
    _generation++;
    _drop();
  }
}
