# Instalasi `core.sh` di VPS

Panduan singkat untuk mengunduh dan menjalankan skrip `core.sh` dari GitHub langsung di terminal VPS.

## Prasyarat

- Akses SSH ke VPS (gunakan `sudo` jika bukan login sebagai `root`).
- Paket `curl` atau `wget` dan `bash` terpasang di sistem.
- URL **Raw** file `core.sh` (`raw.githubusercontent.com/.../core.sh`), bukan tautan halaman `/blob/`.

## Perintah Instalasi Cepat (One-Paste)

### Repository Publik

Menggunakan `wget`:

```bash
wget -O core.sh "https://raw.githubusercontent.com/<USERNAME>/<REPO>/<BRANCH>/core.sh" && chmod +x core.sh && bash core.sh
```

Atau menggunakan `curl`:

```bash
curl -fsSL "https://raw.githubusercontent.com/<USERNAME>/<REPO>/<BRANCH>/core.sh" -o core.sh && chmod +x core.sh && bash core.sh
```

### Repository Privat

Gunakan token akses GitHub (`PAT`) pada header permintaan `curl`:

```bash
curl -fsSL -H "Authorization: token <GITHUB_TOKEN>" "https://raw.githubusercontent.com/<USERNAME>/<REPO>/<BRANCH>/core.sh" -o core.sh && chmod +x core.sh && bash core.sh
```

## Pemeriksaan & Troubleshooting

- **Error karakter `\r` / baris Windows:** Jika skrip gagal dijalankan karena format baris `CRLF`, konversi ke `LF` terlebih dahulu:

  ```bash
  sed -i 's/\r$//' core.sh && bash core.sh
  ```

- **Keamanan & konfigurasi server:** Tinjau isi `core.sh` sebelum eksekusi penuh di server produksi agar tidak menimpa layanan atau konfigurasi yang sedang aktif.