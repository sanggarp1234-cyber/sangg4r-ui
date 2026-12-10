#!/bin/bash
export DEBIAN_FRONTEND=noninteractive
read -p " Subdomain VPS: " DOMAIN
[ -z "$DOMAIN" ] && echo "Domain kosong!" && exit 1

timedatectl set-timezone Asia/Jakarta
apt-get update -y && apt-get install -y curl wget socat cron vnstat jq uuid-runtime python3 nginx dropbear ufw
mkdir -p /etc/sanggar/ssh /etc/sanggar/xray /etc/xray /var/log/xray
echo "$DOMAIN" > /etc/xray/domain && echo "$DOMAIN" > /root/domain

IPVPS=$(curl -s4 --max-time 4 ifconfig.me || hostname -I | awk '{print $1}')
ISP=$(curl -s4 --max-time 4 ipinfo.io/org | cut -d' ' -f2-)
echo -e "IPVPS=\"$IPVPS\"\nISP=\"${ISP:-Cloud VPS}\"" > /etc/sanggar-net.cache

cat << 'DB' > /etc/default/dropbear
NO_START=0
DROPBEAR_PORT=143
DROPBEAR_EXTRA_ARGS="-p 109"
DROPBEAR_BANNER="/etc/issue.net"
DROPBEAR_RECEIVE_WINDOW=65536
DB

cat << 'BNR' > /etc/issue.net
<br> <font color='#06A116'>  </font>
</font><p style="text-align:center">
<br><fg><font color='#06A116'><n> 🇮🇩 PT Karya Anak Bangsa

<br>
<br>Update  : https://www.sanggarr.my.id/<br>
 <b>
<br>☣ S A N G G A R   -   P R E M I U M ☣</b></font>
<br>
<big><big><big><big><big><big><big><big><big><big> 🚀<br><small><small><small><small><small><small><small><small><small><small><small><small><br></font><font color='#FF0000'> Silahkan gunakan dengan bijak & bermanfaat bro !<br>

<br>Config ini akan eror kapan saja !<br>

<br>Terimakasih sudah menjadi langganan kami :) <br>

<br><small><small></font>© copyright sgp group 2016
BNR

grep -qxF '/bin/false' /etc/shells || echo '/bin/false' >> /etc/shells
systemctl enable dropbear && systemctl restart dropbear

cat << 'PYWS' > /usr/local/bin/ws-ssh.py
#!/usr/bin/env python3
import socket, threading, select
RES = b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n'
def fwd(s, d):
    try:
        while True:
            r, _, _ = select.select([s, d], [], [], 60)
            if not r: break
            for x in r:
                b = x.recv(8192)
                if not b: return
                (d if x is s else s).sendall(b)
    except Exception: pass
    finally: s.close(); d.close()
def hdl(c):
    try:
        if not c.recv(4096): c.close(); return
        c.sendall(RES)
        fwd(c, socket.create_connection(('127.0.0.1', 143), timeout=10))
    except Exception: c.close()
srv = socket.socket()
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(('127.0.0.1', 8080)); srv.listen(256)
while True:
    c, _ = srv.accept()
    threading.Thread(target=hdl, args=(c,), daemon=True).start()
PYWS
chmod +x /usr/local/bin/ws-ssh.py

