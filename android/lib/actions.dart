// Every action a button or macro step can have, and the fields it needs.
// The PC validates all of it again; this only drives the forms.

/// kind: text, multiline, int, choice, app, sound, page, device, profile.
class Field {
  const Field(this.name, this.label, this.kind,
      {this.options = const {}, this.optional = false, this.initial, this.help});

  final String name, label, kind;
  final Map<Object, String> options;
  final bool optional;
  final Object? initial;
  final String? help;
}

const _keys = Field('keys', 'Tombol', 'text',
    help: 'contoh: ctrl+shift+s, f5, win+d. Discord: samakan dengan keybind di Discord.');
const _mouse = Field('button', 'Tombol mouse', 'choice',
    options: {'left': 'Kiri', 'right': 'Kanan', 'middle': 'Tengah'}, initial: 'left');
const _appId = Field('appId', 'Aplikasi', 'app');
const _soundId = Field('id', 'Suara', 'sound');
const _anySound = Field('id', 'Suara (kosong = semua)', 'sound', optional: true);
const _discordToggle = Field('op', 'Perintah', 'choice', options: {'toggle': 'Bisu/bunyikan', 'on': 'Nyalakan', 'off': 'Matikan'}, initial: 'toggle');
const _fadeIn = Field('fadeIn', 'Fade masuk (ms)', 'int', optional: true);
const _fadeOut = Field('fadeOut', 'Fade keluar (ms)', 'int', optional: true);
const _startStop = Field('op', 'Perintah', 'choice',
    options: {'toggle': 'Mulai/berhenti', 'start': 'Mulai', 'stop': 'Berhenti'}, initial: 'toggle');

