# Sanggar Premium UI

Install tema Sanggar Premium (10 layout + sub-menu SSH, VMess/VLESS, Trojan, SSR, NoobzVPN):

```bash
bash <(curl -sL https://raw.githubusercontent.com/sanggarp1234-cyber/sangg4r-ui/main/install.sh)

# 1. Hapus pemanggilan welcome bawaan lama di .bashrc / /etc/profile (jika ada) agar tidak menempel di atas
sed -i '/welcome/d' ~/.bashrc /etc/profile 2>/dev/null

# 2. Set tema awal ke #1 agar tidak pakai template lama (#0)
echo "1" > /etc/sanggar_ui/theme

# 3. Sinkronkan menu & sanggar-ui ke semua folder path sistem
for d in /usr/local/sbin /usr/bin /usr/local/bin; do
    [ -d "$d" ] && cp -f /usr/local/sbin/menu "$d/menu" 2>/dev/null
    [ -d "$d" ] && cp -f /usr/local/sbin/sanggar-ui "$d/welcome" 2>/dev/null
    chmod +x "$d/menu" "$d/welcome" 2>/dev/null
done

# 4. Jalankan ulang menu
menu
