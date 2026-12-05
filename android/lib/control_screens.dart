// Live control panels: audio mixer, soundboard, OBS and the trackpad.
import 'dart:async';

import 'package:flutter/material.dart';

import 'client.dart';
import 'theme.dart';

/// A screen that shows the PC's answer to [query] and refreshes it while open.
class _Live extends StatefulWidget {
  const _Live({required this.client, required this.title, required this.queries, required this.build, this.actions});

  final DeckClient client;
  final String title;
  final List<String> queries;
  final List<Widget> Function(
      Map<String, dynamic> data, Future<void> Function(String, [Map<String, dynamic>]) send) build;
  final List<Widget> Function(Future<void> Function(String, [Map<String, dynamic>]) send)? actions;

  @override
  State<_Live> createState() => _LiveState();
}

class _LiveState extends State<_Live> {
  Map<String, dynamic>? _data;
  String? _problem;
  Timer? _timer;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final data = <String, dynamic>{};
      for (final query in widget.queries) {
        data.addAll(await widget.client.command(query));
      }
      if (mounted) {
        setState(() {
          _data = data;
          _problem = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _send(String action, [Map<String, dynamic> args = const {}]) async {
    try {
      await widget.client.command(action, args);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title), actions: widget.actions?.call(_send)),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        if (_problem != null) Text(_problem!, style: const TextStyle(color: Colors.amberAccent)),
        if (data != null)
          ...widget.build(data, _send)
        else if (_problem == null)
          const Center(child: CircularProgressIndicator()),
      ]),
    );
  }
}

/// A volume slider that only sends when the finger lifts, to stay under the rate limit.
class _Volume extends StatefulWidget {
  const _Volume({super.key, required this.name,required this.volume, required this.muted, required this.change});

  final String name;
  final num volume;
  final bool muted;
  final void Function(Map<String, dynamic>) change;

  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final value = _dragging ?? widget.volume.toDouble();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Glass(
        blur: false,
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 2),
        child: Row(children: [
      IconButton(
        tooltip: '${widget.muted ? 'Bunyikan' : 'Bisukan'} ${widget.name}',
        icon: Icon(widget.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded),
        onPressed: () => widget.change({'mute': !widget.muted}),
      ),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${widget.name} · ${value.round()}%', overflow: TextOverflow.ellipsis),
          Slider(
            label: widget.name,
            value: value.clamp(0, 100),
            max: 100,
            onChanged: (v) => setState(() => _dragging = v),
            onChangeEnd: (v) {
              widget.change({'volume': v.round()});
              setState(() => _dragging = null);
            },
          ),
        ]),
      ),
    ]),
      ),
    );
  }
}

Widget audioScreen(DeckClient client) => _Live(
      client: client,
      title: 'Audio',
      queries: const ['audio.get'],
      build: (data, send) {
        Widget volume(String name, Map<String, dynamic> state, Map<String, dynamic> target) => _Volume(
              key: ValueKey(target.toString()),
              name: name,
              volume: state['volume'] as num,
              muted: state['muted'] == true,
              change: (change) => send('audio.set', {...target, ...change}),
            );
        Widget devices(String title, List<dynamic> list) {
          final current = list.where((d) => d['default'] == true).firstOrNull;
          return DropdownButtonFormField<String>(
            key: ValueKey('$title${current?['id']}'),
            initialValue: current?['id'] as String?,
            isExpanded: true,
            decoration: InputDecoration(labelText: title),
            items: [
              for (final d in list)
                DropdownMenuItem(value: d['id'] as String, child: Text('${d['name']}', overflow: TextOverflow.ellipsis))
            ],
            onChanged: (id) => send('audio.device', {'id': id}),
          );
        }

        return [
          if (data['master'] != null)
            volume('Volume utama', data['master'] as Map<String, dynamic>, {'target': 'master'}),
          if (data['mic'] != null) volume('Mikrofon', data['mic'] as Map<String, dynamic>, {'target': 'mic'}),
          devices('Keluaran', data['outputs'] as List),
          devices('Masukan', data['inputs'] as List),
          const SizedBox(height: 16),
          const Text('Per aplikasi'),
          for (final app in data['apps'] as List)
            volume('${app['app']}', app as Map<String, dynamic>, {'target': 'app', 'app': app['app']}),
        ];
      },
    );