cat << 'SVC' > /etc/systemd/system/ws.service
[Unit]
Description=Sanggar WS
After=network.target dropbear.service
[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/ws-ssh.py
Restart=always
[Install]
WantedBy=multi-user.target
SVC
systemctl daemon-reload && systemctl enable ws && systemctl restart ws

bash -c "$(curl -L https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
touch /var/log/xray/access.log /var/log/xray/error.log && chown -R nobody:nogroup /var/log/xray
UID0=$(uuidgen)
cat << XCFG > /usr/local/etc/xray/config.json
{
  "log": {"access": "/var/log/xray/access.log", "error": "/var/log/xray/error.log", "loglevel": "warning"},
  "inbounds": [
    {"listen": "127.0.0.1", "port": 10001, "protocol": "vmess", "settings": {"clients": [{"id": "$UID0", "alterId": 0, "email": "default"}]}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/vmess"}}},
    {"listen": "127.0.0.1", "port": 10002, "protocol": "vless", "settings": {"clients": [{"id": "$UID0", "email": "default"}], "decryption": "none"}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/vless"}}}
  ],
  "outbounds": [{"protocol": "freedom"}]
}
XCFG
ln -sf /usr/local/etc/xray/config.json /etc/xray/config.json
systemctl enable xray && systemctl restart xray

systemctl stop nginx
curl -s https://get.acme.sh | sh -s email=admin@${DOMAIN}
/root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
/root/.acme.sh/acme.sh --issue -d "$DOMAIN" --standalone --keylength ec-256 --force
/root/.acme.sh/acme.sh --install-cert -d "$DOMAIN" --ecc --fullchain-file /etc/xray/xray.crt --key-file /etc/xray/xray.key
chmod 644 /etc/xray/xray.crt && chmod 600 /etc/xray/xray.key

rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf
cat << NGX > /etc/nginx/conf.d/sanggar.conf
server {
    listen 80; listen [::]:80; listen 443 ssl http2; listen [::]:443 ssl http2;
    server_name ${DOMAIN};
    ssl_certificate /etc/xray/xray.crt; ssl_certificate_key /etc/xray/xray.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    location / { proxy_pass http://127.0.0.1:8080; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; proxy_read_timeout 86400; }
    location /vmess { proxy_pass http://127.0.0.1:10001; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; proxy_read_timeout 86400; }
    location /vless { proxy_pass http://127.0.0.1:10002; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; proxy_read_timeout 86400; }
}
NGX
nginx -t && systemctl enable nginx && systemctl restart nginx && systemctl enable vnstat && systemctl restart vnstat

cat << 'EOF' > /usr/local/sbin/add-ssh
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null; DOM=$(cat /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(hostname -I | awk '{print $1}')
if [ -n "$1" ] && [ -n "$2" ] && [ -n "$3" ]; then U="$1"; P="$2"; D="$3"; else read -p " User: " U; read -p " Pass: " P; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$P" ] || [ -z "$D" ] && exit 1
CRT=$(date +"%d %b %Y %H:%M:%S WIB"); EXP=$(date -d "+${D} days" +"%Y-%m-%d"); EXPS=$(date -d "+${D} days" +"%d %b %Y 23:59:59 WIB")
useradd -e "$EXP" -s /bin/false -M "$U" && echo -e "${P}\n${P}" | passwd "$U" >/dev/null 2>&1
echo "${U}|${P}|${EXP}" > "/etc/sanggar/ssh/${U}.db"
clear; echo -e "\n SANGGAR PREMIUM - SSH ACCOUNT\n ------------------------------------------\n Host/Domain : $DOM ($IPVPS)\n Username    : $U | Password: $P\n Port        : 80 (WS), 443 (TLS), 143/109\n Dibuat      : $CRT\n Expired     : $EXPS ($D Hari)\n ------------------------------------------\n ${DOM}:80@${U}:${P}\n ------------------------------------------\n Payload WS  :\n GET / HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]\n ------------------------------------------\n"
EOF

cat << 'EOF' > /usr/local/sbin/trial-ssh
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null; DOM=$(cat /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(hostname -I | awk '{print $1}')
if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=60
U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"; P="1"
CRT=$(date +"%d %b %Y %H:%M:%S WIB"); EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXPF=$(date -d "+${MIN} minutes" +"%d %b %Y %H:%M:%S WIB"); EXPJ=$(date -d "+${MIN} minutes" +"%H:%M:%S WIB")
useradd -e "$EXP" -s /bin/false -M "$U" && echo -e "${P}\n${P}" | passwd "$U" >/dev/null 2>&1
echo "${U}|${P}|${EXP}" > "/etc/sanggar/ssh/${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "pkill -u $U; userdel -f $U; rm -f /etc/sanggar/ssh/${U}.db" >/dev/null 2>&1
clear; echo -e "\n SANGGAR PREMIUM - TRIAL SSH ($MIN MENIT)\n ------------------------------------------\n Host/Domain : $DOM ($IPVPS)\n Username    : $U | Password: $P\n Port        : 80 (WS), 443 (TLS), 143/109\n Dibuat      : $CRT\n Expired     : $EXPF (Habis $EXPJ)\n ------------------------------------------\n ${DOM}:80@${U}:${P}\n ------------------------------------------\n Payload WS  :\n GET / HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]\n ------------------------------------------\n"
EOF

cat << 'EOF' > /usr/local/sbin/del-ssh
#!/bin/bash
ls /etc/sanggar/ssh/*.db 2>/dev/null | xargs -n1 basename 2>/dev/null | sed 's/\.db$//'
read -p " User hapus: " U; pkill -u "$U" 2>/dev/null; userdel -f "$U" 2>/dev/null; rm -f "/etc/sanggar/ssh/${U}.db"; echo " [OK] Terhapus."
EOF

cat << 'EOF' > /usr/local/sbin/renew-ssh
#!/bin/bash
read -p " User: " U; read -p " Hari: " D
if [ -f "/etc/sanggar/ssh/${U}.db" ]; then
    IFS='|' read -r _ P CUR < "/etc/sanggar/ssh/${U}.db"; NEW=$(date -d "${CUR} +${D} days" +"%Y-%m-%d")
    chage -E "$NEW" "$U"; echo "${U}|${P}|${NEW}" > "/etc/sanggar/ssh/${U}.db"; echo " [OK] Exp: $NEW"
fi
EOF

cat << 'EOF' > /usr/local/sbin/cek-ssh
#!/bin/bash
ps -eo pid,args | grep -E 'dropbear|sshd:' | grep -vE 'grep|root@|-p 143'
EOF

cat << 'EOF' > /usr/local/sbin/member-ssh
#!/bin/bash
for f in /etc/sanggar/ssh/*.db; do [ -e "$f" ] || continue; cat "$f"; done
EOF

cat << 'EOF' > /usr/local/sbin/add-vmess
#!/bin/bash
DOM=$(cat /etc/xray/domain 2>/dev/null); CFG="/usr/local/etc/xray/config.json"
if [ -n "$1" ] && [ -n "$2" ]; then U="$1"; D="$2"; else read -p " User: " U; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$D" ] && exit 1
ID=$(uuidgen); CRT=$(date +"%d %b %Y %H:%M:%S WIB"); EXP=$(date -d "+${D} days" +"%Y-%m-%d"); EXPS=$(date -d "+${D} days" +"%d %b %Y 23:59:59 WIB")
jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vmess") | .settings.clients) += [{"id": $u, "alterId": 0, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray; echo "vmess|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vmess-${U}.db"
TLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"443\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"tls\",\"sni\":\"${DOM}\"}" | base64 -w 0)"
NTLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"80\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"none\"}" | base64 -w 0)"
clear; echo -e "\n VMESS WS ($U)\n Dibuat : $CRT\n Exp    : $EXPS ($D Hari)\n TLS:\n $TLS\n\n Non-TLS:\n $NTLS\n"
EOF

cat << 'EOF' > /usr/local/sbin/add-vless
#!/bin/bash
DOM=$(cat /etc/xray/domain 2>/dev/null); CFG="/usr/local/etc/xray/config.json"
if [ -n "$1" ] && [ -n "$2" ]; then U="$1"; D="$2"; else read -p " User: " U; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$D" ] && exit 1
ID=$(uuidgen); CRT=$(date +"%d %b %Y %H:%M:%S WIB"); EXP=$(date -d "+${D} days" +"%Y-%m-%d"); EXPS=$(date -d "+${D} days" +"%d %b %Y 23:59:59 WIB")
jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vless") | .settings.clients) += [{"id": $u, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray; echo "vless|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vless-${U}.db"
TLS="vless://${ID}@${DOM}:443?path=%2Fvless&security=tls&encryption=none&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="vless://${ID}@${DOM}:80?path=%2Fvless&security=none&encryption=none&host=${DOM}&type=ws#${U}"
clear; echo -e "\n VLESS WS ($U)\n Dibuat : $CRT\n Exp    : $EXPS ($D Hari)\n TLS:\n $TLS\n\n Non-TLS:\n $NTLS\n"
EOF

cat << 'EOF' > /usr/local/sbin/trial-vmess
#!/bin/bash
DOM=$(cat /etc/xray/domain 2>/dev/null); CFG="/usr/local/etc/xray/config.json"
if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=60
U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"; ID=$(uuidgen)
CRT=$(date +"%d %b %Y %H:%M:%S WIB"); EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXPF=$(date -d "+${MIN} minutes" +"%d %b %Y %H:%M:%S WIB"); EXPJ=$(date -d "+${MIN} minutes" +"%H:%M:%S WIB")
jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vmess") | .settings.clients) += [{"id": $u, "alterId": 0, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray; echo "vmess|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vmess-${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "jq --arg u '$ID' '(.inbounds[].settings.clients) |= map(select(.id != \$u))' $CFG > /tmp/x.tmp && mv /tmp/x.tmp $CFG && rm -f /etc/sanggar/xray/vmess-${U}.db && systemctl restart xray" >/dev/null 2>&1
TLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"443\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"tls\",\"sni\":\"${DOM}\"}" | base64 -w 0)"
NTLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"80\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"none\"}" | base64 -w 0)"
clear; echo -e "\n TRIAL VMESS ($U | $MIN Menit)\n Dibuat : $CRT\n Exp    : $EXPF (Habis $EXPJ)\n TLS:\n $TLS\n\n Non-TLS:\n $NTLS\n"
EOF

cat << 'EOF' > /usr/local/sbin/trial-vless
#!/bin/bash
DOM=$(cat /etc/xray/domain 2>/dev/null); CFG="/usr/local/etc/xray/config.json"
if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=60
U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"; ID=$(uuidgen)
CRT=$(date +"%d %b %Y %H:%M:%S WIB"); EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXPF=$(date -d "+${MIN} minutes" +"%d %b %Y %H:%M:%S WIB"); EXPJ=$(date -d "+${MIN} minutes" +"%H:%M:%S WIB")
jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vless") | .settings.clients) += [{"id": $u, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray; echo "vless|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vless-${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "jq --arg u '$ID' '(.inbounds[].settings.clients) |= map(select(.id != \$u))' $CFG > /tmp/x.tmp && mv /tmp/x.tmp $CFG && rm -f /etc/sanggar/xray/vless-${U}.db && systemctl restart xray" >/dev/null 2>&1
TLS="vless://${ID}@${DOM}:443?path=%2Fvless&security=tls&encryption=none&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="vless://${ID}@${DOM}:80?path=%2Fvless&security=none&encryption=none&host=${DOM}&type=ws#${U}"
clear; echo -e "\n TRIAL VLESS ($U | $MIN Menit)\n Dibuat : $CRT\n Exp    : $EXPF (Habis $EXPJ)\n TLS:\n $TLS\n\n Non-TLS:\n $NTLS\n"
EOF

cat << 'EOF' > /usr/local/sbin/del-v2ray
#!/bin/bash
CFG="/usr/local/etc/xray/config.json"
for f in /etc/sanggar/xray/*.db; do [ -e "$f" ] || continue; cat "$f"; done
read -p " Tipe (vmess/vless): " P; read -p " User: " U; F="/etc/sanggar/xray/${P}-${U}.db"
if [ -f "$F" ]; then
    ID=$(awk -F'|' '{print $3}' "$F")
    jq --arg u "$ID" '(.inbounds[].settings.clients) |= map(select(.id != $u))' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
    rm -f "$F"; systemctl restart xray; echo " [OK] Terhapus."
fi
EOF

cat << 'EOF' > /usr/local/sbin/renew-v2ray
#!/bin/bash
read -p " Tipe (vmess/vless): " P; read -p " User: " U; read -p " Hari: " D; F="/etc/sanggar/xray/${P}-${U}.db"
if [ -f "$F" ]; then
    IFS='|' read -r _ _ ID CUR < "$F"; NEW=$(date -d "${CUR} +${D} days" +"%Y-%m-%d")
    echo "${P}|${U}|${ID}|${NEW}" > "$F"; echo " [OK] Exp: $NEW"
fi
EOF

cat << 'EOF' > /usr/local/sbin/cek-v2ray
#!/bin/bash
tail -n 300 /var/log/xray/access.log 2>/dev/null | grep "accepted" | awk '{print $NF, $3}' | sort -u
EOF

cat << 'EOF' > /usr/local/sbin/member-v2ray
#!/bin/bash
for f in /etc/sanggar/xray/*.db; do [ -e "$f" ] || continue; cat "$f"; done
EOF

cat << 'EOF' > /usr/local/sbin/fix-domain
#!/bin/bash
read -p " Domain Baru: " DOM; [ -z "$DOM" ] && exit 1
echo "$DOM" > /etc/xray/domain && echo "$DOM" > /root/domain
systemctl stop nginx
/root/.acme.sh/acme.sh --issue -d "$DOM" --standalone --keylength ec-256 --force
/root/.acme.sh/acme.sh --install-cert -d "$DOM" --ecc --fullchain-file /etc/xray/xray.crt --key-file /etc/xray/xray.key
chmod 644 /etc/xray/xray.crt && chmod 600 /etc/xray/xray.key
sed -i "s/server_name .*/server_name ${DOM};/" /etc/nginx/conf.d/sanggar.conf
nginx -t && systemctl restart nginx && systemctl restart xray && echo " [OK] Domain updated!"
EOF

cat << 'EOF' > /usr/local/sbin/fix-banner
#!/bin/bash
echo " Paste banner HTML lalu tekan Enter + Ctrl+D:"
TMP=$(mktemp); cat > "$TMP"
[ -s "$TMP" ] && mv "$TMP" /etc/issue.net && systemctl restart dropbear && echo " [OK] Banner updated!" || rm -f "$TMP"
EOF

cat << 'EOF' > /usr/local/sbin/xp
#!/bin/bash
NOW=$(date +%s)
for f in /etc/sanggar/ssh/*.db; do
    [ -e "$f" ] || continue; IFS='|' read -r U P E < "$f"; TS=$(date -d "$E" +%s 2>/dev/null)
    [ -n "$TS" ] && [ "$NOW" -ge "$TS" ] && pkill -u "$U" 2>/dev/null && userdel -f "$U" 2>/dev/null && rm -f "$f"
done
for f in /etc/sanggar/xray/*.db; do
    [ -e "$f" ] || continue; IFS='|' read -r P U ID E < "$f"; TS=$(date -d "$E" +%s 2>/dev/null)
    if [ -n "$TS" ] && [ "$NOW" -ge "$TS" ]; then
        jq --arg u "$ID" '(.inbounds[].settings.clients) |= map(select(.id != $u))' /usr/local/etc/xray/config.json > /tmp/x.tmp && mv /tmp/x.tmp /usr/local/etc/xray/config.json
        rm -f "$f"
    fi
done
systemctl restart xray 2>/dev/null
EOF

cat << 'EOF' > /usr/local/sbin/sanggar-ui
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; M='\033[35m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(cat /etc/xray/domain 2>/dev/null); RAM=$(free -m | awk '/Mem:/ {printf "%d/%dM", $3, $2}')
UP=$(uptime -p | sed 's/up //; s/ days/d/; s/ hours/h/; s/ minutes/m/; s/,//g')
VN=$(vnstat --oneline 2>/dev/null); TD=$(echo "$VN" | cut -d';' -f6)
YD=$(vnstat -d 2>/dev/null | awk '/\|/ && !/day|estimated|---/ {val=$3} END{print val}' | xargs)
SSH_C=$(ls /etc/sanggar/ssh/*.db 2>/dev/null | wc -l); XRAY_C=$(ls /etc/sanggar/xray/*.db 2>/dev/null | wc -l)
ON_SSH=$(ps -eo args | grep -E 'dropbear|sshd:' | grep -vE 'grep|root@|-p 143' | wc -l)
ON_XRAY=$(tail -n 300 /var/log/xray/access.log 2>/dev/null | grep "accepted" | awk '{print $NF}' | sort -u | wc -l)
st() { systemctl is-active --quiet "$1" 2>/dev/null && echo -e "${G}●${N}$2" || echo -e "${R}○${N}$2"; }
clear
echo -e "\n ${B}${C}SANGGAR VIP${N} ${D}|${N} ${UP}"
echo -e " ${D}HOST :${N} ${DOM} (${IPVPS})"
echo -e " ${D}SPEC :${N} RAM ${Y}${RAM}${N} ${D}|${N} ${ISP}"
echo -e " ${D}BW   :${N} Today ${G}${TD:-0B}${N} ${D}|${N} Yday ${M}${YD:-0B}${N}"
echo -e " ${D}USER :${N} On ${G}$((ON_SSH + ON_XRAY))${N} (SSH ${ON_SSH} • Xray ${ON_XRAY}) ${D}|${N} Acc ${C}$((SSH_C + XRAY_C))${N}"
echo -e " $(st dropbear DROP) $(st ws WS) $(st nginx NGX) $(st xray XRAY)"
echo -e " ${D}------------------------------------------${N}"
EOF
cp /usr/local/sbin/sanggar-ui /usr/bin/welcome
grep -qxF 'welcome' ~/.bashrc || echo 'welcome' >> ~/.bashrc

cat << 'EOF' > /usr/local/sbin/m-ssh
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -p " Enter..."; }
while true; do
    clear; echo -e "\n ${B}${C}SSH WEBSOCKET${N}\n ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Create Akun  ${C}[05]${N} Check Online\n ${C}[02]${N} Trial Akun   ${C}[06]${N} List Member\n ${C}[03]${N} Renew Akun   ${C}[07]${N} Clean Expired\n ${C}[04]${N} Delete Akun  ${R}[00]${N} Kembali\n ${D}------------------------------------------${N}"
    echo -ne " ${C}SSH ›${N} "; read o
    case $o in 1|01) clear; add-ssh; pr ;; 2|02) clear; trial-ssh; pr ;; 3|03) clear; renew-ssh; pr ;; 4|04) clear; del-ssh; pr ;; 5|05) clear; cek-ssh; pr ;; 6|06) clear; member-ssh; pr ;; 7|07) clear; xp; pr ;; 0|00) clear; exit 0 ;; esac
done
EOF

cat << 'EOF' > /usr/local/sbin/m-v2ray
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -p " Enter..."; }
while true; do
    clear; echo -e "\n ${B}${C}V2RAY (VMESS & VLESS)${N}\n ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Create VMess ${C}[05]${N} Renew Akun\n ${C}[02]${N} Trial VMess  ${C}[06]${N} Delete Akun\n ${C}[03]${N} Create VLESS ${C}[07]${N} Check Online\n ${C}[04]${N} Trial VLESS  ${C}[08]${N} List Member\n ${R}[00]${N} Kembali\n ${D}------------------------------------------${N}"
    echo -ne " ${C}V2Ray ›${N} "; read o
    case $o in 1|01) clear; add-vmess; pr ;; 2|02) clear; trial-vmess; pr ;; 3|03) clear; add-vless; pr ;; 4|04) clear; trial-vless; pr ;; 5|05) clear; renew-v2ray; pr ;; 6|06) clear; del-v2ray; pr ;; 7|07) clear; cek-v2ray; pr ;; 8|08) clear; member-v2ray; pr ;; 0|00) clear; exit 0 ;; esac
done
EOF

cat << 'EOF' > /usr/local/sbin/menu
#!/bin/bash
C='\033[36m'; Y='\033[33m'; R='\033[31m'; D='\033[90m'; N='\033[0m'
while true; do
    /usr/local/sbin/sanggar-ui
    echo -e " ${C}[01]${N} SSH WEBSOCKET  ${C}[05]${N} CLEAN EXPIRED\n ${C}[02]${N} VMESS & VLESS  ${C}[06]${N} RESTART SERVIS\n ${C}[03]${N} FIX DOMAIN     ${Y}[07]${N} REFRESH IP\n ${C}[04]${N} GANTI BANNER   ${R}[00]${N} KELUAR\n ${D}------------------------------------------${N}"
    echo -ne " ${C}Menu ›${N} "; read opt
    case $opt in 1|01) clear; m-ssh ;; 2|02) clear; m-v2ray ;; 3|03) clear; fix-domain; read -p " Enter..." ;; 4|04) clear; fix-banner; read -p " Enter..." ;; 5|05) clear; xp; sleep 1 ;; 6|06) systemctl restart dropbear ws nginx xray; sleep 1 ;; 7|07) rm -f /etc/sanggar-net.cache; sleep 1 ;; 0|00) clear; exit 0 ;; esac
done
EOF

chmod +x /usr/local/sbin/{add-ssh,trial-ssh,del-ssh,renew-ssh,cek-ssh,member-ssh,add-vmess,add-vless,trial-vmess,trial-vless,del-v2ray,renew-v2ray,cek-v2ray,member-v2ray,fix-domain,fix-banner,xp,sanggar-ui,m-ssh,m-v2ray,menu}
ln -sf /usr/local/sbin/menu /usr/bin/menu
ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 109/tcp && ufw allow 143/tcp && echo "y" | ufw enable
echo "0 0 * * * root /usr/local/sbin/xp >/dev/null 2>&1" > /etc/cron.d/sanggar-xp && systemctl restart cron
exec /usr/local/sbin/menu