/// id: (label, fields)
const buttonActions = <String, (String, List<Field>)>{
  'key': ('Shortcut keyboard', [_keys, Field('repeat', 'Ulangi (1-100)', 'int', optional: true)]),
  'key.hold': ('Tahan tombol keyboard', [_keys]),
  'mouse.click': ('Klik mouse', [_mouse]),
  'mouse.hold': ('Tahan tombol mouse', [_mouse]),
  'mouse.scroll': (
    'Scroll mouse',
    [Field('steps', 'Arah', 'choice', options: {3: 'Ke atas', -3: 'Ke bawah'}, initial: -3)]
  ),
  'mouse.move': (
    'Gerakkan mouse',
    [Field('dx', 'Geser kanan (piksel)', 'int', initial: 0), Field('dy', 'Geser bawah (piksel)', 'int', initial: 0)]
  ),
  'trackpad': ('Trackpad', []),
  'launch': ('Buka aplikasi', [_appId]),
  'app.close': ('Tutup aplikasi', [_appId]),
  'audio.set': (
    'Atur volume',
    [
      Field('target', 'Sasaran', 'choice',
          options: {'master': 'Volume utama', 'mic': 'Mikrofon', 'app': 'Satu aplikasi'}, initial: 'master'),
      Field('app', 'Nama program (untuk satu aplikasi)', 'text', optional: true, help: 'contoh: spotify.exe'),
      Field('mute', 'Bisu', 'choice',
          options: {'toggle': 'Bisu/bunyikan', true: 'Bisukan', false: 'Bunyikan'}, optional: true),
      Field('delta', 'Naik/turun (-100..100)', 'int', optional: true),
      Field('volume', 'Set ke (0..100)', 'int', optional: true),
    ]
  ),
  'audio.device': ('Ganti perangkat audio', [Field('id', 'Perangkat', 'device')]),
  'sound.play': (
    'Putar suara',
    [
      _soundId,
      Field('mode', 'Mode', 'choice',
          options: {'play': 'Putar (ulang dari awal)', 'toggle': 'Putar/berhenti', 'loop': 'Ulang terus'}, initial: 'play'),
      _fadeIn,
      _fadeOut,
    ]
  ),
  'sound.hold': ('Suara selama ditahan', [_soundId, _fadeIn, _fadeOut]),
  'sound.queue': (
    'Antrean suara',
    [
      Field('op', 'Perintah', 'choice',
          options: {'add': 'Tambah ke antrean', 'next': 'Berikutnya', 'clear': 'Kosongkan'}, initial: 'add'),
      Field('id', 'Suara (untuk tambah)', 'sound', optional: true),
    ]
  ),
  'sound.pause': ('Jeda/lanjut suara', [_anySound]),
  'sound.stop': ('Hentikan suara', [_anySound]),
  'discord.mute': ('Discord: bisu mic', [_discordToggle]),
  'discord.deafen': ('Discord: deafen', [_discordToggle]),
  'discord.leave': ('Discord: keluar voice', []),
  'media.control': (
    'Kontrol media',
    [
      Field('app', 'Program', 'text', optional: true, initial: 'spotify', help: 'kosong = yang sedang aktif'),
      Field('op', 'Perintah', 'choice',
          options: {'toggle': 'Putar/jeda', 'next': 'Berikutnya', 'prev': 'Sebelumnya', 'play': 'Putar', 'pause': 'Jeda'},
          initial: 'toggle'),
    ]
  ),
  'obs.stream': ('OBS: streaming', [_startStop]),
  'obs.record': ('OBS: rekaman', [_startStop]),
  'obs.scene': ('OBS: pindah scene', [Field('name', 'Nama scene', 'text')]),
  'obs.source': (
    'OBS: tampil/sembunyi source',
    [Field('source', 'Nama source', 'text'), Field('scene', 'Scene (kosong = aktif)', 'text', optional: true)]
  ),
  'obs.mute': ('OBS: bisu audio', [Field('input', 'Nama input audio', 'text')]),
  'macro.run': (
    'Macro',
    [Field('again', 'Ditekan lagi saat masih berjalan', 'choice', options: {'stop': 'Hentikan macro ini'}, optional: true)]
  ),
  'macro.stop': ('Hentikan semua macro', []),
  'text.type': (
    'Ketik teks',
    [
      Field('text', 'Teks', 'multiline'),
      Field('enter', 'Tekan Enter di akhir', 'choice', options: {true: 'Ya'}, optional: true),
    ]
  ),
  'system.power': (
    'Daya PC',
    [
      Field('op', 'Perintah', 'choice',
          options: {
            'lock': 'Kunci layar',
            'sleep': 'Tidur',
            'shutdown': 'Matikan (10 detik)',
            'restart': 'Mulai ulang (10 detik)',
            'cancel': 'Batalkan mati/mulai ulang',
          },
          initial: 'lock',
          help: 'Izinkan dulu "Daya" untuk HP ini di aplikasi PC.'),
    ]
  ),
  'toggle': ('Dua keadaan', []),
  'dial': (
    'Kenop volume',
    [
      Field('target', 'Sasaran', 'choice',
          options: {'master': 'Volume utama', 'mic': 'Mikrofon', 'app': 'Satu aplikasi'}, initial: 'master'),
      Field('app', 'Nama program (untuk satu aplikasi)', 'text', optional: true, help: 'contoh: spotify.exe'),
      Field('step', 'Besar tiap geser (1-25)', 'int', initial: 5),
    ]
  ),
  'nowplaying': (
    'Sedang diputar',
    [Field('app', 'Program', 'text', optional: true, initial: 'spotify', help: 'kosong = yang sedang aktif')]
  ),
  'monitor': (
    'Monitor PC',
    [Field('what', 'Tampilkan', 'choice', options: {'cpu': 'CPU', 'ram': 'RAM'}, initial: 'cpu')]
  ),
  'clock': ('Jam', []),
  'timer': ('Timer hitung mundur', [Field('seconds', 'Lama (detik)', 'int', initial: 300)]),
  'stopwatch': ('Stopwatch', []),
  'counter': ('Penghitung', []),
  'profile': ('Ganti profil', [Field('profile', 'Profil', 'profile')]),
  'random': ('Acak: pilih satu langkah', []),
  'page.step': (
    'Halaman berikut/sebelum',
    [Field('direction', 'Arah', 'choice', options: {1: 'Berikutnya', -1: 'Sebelumnya'}, initial: 1)]
  ),
  'screen.off': ('Redupkan layar HP', []),
  'screen.brightness': (
    'Kecerahan layar HP',
    [
      Field('level', 'Kecerahan', 'choice',
          options: {-1: 'Ikut pengaturan HP', 100: '100%', 60: '60%', 30: '30%', 5: '5%'}, initial: 60)
    ]
  ),
  'wheel': ('Roda aksi', []),
  'folder': ('Folder', []),
  'page': ('Pindah halaman', [Field('page', 'Halaman', 'page')]),
};

