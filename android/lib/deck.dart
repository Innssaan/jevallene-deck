// The deck layout. It is stored on the PC (PRD section 10) and travels as JSON.
import 'presets.dart';


const buttonColors = [0xFF2A2D33, 0xFF1F4E8C, 0xFF1E6B4F, 0xFF8C3B1F, 0xFF6B2A6E, 0xFF8C1F33];

/// name: (columns, rows) in landscape, like the Stream Deck Mini, MK.2 and XL.
const layouts = {'3x2': (3, 2), '5x3': (5, 3), '8x4': (8, 4)};

class DeckButton {
  String label, action, icon;
  int color, slot;
  Map<String, dynamic> args;

  /// Extra macros on the same key: 'double' (two taps) and 'long' (press and hold).
  Map<String, dynamic> alt;

  DeckButton(this.label, this.action, this.args,
      {this.color = 0xFF2A2D33, this.icon = '', this.slot = -1, Map<String, dynamic>? alt})
      : alt = alt ?? {};

  factory DeckButton.fromJson(Map<String, dynamic> j) => DeckButton(
      j['label'] as String, j['action'] as String, Map<String, dynamic>.from(j['args'] as Map),
      color: j['color'] as int, icon: j['icon'] as String? ?? '', slot: j['slot'] as int? ?? -1,
      alt: Map<String, dynamic>.from(j['alt'] as Map? ?? const {}));

  Map<String, dynamic> toJson() => {
        'label': label, 'action': action, 'args': args, 'color': color, 'icon': icon, 'slot': slot,
        if (alt.isNotEmpty) 'alt': alt,
      };

  DeckButton copy() =>
      DeckButton(label, action, Map.of(args), color: color, icon: icon, alt: Map.of(alt));
}

/// What a page is made of. Only 'grid' holds buttons; the others are live control panels.
const pageKinds = {
  'grid': 'Tombol',
  'mic': 'Microphone',
  'audio': 'Audio',
  'media': 'Media',
  'sound': 'Soundboard',
  'obs': 'OBS Studio',
  'trackpad': 'Trackpad',
};

List<DeckPage> _panelPages() => [
      for (final MapEntry(key: kind, value: name) in pageKinds.entries.skip(1))
        DeckPage('page-$kind', name, [], kind: kind),
    ];

/// The app pages every deck starts with; the others in [appPages] are added by hand.
List<DeckPage> _starterAppPages() => [
      for (final name in ['Discord', 'Spotify', 'YouTube'])
        DeckPage('app-${name.toLowerCase().replaceAll(' ', '-')}', name, presets()[name]!),
    ];

/// The look-alike icons earlier builds gave some preset keys. An icon the user changed is left alone.
const _oldIcons = {
  'Ke monitor kiri': 'previous', 'Ke monitor kanan': 'next', 'Tempel kiri': 'window', 'Tempel kanan': 'window',
  'Maksimalkan': 'window', 'Minimalkan': 'window', 'Desktop kiri': 'previous', 'Desktop kanan': 'next',
  'Perbesar': 'search', 'Perkecil': 'search', 'Layar penuh': 'window', 'Bisu mic': 'mic', 'Tahan bicara (F13)': 'mic',
  'Deafen': 'mute', 'Channel atas': 'previous', 'Channel bawah': 'next', 'Suka lagu': 'star', 'Acak': 'refresh',
  'Ulangi': 'redo', 'Mundur 10 dtk': 'previous', 'Maju 10 dtk': 'next', 'Mode teater': 'desktop', 'Layar mini': 'tab',
  'Lebih lambat': 'undo', 'Lebih cepat': 'redo', 'Bagikan layar': 'desktop', 'Angkat tangan': 'star', 'Keluar': 'close',
};

void _freshIcons(List<DeckPage> pages) {
  final fresh = [for (final group in presets().values) ...group];
  for (final b in [for (final p in pages) ...p.buttons]) {
    if (b.icon != _oldIcons[b.label]) continue;
    final same = fresh.where((f) => f.label == b.label && f.args.toString() == b.args.toString()).firstOrNull;
    if (same != null) b.icon = same.icon;
  }
}

