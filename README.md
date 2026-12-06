# Jevallene Deck

HP Android sebagai control deck untuk PC Windows. Spesifikasi: `../Jevallene_Deck_PRD_v1.2.md`, protokol: `PROTOCOL.md`.

## Pakai

1. PC: keluar dari versi lama lewat tray, lalu jalankan `dist/JevalleneDeck-0.14.exe`. Saat Windows Firewall bertanya, izinkan untuk jenis jaringan yang sedang aktif (sebaiknya jaringan rumah diset Private, lalu izinkan Private saja).
2. HP: pasang `dist/JevalleneDeck-arm64.apk` (satu Wi-Fi dengan PC).
3. Di PC tekan **Tampilkan QR**, di HP tekan **Pindai QR**.
4. Tambah aplikasi/folder/URL di bagian "Yang boleh dibuka dari HP" agar bisa dijadikan tombol. Shortcut di Desktop bisa dipilih lewat "Ambil dari Desktop" lalu tekan Tambah; tombolnya di HP memakai logo aplikasi itu.

Menutup jendela PC hanya menyembunyikannya ke system tray. Data PC ada di `%APPDATA%\Jevallene Deck`.

## Sudah ada

Pairing QR/PIN, TLS dengan sertifikat yang dipin, cabut perangkat, rate limit, reconnect otomatis, penemuan PC
otomatis, IP manual, banyak halaman, system tray.

- Input: shortcut, tahan tombol, ulang, klik/tahan/scroll/gerak mouse, trackpad, buka/tutup aplikasi (allowlist).
- Macro: langkah berurutan dengan jeda, ulang, kondisi, variabel.
- Audio: volume utama, mikrofon, per aplikasi, ganti perangkat.
- Soundboard di HP: ketuk untuk memutar, ketuk lagi untuk mengulang dari awal (tidak menumpuk); tekan lama untuk "Hentikan". Di aplikasi PC pakai "Pilih file suara", "Pilih folder", atau seret ke jendela; "Tes" memutarnya di PC (tekan lagi untuk berhenti). Kirim ke mikrofon perlu VB-CABLE (pasang sendiri); aplikasi menunjukkan apakah sudah terdeteksi dan langkahnya.
- OBS: aktifkan WebSocket server di OBS, isi port dan password di aplikasi PC.
- Spotify lewat kontrol media Windows. Discord: bisu mic, deafen, dan keluar voice langsung lewat RPC Discord (tanpa keybind, jalan di game apa pun). Setup sekali di aplikasi PC, bagian Discord: buat aplikasi di discord.com/developers, tempel Client ID dan Secret, lalu Hubungkan.
- Profil manual/otomatis, ikon gambar sendiri.
- Di PC: izin per perangkat, log aktivitas, backup/restore (ke `Documents\Jevallene Deck`).
- Ketik teks otomatis; kunci, tidurkan, restart, atau matikan PC. Izin **Daya** mati secara bawaan: centang per HP
  di "Perangkat tepercaya".
- Tombol hidup: status bisu/streaming/rekam, CPU, RAM, judul lagu, jam, timer, stopwatch, hitungan.
- Tombol dua keadaan (toggle), kenop volume (putar melingkar; di halaman Microphone, Audio, Media bisa dipilih Kenop atau Tombol), tombol pindah profil, dan daftar tombol siap pakai.
- Tampilan gaya kaca (glass) di HP dan PC.
- Halaman siap pakai Discord, Spotify, YouTube (otomatis ada), serta Zoom, Google Meet, Teams, Game, VS Code, VLC, PowerPoint (Tambah halaman). Shortcut mengikuti bawaan aplikasinya; cek di Discord dengan Ctrl+/.
  Sebagian besar shortcut aplikasi hanya sampai bila jendela aplikasinya sedang di depan. Tombol Discord tahan bicara (F13), tahan bisu (F14), prioritas (F15), dan mode streamer (F16) masih memakai keybind: isi tombol yang sama di Discord, Settings, System, Custom Keybinds.
- Satu tombol bisa punya aksi tambahan saat diketuk dua kali dan saat ditahan (atur di Ubah tombol; kalau sudah
  punya aksi tahan, ubah tombolnya lewat Mode ubah).
- Tombol acak, halaman berikut/sebelum, redupkan layar HP, tombol pindah jendela antar monitor.
- Shortcut mengenali tanda baca `- = , . ; / [ ] \ '` dan backtick.
- Tahan tombol lalu pilih "Sematkan di semua halaman" (maksimal 5). Tahan tombol sematan untuk melepasnya.
- Roda aksi: satu tombol berisi 2 sampai 8 pilihan. Contoh siap pakai: "Roda jendela".
- Titik hijau di tombol aplikasi berarti programnya punya jendela terbuka di PC.
- Centang "Jalankan saat Windows menyala" di aplikasi PC; buka lagi lewat ikon tray. Centang ulang setelah ganti versi.
- "Atur tombol" di aplikasi PC: seret untuk memindahkan atau menukar, klik untuk ubah label/warna/hapus, klik + untuk menambah. HP ikut berubah sendiri.
- "Ekspor halaman" dan "Impor halaman" membagikan satu halaman sebagai file. Impor hanya file yang kamu percaya.
- Macro bisa diatur "Hentikan macro ini" saat ditekan lagi. Tombol "Kecerahan layar HP" hanya berlaku selama aplikasi di depan.
- Aplikasi, folder, dan file cadangan juga bisa dipilih lewat tombol "Pilih", tanpa mengetik path.

Tampilan deck seperti Stream Deck: grid tetap 3×2 / 5×3 / 8×4 (dibalik saat HP tegak) dengan slot kosong,
ikon dan warna per tombol, efek tekan dengan tanda berhasil/gagal, folder dengan tombol Kembali,
layar penuh dan tetap menyala.

- Ketuk slot kosong: pilih tombol siap pakai atau buat sendiri.
- Tahan lalu lepas di tempat: Ubah, Duplikat, Hapus.
- Tahan lalu seret: pindah (tukar bila slot sudah terisi).
- Panah di samping judul atau geser kiri/kanan: ganti halaman (di halaman Trackpad hanya panah).
- Tiap halaman punya jenis: Tombol (grid), Microphone, Audio, Media, Soundboard, OBS Studio, Trackpad. Tambah halaman
  lewat ikon pengaturan.
 Ikon pengaturan di kanan atas: profil, mode ubah, halaman, ukuran grid.

## Belum ada

Lihat `FEATURES.md`. APK masih memakai kunci debug; belum ada installer dan autostart.

## Build dan tes

Rust dan Flutter ada di `D:\dev`.

```powershell
cd windows; cargo test; cargo build --example headless; cargo build --release --features tauri/custom-protocol
```

```powershell
cd android; flutter test; flutter build apk --release --split-per-abi
```

`flutter test` memerlukan `headless.exe` dari perintah pertama.