/// Control words that only exist inside a macro.
const _controls = <String, (String, List<Field>)>{
  'delay': ('Jeda', [Field('ms', 'Lama (milidetik)', 'int', initial: 500)]),
  'repeat': ('Ulangi', [Field('times', 'Berapa kali (1-100)', 'int', initial: 2)]),
  'if': (
    'Jika',
    [
      Field('app', 'Program aktif adalah', 'text', optional: true, help: 'contoh: obs64.exe'),
      Field('var', 'atau variabel', 'text', optional: true),
      Field('equals', 'bernilai', 'text', optional: true),
    ]
  ),
  'set': ('Set variabel', [Field('name', 'Nama', 'text'), Field('value', 'Nilai', 'text', optional: true)]),
  'stop': ('Berhenti', []),
};

const _notInMacro = {
  'trackpad', 'folder', 'page', 'macro.run', 'macro.stop', 'toggle', 'dial', 'nowplaying', 'monitor', 'clock', //
  'timer', 'stopwatch', 'counter', 'profile', 'random', 'page.step', 'screen.off', 'screen.brightness', 'wheel',
};

final macroActions = <String, (String, List<Field>)>{
  ..._controls,
  for (final e in buttonActions.entries)
    if (!_notInMacro.contains(e.key)) e.key: e.value,
};

/// More than this and the circle gets too crowded to hit.
const maxWheel = 8;

/// Held for as long as the finger is on the button.
const holdActions = {'key.hold', 'mouse.hold', 'sound.hold'};

Map<String, dynamic> initialArgs(String action) => {
      for (final f in (buttonActions[action] ?? macroActions[action])?.$2 ?? const <Field>[])
        if (f.initial != null) f.name: f.initial,
    };

/// A message for the first thing that is missing, or null if the form is complete.
String? missing(String action, Map<String, dynamic> args) {
  for (final f in (buttonActions[action] ?? macroActions[action])?.$2 ?? const <Field>[]) {
    final value = args[f.name];
    if (!f.optional && (value == null || '$value'.isEmpty)) return 'Isi "${f.label}" dulu.';
  }
  if (action == 'audio.set') {
    if (!['mute', 'delta', 'volume'].any(args.containsKey)) return 'Pilih bisu, naik/turun, atau set volume.';
    if (args['target'] == 'app' && !args.containsKey('app')) return 'Isi nama programnya.';
  }
  if (action == 'sound.queue' && args['op'] == 'add' && args['id'] == null) return 'Pilih suaranya.';
  if (action == 'if' && args['app'] == null && args['var'] == null) return 'Isi program aktif atau variabel.';
  if (action == 'macro.run' && (args['steps'] as List? ?? const []).isEmpty) return 'Tambahkan langkah macro.';
  if (action == 'random' && (args['steps'] as List? ?? const []).isEmpty) return 'Tambahkan pilihan langkahnya.';
  if (action == 'wheel') {
    final count = (args['steps'] as List? ?? const []).length;
    if (count < 2 || count > maxWheel) return 'Isi roda 2 sampai $maxWheel pilihan.';
  }
  if (action == 'toggle' && ['on', 'off'].any((k) => (args[k] as List? ?? const []).isEmpty)) {
    return 'Isi langkah untuk kedua keadaan.';
  }
  if (action == 'dial') {
    if (args['target'] == 'app' && !args.containsKey('app')) return 'Isi nama programnya.';
    final step = args['step'] as int;
    if (step < 1 || step > 25) return 'Besar geser harus 1 sampai 25.';
  }
  if (action == 'timer') {
    final seconds = args['seconds'] as int;
    if (seconds < 1 || seconds > 86400) return 'Lama timer 1 sampai 86400 detik.';
  }
  return null;
}

/// One line that tells macro steps apart.
String describe(Map<String, dynamic> step) {
  final action = '${step['action']}';
  final spec = macroActions[action];
  final args = Map<String, dynamic>.from(step['args'] as Map? ?? const {});
  final detail = [
    for (final f in spec?.$2 ?? const <Field>[])
      if (args[f.name] != null && f.kind != 'app' && f.kind != 'sound' && f.kind != 'device')
        f.options[args[f.name]] ?? '${args[f.name]}'
  ].join(' · ');
  return detail.isEmpty ? spec?.$1 ?? action : '${spec?.$1 ?? action}: $detail';
}
