// Ready-made buttons. Nothing here needs an id from the PC.
import 'deck.dart';

DeckButton _p(String label, String action, Map<String, dynamic> args, String icon, int color) =>
    DeckButton(label, action, args, icon: icon, color: buttonColors[color]);

DeckButton _k(String label, String keys, String icon, [int color = 0]) =>
    _p(label, 'key', {'keys': keys}, icon, color);

/// Built fresh on every call, so an added button never shares its settings with the next one.
Map<String, List<DeckButton>> presets() => {
      'Windows': [
        _k('Desktop', 'win+d', 'desktop'),
        _k('Explorer', 'win+e', 'folder'),
        _k('Task Manager', 'ctrl+shift+esc', 'chip'),
        _k('Screenshot', 'win+shift+s', 'screenshot'),
        _k('Clipboard', 'win+v', 'paste'),
        _k('Ganti jendela', 'alt+tab', 'window'),
        _k('Tutup jendela', 'alt+f4', 'close', 5),
        _p('Kunci PC', 'system.power', {'op': 'lock'}, 'lock', 3),
        _p('Tidurkan', 'system.power', {'op': 'sleep'}, 'sleep', 4),
        _p('Matikan', 'system.power', {'op': 'shutdown'}, 'power', 5),
        _p('Batal mati', 'system.power', {'op': 'cancel'}, 'undo', 0),
      ],
      'Jendela dan monitor': [
        _k('Ke monitor kiri', 'win+shift+left', 'previous', 1),
        _k('Ke monitor kanan', 'win+shift+right', 'next', 1),
        _k('Mode layar', 'win+p', 'desktop', 4),
        _k('Tempel kiri', 'win+left', 'window'),
        _k('Tempel kanan', 'win+right', 'window'),
        _k('Maksimalkan', 'win+up', 'window', 2),
        _k('Minimalkan', 'win+down', 'window', 3),
        _k('Desktop baru', 'win+ctrl+d', 'desktop', 2),
        _k('Desktop kiri', 'win+ctrl+left', 'previous'),
        _k('Desktop kanan', 'win+ctrl+right', 'next'),
        _k('Perbesar', 'ctrl+=', 'search', 1),
        _k('Perkecil', 'ctrl+-', 'search', 4),
      ],
      'Mengetik dan mengedit': [
        _k('Salin', 'ctrl+c', 'copy', 1),
        _k('Tempel', 'ctrl+v', 'paste', 1),
        _k('Potong', 'ctrl+x', 'cut', 1),
        _k('Urungkan', 'ctrl+z', 'undo', 3),
        _k('Ulangi', 'ctrl+y', 'redo', 3),
        _k('Pilih semua', 'ctrl+a', 'text'),
        _k('Cari', 'ctrl+f', 'search'),
        _k('Simpan', 'ctrl+s', 'save', 2),
      ],
      'Browser': [
        _k('Tab baru', 'ctrl+t', 'tab', 1),
        _k('Tutup tab', 'ctrl+w', 'close', 5),
        _k('Buka lagi', 'ctrl+shift+t', 'undo'),
        _k('Segarkan', 'f5', 'refresh', 2),
        _k('Tab berikut', 'ctrl+tab', 'next'),
        _k('Layar penuh', 'f11', 'window'),
      ],
      'Media dan audio': [
        _k('Putar/Jeda', 'playpause', 'play', 4),
        _k('Berikutnya', 'nexttrack', 'next', 4),
        _k('Sebelumnya', 'prevtrack', 'previous', 4),
        _p('Kenop volume', 'dial', {'target': 'master', 'step': 5}, 'volume_up', 0),
        _p('Kenop mic', 'dial', {'target': 'mic', 'step': 5}, 'mic', 0),
        _p('Bisu speaker', 'audio.set', {'target': 'master', 'mute': 'toggle'}, 'mute', 5),
        _p('Bisu mic', 'audio.set', {'target': 'mic', 'mute': 'toggle'}, 'mic', 5),
        _p('Sedang diputar', 'nowplaying', {'app': 'spotify'}, 'music', 2),
        _p('Stop suara', 'sound.stop', {}, 'mute', 3),
      ],
      'OBS': [
        _p('Streaming', 'obs.stream', {'op': 'toggle'}, 'camera', 5),
        _p('Rekam', 'obs.record', {'op': 'toggle'}, 'record', 5),
      ],
      'Info dan alat': [
        _p('Jam', 'clock', {}, 'clock', 0),
        _p('Timer 5 menit', 'timer', {'seconds': 300}, 'timer', 1),
        _p('Stopwatch', 'stopwatch', {}, 'timer', 2),
        _p('Hitung', 'counter', {}, 'star', 4),
        _p('CPU', 'monitor', {'what': 'cpu'}, 'chip', 1),
        _p('RAM', 'monitor', {'what': 'ram'}, 'chip', 4),
        _p('Trackpad', 'trackpad', {}, 'mouse', 0),
        _p('Halaman berikut', 'page.step', {'direction': 1}, 'next', 0),
        _p('Halaman sebelum', 'page.step', {'direction': -1}, 'previous', 0),
        _p('Redupkan layar', 'screen.off', {}, 'sleep', 0),
      ],
    };
