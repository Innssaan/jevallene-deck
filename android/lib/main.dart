import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'client.dart';
import 'deck_screen.dart';
import 'discovery.dart';
import 'knob.dart';
import 'pair_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  loadVolumeStyle();
  runApp(const JevalleneApp());
}

// Backed by Android Keystore (PRD 9.2).
const _storage = FlutterSecureStorage();
const _key = 'pc';

class JevalleneApp extends StatefulWidget {
  const JevalleneApp({super.key});

  @override
  State<JevalleneApp> createState() => _JevalleneAppState();
}

class _JevalleneAppState extends State<JevalleneApp> {
  Credentials? _credentials;
  var _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    Credentials? stored;
    try {
      final raw = await _storage.read(key: _key);
      if (raw != null) stored = Credentials.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('stored pairing unreadable: $e'); // The user pairs again.
    }
    setState(() {
      _credentials = stored;
      _loaded = true;
    });
  }

  Future<void> _save(Credentials? value) async {
    if (value == null) {
      await _storage.delete(key: _key);
    } else {
      await _storage.write(key: _key, value: jsonEncode(value.toJson()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final credentials = _credentials;
    return MaterialApp(
      title: 'Jevallene Deck',
      theme: appTheme(),
      home: !_loaded
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : credentials == null
              ? PairScreen(onPaired: (value) async {
                  await _save(value);
                  setState(() => _credentials = value);
                })
              : DeckScreen(
                  key: ValueKey(credentials.deviceId),
                  client: DeckClient(credentials)
                    ..locate = ((fingerprint) async {
                      final pc = (await findPcs()).where((p) => p.fingerprint == fingerprint).firstOrNull;
                      return pc == null ? null : (pc.host, pc.port);
                    })
                    ..onMoved = _save,
                  onAddressChanged: _save,
                  onUnpair: () async {
                    await _save(null);
                    setState(() => _credentials = null);
                  },
                ),
    );
  }
}
