// Ready-made buttons. Nothing here needs an id from the PC.
import 'deck.dart';

DeckButton _p(String label, String action, Map<String, dynamic> args, String icon, int color) =>
    DeckButton(label, action, args, icon: icon, color: buttonColors[color]);

DeckButton _k(String label, String keys, String icon, [int color = 0]) =>
    _p(label, 'key', {'keys': keys}, icon, color);

/// Groups that can also be added as a whole page.
const appPages = [
  'Discord', 'Spotify', 'YouTube', 'Discord chat', 'Zoom', 'Google Meet', 'Microsoft Teams', //
  'Game', 'VS Code', 'VLC', 'PowerPoint'
];

// Most app shortcuts below only reach the app while its window is in front.
DeckButton _volume(String label, String exe) =>
    _p(label, 'dial', {'target': 'app', 'app': exe, 'step': 5}, 'volume_up', 0);

/// Built fresh on every call, so an added button never shares its settings with the next one.
Map<String, List<DeckButton>> presets() => {
      'Layar HP': [
        _p('Layar redup', 'screen.brightness', {'level': 5}, 'brightness', 0),
        _p('Layar normal', 'screen.brightness', {'level': -1}, 'brightness', 1),
      ],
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
        _p('Roda jendela', 'wheel', {
          'steps': [
            for (final keys in ['win+up', 'win+right', 'win+shift+right', 'win+down', 'win+shift+left', 'win+left'])
              {'action': 'key', 'args': {'keys': keys}},
          ]
        }, 'wheel', 4),
        _k('Ke monitor kiri', 'win+shift+left', 'left', 1),
        _k('Ke monitor kanan', 'win+shift+right', 'right', 1),
        _k('Mode layar', 'win+p', 'desktop', 4),
        _k('Tempel kiri', 'win+left', 'left'),
        _k('Tempel kanan', 'win+right', 'right'),
        _k('Maksimalkan', 'win+up', 'fullscreen', 2),
        _k('Minimalkan', 'win+down', 'minimize', 3),
        _k('Desktop baru', 'win+ctrl+d', 'desktop', 2),
        _k('Desktop kiri', 'win+ctrl+left', 'left'),
        _k('Desktop kanan', 'win+ctrl+right', 'right'),
        _k('Perbesar', 'ctrl+=', 'zoom_in', 1),
        _k('Perkecil', 'ctrl+-', 'zoom_out', 4),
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
        _k('Layar penuh', 'f11', 'fullscreen'),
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
      // Set the same keys under Discord > Settings > Keybinds to use them while gaming.
      'Discord': [
        _k('Bisu mic', 'ctrl+shift+m', 'mic_off', 5),
        _k('Deafen', 'ctrl+shift+d', 'deafen', 5),
        _p('Tahan bicara (F13)', 'key.hold', {'keys': 'f13'}, 'talk', 2),
        _volume('Volume Discord', 'discord.exe'),
        _p('Bisu Discord', 'audio.set', {'target': 'app', 'app': 'discord.exe', 'mute': 'toggle'}, 'mute', 3),
        _k('Cari chat', 'ctrl+k', 'search', 1),
        _k('Channel atas', 'alt+up', 'up', 4),
        _k('Channel bawah', 'alt+down', 'down', 4),
        // F13-F17 do nothing until the same key is set under Discord > Settings > Keybinds.
        _p('Tahan bisu (F14)', 'key.hold', {'keys': 'f14'}, 'mic_off', 3),
        _p('Prioritas (F15)', 'key.hold', {'keys': 'f15'}, 'star', 2),
        _k('Mode streamer (F16)', 'f16', 'camera', 4),
        _k('Angkat telepon', 'ctrl+enter', 'phone', 2),
        _k('Tolak telepon', 'esc', 'call_end', 5),
        _k('Server atas', 'ctrl+alt+up', 'up', 1),
        _k('Server bawah', 'ctrl+alt+down', 'down', 1),
      ],
      'Discord chat': [
        _k('Tandai dibaca', 'esc', 'check', 2),
        _k('Baca semua', 'shift+esc', 'check_all', 2),
        _k('Belum dibaca atas', 'alt+shift+up', 'up', 4),
        _k('Belum dibaca bawah', 'alt+shift+down', 'down', 4),
        _k('Kotak masuk', 'ctrl+i', 'inbox', 1),
        _k('Pesan disemat', 'ctrl+p', 'pin', 1),
        _k('Daftar anggota', 'ctrl+u', 'people', 1),
        _k('Emoji', 'ctrl+e', 'emoji', 4),
        _k('GIF', 'ctrl+g', 'gif', 4),
        _k('Stiker', 'ctrl+s', 'sticker', 4),
        _k('Unggah file', 'ctrl+shift+u', 'upload'),
        _k('Cari pesan', 'ctrl+f', 'search'),
        _k('Channel tadi', 'ctrl+b', 'back'),
        _p('Kirim "gg"', 'text.type', {'text': 'gg', 'enter': true}, 'send', 3),
        _p('Kirim "brb"', 'text.type', {'text': 'brb', 'enter': true}, 'send', 3),
      ],
      'Game': [
        _k('Game Bar', 'win+g', 'game', 1),
        _k('Rekam layar', 'win+alt+r', 'record', 5),
        _k('Klip 30 detik', 'win+alt+g', 'replay30', 4),
        _k('Foto game', 'win+alt+printscreen', 'screenshot', 2),
        _k('Mic Game Bar', 'win+alt+m', 'mic', 5),
        _k('Overlay Steam', 'shift+tab', 'game'),
        _k('Foto Steam', 'f12', 'screenshot'),
        _k('Overlay NVIDIA', 'alt+z', 'game', 2),
        _k('Simpan replay NVIDIA', 'alt+f10', 'replay30', 2),
        _k('Task Manager', 'ctrl+shift+esc', 'chip', 3),
        _p('Volume', 'dial', {'target': 'master', 'step': 5}, 'volume_up', 0),
        _p('CPU', 'monitor', {'what': 'cpu'}, 'chip', 1),
        _p('RAM', 'monitor', {'what': 'ram'}, 'chip', 4),
      ],
      'VS Code': [
        _k('Perintah', 'ctrl+shift+p', 'search', 1),
        _k('Buka file', 'ctrl+p', 'folder', 1),
        _k('Terminal', 'ctrl+`', 'terminal', 2),
        _k('Simpan', 'ctrl+s', 'save', 2),
        _k('Rapikan kode', 'shift+alt+f', 'code', 4),
        _k('Komentar', 'ctrl+/', 'text'),
        _k('Jalankan', 'f5', 'play', 2),
        _k('Hentikan', 'shift+f5', 'close', 5),
        _k('Cari di proyek', 'ctrl+shift+f', 'search', 4),
        _k('Panel samping', 'ctrl+b', 'window'),
      ],
      'VLC': [
        _k('Putar/Jeda', 'space', 'play', 3),
        _k('Layar penuh', 'f', 'fullscreen', 1),
        _k('Mundur 10 dtk', 'alt+left', 'replay10'),
        _k('Maju 10 dtk', 'alt+right', 'forward10'),
        _k('Suara naik', 'ctrl+up', 'volume_up'),
        _k('Suara turun', 'ctrl+down', 'volume_down'),
        _k('Bisu', 'm', 'mute', 5),
        _k('Sebelumnya', 'p', 'previous', 4),
        _k('Berikutnya', 'n', 'next', 4),
        _k('Subtitle', 'v', 'text', 4),
      ],
      'PowerPoint': [
        _k('Mulai', 'f5', 'slides', 2),
        _k('Dari slide ini', 'shift+f5', 'play', 2),
        _k('Slide sebelum', 'left', 'left', 1),
        _k('Slide berikut', 'right', 'right', 1),
        _k('Layar hitam', 'b', 'sleep'),
        _k('Selesai', 'esc', 'close', 5),
      ],
      'Spotify': [
        _p('Sedang diputar', 'nowplaying', {'app': 'spotify'}, 'music', 2),
        _p('Sebelumnya', 'media.control', {'app': 'spotify', 'op': 'prev'}, 'previous', 2),
        _p('Putar/Jeda', 'media.control', {'app': 'spotify', 'op': 'toggle'}, 'play', 2),
        _p('Berikutnya', 'media.control', {'app': 'spotify', 'op': 'next'}, 'next', 2),
        _volume('Volume Spotify', 'spotify.exe'),
        _k('Suka lagu', 'alt+shift+b', 'heart', 4),
        _k('Acak', 'ctrl+s', 'shuffle', 1),
        _k('Ulangi', 'ctrl+r', 'repeat', 1),
      ],
      'YouTube': [
        _k('Putar/Jeda', 'k', 'play', 5),
        _k('Mundur 10 dtk', 'j', 'replay10'),
        _k('Maju 10 dtk', 'l', 'forward10'),
        _k('Layar penuh', 'f', 'fullscreen', 1),
        _k('Mode teater', 't', 'theater', 1),
        _k('Layar mini', 'i', 'pip', 1),
        _k('Subtitle', 'c', 'text', 4),
        _k('Bisu video', 'm', 'mute', 3),
        _k('Lebih lambat', 'shift+,', 'slower'),
        _k('Lebih cepat', 'shift+.', 'faster'),
        _k('Video berikut', 'shift+n', 'next', 5),
        _p('Volume utama', 'dial', {'target': 'master', 'step': 5}, 'volume_up', 0),
      ],
      'Zoom': [
        _k('Mic', 'alt+a', 'mic', 5),
        _k('Kamera', 'alt+v', 'camera', 1),
        _k('Bagikan layar', 'alt+s', 'share', 2),
        _k('Angkat tangan', 'alt+y', 'hand', 4),
        _k('Chat', 'alt+h', 'chat'),
        _k('Keluar', 'alt+q', 'call_end', 5),
      ],
      'Google Meet': [
        _k('Mic', 'ctrl+d', 'mic', 5),
        _k('Kamera', 'ctrl+e', 'camera', 1),
        _k('Angkat tangan', 'ctrl+alt+h', 'hand', 4),
        _k('Chat', 'ctrl+alt+c', 'chat'),
      ],
      'Microsoft Teams': [
        _k('Mic', 'ctrl+shift+m', 'mic', 5),
        _k('Kamera', 'ctrl+shift+o', 'camera', 1),
        _k('Bagikan layar', 'ctrl+shift+e', 'share', 2),
        _k('Angkat tangan', 'ctrl+shift+k', 'hand', 4),
        _k('Keluar', 'ctrl+shift+h', 'call_end', 5),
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