/// Takes the starter keys nobody used off the home page and closes the gaps. A key that was changed stays.
void _trimHome(List<DeckPage> pages) {
  const gone = {
    'Salin': 'ctrl+c', 'Tempel': 'ctrl+v', 'Simpan': 'ctrl+s', 'Sebelumnya': 'prevtrack',
    'Putar/Jeda': 'playpause', 'Berikutnya': 'nexttrack',
  };
  const first = ['Vol -', 'Vol +', 'Bisu', 'Urungkan', 'Desktop'];
  for (final page in pages.where((p) => p.id == 'home')) {
    final before = page.buttons.length;
    page.buttons.removeWhere((b) => b.action == 'key' && gone[b.label] != null && b.args['keys'] == gone[b.label]);
    if (page.buttons.length == before) continue;
    int rank(DeckButton b) => first.contains(b.label) ? first.indexOf(b.label) : first.length + b.slot;
    final order = [...page.buttons]..sort((a, b) => rank(a).compareTo(rank(b)));
    for (final (i, b) in order.indexed) {
      b.slot = i;
    }
  }
}

DeckButton _knob() =>
    DeckButton('Volume', 'dial', {'target': 'master', 'step': 5}, icon: 'volume_up', color: buttonColors[0]);

/// What this version added, put into the free slots of a deck saved by an earlier one.
void _addKnobAndDiscord(List<DeckPage> pages) {
  for (final page in pages) {
    if (page.id == 'home' && !page.buttons.any((b) => b.action == 'dial')) {
      page.buttons.add(_knob()..slot = page.firstFree());
    }
    if (page.id == 'app-discord') {
      for (final key in presets()['Discord']!) {
        if (!page.buttons.any((b) => b.label == key.label)) page.buttons.add(key..slot = page.firstFree());
      }
    }
  }
}


/// Mute, deafen and decline used Discord keybinds (in-window, then global F17-F19); they now talk to Discord directly.
void _discordRpcKeys(List<DeckPage> pages) {
  const actions = {
    'Bisu mic': ('discord.mute', 'toggle'),
    'Deafen': ('discord.deafen', 'toggle'),
    'Tolak telepon': ('discord.leave', ''),
    'Tolak / keluar voice': ('discord.leave', ''),
  };
  const oldKeys = ['ctrl+shift+m', 'f17', 'ctrl+shift+d', 'f18', 'esc', 'f19'];
  for (final b in pages.where((p) => p.id == 'app-discord').expand((p) => p.buttons)) {
    final (action, op) = actions[b.label] ?? ('', '');
    if (b.action != 'key' || action.isEmpty || !oldKeys.contains(b.args['keys'])) continue;
    b.action = action;
    b.args = {if (op.isNotEmpty) 'op': op};
    if (action == 'discord.leave') b.label = 'Tolak / keluar voice';
  }
}
class DeckPage {
  final String id;
  String name;

  /// Set when this page is a folder: the page its back key returns to.
  final String? parent;
  final List<DeckButton> buttons;
  final String kind;

  DeckPage(this.id, this.name, this.buttons, {this.parent, this.kind = 'grid'}) {
    // Layouts saved before slots existed, or with clashes, are placed in order. Nothing is dropped.
    final used = <int>{if (parent != null) 0};
    for (final b in buttons) {
      if (b.slot < 0 || !used.add(b.slot)) {
        var free = 0;
        while (used.contains(free)) {
          free++;
        }
        used.add(b.slot = free);
      }
    }
  }