Widget soundScreen(DeckClient client) => _Live(
      client: client,
      title: 'Soundboard',
      queries: const ['sound.list', 'sound.status'],
      actions: (send) => [
        IconButton(
            tooltip: 'Jeda/lanjut semua',
            icon: const Icon(Icons.pause_rounded),
            onPressed: () => send('sound.pause')),
        IconButton(
            tooltip: 'Antrean berikutnya',
            icon: const Icon(Icons.skip_next_rounded),
            onPressed: () => send('sound.queue', {'op': 'next'})),
        IconButton(
            tooltip: 'Hentikan semua', icon: const Icon(Icons.stop_rounded), onPressed: () => send('sound.stop')),
      ],
      build: (data, send) {
        final sounds = data['sounds'] as List;
        String name(Object? id) => '${sounds.where((s) => s['id'] == id).firstOrNull?['name'] ?? id}';
        final playing = {for (final p in data['playing'] as List) p['id']: p};
        final queue = data['queue'] as List;
        return [
          if (sounds.isEmpty) const Text('Belum ada suara. Tambahkan di aplikasi PC, bagian Soundboard.'),
          for (final s in sounds)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Glass(blur: false, child: ListTile(
              leading: Icon(playing.containsKey(s['id']) ? Icons.graphic_eq_rounded : Icons.music_note_rounded),
              title: Text('${s['name']}'),
              subtitle: playing[s['id']]?['paused'] == true ? const Text('dijeda') : null,
              onTap: () => send('sound.play', {'id': s['id'], 'mode': 'toggle'}),
              trailing: Wrap(children: [
                IconButton(
                    tooltip: 'Ulang terus',
                    icon: const Icon(Icons.repeat_rounded),
                    onPressed: () => send('sound.play', {'id': s['id'], 'mode': 'loop'})),
                IconButton(
                    tooltip: 'Tambah ke antrean',
                    icon: const Icon(Icons.playlist_add_rounded),
                    onPressed: () => send('sound.queue', {'op': 'add', 'id': s['id']})),
              ]),
            )),
            ),
          if (queue.isNotEmpty) ...[
            const Divider(),
            Row(children: [
              const Expanded(child: Text('Antrean')),
              TextButton(onPressed: () => send('sound.queue', {'op': 'clear'}), child: const Text('Kosongkan')),
            ]),
            for (final (i, id) in queue.indexed)
              ListTile(
                dense: true,
                title: Text(name(id)),
                trailing: IconButton(
                    tooltip: 'Keluarkan dari antrean',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => send('sound.queue', {'op': 'remove', 'index': i})),
              ),
          ],
        ];
      },
    );

Widget obsScreen(DeckClient client) => _Live(
      client: client,
      title: 'OBS Studio',
      queries: const ['obs.status'],
      build: (data, send) => [
        SwitchListTile(
            title: const Text('Streaming'),
            value: data['streaming'] == true,
            onChanged: (v) => send('obs.stream', {'op': v ? 'start' : 'stop'})),
        SwitchListTile(
            title: const Text('Rekaman'),
            value: data['recording'] == true,
            onChanged: (v) => send('obs.record', {'op': v ? 'start' : 'stop'})),
        const Text('Scene'),
        Wrap(spacing: 8, children: [
          for (final scene in data['scenes'] as List)
            ChoiceChip(
                label: Text('$scene'),
                selected: scene == data['scene'],
                onSelected: (_) => send('obs.scene', {'name': scene})),
        ]),
        const SizedBox(height: 8),
        const Text('Source di scene aktif'),
        for (final s in data['sources'] as List)
          SwitchListTile(
              title: Text('${s['name']}'),
              value: s['visible'] == true,
              onChanged: (v) => send('obs.source', {'source': s['name'], 'visible': v})),
        const Text('Audio'),
        for (final i in data['inputs'] as List)
          SwitchListTile(
              title: Text('${i['name']}'),
              subtitle: Text(i['muted'] == true ? 'dibisukan' : 'aktif'),
              value: i['muted'] != true,
              onChanged: (v) => send('obs.mute', {'input': i['name'], 'mute': !v})),
      ],
    );

/// Drag to move the pointer, tap to click. Movement is batched to a few messages a second.
class Trackpad extends StatefulWidget {
  const Trackpad({super.key, required this.client});

  final DeckClient client;

  @override
  State<Trackpad> createState() => _TrackpadState();
}

class _TrackpadState extends State<Trackpad> {
  var _pending = Offset.zero;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 70), (_) {
      final dx = _pending.dx.round().clamp(-2000, 2000), dy = _pending.dy.round().clamp(-2000, 2000);
      if (dx == 0 && dy == 0) return;
      _pending = Offset.zero;
      _send('mouse.move', {'dx': dx, 'dy': dy});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _send(String action, Map<String, dynamic> args) =>
      widget.client.command(action, args).then((_) {}, onError: (_) {});

  @override
  Widget build(BuildContext context) {
    Widget button(String label, String action, Map<String, dynamic> args) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: FilledButton.tonal(onPressed: () => _send(action, args), child: Text(label)),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Trackpad')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: GestureDetector(
              onPanUpdate: (d) => _pending += d.delta * 1.6,
              onTap: () => _send('mouse.click', {'button': 'left'}),
              child: Container(
                margin: const EdgeInsets.all(8),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: frost(0.05),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: frost(0.12))),
                child: const Text('Geser untuk menggerakkan, ketuk untuk klik'),
              ),
            ),
          ),
          Row(children: [
            button('Klik kiri', 'mouse.click', {'button': 'left'}),
            button('Klik kanan', 'mouse.click', {'button': 'right'}),
          ]),
          Row(children: [
            button('Gulir naik', 'mouse.scroll', {'steps': 3}),
            button('Gulir turun', 'mouse.scroll', {'steps': -3}),
          ]),
        ]),
      ),
    );
  }
}
