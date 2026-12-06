import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'action_form.dart';
import 'actions.dart';
import 'button_editor.dart';
import 'client.dart';
import 'control_screens.dart';
import 'deck.dart';
import 'deck_key.dart';
import 'library.dart';
import 'live.dart';
import 'presets.dart';
import 'profiles_screen.dart';
import 'screen.dart';
import 'theme.dart';
import 'wheel.dart';

/// The PC closes the connection on larger messages.
const _maxLibraryBytes = 3500000;

class DeckScreen extends StatefulWidget {
  const DeckScreen(
      {super.key, required this.client, required this.onAddressChanged, required this.onUnpair});

  final DeckClient client;
  final Future<void> Function(Credentials) onAddressChanged;
  final Future<void> Function() onUnpair;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> with WidgetsBindingObserver {
  DeckClient get _client => widget.client;
  Library? _library;
  int? _rev; // of the deck held here; null with a PC app too old to send it
  var _page = 'home';
  var _direction = 1; // which way the last page turn went, for the slide
  var _wasOnline = false;
  var _editing = false;
  var _foreground = true;
  Timer? _poll;
  final _autoSwitch = AutoSwitch();
  var _activeApp = '';
  String? _switchedBy;
  Timer? _tick;
  var _polling = false;
  final _state = <String, Map<String, dynamic>>{};
  var _appIcons = <String, String>{}; // appId: picture from the PC
  var _appNames = <String, String>{};
  final _retryAfter = <String, DateTime>{};
  // Keyed by the button itself: timers and counters start over when the deck is reloaded.
  final _runtime = <DeckButton, KeyRuntime>{};

  Deck? get _deck => _library?.current.deck;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WidgetsBinding.instance.addObserver(this);
    _client.onChange = _linkChanged;
    _client.connect();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _checkStatus());
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => _advance());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    WidgetsBinding.instance.removeObserver(this);
    _client.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && _client.state == LinkState.offline) _client.connect();
  }

  void _linkChanged() {
    if (!mounted) return;
    setState(() {});
    final online = _client.state == LinkState.online;
    if (online && !_wasOnline) _load();
    _wasOnline = online;
  }

  /// Redraws clocks and timers, and rings the ones that ran out, whichever page they are on.
  void _advance() {
    if (!mounted || _library == null) return;
    final now = DateTime.now();
    var moving = _visible.any((b) => b.action == 'clock');
    for (final MapEntry(key: button, value: run) in _runtime.entries) {
      if (!run.running) continue;
      moving = true;
      if (button.action == 'timer' && run.elapsed(now).inSeconds >= (button.args['seconds'] as int)) {
        run.cycle(now);
        run.rang = true;
        HapticFeedback.vibrate();
        SystemSound.play(SystemSoundType.alert);
        _say('Waktu habis: ${button.label}');
      }
    }
    if (moving) setState(() {});
  }

  /// Fetches what the keys on screen display. A source that fails is left alone for a while,
  /// so a closed OBS does not slow down everything else.
  Future<void> _refreshKeys() async {
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final now = DateTime.now();
    var changed = false;
    for (final MapEntry(key: query, value: args) in queriesFor(_visible).entries) {
      if (_retryAfter[query]?.isAfter(now) ?? false) continue;
      try {
        _state[query] = await _client.command(query, args);
      } catch (_) {
        _state.remove(query);
        _retryAfter[query] = now.add(const Duration(seconds: 30));
      }
      if (!mounted) return;
      changed = true;
    }
    if (changed) setState(() {});
  }

  /// Learns the PC's focused program (for automatic profiles) and any macro failure.
  Future<void> _checkStatus() async {
    final library = _library;
    if (_polling || !_foreground || library == null || _client.state != LinkState.online) return;
    _polling = true;
    try {
      await _checkFocus(library);
      if (mounted) await _refreshKeys();
    } finally {
      _polling = false;
    }
  }

  Future<void> _checkFocus(Library library) async {
    final Map<String, dynamic> status;
    try {
      status = await _client.command('status');
    } catch (_) {
      return; // The link state already shows connection trouble.
    }
    if (!mounted) return;
    _activeApp = '${status['app'] ?? ''}';
    if (status['macroError'] != null) _say('Macro berhenti: ${status['macroError']}');
    final rev = status['rev'] as int?;
    // Changed on the PC. Not while a dialog is open: it holds a button of the deck being replaced.
    if (rev != null && _rev != null && rev > _rev! && (ModalRoute.of(context)?.isCurrent ?? false)) {
      await _load();
      return;
    }
    if (_editing) return;
    final switched = _autoSwitch.apply(library, _activeApp);
    if (switched != null) {
      setState(() {
        _page = switched.deck.pages.first.id;
        _switchedBy = _activeApp;
      });
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _load() async {
    try {
      final answer = await _client.command('deck.get');
      final raw = answer['deck'] as Map<String, dynamic>?;
      final library = Library.fromJson(raw);
      // An automatic profile switch is not saved, so a reload must not undo it.
      final active = _library?.active;
      if (library.profiles.any((p) => p.id == active)) library.active = active!;
      _rev = answer['rev'] as int?;
      if (mounted) setState(() => _library = library);
      // So the PC's editor has something to show before the first change.
      if (raw == null && mounted) await _edit(() {});
      await _loadIcons();
    } catch (e) {
      _say('Gagal memuat deck: $e');
    }
  }

  /// Only decoration, so a PC that cannot answer leaves the plain icons in place.
  Future<void> _loadIcons() async {
    try {
      final apps = (await _client.command('apps.list'))['apps'] as List;
      if (!mounted) return;
      setState(() {
        _appNames = {for (final a in apps) a['id'] as String: a['name'] as String};
        _appIcons = {
            for (final a in apps)
              if (a['icon'] != null) a['id'] as String: a['icon'] as String,
        };
      });
    } catch (_) {}
  }

  String _iconOf(DeckButton button) {
    if (button.icon.isNotEmpty) return button.icon;
    final app = button.action == 'launch' || button.action == 'app.close' ? _appIcons[button.args['appId']] : null;
    return app ?? defaultIcon(button.action);
  }

  DeckPage get _current =>
      _deck!.pages.firstWhere((p) => p.id == _page, orElse: () => _deck!.pages.first);

  /// The keys on screen: this page's and the pinned ones.
  Iterable<DeckButton> get _visible => [..._current.buttons, ..._deck!.pinned];

  bool get _canEdit {
    if (_client.state == LinkState.online && _library != null) return true;
    _say('Sambungkan ke PC untuk mengubah deck.');
    return false;
  }

  /// Applies an edit and stores it on the PC; if that fails, the PC's copy is shown again.
  Future<void> _edit(VoidCallback change) async {
    if (!_canEdit) return;
    setState(change);
    try {
      final json = _library!.toJson();
      if (utf8.encode(jsonEncode(json)).length > _maxLibraryBytes) {
        throw 'deck terlalu besar, kurangi gambar tombol';
      }
      final base = _rev;
      // Counted before the reply, so a second change made meanwhile is not taken for a stale one.
      if (base != null) _rev = base + 1;
      await _client.command('deck.set', {'deck': json, 'rev': ?base});
    } catch (e) {
      _say('Perubahan tidak tersimpan: $e');
      await _load();
    }
  }

  void _open(String page) {
    setState(() => _page = page);
    _checkStatus();
  }

  Future<bool?> _run(String label, String action, Map<String, dynamic> args) async {
    try {
      await _client.command(action, args);
      return true;
    } catch (e) {
      _say('$label: $e');
      return false;
    }
  }

  Future<bool?> _press(DeckButton button) async {
    HapticFeedback.mediumImpact();
    if (_editing) {
      await _buttonMenu(button);
      return null;
    }
    switch (button.action) {
      case 'page' || 'folder':
        _open('${button.args['page']}');
        return null;
      case 'trackpad':
        await _show(Trackpad(client: _client));
        return null;
      case 'profile':
        final id = '${button.args['profile']}';
        if (!_library!.profiles.any((p) => p.id == id)) {
          _say('${button.label}: profilnya sudah tidak ada.');
          return false;
        }
        await _edit(() {
          _library!.active = id;
          _page = _deck!.pages.first.id;
          _switchedBy = null;
        });
        return null;
      case 'wheel':
        return _wheel(button);
      case 'random':
        final steps = button.args['steps'] as List;
        return _fresh(_run(button.label, 'macro.run', {'steps': [steps[Random().nextInt(steps.length)]]}));
      case 'page.step':
        _turn(button.args['direction'] as int);
        return null;
      case 'screen.brightness':
        try {
          await setBrightness(button.args['level'] as int);
          return true;
        } catch (e) {
          _say('${button.label}: $e');
          return false;
        }
      case 'screen.off':
        // Black until tapped: the phone stays connected and an OLED panel draws almost nothing.
        await showGeneralDialog<void>(
          context: context,
          barrierColor: Colors.black,
          pageBuilder: (context, _, _) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.pop(context),
              child: const SizedBox.expand()),
        );
        return null;
      case 'clock' || 'monitor':
        return null;
      case 'timer' || 'stopwatch':
        setState(() {
          final run = _runtime.putIfAbsent(button, KeyRuntime.new);
          if (run.rang) {
            run.reset();
          } else {
            run.cycle(DateTime.now());
          }
        });
        return null;
      case 'counter':
        setState(() => _runtime.putIfAbsent(button, KeyRuntime.new).count++);
        return null;
      case 'toggle':
        final run = _runtime.putIfAbsent(button, KeyRuntime.new);
        final ok = await _run(button.label, 'macro.run', {'steps': button.args[run.on ? 'off' : 'on']});
        if (ok == true && mounted) setState(() => run.on = !run.on);
        return ok;
      case 'dial':
        return _fresh(_run(button.label, 'audio.set', {..._dialTarget(button), 'mute': 'toggle'}));
      case 'nowplaying':
        return _fresh(_run(button.label, 'media.control',
            {if (button.args['app'] != null) 'app': button.args['app'], 'op': 'toggle'}));
      case 'system.power' when button.args['op'] == 'shutdown' || button.args['op'] == 'restart':
        if (!await _confirm('${button.label}: PC akan mati dalam 10 detik. Lanjutkan?')) return null;
        return _run(button.label, button.action, button.args);
      default:
        return _fresh(_run(button.label, button.action, button.args));
    }
  }

  Future<bool?> _wheel(DeckButton button) async {
    final steps = (button.args['steps'] as List).cast<Map<String, dynamic>>();
    var sounds = <Object?, Object?>{};
    if (steps.any((s) => '${s['action']}'.startsWith('sound.'))) {
      try {
        sounds = {for (final s in (await _client.command('sound.list'))['sounds'] as List) s['id']: s['name']};
      } catch (_) {} // the wheel then shows the kind of action
    }
    if (!mounted) return null;
    final picked = await showWheel(context, button.label, [
      for (final step in steps) wheelChoice(step, _appNames, sounds),
    ]);
    if (picked == null) return null;
    return _fresh(_run(button.label, 'macro.run', {'steps': [steps[picked]]}));
  }

  /// Shows the effect of a press without waiting for the next poll.
  Future<bool?> _fresh(Future<bool?> pressed) async {
    final ok = await pressed;
    if (mounted && ok == true) unawaited(_checkStatus());
    return ok;
  }

  Map<String, dynamic> _dialTarget(DeckButton button) => {
        'target': button.args['target'],
        if (button.args['target'] == 'app') 'app': button.args['app'],
      };

  Future<void> _dial(DeckButton button, int direction) async {
    HapticFeedback.selectionClick();
    final step = button.args['step'] as int;
    // Move the number at once; the next poll corrects it if the PC disagrees.
    final entry = audioTarget(button.args, _state['audio.get']);
    if (entry != null) setState(() => entry['volume'] = ((entry['volume'] as int) + direction * step).clamp(0, 100));
    await _run(button.label, 'audio.set', {..._dialTarget(button), 'delta': direction * step});
  }

  /// The double-tap or press-and-hold macro of a key, or null if it has none.
  Future<bool?> Function()? _extra(DeckButton button, String gesture) {
    final steps = button.alt[gesture] as List?;
    if (_editing || steps == null || steps.isEmpty) return null;
    return () {
      HapticFeedback.heavyImpact();
      return _fresh(_run(button.label, 'macro.run', {'steps': steps}));
    };
  }

  void _hold(DeckButton button, bool down) {
    if (down) HapticFeedback.mediumImpact();
    // A release must be sent even if the screen is on its way out.
    _run(button.label, button.action, {...button.args, 'down': down});
  }

  Future<void> _show(Widget screen) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));

  void _swipe(DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    if (speed.abs() >= 200) _turn(speed < 0 ? 1 : -1);
  }

  /// Moves to the neighbouring page, wrapping around. Folders only have their back key.
  void _turn(int direction) {
    if (_deck == null || _current.parent != null) return;
    final top = _deck!.topPages.toList();
    _direction = direction;
    _open(top[(top.indexOf(_current) + direction) % top.length].id);
  }

  Future<void> _editButton({DeckButton? existing, int? slot}) async {
    if (!_canEdit) return;
    final Catalog catalog;
    try {
      catalog = await Catalog.load(
          _client, _deck!.topPages, {for (final p in _library!.profiles) p.id: p.name});
    } catch (e) {
      return _say('Gagal mengambil daftar dari PC: $e');
    }
    unawaited(_loadIcons()); // an app may just have been added on the PC
    if (!mounted) return;
    final page = _current;
    final result = await showDialog<DeckButton>(
      context: context,
      builder: (_) => ButtonEditor(button: existing, catalog: catalog, client: _client),
    );
    if (result == null) return;
    final keepsFolder = existing?.action == 'folder' && result.action == 'folder';
    if (existing?.action == 'folder' &&
        !keepsFolder &&
        !await _confirm('Isi folder "${existing!.label}" akan ikut terhapus. Lanjutkan?')) {
      return;
    }
    await _edit(() {
      final deck = _deck!;
      result.slot = existing?.slot ?? slot ?? page.firstFree();
      if (keepsFolder) {
        result.args = existing!.args;
        for (final p in deck.pages) {
          if (p.id == result.args['page']) p.name = result.label;
        }
        page.buttons[page.buttons.indexOf(existing)] = result;
        return;
      }
      if (existing != null) deck.remove(page, existing);
      if (result.action == 'folder') {
        final id = 'f${DateTime.now().microsecondsSinceEpoch}';
        deck.pages.add(DeckPage(id, result.label, [], parent: page.id));
        result.args = {'page': id};
      }
      page.buttons.add(result);
    });
  }

  Future<void> _buttonMenu(DeckButton button) async {
    HapticFeedback.selectionClick();
    final page = _current;
    final pinned = _deck!.pinned.contains(button);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final (id, text, icon) in [
            if (widgetActions.contains(button.action) && button.action != 'clock')
              ('reset', 'Reset', Icons.restart_alt_rounded),
            // A pinned key is unpinned first, then edited on its page like any other.
            if (pinned) ('unpin', 'Lepas sematan ke halaman ini', Icons.push_pin_outlined),
            if (!pinned) ...[
              ('edit', 'Ubah', Icons.edit_rounded),
              ('copy', 'Duplikat', Icons.content_copy_rounded),
              if (button.action != 'folder') ('pin', 'Sematkan di semua halaman', Icons.push_pin_rounded),
            ],
            ('delete', 'Hapus', Icons.delete_rounded),
          ])
            ListTile(
                leading: Icon(icon), title: Text(text), onTap: () => Navigator.pop(context, id)),
        ]),
      ),
    );
    switch (choice) {
      case 'reset':
        setState(() => _runtime.remove(button));
      case 'pin':
        if (_deck!.pinned.length >= maxPinned) return _say('Paling banyak $maxPinned tombol disematkan.');
        await _edit(() => _deck!.pin(page, button));
      case 'unpin':
        if (page.kind != 'grid') return _say('Buka halaman tombol dulu, lalu lepas sematannya.');
        await _edit(() => _deck!.unpin(page, button));
      case 'edit':
        await _editButton(existing: button);
      case 'copy':
        await _edit(() => page.buttons.add(button.copy()..slot = page.firstFree()));
      case 'delete':
        final extra = button.action == 'folder' ? ' beserta isi foldernya' : '';
        if (await _confirm('Hapus tombol "${button.label}"$extra?')) {
          await _edit(() => pinned ? _deck!.pinned.remove(button) : _deck!.remove(page, button));
        }
    }
  }

  /// An empty slot offers a button of your own or a ready-made one.
  Future<void> _add(int slot) async {
    if (!_canEdit) return;
    final page = _current;
    // Null means dismissed; a button without a label means "make my own".
    final choice = await showModalBottomSheet<DeckButton>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.92,
        builder: (context, scroll) => ListView(controller: scroll, children: [
          ListTile(
              leading: const Icon(Icons.tune_rounded),
              title: const Text('Buat sendiri'),
              onTap: () => Navigator.pop(context, DeckButton('', 'key', {}))),
          for (final MapEntry(key: group, value: buttons) in presets().entries)
            ExpansionTile(title: Text(group), children: [
              for (final preset in buttons)
                ListTile(
                  leading: Icon(deckIcons[preset.icon]),
                  title: Text(preset.label),
                  onTap: () => Navigator.pop(context, preset),
                ),
            ]),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.label.isEmpty) return _editButton(slot: slot);
    await _edit(() => page.buttons.add(choice..slot = slot));
  }

  Future<bool> _confirm(String question) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(question),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Ya')),
          ],
        ),
      ) ??
      false;

  Future<String?> _ask(String title, String initial) => showDialog<String>(
        context: context,
        builder: (context) {
          var text = initial;
          return AlertDialog(
            scrollable: true,
            title: Text(title),
            content: TextFormField(initialValue: initial, autofocus: true, onChanged: (v) => text = v),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
              FilledButton(onPressed: () => Navigator.pop(context, text.trim()), child: const Text('OK')),
            ],
          );
        },
      );

  Future<void> _profiles() async {
    if (!_canEdit) return;
    await _show(ProfilesScreen(
        library: _library!, save: _edit, activeApp: () => _activeApp));
    if (mounted) {
      setState(() {
        _page = _deck!.pages.first.id;
        _switchedBy = null;
      });
    }
  }

  /// One page with a key for every program the PC allows this phone to open (the PC's Aplikasi list).
  Future<void> _addPcApps() async {
    try {
      final apps = (await _client.command('apps.list'))['apps'] as List;
      if (apps.isEmpty || _deck == null) return _say('Belum ada aplikasi. Tambahkan di jendela PC, bagian "Yang boleh dibuka dari HP".');
      final id = 'p${DateTime.now().microsecondsSinceEpoch}';
      await _edit(() {
        _deck!.pages.add(DeckPage(id, 'Aplikasi PC', [
          for (final a in apps) DeckButton('${a['name']}', 'launch', {'appId': a['id']}, color: buttonColors[1]),
        ]));
        _page = id;
      });
    } catch (e) {
      _say('Gagal mengambil daftar aplikasi: $e');
    }
  }

  Future<void> _menu(String choice) async {
    switch (choice) {
      case 'profiles':
        await _profiles();
      case 'stopAll':
        await _run('Stop', 'macro.stop', const {});
        await _run('Stop', 'sound.stop', const {});
      case 'editing':
        setState(() => _editing = !_editing);
      case 'add':
        final kind = await showModalBottomSheet<String>(
          context: context,
          isScrollControlled: true,
          builder: (context) => SafeArea(
            child: ListView(shrinkWrap: true, children: [
              for (final MapEntry(key: id, value: label) in pageKinds.entries)
                ListTile(title: Text(label), onTap: () => Navigator.pop(context, id)),
              ListTile(
                  title: const Text('Semua aplikasi & game PC (otomatis)'), onTap: () => Navigator.pop(context, 'pcapps')),
              for (final app in appPages)
                ListTile(title: Text('Halaman $app'), onTap: () => Navigator.pop(context, app)),
            ]),
          ),
        );
        if (kind == null || !mounted) return;
        if (kind == 'pcapps') return _addPcApps();
        final app = appPages.contains(kind);
        final name = kind == 'grid' ? await _ask('Nama halaman', '') : (app ? kind : pageKinds[kind]);
        if (name == null || name.isEmpty || _deck == null) return;
        final id = 'p${DateTime.now().microsecondsSinceEpoch}';
        await _edit(() {
          _deck!.pages.add(DeckPage(id, name, app ? presets()[kind]! : [], kind: app ? 'grid' : kind));
          _page = id;
        });
      case 'rename' when _deck != null:
        final page = _current;
        final name = await _ask('Nama halaman', page.name);
        if (name != null && name.isNotEmpty) await _edit(() => page.name = name);
      case 'remove' when _deck != null:
        final page = _current;
        if (page.parent != null) return _say('Hapus folder lewat tombol foldernya.');
        if (_deck!.topPages.length == 1) return _say('Minimal harus ada satu halaman.');
        if (await _confirm('Hapus halaman "${page.name}" beserta isinya?')) {
          await _edit(() {
            for (final button in page.buttons.toList()) {
              _deck!.remove(page, button);
            }
            _deck!.pages.remove(page);
          });
        }
      case _ when layouts.containsKey(choice):
        await _edit(() => _deck!.layout = choice);
      case 'address':
        final c = _client.credentials;
        final value = await _ask('Alamat PC (ip:port)', '${c.host}:${c.port}');
        if (value == null) return;
        final parts = value.split(':');
        final port = parts.length == 2 ? int.tryParse(parts[1]) : null;
        if (port == null || port < 1 || port > 65535 || parts[0].isEmpty) {
          return _say('Format: 192.168.1.10:47800');
        }
        _client.credentials = c.withAddress(parts[0], port);
        await widget.onAddressChanged(_client.credentials);
        await _client.connect();
      case 'unpair':
        if (await _confirm('Lupakan PC ini? Cabut juga HP ini di aplikasi PC.')) await widget.onUnpair();
    }
  }

  Widget _header() {
    final (status, color) = switch (_client.state) {
      LinkState.online => ('Tersambung', Colors.greenAccent),
      LinkState.connecting => ('Menyambung…', Colors.amberAccent),
      LinkState.offline => ('Terputus', Colors.redAccent),
      LinkState.rejected => ('Ditolak', Colors.redAccent),
    };
    final page = _deck == null ? null : _current;
    final several = (_deck?.topPages.length ?? 0) > 1;
    final detail = [
      status,
      if ((_library?.profiles.length ?? 0) > 1) _library!.current.name,
      if (_switchedBy != null) 'otomatis: $_switchedBy',
      if (_editing) 'mode ubah',
    ].join(' · ');
    Widget arrow(String tooltip, IconData icon, VoidCallback? onPressed) => SizedBox(
          width: 48,
          child: onPressed == null
              ? null
              : IconButton(tooltip: tooltip, icon: Icon(icon, size: 30), onPressed: onPressed),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const SizedBox(width: 12),
          Icon(Icons.circle, size: 8, color: color),
          const SizedBox(width: 8),
          Expanded(
              child: Text(detail,
                  overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: frost(0.6)))),
          IconButton(
              tooltip: 'Hentikan semua macro dan suara',
              icon: const Icon(Icons.stop_circle_outlined, size: 20),
              onPressed: () => _menu('stopAll')),
          IconButton(tooltip: 'Menu', icon: const Icon(Icons.tune_rounded, size: 20), onPressed: _openMenu),
        ]),
        Row(children: [
          if (page?.parent != null)
            arrow('Kembali', Icons.arrow_back_rounded, () => _open(page!.parent!))
          else
            arrow('Halaman sebelumnya', Icons.chevron_left_rounded, several ? () => _turn(-1) : null),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: Text(page?.name ?? '',
                  key: ValueKey(page?.id),
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
            ),
          ),
          arrow('Halaman berikutnya', Icons.chevron_right_rounded,
              several && page?.parent == null ? () => _turn(1) : null),
        ]),
      ]),
    );
  }
  Future<void> _openMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        void pick(String id) => Navigator.pop(context, id);
        Widget action(String id, String label, IconData icon) =>
            ActionChip(avatar: Icon(icon, size: 18), label: Text(label), onPressed: () => pick(id));
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              action('profiles', 'Profil', Icons.layers_rounded),
              SwitchListTile(
                  title: const Text('Mode ubah'), value: _editing, onChanged: (_) => pick('editing')),
              const Text('Halaman'),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                action('add', 'Tambah', Icons.add_rounded),
                action('rename', 'Ganti nama', Icons.edit_rounded),
                action('remove', 'Hapus', Icons.delete_outline_rounded),
              ]),
              const SizedBox(height: 12),
              const Text('Ukuran grid'),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: [
                  for (final name in layouts.keys)
                    ButtonSegment(value: name, label: Text(name.replaceAll('x', ' × '))),
                ],
                selected: {_deck?.layout ?? '5x3'},
                onSelectionChanged: (v) => pick(v.first),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, children: [
                action('address', 'Ubah alamat PC', Icons.lan_rounded),
                action('unpair', 'Lupakan PC', Icons.link_off_rounded),
              ]),
            ]),
          ),
        );
      },
    );
    if (choice != null && mounted) await _menu(choice);
  }
  Widget _slot(DeckPage page, int slot, double side) {
    final empty = DecoratedBox(
      decoration: BoxDecoration(
        color: frost(0.025),
        borderRadius: BorderRadius.circular(side * 0.18),
        border: Border.all(color: frost(0.06)),
      ),
    );
    if (page.parent != null && slot == 0) {
      return DeckKey(
        label: 'Kembali',
        icon: 'back',
        color: buttonColors.first,
        onPressed: () async {
          _open(page.parent!);
          return null;
        },
      );
    }
    final button = page.at(slot);
    return DragTarget<DeckButton>(
      onWillAcceptWithDetails: (details) => page.buttons.contains(details.data),
      // Holding and releasing in place opens the menu; releasing elsewhere moves or swaps.
      onAcceptWithDetails: (details) => details.data.slot == slot
          ? _buttonMenu(details.data)
          : _edit(() => page.move(details.data, slot)),
      builder: (context, hovering, _) {
        if (button == null) {
          return Semantics(
            button: true,
            label: 'Slot kosong ${slot + 1}, tambah tombol',
            child: GestureDetector(
              onTap: () => _add(slot),
              child: Stack(fit: StackFit.expand, children: [
                empty,
                Icon(Icons.add_rounded,
                    size: side * 0.22,
                    color: Colors.white.withValues(alpha: hovering.isEmpty ? 0.12 : 0.6)),
              ]),
            ),
          );
        }
        final holds = holdActions.contains(button.action) && !_editing;
        final key = _key(button, side);
        // A key with its own long press cannot also be dragged; edit mode brings dragging back.
        if (holds || _extra(button, 'long') != null) return key;
        return Semantics(
          onLongPress: () => _buttonMenu(button),
          child: LongPressDraggable<DeckButton>(
            data: button,
            feedback: Material(
                type: MaterialType.transparency,
                child: SizedBox.square(dimension: side * 1.08, child: key)),
            childWhenDragging: empty,
            child: key,
          ),
        );
      },
    );
  }

  Widget _key(DeckButton button, double side) {
    // Hold buttons keep the finger for themselves; edit them in edit mode.
    final holds = holdActions.contains(button.action) && !_editing;
    final seen = look(button, _state, _runtime[button], DateTime.now());
    return DeckKey(
      // A different button in this slot must not inherit the previous check mark.
      key: ObjectKey(button),
      label: seen.caption ?? button.label,
      active: seen.active,
      running: seen.running,
      value: seen.value,
      level: button.action == 'dial' ? (audioTarget(button.args, _state['audio.get'])?['volume'] as num? ?? 0) / 100 : null,
      onDial: button.action == 'dial' && !_editing ? (direction) => _dial(button, direction) : null,
      icon: _iconOf(button),
      color: button.color,
      onPressed: () => _press(button),
      onHold: holds ? (down) => _hold(button, down) : null,
      onDouble: _extra(button, 'double'),
      onLong: _extra(button, 'long'),
    );
  }

  /// The strip that stays under every page. Hold a key for its menu.
  Widget _pinned(List<DeckButton> buttons) => LayoutBuilder(builder: (context, box) {
        final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
        final side = min(landscape ? 58.0 : 70.0, box.maxWidth / maxPinned - 10);
        return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (final button in buttons)
            Padding(
              padding: const EdgeInsets.all(4),
              child: SizedBox.square(
                dimension: side,
                child: holdActions.contains(button.action) || _extra(button, 'long') != null
                    ? _key(button, side)
                    : GestureDetector(onLongPress: () => _buttonMenu(button), child: _key(button, side)),
              ),
            ),
        ]);
      });

  Widget _grid(BoxConstraints box, DeckPage page) {
    final (wide, high) = layouts[_deck!.layout]!;
    // Portrait turns the same deck on its side.
    final portrait = box.maxHeight > box.maxWidth;
    final columns = portrait ? high : wide;
    var rows = portrait ? wide : high;
    final gap = min(box.maxWidth, box.maxHeight) * 0.025;
    final side = max(
        24.0,
        min((box.maxWidth - gap * (columns + 1)) / columns,
            (box.maxHeight - gap * (rows + 1)) / rows));
    // Buttons beyond one screen (after picking a smaller grid) stay reachable by scrolling.
    final last = page.buttons.fold(0, (m, b) => max(m, b.slot));
    rows = max(rows, last ~/ columns + 1);
    return Center(
      child: SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.all(gap / 2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var row = 0; row < rows; row++)
              Row(mainAxisSize: MainAxisSize.min, children: [
                for (var column = 0; column < columns; column++)
                  Padding(
                    padding: EdgeInsets.all(gap / 2),
                    child: SizedBox.square(
                        dimension: side,
                        child: _PopIn(order: row + column, child: _slot(page, row * columns + column, side))),
                  ),
              ]),
          ]),
        ),
      ),
    );
  }

  /// The new page glides in from the side it was turned towards.
  Widget _slide(DeckPage page) {
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: still ? Duration.zero : const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        final incoming = child.key == ValueKey(page.id);
        final from = Offset((incoming ? 0.18 : -0.18) * _direction, 0);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(position: Tween(begin: from, end: Offset.zero).animate(animation), child: child),
        );
      },
      // The page leaving keeps its own content; it must not redraw as the new one.
      child: KeyedSubtree(
        key: ValueKey(page.id),
        child: page.kind == 'grid'
            ? LayoutBuilder(builder: (_, box) => _grid(box, page))
            : SizedBox.expand(child: panel(page.kind, _client)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final deck = _deck;
    final parent = deck == null ? null : _current.parent;
    final top = deck?.topPages.toList() ?? const <DeckPage>[];
    return PopScope(
      canPop: parent == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && parent != null) _open(parent);
      },
      child: GlassBackground(
        child: Scaffold(
        body: SafeArea(
          child: Column(children: [
            _header(),
            if (_client.state != LinkState.online && _client.problem != null)
              MaterialBanner(content: Text(_client.problem!), actions: [
                TextButton(onPressed: _client.connect, child: const Text('Coba lagi')),
              ]),
            Expanded(
              child: deck == null
                  ? const Center(child: Text('Menunggu deck dari PC…'))
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      // A sideways swipe on the trackpad moves the pointer, so only the arrows turn it.
                      onHorizontalDragEnd: _current.kind == 'trackpad' ? null : _swipe,
                      child: _slide(_current),
                    ),
            ),
            if (deck != null && deck.pinned.isNotEmpty) _pinned(deck.pinned),
            if (top.length > 1 && parent == null)
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (final page in top)
                  IconButton(
                    tooltip: page.name,
                    visualDensity: VisualDensity.compact,
                    icon: AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      width: page == _current ? 22 : 9,
                      height: 9,
                      decoration: BoxDecoration(
                          color: page == _current ? Colors.white : Colors.white24,
                          borderRadius: BorderRadius.circular(5)),
                    ),
                    onPressed: () {
                      _direction = top.indexOf(page) >= top.indexOf(_current) ? 1 : -1;
                      _open(page.id);
                    },
                  ),
              ]),
          ]),
        ),
        ),
      ),
    );
  }
}

/// A key grows into place when its page appears, later ones a moment after earlier ones.
class _PopIn extends StatelessWidget {
  const _PopIn({required this.order, required this.child});

  final int order;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final wait = min(order, 10) * 28;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: wait + 260),
      curve: Interval(wait / (wait + 260), 1, curve: Curves.easeOutBack),
      child: child,
      builder: (context, t, child) =>
          Opacity(opacity: t.clamp(0, 1), child: Transform.scale(scale: 0.8 + 0.2 * t, child: child)),
    );
  }
}