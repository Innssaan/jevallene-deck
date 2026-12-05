import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'deck.dart';
import 'library.dart';

/// [save] stores the whole library on the PC; [activeApp] reports the PC's focused program.
class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen(
      {super.key, required this.library, required this.save, required this.activeApp});

  final Library library;
  final Future<void> Function(VoidCallback change) save;
  final String Function() activeApp;

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  Library get _library => widget.library;

  Future<void> _save(VoidCallback change) async {
    await widget.save(change);
    if (mounted) setState(() {});
  }

  void _say(String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  String _newId() => 'r${DateTime.now().microsecondsSinceEpoch}';

  Future<String?> _ask(String title, String initial, {String? help}) => showDialog<String>(
        context: context,
        builder: (context) {
          var text = initial;
          return AlertDialog(
            scrollable: true,
            title: Text(title),
            content: TextFormField(
                initialValue: initial,
                autofocus: true,
                autocorrect: false,
                decoration: InputDecoration(helperText: help, helperMaxLines: 4),
                onChanged: (v) => text = v),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
              FilledButton(onPressed: () => Navigator.pop(context, text.trim()), child: const Text('OK')),
            ],
          );
        },
      );

  Future<void> _import() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    try {
      final profile = Profile.fromJson(jsonDecode(text ?? '') as Map<String, dynamic>);
      // A fresh id, so importing never overwrites an existing profile.
      await _save(() => _library.profiles.add(Profile(_newId(), profile.name, profile.deck, apps: profile.apps)));
    } catch (_) {
      _say('Clipboard tidak berisi profil Jevallene.');
    }
  }

  Future<void> _action(Profile profile, String choice) async {
    switch (choice) {
      case 'rename':
        final name = await _ask('Nama profil', profile.name);
        if (name != null && name.isNotEmpty) await _save(() => profile.name = name);
      case 'apps':
        final current = widget.activeApp();
        final value = await _ask('Program pemicu', profile.apps.join(', '),
            help: 'Pisahkan dengan koma, contoh: obs64.exe, blender.exe.'
                '${current.isEmpty ? '' : ' Yang sedang aktif di PC: $current'}');
        if (value == null) return;
        await _save(() => profile.apps = [
              for (final a in value.split(','))
                if (a.trim().isNotEmpty) a.trim().toLowerCase()
            ]);
      case 'copy':
        await _save(() => _library.profiles.add(profile.copy(_newId(), '${profile.name} (salinan)')));
      case 'export':
        await Clipboard.setData(ClipboardData(text: jsonEncode(profile.toJson())));
        _say('Profil disalin ke clipboard.');
      case 'delete':
        if (_library.profiles.length == 1) return _say('Minimal harus ada satu profil.');
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            content: Text('Hapus profil "${profile.name}" beserta tombolnya?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Hapus')),
            ],
          ),
        );
        if (yes == true) {
          await _save(() {
            _library.profiles.remove(profile);
            _library.active = _library.current.id;
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Profil'), actions: [
        IconButton(
            tooltip: 'Impor dari clipboard', icon: const Icon(Icons.content_paste_rounded), onPressed: _import),
      ]),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Profil baru',
        onPressed: () async {
          final name = await _ask('Nama profil', '');
          if (name == null || name.isEmpty) return;
          await _save(() => _library.profiles.add(Profile(_newId(), name, Deck.initial())));
        },
        child: const Icon(Icons.add_rounded),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 88), children: [
        SwitchListTile(
          title: const Text('Ganti profil otomatis'),
          subtitle: const Text('Mengikuti program yang aktif di PC'),
          value: _library.auto,
          onChanged: (v) => _save(() => _library.auto = v),
        ),
        const Divider(),
        for (final profile in _library.profiles)
          ListTile(
            leading: Icon(profile.id == _library.current.id
                ? Icons.radio_button_checked_rounded
                : Icons.radio_button_off_rounded),
            title: Text(profile.name),
            subtitle: profile.apps.isEmpty ? null : Text(profile.apps.join(', ')),
            onTap: () => _save(() => _library.active = profile.id),
            trailing: PopupMenuButton<String>(
              tooltip: 'Menu profil',
              onSelected: (v) => _action(profile, v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Ganti nama')),
                PopupMenuItem(value: 'apps', child: Text('Program pemicu')),
                PopupMenuItem(value: 'copy', child: Text('Duplikat')),
                PopupMenuItem(value: 'export', child: Text('Ekspor ke clipboard')),
                PopupMenuItem(value: 'delete', child: Text('Hapus')),
              ],
            ),
          ),
      ]),
    );
  }
}
