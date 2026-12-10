### Install Core Server (SSH-WS & Xray VMess/VLESS)
```bash
apt update && apt install -y wget && wget -qO core.sh [https://raw.githubusercontent.com/sanggarp1234-cyber/sangg4r-ui/main/core.sh](https://raw.githubusercontent.com/sanggarp1234-cyber/sangg4r-ui/main/core.sh) && bash core.sh
```


# ⚡ SANGGAR PREMIUM UI — LITE-NEXUS Edition

Tampilan antarmuka (*Terminal UI*) ringan bertema **Gradient Cyan-Pink (`LITE-NEXUS`)** untuk manajemen server tunneling VPS (SSH, OpenVPN, Xray VMess, VLESS, Trojan, Shadowsocks-R, dan NoobzVPN).

---

## ✨ Fitur Utama
- **Ultra-Ringan & Cepat (Zero Lag):** Menggunakan cache info jaringan (`/etc/sanggar-net.cache`) dan pembacaan `/proc/loadavg` sehingga terbuka instan tanpa membebani CPU maupun RAM.
- **Visual Modern Cyan-Pink:** Dilengkapi *block progress bar* real-time untuk CPU, RAM, dan Disk, status service aktif (`●`), statistik *traffic* harian/bulanan (`vnstat`), serta penghitung akun aktif otomatis.
- **Aman untuk Sistem & SC Asli:** Hanya memperbarui tampilan dashboard & sub-menu tanpa mengubah konfigurasi inti (`xray`, `haproxy`, `nginx`, `dropbear`, `ssh`) maupun database akun.
- **Auto-Backup Bawaan:** Otomatis mencadangkan skrip asli VPS ke `/root/backup_sc_ori/` sebelum pemasangan.

---

## 🚀 Cara Instalasi (1x Paste)

Jalankan perintah berikut sebagai `root` di terminal VPS kamu:

```bash
bash <(curl -sL [https://raw.githubusercontent.com/sanggarp1234-cyber/sangg4r-ui/main/install.sh](https://raw.githubusercontent.com/sanggarp1234-cyber/sangg4r-ui/main/install.sh))
