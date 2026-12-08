### User Real
<pre><code>sudo cp -n /usr/local/sbin/sanggar-ui /root/backup_sc_ori/sanggar-ui.bak 2>/dev/null
python3 -c '
p = "/usr/local/sbin/sanggar-ui"
s = open(p).read()
s = s.replace(
    "C_M=$(grep -c \"^### \" /etc/xray/config.json 2>/dev/null | head -n1 | tr -d '\''[:space:]'\''); [ -z \"$C_M\" ] && C_M=0",
    "C_M=$(grep \"^### \" /etc/xray/config.json 2>/dev/null | awk '\''{print $2}'\'' | sort -u | wc -l | tr -d '\''[:space:]'\''); [ -z \"$C_M\" ] && C_M=0"
)
s = s.replace(
    "C_L=$(grep -c \"^#& \" /etc/xray/config.json 2>/dev/null | head -n1 | tr -d '\''[:space:]'\''); [ -z \"$C_L\" ] && C_L=0",
    "C_L=$(grep \"^#& \" /etc/xray/config.json 2>/dev/null | awk '\''{print $2}'\'' | sort -u | wc -l | tr -d '\''[:space:]'\''); [ -z \"$C_L\" ] && C_L=0"
)
s = s.replace(
    "C_R=$(grep -c \"^#! \" /etc/xray/config.json 2>/dev/null | head -n1 | tr -d '\''[:space:]'\''); [ -z \"$C_R\" ] && C_R=0",
    "C_R=$(grep \"^#! \" /etc/xray/config.json 2>/dev/null | awk '\''{print $2}'\'' | sort -u | wc -l | tr -d '\''[:space:]'\''); [ -z \"$C_R\" ] && C_R=0"
)
open(p, "w").write(s)
'
chmod +x /usr/local/sbin/sanggar-ui
cp -f /usr/local/sbin/sanggar-ui /usr/bin/welcome 2>/dev/null
cp -f /usr/local/sbin/sanggar-ui /usr/local/sbin/welcome 2>/dev/null

</code></pre>

### INSTALL SANGGAR PREMIUM UI
<pre><code>curl -sL https://raw.githubusercontent.com/sanggarp1234-cyber/sangg4r-ui/main/install.sh | bash
</code></pre>

### PERBAIKAN BANNER MENEMPEL & SINKRON PATH
<pre><code>sed -i '/welcome/d' ~/.bashrc /etc/profile 2>/dev/null && mkdir -p /etc/sanggar_ui && echo "1" > /etc/sanggar_ui/theme && for d in /usr/local/sbin /usr/bin /usr/local/bin; do [ -d "$d" ] && cp -f /usr/local/sbin/menu "$d/menu" 2>/dev/null && cp -f /usr/local/sbin/sanggar-ui "$d/welcome" 2>/dev/null && chmod +x "$d/menu" "$d/welcome" 2>/dev/null; done && menu
</code></pre>

### RESTORE TAMPILAN BAWAAN ASLI
<pre><code>echo "0" > /etc/sanggar_ui/theme && for f in welcome menu m-ssh m-xray m-tro m-ssr m-noobz; do [ -f "/root/backup_sc_ori/$f.bak" ] && cp -f "/root/backup_sc_ori/$f.bak" "/usr/local/sbin/$f" 2>/dev/null; done && menu
</code></pre>

### TESTED ON OS
- UBUNTU 20.04 / 22.04 / 24.04
- DEBIAN 10 / 11 / 12

### FITUR TAMBAHAN
- 10 tema & layout dinamis (ganti tema via menu [13])
- Sub-menu terpisah (SSH & OpenVPN, VMess & VLESS, Trojan Xray, Shadowsocks-R, NoobzVPN)
- Auto backup script bawaan ke /root/backup_sc_ori/
- Helper sanggar-box & sinkronisasi path otomatis
- Kompatibel dengan Xray, HAProxy, dan Nginx
- Support domain wildcard *.id-cloud.sangarz.my.id
- Order & support Sanggar Premium (WA: 0831-0066-1823)

### PILIHAN TEMA (01 - 10)
```
- 01 : Bento Matrix
- 02 : Split Tactical HUD
- 03 : Minimalist Clean CLI
- 04 : Neofetch Shield
- 05 : Compact Ribbon Card
- 06 : Cyberpunk Neon
- 07 : ROG Gaming Turbo
- 08 : Linux Systemctl Tree
- 09 : Retro Arcade Pixel
- 10 : Ultra Minimal One-Line
```

### SUB-MENU COMMAND
```
- menu
- m-ssh
- m-xray
- m-tro
- m-ssr
- m-noobz
- welcome
```
