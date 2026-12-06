# Rencana fitur (PRD v1.2, MVP)

Urutan dari user (2026-12-06): semua fitur dulu, lalu UI, lalu uji sambungan HP dan PC.
Tanda [x] = kode selesai, belum tentu teruji di perangkat asli.

- [x] 1. Input: tahan tombol, ulang, gerak mouse; dilepas otomatis saat koneksi putus
- [x] 2. Macro: jeda, ulang, kondisi, variabel, stop, abaikan galat; maks 1000 aksi / 10 menit / 5 tingkat / 100 ulang
- [x] 3. Audio: master, mikrofon, per aplikasi, pilih perangkat keluaran/masukan
- [x] 4. Soundboard: mp3/wav/ogg/flac/m4a, main (tekan lagi = ulang dari awal)/jeda/stop/loop/toggle/tahan, antrean, fade, volume, perangkat keluaran, monitor
- [x] 5. Profil manual dan otomatis (HP menanyakan aplikasi aktif; profil disimpan bersama deck)
- [x] 6. Integrasi: OBS (obs-websocket v5), Spotify (kontrol media Windows), Discord (bisu mic, deafen, keluar voice lewat RPC lokal; sisanya keybind global)
- [x] 7. Tutup aplikasi, izin per perangkat, layar audit log, backup/restore dan import/export
- [x] 8. Penemuan PC otomatis (mDNS)
- [x] 9. Ikon dari gambar sendiri; tombol buka/tutup aplikasi memakai logo asli aplikasinya dari PC
- [x] 10. Ketik teks, daya PC (izin mati secara bawaan), CPU/RAM
- [x] 11. Tombol hidup, toggle, kenop, widget waktu, status media, daftar tombol siap pakai
- [x] 12. UI gaya kaca di HP dan PC
- [x] 14. Tombol acak, ketuk dua kali dan tahan per tombol, halaman berikut/sebelum, redupkan layar HP, tombol
  jendela/monitor, tanda baca di shortcut, tambah satu folder suara sekaligus
- [x] 20. Tombol sematan di semua halaman, tanda aplikasi sedang berjalan, roda aksi, jalan otomatis saat Windows menyala
- [x] 21. Atur tombol dari PC (seret dan lepas), ekspor/impor halaman, kecerahan layar HP, status HP tersambung,
  tekan lagi untuk menghentikan satu macro
- [x] 13. Halaman berjenis (Microphone, Audio, Media, Soundboard, OBS, Trackpad) dengan judul, panah, dan titik

## Dibandingkan Stream Deck (belum ada)

Plugin dan Marketplace (ribuan integrasi pihak ketiga). Editor di PC belum bisa membuat macro, roda, folder,
halaman baru, atau mengatur sematan (masih dari HP).

## Belum diuji di perangkat asli

Tombol/mouse sungguhan, ubah volume/perangkat, bunyi soundboard, OBS asli, mDNS, pilih gambar, ketik teks, daya PC, HP user.

## Belum dibuat

Putuskan perangkat tanpa mencabut (HP akan langsung menyambung lagi), pengaturan ukuran/latar tombol, log diagnostik,
installer, tanda tangan rilis, fitur pasca-MVP PRD.

Di luar jangkauan: routing audio per aplikasi (Windows tidak punya API publik).
Jangan menggerakkan mouse/keyboard, mengubah volume, atau membunyikan audio di PC user saat tes.
