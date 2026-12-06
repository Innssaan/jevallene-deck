import 'dart:math';
import 'pulse.dart';
// The control pages (microphone, audio, media, soundboard, OBS) and the trackpad.
import 'dart:async';

import 'package:flutter/material.dart';

import 'client.dart';
import 'knob.dart';
import 'theme.dart';
import 'tilt.dart';

/// The body of a page that is not a button grid. Each kind has its own layout.
Widget panel(String kind, DeckClient client) => switch (kind) {
      'mic' => _micPanel(client),
      'audio' => _audioPanel(client),
      'media' => _mediaPanel(client),
      'sound' => _soundPanel(client),
      'obs' => _obsPanel(client),
      _ => Trackpad(client: client, embedded: true),
    };

typedef _Send = Future<void> Function(String, [Map<String, dynamic>]);

/// Shows the PC's answers to [queries] and refreshes them while on screen.
class _Live extends StatefulWidget {
  const _Live({required this.client, required this.queries, required this.build});

  final DeckClient client;
  final List<String> queries;
  final List<Widget> Function(Map<String, dynamic> data, _Send send) build;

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
    final life = WidgetsBinding.instance.lifecycleState;
    if (_busy || (life != null && life != AppLifecycleState.resumed)) return;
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
    return ListView(padding: const EdgeInsets.all(14), children: [
      if (_problem != null)
        Text(_problem!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.amberAccent)),
      if (data != null)
        ...widget.build(data, _send)
      else if (_problem == null)
        const Center(child: CircularProgressIndicator()),
    ]);
  }
}

/// The large round control in the middle of the microphone and media pages.
Widget _round(String label, IconData icon, double size, VoidCallback onTap, {Color? glow}) => Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tilt(
        corner: 0.5,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: glow?.withValues(alpha: 0.22) ?? frost(0.07),
          border: Border.all(color: glow ?? frost(0.14), width: glow == null ? 1 : 2),
          boxShadow: [BoxShadow(color: glow?.withValues(alpha: 0.35) ?? Colors.transparent, blurRadius: glow == null ? 0 : 28)],
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
              child: Icon(icon, key: ValueKey(icon), size: size * 0.4),
            ),
          ),
        ),
        ),
      ),
    );
/// Panels are built outside a widget of their own, so the shape of the screen comes from the window.
bool _flat() {
  final size = WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;
  return size.width > size.height;
}

/// Stacked when upright, side by side in landscape so the controls stay on screen.
Widget _twoUp(Widget first, List<Widget> second) => Builder(builder: (context) {
      final rest = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: second);
      return MediaQuery.orientationOf(context) == Orientation.landscape
          ? Row(children: [Expanded(child: first), const SizedBox(width: 16), Expanded(child: rest)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, const SizedBox(height: 24), rest]);
    });

Widget _volume(String name, Map<String, dynamic> state, Map<String, dynamic> target, _Send send) => _Volume(
      key: ValueKey(target.toString()),
      name: name,
      volume: state['volume'] as num,
      muted: state['muted'] == true,
      change: (change) => send('audio.set', {...target, ...change}),
    );

Widget _mainVolume(String name, Map<String, dynamic> state, Map<String, dynamic> target, _Send send) => MainVolume(
      key: ValueKey('main$target'),
      name: name,
      volume: state['volume'] as num,
      muted: state['muted'] == true,
      change: (change) => send('audio.set', {...target, ...change}),
    );

Widget _devices(String title, List<dynamic> list, _Send send) {
  final current = list.where((d) => d['default'] == true).firstOrNull;
  return Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 10),
    child: DropdownButtonFormField<String>(
      key: ValueKey('$title${current?['id']}'),
      initialValue: current?['id'] as String?,
      isExpanded: true,
      decoration: InputDecoration(labelText: title),
      items: [
        for (final d in list)
          DropdownMenuItem(value: d['id'] as String, child: Text('${d['name']}', overflow: TextOverflow.ellipsis))
      ],
      onChanged: (id) => send('audio.device', {'id': id}),
    ),
  );
}

