import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'client.dart';
import 'discovery.dart';
import 'protocol.dart';
import 'theme.dart';

const _deviceName = 'HP Android';

class PairScreen extends StatefulWidget {
  const PairScreen({super.key, required this.onPaired});

  final Future<void> Function(Credentials) onPaired;

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '47800');
  final _pin = TextEditingController();
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is DeckError ? e.message : 'Gagal: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final raw = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const _Scanner()));
    if (raw == null || !mounted) return;
    await _run(() async {
      final PairingQr qr;
      try {
        qr = PairingQr.parse(raw);
      } on FormatException {
        throw DeckError('qr', 'Itu bukan QR Jevallene Deck.');
      }
      await widget.onPaired(await pair(qr.host, qr.port, qr.fingerprint, qr.token, _deviceName));
    });
  }

  Future<void> _search() => _run(() async {
        final found = await findPcs();
        if (!mounted) return;
        if (found.isEmpty) {
          throw DeckError('discovery', 'Tidak ada PC yang ditemukan. Isi alamatnya manual.');
        }
        final pc = await showDialog<FoundPc>(
          context: context,
          builder: (context) => SimpleDialog(title: const Text('PC di jaringan ini'), children: [
            for (final pc in found)
              SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, pc), child: Text('${pc.name} (${pc.host})')),
          ]),
        );
        if (pc == null) return;
        _host.text = pc.host;
        _port.text = '${pc.port}';
      });

  Future<void> _manual() => _run(() async {
        final host = _host.text.trim();
        final port = int.tryParse(_port.text.trim());
        if (host.isEmpty || port == null || port < 1 || port > 65535 || _pin.text.trim().length != 6) {
          throw DeckError('input', 'Isi alamat PC, port, dan PIN 6 digit.');
        }
        final fingerprint = await probeFingerprint(host, port);
        if (!mounted) return;
        final shown = [for (var i = 0; i < 64; i += 2) fingerprint.substring(i, i + 2)].join(':');
        final same = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Cocokkan sidik jari'),
            content: Text('Harus sama persis dengan yang tampil di PC:\n\n${shown.toUpperCase()}'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Beda')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sama')),
            ],
          ),
        );
        if (same != true) return;
        await widget.onPaired(await pair(host, port, fingerprint, _pin.text.trim(), _deviceName));
      });

  @override
  Widget build(BuildContext context) => GlassBackground(
        child: Scaffold(
          appBar: AppBar(title: const Text('Pasangkan dengan PC')),
          body: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Glass(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('Di PC, buka Jevallene Deck lalu tekan "Tampilkan QR".'),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _busy ? null : _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Pindai QR'),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              Glass(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('Atau masukkan manual:'),
                  TextButton.icon(
                      onPressed: _busy ? null : _search,
                      icon: const Icon(Icons.search_rounded),
                      label: const Text('Cari PC otomatis')),
                  const SizedBox(height: 4),
                  TextField(
                      controller: _host,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(labelText: 'Alamat IP PC')),
                  const SizedBox(height: 10),
                  TextField(
                      controller: _port,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Port')),
                  const SizedBox(height: 10),
                  TextField(
                      controller: _pin,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(labelText: 'PIN')),
                  OutlinedButton(onPressed: _busy ? null : _manual, child: const Text('Sambungkan')),
                ]),
              ),
              if (_busy) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ),
      );
}
class _Scanner extends StatefulWidget {
  const _Scanner();

  @override
  State<_Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<_Scanner> {
  var _done = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pindai QR di PC')),
        body: MobileScanner(
          onDetect: (capture) {
            final value = capture.barcodes.firstOrNull?.rawValue;
            if (_done || value == null) return;
            _done = true;
            Navigator.pop(context, value);
          },
        ),
      );
}
