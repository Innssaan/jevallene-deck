import 'dart:convert';

import 'package:flutter/material.dart';

import 'action_form.dart';
import 'actions.dart';
import 'client.dart';

/// Edits a list of steps. Pops the new list, or null when backed out of.
class MacroEditor extends StatefulWidget {
  const MacroEditor(
      {super.key, required this.title, required this.steps, required this.catalog, this.client});

  final String title;
  final List<dynamic> steps;
  final Catalog catalog;

  /// Set on the outermost list only, which can be tried out.
  final DeckClient? client;

  @override
  State<MacroEditor> createState() => _MacroEditorState();
}

class _MacroEditorState extends State<MacroEditor> {
  // A deep copy, so backing out leaves the button untouched.
  late final List<Map<String, dynamic>> _steps = [
    for (final s in jsonDecode(jsonEncode(widget.steps)) as List) s as Map<String, dynamic>
  ];

  Future<void> _edit([int? index]) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _StepDialog(step: index == null ? null : _steps[index], catalog: widget.catalog),
    );
    if (result == null || !mounted) return;
    setState(() => index == null ? _steps.add(result) : _steps[index] = result);
  }

  Future<void> _nested(int index, String name, String title) async {
    final args = _steps[index]['args'] as Map<String, dynamic>;
    final result = await Navigator.push<List<Map<String, dynamic>>>(
      context,
      MaterialPageRoute(
          builder: (_) => MacroEditor(
              title: title, steps: args[name] as List? ?? const [], catalog: widget.catalog)),
    );
    if (result != null && mounted) setState(() => args[name] = result);
  }

  Future<void> _command(String action, Map<String, dynamic> args) async {
    try {
      await widget.client!.command(action, args);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title), actions: [
        if (widget.client != null) ...[
          IconButton(
              tooltip: 'Coba jalankan di PC',
              icon: const Icon(Icons.play_arrow_rounded),
              onPressed: () => _command('macro.run', {'steps': _steps})),
          IconButton(
              tooltip: 'Hentikan',
              icon: const Icon(Icons.stop_rounded),
              onPressed: () => _command('macro.stop', {})),
        ],
        TextButton(onPressed: () => Navigator.pop(context, _steps), child: const Text('Selesai')),
      ]),
      floatingActionButton: FloatingActionButton(
          tooltip: 'Tambah langkah', onPressed: _edit, child: const Icon(Icons.add_rounded)),
      body: ReorderableListView(
        padding: const EdgeInsets.only(bottom: 88),
        onReorderItem: (from, to) => setState(() => _steps.insert(to, _steps.removeAt(from))),
        children: [
          for (final (i, step) in _steps.indexed)
            ListTile(
              key: ObjectKey(step),
              title: Text(describe(step)),
              subtitle: Wrap(children: [
                if (step['ignoreError'] == true) const Text('abaikan galat  '),
                if (step['action'] == 'repeat')
                  TextButton(onPressed: () => _nested(i, 'steps', 'Diulang'), child: const Text('Isi ulangan')),
                if (step['action'] == 'if') ...[
                  TextButton(onPressed: () => _nested(i, 'then', 'Jika benar'), child: const Text('Jika benar')),
                  TextButton(onPressed: () => _nested(i, 'else', 'Jika tidak'), child: const Text('Jika tidak')),
                ],
              ]),
              onTap: () => _edit(i),
              leading: IconButton(
                  tooltip: 'Hapus langkah',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => setState(() => _steps.removeAt(i))),
            ),
        ],
      ),
    );
  }
}

class _StepDialog extends StatefulWidget {
  const _StepDialog({this.step, required this.catalog});

  final Map<String, dynamic>? step;
  final Catalog catalog;

  @override
  State<_StepDialog> createState() => _StepDialogState();
}

class _StepDialogState extends State<_StepDialog> {
  late var _action = widget.step?['action'] as String? ?? 'key';
  late var _args = Map<String, dynamic>.from(widget.step?['args'] as Map? ?? initialArgs(_action));
  late var _ignore = widget.step?['ignoreError'] == true;
  String? _problem;

  void _save() {
    final problem = missing(_action, _args);
    if (problem != null) return setState(() => _problem = problem);
    Navigator.pop(context, <String, dynamic>{
      'action': _action,
      'args': _args,
      if (_ignore) 'ignoreError': true,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.step == null ? 'Langkah baru' : 'Ubah langkah'),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: _action,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Jenis'),
            items: [for (final e in macroActions.entries) DropdownMenuItem(value: e.key, child: Text(e.value.$1))],
            onChanged: (v) => setState(() {
              _action = v!;
              _args = initialArgs(v);
            }),
          ),
          ActionForm(key: ValueKey(_action), action: _action, args: _args, catalog: widget.catalog),
          CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lanjutkan walau gagal'),
              value: _ignore,
              onChanged: (v) => setState(() => _ignore = v ?? false)),
          if (_problem != null) Text(_problem!, style: const TextStyle(color: Colors.amberAccent)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(onPressed: _save, child: const Text('Simpan')),
      ],
    );
  }
}
