# Rencana fitur (PRD v1.2, MVP)

Urutan dari user (2026-12-06): semua fitur dulu, lalu UI, lalu uji sambungan HP dan PC.
UI sementara dibuat polos. Tanda [x] = kode selesai, belum tentu teruji di perangkat asli.

- [x] 1. Input: tahan tombol, ulang, gerak mouse; dilepas otomatis saat koneksi putus
- [x] 2. Macro: jeda, ulang, kondisi, variabel, stop, abaikan galat; maks 1000 aksi / 10 menit / 5 tingkat / 100 ulang
- [x] 3. Audio: master, mikrofon, per aplikasi, pilih perangkat keluaran/masukan
- [x] 4. Soundboard: mp3/wav/ogg/flac/m4a, main/jeda/stop/loop/toggle/tahan, antrean, fade, volume, perangkat keluaran, monitor
- [x] 5. Profil manual dan otomatis (HP menanyakan aplikasi aktif; profil disimpan bersama deck)
- [x] 6. Integrasi: OBS (obs-websocket v5), Spotify (kontrol media Windows), Discord (keybind global; tidak ada API publik)
- [x] 7. Tutup aplikasi, izin per perangkat, layar audit log, backup/restore dan import/export
- [x] 8. Penemuan PC otomatis (mDNS)
- [x] 9. Ikon dari gambar sendiri

## Belum diuji di perangkat asli

Tombol/mouse sungguhan, ubah volume/perangkat, bunyi soundboard, OBS asli, mDNS, pilih gambar, HP user.

## Belum dibuat

Status pemutaran media di HP (PC sudah punya `media.status`), batalkan satu macro saja (stop menghentikan semua),
putuskan perangkat tanpa mencabut dan status online, pengaturan ukuran/latar tombol, log diagnostik, autostart,
installer, tanda tangan rilis, fitur pasca-MVP PRD.

Di luar jangkauan: routing audio per aplikasi (Windows tidak punya API publik).
Jangan menggerakkan mouse/keyboard, mengubah volume, atau membunyikan audio di PC user saat tes.