Widget _micPanel(DeckClient client) => _Live(
      client: client,
      queries: const ['audio.get'],
      build: (data, send) {
        final mic = data['mic'] as Map<String, dynamic>?;
        if (mic == null) return const [Center(child: Text('PC tidak punya mikrofon.'))];
        final muted = mic['muted'] == true;
        return [
          _twoUp(
            Column(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(height: 10),
              _round(
                muted ? 'Bunyikan mikrofon' : 'Bisukan mikrofon',
                muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                _flat() ? 130 : 170,
                () => send('audio.set', {'target': 'mic', 'mute': !muted}),
                glow: muted ? Colors.redAccent : lit,
              ),
              const SizedBox(height: 12),
              Text(muted ? 'Dibisukan' : 'Aktif', style: const TextStyle(fontSize: 18)),
            ]),
            [
              _mainVolume('Mic', mic, {'target': 'mic'}, send),
              _devices('Masukan', data['inputs'] as List, send),
            ],
          ),
        ];
      },
    );

Widget _audioPanel(DeckClient client) => _Live(
      client: client,
      queries: const ['audio.get'],
      build: (data, send) => [
        if (data['master'] != null)
          _mainVolume('Volume utama', data['master'] as Map<String, dynamic>, {'target': 'master'}, send),
        _devices('Keluaran', data['outputs'] as List, send),
        const Text('Per aplikasi'),
        const SizedBox(height: 8),
        for (final app in data['apps'] as List)
          _volume('${app['app']}', app as Map<String, dynamic>, {'target': 'app', 'app': app['app']}, send),
      ],
    );

Widget _mediaPanel(DeckClient client) => _Live(
      client: client,
      queries: const ['media.status', 'audio.get'],
      build: (data, send) {
        final title = '${data['title'] ?? ''}';
        final artist = '${data['artist'] ?? ''}';
        Widget control(String label, IconData icon, double size, String op) =>
            _round(label, icon, size, () => send('media.control', {'op': op}));
        final flat = _flat();
        final card = Glass(
          blur: false,
          radius: 24,
          padding: EdgeInsets.symmetric(horizontal: 18, vertical: flat ? 10 : 22),
          child: Column(children: [
            if (!flat) ...[Icon(Icons.album_rounded, size: 56, color: frost(0.5)), const SizedBox(height: 12)],
            Text(title.isEmpty ? 'Tidak ada yang diputar' : title,
                textAlign: TextAlign.center,
                maxLines: flat ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            if (artist.isNotEmpty) Text(artist, style: TextStyle(color: frost(0.6))),
          ]),
        );
        final transport = Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          control('Sebelumnya', Icons.skip_previous_rounded, 68, 'prev'),
          control('Putar atau jeda', data['playing'] == true ? Icons.pause_rounded : Icons.play_arrow_rounded,
              flat ? 80 : 96, 'toggle'),
          control('Berikutnya', Icons.skip_next_rounded, 68, 'next'),
        ]);
        final volume = data['master'] == null
            ? const SizedBox.shrink()
            : _mainVolume('Volume', data['master'] as Map<String, dynamic>, {'target': 'master'}, send);
        return [
          if (flat)
            _twoUp(
              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [card, const SizedBox(height: 12), transport]),
              [volume],
            )
          else
            _twoUp(card, [transport, const SizedBox(height: 20), volume]),
        ];
      },
    );
