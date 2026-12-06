import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'action_form.dart';
import 'actions.dart';
import 'client.dart';
import 'deck.dart';
import 'deck_key.dart';
import 'live.dart';
import 'macro_editor.dart';

/// Images travel inside the deck, so they are kept small.
const _maxImageBytes = 60000;

/// Returns the edited button. A new folder comes back with empty args; the caller creates its page.
class ButtonEditor extends StatefulWidget {
  const ButtonEditor({super.key, this.button, required this.catalog, required this.client});

  final DeckButton? button;
  final Catalog catalog;
  final DeckClient client;

  @override
  State<ButtonEditor> createState() => _ButtonEditorState();
}

class _ButtonEditorState extends State<ButtonEditor> {
  late final _label = TextEditingController(text: widget.button?.label);
  late var _action = widget.button?.action ?? 'key';
  late var _color = widget.button?.color ?? buttonColors.first;
  late var _icon = widget.button?.icon ?? '';
  late var _args = widget.button == null
      ? initialArgs(_action)
      : Map<String, dynamic>.from(widget.button!.args);
  late final _alt = Map<String, dynamic>.of(widget.button?.alt ?? const {});
  String? _problem;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _steps([String key = 'steps', String title = 'Langkah macro', Map<String, dynamic>? into]) async {
    final target = into ?? _args;
    final result = await Navigator.push<List<Map<String, dynamic>>>(
      context,
      MaterialPageRoute(
          builder: (_) => MacroEditor(
              title: title,
              steps: target[key] as List? ?? const [],
              catalog: widget.catalog,
              client: widget.client)),
    );
    if (result == null || !mounted) return;
    setState(() => result.isEmpty && into != null ? target.remove(key) : target[key] = result);
  }

  Future<void> _pickImage() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 144, maxHeight: 144, imageQuality: 80);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      if (bytes.length > _maxImageBytes) {
        _problem = 'Gambarnya terlalu besar. Pilih gambar lain.';
      } else {
        _icon = '$imageIconPrefix${base64Encode(bytes)}';
      }
    });
  }

  /// A key that is held down or turned has no room for extra gestures.
  bool get _takesAlt => !holdActions.contains(_action) && _action != 'dial';

  void _save() {
    final label = _label.text.trim();
    final problem = label.isEmpty ? 'Isi label dulu.' : missing(_action, _args);
    // A folder keeps its page id, which the form does not show.
    if (problem != null) return setState(() => _problem = problem);
    Navigator.pop(context,
        DeckButton(label, _action, _args, color: _color, icon: _icon, alt: _takesAlt ? _alt : null));
  }

  @override
  Widget build(BuildContext context) {
    final icon = _icon.isEmpty ? defaultIcon(_action) : _icon;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.button == null ? 'Tombol baru' : 'Ubah tombol'),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _label, decoration: const InputDecoration(labelText: 'Label')),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _action,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Jenis'),
            items: [for (final e in buttonActions.entries) DropdownMenuItem(value: e.key, child: Text(e.value.$1))],
            onChanged: (v) => setState(() {
              _action = v!;
              _args = initialArgs(v);
              _problem = null;
            }),
          ),
          ActionForm(key: ValueKey(_action), action: _action, args: _args, catalog: widget.catalog),
          if (_action == 'macro.run')
            OutlinedButton(
                onPressed: _steps,
                child: Text('Atur langkah (${(_args['steps'] as List? ?? const []).length})')),
          if (_action == 'random')
            OutlinedButton(
                onPressed: () => _steps('steps', 'Pilihan acak'),
                child: Text('Atur pilihan (${(_args['steps'] as List? ?? const []).length})')),
          if (_action == 'wheel')
            OutlinedButton(
                onPressed: () => _steps('steps', 'Isi roda'),
                child: Text('Atur isi roda (${(_args['steps'] as List? ?? const []).length})')),
          if (_takesAlt)
            for (final (key, title) in [('double', 'Ketuk dua kali'), ('long', 'Tahan')])
              TextButton(
                  onPressed: () => _steps(key, title, _alt),
                  child: Text('$title: ${(_alt[key] as List? ?? const []).length} langkah')),
          if (_action == 'toggle')
            for (final (key, title) in [('on', 'Saat dinyalakan'), ('off', 'Saat dimatikan')])
              OutlinedButton(
                  onPressed: () => _steps(key, title),
                  child: Text('$title (${(_args[key] as List? ?? const []).length} langkah)')),
          if (_action == 'dial') const Text('Putar jari melingkar di tombolnya seperti kenop, ketuk untuk bisu.'),
          if (widgetActions.contains(_action)) const Text('Tahan tombolnya untuk menu, termasuk reset.'),
          if (_action == 'folder') const Text('Tekan tombolnya untuk membuka folder, lalu isi dari dalam.'),
          const SizedBox(height: 12),
          Wrap(spacing: 4, runSpacing: 4, children: [
            for (final (i, color) in buttonColors.indexed)
              IconButton(
                tooltip: 'Warna ${i + 1}',
                style: IconButton.styleFrom(backgroundColor: Color(color)),
                icon: Icon(color == _color ? Icons.check : null),
                onPressed: () => setState(() => _color = color),
              ),
          ]),
          const SizedBox(height: 8),
          OutlinedButton.icon(
              onPressed: _pickImage,
              icon: const Icon(Icons.image_rounded),
              label: Text(_icon.startsWith(imageIconPrefix) ? 'Ganti gambar' : 'Pakai gambar sendiri')),
          Wrap(children: [
            for (final MapEntry(:key, :value) in deckIcons.entries)
              if (key != 'back')
                IconButton(
                  tooltip: 'Ikon $key',
                  isSelected: key == icon,
                  style: IconButton.styleFrom(
                      backgroundColor: key == icon ? Color(buttonColors[1]) : null),
                  icon: Icon(value),
                  onPressed: () => setState(() => _icon = key),
                ),
          ]),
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
