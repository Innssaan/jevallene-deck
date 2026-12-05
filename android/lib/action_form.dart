import 'package:flutter/material.dart';

import 'actions.dart';
import 'client.dart';
import 'deck.dart';

/// What the PC offers to pick from.
class Catalog {
  const Catalog(
      {this.apps = const {},
      this.sounds = const {},
      this.devices = const {},
      this.pages = const {},
      this.profiles = const {}});

  final Map<Object, String> apps, sounds, devices, pages, profiles;

  static Future<Catalog> load(DeckClient client, Iterable<DeckPage> pages,
      [Map<Object, String> profiles = const {}]) async {
    Map<Object, String> named(List<dynamic> list) => {for (final e in list) e['id'] as String: e['name'] as String};
    // The device list is a convenience: a PC without it can still edit buttons.
    final audio = await client.command('audio.get').catchError((_) => <String, dynamic>{});
    return Catalog(
      apps: named((await client.command('apps.list'))['apps'] as List? ?? const []),
      sounds: named((await client.command('sound.list'))['sounds'] as List? ?? const []),
      devices: named([...?audio['outputs'] as List?, ...?audio['inputs'] as List?]),
      pages: {for (final p in pages) p.id: p.name},
      profiles: profiles,
    );
  }
}

/// Edits [args] in place for one action. Give it a key per action so the fields reset.
class ActionForm extends StatefulWidget {
  const ActionForm({super.key, required this.action, required this.args, required this.catalog});

  final String action;
  final Map<String, dynamic> args;
  final Catalog catalog;

  @override
  State<ActionForm> createState() => _ActionFormState();
}

class _ActionFormState extends State<ActionForm> {
  void _set(String name, Object? value) {
    if (value == null || value == '') {
      widget.args.remove(name);
    } else {
      widget.args[name] = value;
    }
  }

  Widget _choice(Field f, Map<Object, String> options) {
    if (options.isEmpty) return Text('${f.label}: belum ada. Tambahkan dulu di aplikasi PC.');
    final value = widget.args[f.name];
    // A removed app or sound leaves a value that is no longer offered.
    if (value != null && !options.containsKey(value)) widget.args.remove(f.name);
    return DropdownButtonFormField<Object>(
      initialValue: widget.args[f.name] ?? (f.optional ? '' : null),
      isExpanded: true,
      decoration: InputDecoration(labelText: f.label, helperText: f.help, helperMaxLines: 3),
      items: [
        if (f.optional) const DropdownMenuItem(value: '', child: Text('(tidak diisi)')),
        for (final e in options.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
      onChanged: (v) => setState(() => _set(f.name, v)),
    );
  }

  Widget _field(Field f) => switch (f.kind) {
        'choice' => _choice(f, f.options),
        'app' => _choice(f, widget.catalog.apps),
        'sound' => _choice(f, widget.catalog.sounds),
        'device' => _choice(f, widget.catalog.devices),
        'page' => _choice(f, widget.catalog.pages),
        'profile' => _choice(f, widget.catalog.profiles),
        'multiline' => TextFormField(
            initialValue: '${widget.args[f.name] ?? ''}',
            minLines: 2,
            maxLines: 5,
            maxLength: 2000,
            decoration: InputDecoration(labelText: f.label),
            // Spaces and line breaks are part of what gets typed.
            onChanged: (v) => _set(f.name, v),
          ),
        _ => TextFormField(
            initialValue: '${widget.args[f.name] ?? ''}',
            autocorrect: false,
            keyboardType: f.kind == 'int' ? const TextInputType.numberWithOptions(signed: true) : null,
            decoration: InputDecoration(labelText: f.label, helperText: f.help, helperMaxLines: 3),
            onChanged: (v) => _set(f.name, f.kind == 'int' ? int.tryParse(v.trim()) : v.trim()),
          ),
      };

  @override
  Widget build(BuildContext context) {
    final spec = buttonActions[widget.action] ?? macroActions[widget.action];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (final f in spec?.$2 ?? const <Field>[]) Padding(key: ValueKey(f.name), padding: const EdgeInsets.only(top: 12), child: _field(f)),
    ]);
  }
}