/// Pads: tap plays or stops, hold for loop and queue.
Widget _soundPanel(DeckClient client) => _Live(
      client: client,
      queries: const ['sound.list', 'sound.status'],
      build: (data, send) {
        final sounds = data['sounds'] as List;
        String name(Object? id) => '${sounds.where((s) => s['id'] == id).firstOrNull?['name'] ?? id}';
        final playing = {for (final p in data['playing'] as List) p['id']: p};
        final queue = data['queue'] as List;
        return [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(
                tooltip: 'Jeda/lanjut semua', icon: const Icon(Icons.pause_rounded), onPressed: () => send('sound.pause')),
            IconButton(
                tooltip: 'Antrean berikutnya',
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: () => send('sound.queue', {'op': 'next'})),
            IconButton(
                tooltip: 'Hentikan semua', icon: const Icon(Icons.stop_rounded), onPressed: () => send('sound.stop')),
          ]),
          if (sounds.isEmpty)
            const Text('Belum ada suara. Tambahkan di aplikasi PC, bagian Soundboard.', textAlign: TextAlign.center),
          Builder(
            builder: (context) => GridView.extent(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              maxCrossAxisExtent: 140,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              children: [
                for (final s in sounds)
                  _SoundPad(
                    name: '${s['name']}',
                    playing: playing.containsKey(s['id']),
                    // One tap starts it, the next stops it: no stacking when spammed.
                    onTap: () => send('sound.play', {'id': s['id'], 'mode': 'toggle'}),
                    onLongPress: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (sheet) => SafeArea(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          for (final (text, action, args) in [
                            ('Hentikan', 'sound.stop', {'id': s['id']}),
                            ('Ulang terus', 'sound.play', {'id': s['id'], 'mode': 'loop'}),
                            ('Tambah ke antrean', 'sound.queue', {'id': s['id'], 'op': 'add'}),
                          ])
                            ListTile(
                                title: Text(text),
                                onTap: () {
                                  Navigator.pop(sheet);
                                  send(action, args);
                                }),
                        ]),
                      ),
                    ),
                  ),              ],
            ),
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

Widget _obsPanel(DeckClient client) => _Live(
      client: client,
      queries: const ['obs.status'],
      build: (data, send) {
        Widget big(String label, IconData icon, bool on, String action) => Expanded(
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Tilt(corner: 0.16, child: Material(
                  color: on ? Colors.redAccent.withValues(alpha: 0.28) : frost(0.06),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                      side: BorderSide(color: on ? Colors.redAccent : frost(0.12))),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => send(action, {'op': on ? 'stop' : 'start'}),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 22),
                      child: Column(children: [
                        Icon(icon, size: 34),
                        const SizedBox(height: 8),
                        Text(label),
                        Text(on ? 'berjalan' : 'mati', style: TextStyle(fontSize: 12, color: frost(0.6))),
                      ]),
                    ),
                  ),
                )),
              ),
            );
        return [
          Row(children: [
            big('Streaming', Icons.podcasts_rounded, data['streaming'] == true, 'obs.stream'),
            big('Rekaman', Icons.fiber_manual_record_rounded, data['recording'] == true, 'obs.record'),
          ]),
          const SizedBox(height: 12),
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
        ];
      },
    );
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

/// Drag to move the pointer, tap to click. Movement is batched to a few messages a second.
class Trackpad extends StatefulWidget {
  const Trackpad({super.key, required this.client, this.embedded = false});

  final DeckClient client;

  /// True when it is a deck page rather than a screen of its own.
  final bool embedded;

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
    final pad = Column(children: [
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
            child: const Text('Geser untuk menggerakkan, ketuk untuk klik', textAlign: TextAlign.center),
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
    ]);
    if (widget.embedded) return pad;
    return Scaffold(appBar: AppBar(title: const Text('Trackpad')), body: SafeArea(child: pad));
  }
}

/// A pad: one plain glyph while idle; while it plays, equaliser bars and a glow on the app's shared beat.
class _SoundPad extends StatelessWidget {
  const _SoundPad({required this.name, required this.playing, required this.onTap, required this.onLongPress});
  final String name;
  final bool playing;
  final VoidCallback onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    return Tilt(
      corner: 0.16,
      child: ListenableBuilder(
        listenable: playing ? pulse : still,
        builder: (context, _) {
          final glow = playing ? pulse.breath : 0.0;
          return Material(
            color: playing ? lit.withValues(alpha: 0.12 + 0.12 * glow) : frost(0.06),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
                side: BorderSide(
                    color: playing ? lit.withValues(alpha: 0.65 + 0.35 * glow) : frost(0.12), width: playing ? 2 : 1)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                SizedBox(
                  height: 34,
                  child: playing
                      ? Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
                          for (var i = 0; i < 4; i++)
                            Container(
                              width: 5,
                              margin: const EdgeInsets.symmetric(horizontal: 2.5),
                              height: 8 + 24 * (0.5 - 0.5 * cos((pulse.phase * 2 + i * 0.27) * 2 * pi)),
                              decoration: BoxDecoration(color: lit, borderRadius: BorderRadius.circular(3)),
                            ),
                        ])
                      : const Icon(Icons.play_arrow_rounded, size: 34),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}