  factory DeckPage.fromJson(Map<String, dynamic> j) => DeckPage(
      j['id'] as String, j['name'] as String,
      [for (final b in j['buttons'] as List) DeckButton.fromJson(b as Map<String, dynamic>)],
      parent: j['parent'] as String?,
      kind: pageKinds.containsKey(j['kind']) ? j['kind'] as String : 'grid');

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (parent != null) 'parent': parent,
        if (kind != 'grid') 'kind': kind,
        'buttons': [for (final b in buttons) b.toJson()],
      };

  DeckButton? at(int slot) => buttons.where((b) => b.slot == slot).firstOrNull;

  /// Slot 0 of a folder belongs to the back key.
  int firstFree() {
    var slot = parent == null ? 0 : 1;
    while (at(slot) != null) {
      slot++;
    }
    return slot;
  }

  /// Dropping onto an occupied slot swaps the two buttons.
  void move(DeckButton button, int to) {
    if (parent != null && to == 0) return;
    at(to)?.slot = button.slot;
    button.slot = to;
  }
}

/// How many keys fit in the strip that stays on every page.
const maxPinned = 5;

class Deck {
  final List<DeckPage> pages;
  String layout;

  /// Keys shown under every page.
  final List<DeckButton> pinned;
  Deck(this.pages, {this.layout = '5x3', List<DeckButton>? pinned}) : pinned = pinned ?? [];

  /// False if the strip is full or the key is a folder, which belongs to its page.
  bool pin(DeckPage page, DeckButton button) {
    if (pinned.length >= maxPinned || button.action == 'folder') return false;
    page.buttons.remove(button);
    pinned.add(button);
    return true;
  }

  void unpin(DeckPage page, DeckButton button) {
    if (!pinned.remove(button)) return;
    page.buttons.add(button..slot = page.firstFree());
  }

  /// Throws on a malformed layout rather than silently dropping buttons.
  factory Deck.fromJson(Map<String, dynamic> j) {
    final pages = [for (final p in j['pages'] as List) DeckPage.fromJson(p as Map<String, dynamic>)];
    if (pages.isEmpty) return Deck.initial();
    // Older decks get the newer pages once; deleting one afterwards sticks.
    final version = j['v'] as int? ?? 1;
    if (version < 2) pages.addAll(_panelPages());
    if (version < 3) pages.addAll(_starterAppPages());
    if (version < 4) _freshIcons(pages);
    if (version < 5) _trimHome(pages);
    // Before the preset keys are added, so a renamed key is not added a second time.
    if (version < 10) _discordRpcKeys(pages);
    if (version < 6) _addKnobAndDiscord(pages);
    if (version < 7) pages.removeWhere((p) => p.id == 'app-discord-chat');
    final layout = j['layout'];
    return Deck(pages,
        layout: layouts.containsKey(layout) ? layout as String : '5x3',
        pinned: [for (final b in j['pinned'] as List? ?? const []) DeckButton.fromJson(b as Map<String, dynamic>)]);
  }

  factory Deck.initial() => Deck([
        DeckPage('home', 'Utama', [
          for (final (label, keys, icon, color) in [
            ('Vol -', 'volumedown', 'volume_down', 0), ('Vol +', 'volumeup', 'volume_up', 0),
            ('Bisu', 'mute', 'mute', 5), ('Urungkan', 'ctrl+z', 'undo', 3), ('Desktop', 'win+d', 'desktop', 0),
          ])
            DeckButton(label, 'key', {'keys': keys}, icon: icon, color: buttonColors[color]),
          _knob()..slot = 5,
        ]),
        ..._starterAppPages(),
        ..._panelPages(),
      ]);

  Map<String, dynamic> toJson() => {
        'v': 10,
        'layout': layout,
        'pages': [for (final p in pages) p.toJson()],
        if (pinned.isNotEmpty) 'pinned': [for (final b in pinned) b.toJson()],
      };

  Iterable<DeckPage> get topPages => pages.where((p) => p.parent == null);

  /// Removing the last button that opens a folder removes the folder and everything inside it.
  void remove(DeckPage page, DeckButton button) {
    page.buttons.remove(button);
    if (button.action != 'folder') return;
    final target = '${button.args['page']}';
    final stillUsed = pages.any((p) => p.buttons.any((b) => b.args['page'] == target));
    final folder = pages.where((p) => p.id == target && p.parent != null).firstOrNull;
    if (stillUsed || folder == null) return;
    for (final child in folder.buttons.toList()) {
      remove(folder, child);
    }
    pages.remove(folder);
  }
}
