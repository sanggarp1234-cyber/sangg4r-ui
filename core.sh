#!/bin/bash
export DEBIAN_FRONTEND=noninteractive

# ==========================================================
# SANGGAR VIP - FULL SERVER INSTALLER & MANAGEMENT SCRIPT
# ==========================================================

read -p " Subdomain VPS: " DOMAIN
[ -z "$DOMAIN" ] && echo "Domain kosong!" && exit 1
if [[ ! "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; then
    echo "Format domain tidak valid!"; exit 1
fi

timedatectl set-timezone Asia/Jakarta
apt-get update -y && apt-get install -y curl wget socat cron vnstat jq uuid-runtime python3 nginx dropbear ufw iproute2 procps iptables openssl

chattr -i /usr/local/sbin/m-scan 2>/dev/null || true

# Bersihkan sisa SlowDNS lama jika ada (migrasi dari versi sebelumnya)
systemctl stop sanggar-slowdns slowdns dnstt server-sldns 2>/dev/null || true
systemctl disable sanggar-slowdns slowdns dnstt server-sldns 2>/dev/null || true
pkill -9 dnstt-server 2>/dev/null || true
rm -f /etc/systemd/system/sanggar-slowdns.service /etc/systemd/system/slowdns.service /etc/systemd/system/dnstt.service /usr/local/bin/dnstt-server /usr/local/sbin/setup-slowdns /usr/local/sbin/cek-slowdns /usr/local/sbin/m-slowdns
rm -rf /etc/sanggar/slowdns /etc/slowdns
iptables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || true
iptables -D INPUT -p udp --dport 5300 -j ACCEPT 2>/dev/null || true
ufw delete allow 5300/udp >/dev/null 2>&1 || true

mkdir -p /etc/sanggar/ssh /etc/sanggar/xray /etc/sanggar/lock /etc/xray /var/log/xray /var/lock /tmp
echo "$DOMAIN" > /etc/xray/domain && echo "$DOMAIN" > /root/domain

IPVPS=$(curl -4sS --max-time 4 ifconfig.me || hostname -I | awk '{print $1}')
ISP=$(curl -4sS --max-time 4 ipinfo.io/org | cut -d' ' -f2-)
echo -e "IPVPS=\"$IPVPS\"\nISP=\"${ISP:-Cloud VPS}\"" > /etc/sanggar-net.cache

# ==========================================================
# 1. KONFIGURASI DEFAULT TELEGRAM (BACKUP & DATA AKUN)
# ==========================================================
cat << 'CONF' > /etc/sanggar/tg-backup.conf
BACKUP_BOT_TOKEN="8550029904:AAFOt4cW4dKMj76yReU-hcJBIO2SaIlcRqQ"
BACKUP_CHAT_ID="7048071695"
AKUN_BOT_TOKEN=""
AKUN_CHAT_ID=""
AKUN_AUTO_NOTIF="1"
BOT_TOKEN="8550029904:AAFOt4cW4dKMj76yReU-hcJBIO2SaIlcRqQ"
CHAT_ID="7048071695"
CONF
chmod 600 /etc/sanggar/tg-backup.conf

# ==========================================================
# 2. DROPBEAR & BANNER SSH
# ==========================================================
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

# ==========================================================
# 3. WEBSOCKET PYTHON PROXY (PORT 8080 -> DROPBEAR 143 - SUPPORT ENHANCED)
# ==========================================================
cat << 'PYWS' > /usr/local/bin/ws-ssh.py
#!/usr/bin/env python3
import socket, threading, select

RES = b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n'
HTTP_PREFIX = (
    b'GET ', b'POST ', b'HEAD ', b'PUT ', b'PATCH ', b'DELETE ',
    b'OPTIONS ', b'CONNECT ', b'BMOVE ', b'PROPFIND ',
    b'HTTP/1.1 ', b'HTTP/1.0 ', b'Upgrade:', b'Connection:', b'Host:'
)

def is_http_line(data: bytes) -> bool:
    s = data.lstrip()
    return any(s.startswith(p) for p in HTTP_PREFIX)

def fwd(s, d):
    try:
        s.settimeout(None)
        d.settimeout(None)
        while True:
            r, _, _ = select.select([s, d], [], [], 300)
            if not r:
                break
            for x in r:
                b = x.recv(16384)
                if not b:
                    return
                target = d if x is s else s
                target.sendall(b)
    except Exception:
        pass
    finally:
        for k in (s, d):
            try:
                k.close()
            except Exception:
                pass

def hdl(c):
    dst = None
    try:
        c.settimeout(15)
        buf = b''
        while b'\r\n\r\n' not in buf and len(buf) < 16384:
            ch = c.recv(4096)
            if not ch:
                c.close()
                return
            buf += ch

        if b'\r\n\r\n' in buf:
            _, rem = buf.split(b'\r\n\r\n', 1)
        else:
            rem = b''

        dst = socket.create_connection(('127.0.0.1', 143), timeout=10)
        c.sendall(RES)

        if rem:
            for line in rem.splitlines(keepends=True):
                if not is_http_line(line):
                    dst.sendall(line)

        fwd(c, dst)
    except Exception:
        for k in (c, dst):
            if k:
                try:
                    k.close()
                except Exception:
                    pass

srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(('127.0.0.1', 8080))
srv.listen(256)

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

# ==========================================================
# 4. XRAY CORE, SSL ACME.SH & NGINX REVERSE PROXY
# ==========================================================
bash -c "$(curl -L https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
mkdir -p /var/log/xray /usr/local/etc/xray
touch /var/log/xray/access.log /var/log/xray/error.log
chown -R nobody:nogroup /var/log/xray
chmod 755 /var/log/xray
chmod 666 /var/log/xray/access.log /var/log/xray/error.log

UID0=$(uuidgen)
cat << XCFG > /usr/local/etc/xray/config.json
{
  "log": {"access": "/var/log/xray/access.log", "error": "/var/log/xray/error.log", "loglevel": "warning"},
  "inbounds": [
    {"listen": "127.0.0.1", "port": 10001, "protocol": "vmess", "settings": {"clients": [{"id": "$UID0", "alterId": 0, "email": "default"}]}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/vmess"}}},
    {"listen": "127.0.0.1", "port": 10002, "protocol": "vless", "settings": {"clients": [{"id": "$UID0", "email": "default"}], "decryption": "none"}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/vless"}}},
    {"listen": "127.0.0.1", "port": 10003, "protocol": "trojan", "settings": {"clients": []}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/trojan"}}}
  ],
  "outbounds": [{"protocol": "freedom"}]
}
XCFG
chmod 644 /usr/local/etc/xray/config.json
ln -sf /usr/local/etc/xray/config.json /etc/xray/config.json
systemctl enable xray && systemctl restart xray

systemctl stop nginx
curl -s https://get.acme.sh | sh -s email=admin@${DOMAIN}
/root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
/root/.acme.sh/acme.sh --issue -d "$DOMAIN" --standalone --keylength ec-256 --force
/root/.acme.sh/acme.sh --install-cert -d "$DOMAIN" --ecc --fullchain-file /etc/xray/xray.crt --key-file /etc/xray/xray.key

# Fallback self-signed SSL jika ACME gagal/limit agar Nginx tetap bisa start
if [ ! -s /etc/xray/xray.crt ] || [ ! -s /etc/xray/xray.key ]; then
    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
      -keyout /etc/xray/xray.key -out /etc/xray/xray.crt \
      -subj "/CN=${DOMAIN}" >/dev/null 2>&1
fi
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
    location /trojan { proxy_pass http://127.0.0.1:10003; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; proxy_read_timeout 86400; }
}
NGX
nginx -t && systemctl enable nginx && systemctl restart nginx && systemctl enable vnstat && systemctl restart vnstat

# ==========================================================
# 5. HELPER XRAY & NOTIFIKASI TELEGRAM
# ==========================================================
cat << 'EOF' > /usr/local/sbin/xray-helper
#!/bin/bash
CFG="/usr/local/etc/xray/config.json"
LOCK="/var/lock/sanggar-xray.lock"
ACTION="$1"
PROTO="$2"
CRED="$3"
EMAIL="$4"

[ -f "$CFG" ] || exit 1

flock -w 10 "$LOCK" bash -c '
    CFG="'"$CFG"'"
    ACTION="'"$ACTION"'"
    PROTO="'"$PROTO"'"
    CRED="'"$CRED"'"
    EMAIL="'"$EMAIL"'"
    TMP=$(mktemp)

    if [ "$ACTION" = "add" ]; then
        if [ "$PROTO" = "trojan" ]; then
            jq --arg p "$CRED" --arg e "$EMAIL" "(.inbounds[] | select(.protocol==\"trojan\") | .settings.clients) |= (map(select(.password != \$p and .email != \$e)) + [{\"password\": \$p, \"email\": \$e}])" "$CFG" > "$TMP"
        elif [ "$PROTO" = "vmess" ]; then
            jq --arg u "$CRED" --arg e "$EMAIL" "(.inbounds[] | select(.protocol==\"vmess\") | .settings.clients) |= (map(select(.id != \$u and .email != \$e)) + [{\"id\": \$u, \"alterId\": 0, \"email\": \$e}])" "$CFG" > "$TMP"
        elif [ "$PROTO" = "vless" ]; then
            jq --arg u "$CRED" --arg e "$EMAIL" "(.inbounds[] | select(.protocol==\"vless\") | .settings.clients) |= (map(select(.id != \$u and .email != \$e)) + [{\"id\": \$u, \"email\": \$e}])" "$CFG" > "$TMP"
        fi
    elif [ "$ACTION" = "del" ]; then
        if [ "$PROTO" = "trojan" ]; then
            jq --arg p "$CRED" --arg e "$EMAIL" "(.inbounds[] | select(.protocol==\"trojan\") | .settings.clients) |= map(select(.password != \$p and (.email == \"\" or \$e == \"\" or .email != \$e)))" "$CFG" > "$TMP"
        elif [ "$PROTO" = "all" ]; then
            jq --arg u "$CRED" --arg e "$EMAIL" "(.inbounds[].settings.clients) |= map(select(.id != \$u and .password != \$u and (.email == \"\" or \$e == \"\" or .email != \$e)))" "$CFG" > "$TMP"
        else
            jq --arg u "$CRED" --arg e "$EMAIL" "(.inbounds[] | select(.protocol==\"$PROTO\") | .settings.clients) |= map(select(.id != \$u and (.email == \"\" or \$e == \"\" or .email != \$e)))" "$CFG" > "$TMP"
        fi
    fi

    if [ -s "$TMP" ] && jq empty "$TMP" >/dev/null 2>&1; then
        mv "$TMP" "$CFG"
        chmod 644 "$CFG"
    else
        rm -f "$TMP"
        exit 1
    fi
'
EOF

cat << 'EOF' > /usr/local/sbin/send-nota-tg
#!/bin/bash
CFG_TG="/etc/sanggar/tg-backup.conf"
[ -f "$CFG_TG" ] || exit 0
source "$CFG_TG"

[ "${AKUN_AUTO_NOTIF:-1}" = "0" ] && exit 0

A_TOKEN="${AKUN_BOT_TOKEN:-${NOTIF_BOT_TOKEN:-}}"
A_CHAT="${AKUN_CHAT_ID:-${NOTIF_CHAT_ID:-}}"
[ -z "$A_TOKEN" ] || [ -z "$A_CHAT" ] && exit 0

DETAIL_MSG="$1"
PROD="$2"
REGION="$3"
REQ_CFG="$4"
REQ_NAMA="$5"
DEV="$6"
HARGA="$7"
AKTIF="$8"
TGL_EXP="$9"

if [ -z "$REGION" ] || [ "${REGION^^}" = "AUTO" ]; then
    CC=$(curl -4sS --max-time 3 "https://ipinfo.io/country" 2>/dev/null | tr -d '[:space:]')
    case "${CC^^}" in
        SG) REGION="Singapore" ;;
        ID) REGION="Indonesia" ;;
        "") REGION="Unknown" ;;
        *)  REGION="${CC^^}" ;;
    esac
fi

NOTA_MSG=$(cat << TXT
◇-------------------------------------◇
*_PEMBELIAN BERHASIL_*
◇-------------------------------------◇
-» PRODUK : ${PROD}
-» REGION : ${REGION}
-» REQ CONFIG : ${REQ_CFG}
-» REQ NAMA : ${REQ_NAMA}
-» DEVICE : ${DEV}
-» HARGA : ${HARGA}
-» AKTIF : ${AKTIF}
-» TGL EXP : ${TGL_EXP}
◇-------------------------------------◇
.::. SANGGAR PREMIUM .::.
TXT
)

if [ -n "$DETAIL_MSG" ]; then
    curl -4sS --max-time 15 -X POST "https://api.telegram.org/bot${A_TOKEN}/sendMessage" \
      --data-urlencode "chat_id=${A_CHAT}" \
      --data-urlencode "text=${DETAIL_MSG}" >/dev/null 2>&1 || true
    sleep 1
fi

curl -4sS --max-time 15 -X POST "https://api.telegram.org/bot${A_TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${A_CHAT}" \
  --data-urlencode "text=${NOTA_MSG}" >/dev/null 2>&1 || true
EOF

cat << 'EOF' > /usr/local/sbin/send-akun-rekap
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CFG_TG="/etc/sanggar/tg-backup.conf"
[ -f "$CFG_TG" ] || { echo -e "\n ${R}[!] Konfigurasi belum ada.${N}"; exit 1; }
source "$CFG_TG"

A_TOKEN="${AKUN_BOT_TOKEN:-${NOTIF_BOT_TOKEN:-}}"
A_CHAT="${AKUN_CHAT_ID:-${NOTIF_CHAT_ID:-}}"
if [ -z "$A_TOKEN" ] || [ -z "$A_CHAT" ]; then
    echo -e "\n ${R}[!] Key & ID Bot Data Akun belum diisi.${N}"
    exit 1
fi

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache
IPVPS=$(curl -4sS --max-time 5 ifconfig.me 2>/dev/null | tr -d '[:space:]')
[ -z "$IPVPS" ] && IPVPS=$(hostname -I 2>/dev/null | awk '{print $1}' | tr -d '[:space:]')
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(hostname -f 2>/dev/null | tr -d '[:space:]')

SSH_LIST=""
for f in /etc/sanggar/ssh/*.db; do
    [ -e "$f" ] || continue
    IFS='|' read -r U P EXP LIM < "$f"
    SSH_LIST="${SSH_LIST}• ${U} | Exp: ${EXP} | Lim: ${LIM:-2}IP"$'\n'
done
[ -z "$SSH_LIST" ] && SSH_LIST="- (kosong)"$'\n'

XRAY_LIST=""
for f in /etc/sanggar/xray/*.db; do
    [ -e "$f" ] || continue
    IFS='|' read -r PR U CRED EXP < "$f"
    XRAY_LIST="${XRAY_LIST}• [${PR^^}] ${U} | Exp: ${EXP}"$'\n'
done
[ -z "$XRAY_LIST" ] && XRAY_LIST="- (kosong)"$'\n'

MSG=$(cat << TXT
◇-------------------------------------◇
REKAP DATA AKUN SANGGAR VIP
◇-------------------------------------◇
IP VPS : ${IPVPS:-unknown}
Domain : ${DOM:-localhost}
Waktu  : $(date +"%d %b %Y %H:%M WIB")
◇-------------------------------------◇
[SSH]
${SSH_LIST%$'\n'}
◇-------------------------------------◇
[VMESS / VLESS / TROJAN]
${XRAY_LIST%$'\n'}
◇-------------------------------------◇
TXT
)

RESP=$(curl -4sS --max-time 20 -X POST "https://api.telegram.org/bot${A_TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${A_CHAT}" \
  --data-urlencode "text=${MSG}" 2>&1)

if printf '%s' "$RESP" | grep -q '"ok":true'; then
    echo -e "\n ${G}[OK] Rekap data akun berhasil dikirim ke Bot Data Akun!${N}"
else
    echo -e "\n ${R}[!] Gagal kirim rekap data akun:${N} ${RESP:-tidak ada respon}"
    exit 1
fi
EOF

# ==========================================================
# 6. LIMIT IP SSH & LOCK/UNLOCK MANAGEMENT
# ==========================================================
cat << 'EOF' > /usr/local/sbin/limit-ssh-ip
#!/bin/bash
DB_DIR="/etc/sanggar/ssh"
XDB_DIR="/etc/sanggar/xray"
LOCK_DIR="/etc/sanggar/lock"
mkdir -p "$DB_DIR" "$XDB_DIR" "$LOCK_DIR"

NOW=$(date +%s)

for lf in "$LOCK_DIR"/*.lock; do
    [ -e "$lf" ] || continue
    BN=$(basename "$lf" .lock)
    [[ "$BN" == xray-* ]] && continue
    UNLOCK_AT=$(cat "$lf" 2>/dev/null || echo 0)
    if [ "$UNLOCK_AT" -gt 0 ] && [ "$NOW" -ge "$UNLOCK_AT" ]; then
        passwd -u "$BN" >/dev/null 2>&1 || true
        rm -f "$lf"
    fi
done

NEED_RESTART_XRAY=0
for lf in "$LOCK_DIR"/xray-*.lock; do
    [ -e "$lf" ] || continue
    UNLOCK_AT=$(cat "$lf" 2>/dev/null || echo 0)
    if [ "$UNLOCK_AT" -gt 0 ] && [ "$NOW" -ge "$UNLOCK_AT" ]; then
        BASE=$(basename "$lf" .lock)
        P=$(echo "$BASE" | cut -d'-' -f2)
        U=$(echo "$BASE" | cut -d'-' -f3-)
        F="$XDB_DIR/${P}-${U}.db"
        if [ -f "$F" ]; then
            IFS='|' read -r _ _ CRED _ < "$F"
            /usr/local/sbin/xray-helper add "$P" "$CRED" "$U" && NEED_RESTART_XRAY=1
        fi
        rm -f "$lf"
    fi
done
[ "$NEED_RESTART_XRAY" -eq 1 ] && systemctl restart xray >/dev/null 2>&1 || true

declare -A USER_IPS
while IFS= read -r line; do
    [ -z "$line" ] && continue
    PID=$(echo "$line" | awk '{print $1}')
    USER_NAME=$(ps -o user= -p "$PID" 2>/dev/null | xargs)
    [ -z "$USER_NAME" ] || [ "$USER_NAME" = "root" ] && continue

    IP_SRC=$(ss -tnp 2>/dev/null | awk -v p="pid=${PID}," '$0 ~ p {print $5}' | sed 's/:[^:]*$//' | head -n1)
    if [ -z "$IP_SRC" ]; then
        IP_SRC=$(who 2>/dev/null | awk -v u="$USER_NAME" '$1==u {print $NF}' | tr -d '()' | head -n1)
    fi
    [ -z "$IP_SRC" ] && continue

    if [[ ! " ${USER_IPS[$USER_NAME]} " =~ " ${IP_SRC} " ]]; then
        USER_IPS[$USER_NAME]="${USER_IPS[$USER_NAME]} ${IP_SRC}"
    fi
done < <(ps -eo pid,args | grep -E 'dropbear|sshd:' | grep -vE 'grep|root@|-p 143|-p 109|/usr/sbin/sshd')

for df in "$DB_DIR"/*.db; do
    [ -e "$df" ] || continue
    IFS='|' read -r U P EXP LIM < "$df"
    [ -z "$U" ] && continue
    LIM=${LIM:-0}
    [ "$LIM" -le 0 ] && continue

    IP_LIST=$(echo "${USER_IPS[$U]}" | xargs)
    [ -z "$IP_LIST" ] && continue

    IP_COUNT=$(echo "$IP_LIST" | wc -w)
    if [ "$IP_COUNT" -gt "$LIM" ]; then
        UNLOCK_AT=$(( $(date +%s) + 120 ))
        echo "$UNLOCK_AT" > "${LOCK_DIR}/${U}.lock"
        passwd -l "$U" >/dev/null 2>&1 || true
        pkill -KILL -u "$U" >/dev/null 2>&1 || true
    fi
done
EOF

cat << 'EOF' > /usr/local/sbin/lock-ssh
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
LOCK_DIR="/etc/sanggar/lock"
mkdir -p "$LOCK_DIR"

echo -e "\n ${B}${C}LOCK AKUN SSH${N}"
echo -e " ${D}------------------------------------------${N}"
ls /etc/sanggar/ssh/*.db 2>/dev/null | xargs -n1 basename 2>/dev/null | sed 's/\.db$//' | awk '{print " - " $0}'
echo -e " ${D}------------------------------------------${N}"
read -p " Username di-lock: " U
[ -z "$U" ] && echo -e " ${R}Dibatalkan.${N}" && exit 0

if ! id "$U" >/dev/null 2>&1; then
    echo -e " ${R}[!] User '${U}' tidak ditemukan di sistem.${N}"
    exit 1
fi

read -p " Durasi lock (menit, 0 = permanen/manual, default 2): " DUR
DUR=${DUR:-2}
[[ "$DUR" =~ ^[0-9]+$ ]] || DUR=2

passwd -l "$U" >/dev/null 2>&1 || true
pkill -KILL -u "$U" >/dev/null 2>&1 || true

if [ "$DUR" -gt 0 ]; then
    SEC=$((DUR * 60))
    UNLOCK_AT=$(( $(date +%s) + SEC ))
    echo "$UNLOCK_AT" > "${LOCK_DIR}/${U}.lock"
    echo -e " ${G}[OK] User ${Y}${U}${G} di-lock selama ${DUR} menit (otomatis unlock).${N}"
else
    rm -f "${LOCK_DIR}/${U}.lock"
    echo -e " ${G}[OK] User ${Y}${U}${G} di-lock sampai di-unlock manual.${N}"
fi
EOF

cat << 'EOF' > /usr/local/sbin/unlock-ssh
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
LOCK_DIR="/etc/sanggar/lock"
mkdir -p "$LOCK_DIR"

echo -e "\n ${B}${C}UNLOCK AKUN SSH${N}"
echo -e " ${D}------------------------------------------${N}"
FOUND=0
for lf in "$LOCK_DIR"/*.lock; do
    [ -e "$lf" ] || continue
    UL=$(basename "$lf" .lock)
    [[ "$UL" == xray-* ]] && continue
    FOUND=1
    TS=$(cat "$lf" 2>/dev/null || echo 0)
    REM=$((TS - $(date +%s)))
    if [ "$REM" -gt 0 ]; then
        echo -e " - ${Y}${UL}${N} ${D}(auto-unlock ~${REM} detik lagi)${N}"
    else
        echo -e " - ${Y}${UL}${N} ${D}(menunggu proses unlock)${N}"
    fi
done
for f in /etc/sanggar/ssh/*.db; do
    [ -e "$f" ] || continue
    UN=$(basename "$f" .db)
    ST=$(passwd -S "$UN" 2>/dev/null | awk '{print $2}')
    if [[ "$ST" == L* ]] && [ ! -f "${LOCK_DIR}/${UN}.lock" ]; then
        FOUND=1
        echo -e " - ${Y}${UN}${N} ${D}(locked manual)${N}"
    fi
done
[ "$FOUND" -eq 0 ] && echo -e " ${D}Tidak ada user SSH yang sedang di-lock.${N}"
echo -e " ${D}------------------------------------------${N}"

read -p " Username di-unlock: " U
[ -z "$U" ] && echo -e " ${R}Dibatalkan.${N}" && exit 0

if ! id "$U" >/dev/null 2>&1; then
    echo -e " ${R}[!] User '${U}' tidak ditemukan di sistem.${N}"
    exit 1
fi

passwd -u "$U" >/dev/null 2>&1 || true
rm -f "${LOCK_DIR}/${U}.lock"
echo -e " ${G}[OK] User ${Y}${U}${G} berhasil di-unlock!${N}"
EOF

# ==========================================================
# 7. MANAJEMEN AKUN SSH
# ==========================================================
cat << 'EOF' > /usr/local/sbin/add-ssh
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ] && [ -n "$2" ] && [ -n "$3" ]; then
    U="$1"
    P="$2"
    LIM="${4:-2}"
    D="$3"
else
    read -p " Username      : " U
    read -p " Password      : " P
    read -p " Limit (IP)    : " LIM
    read -p " Expired (day) : " D
fi

[ -z "$U" ] || [ -z "$P" ] || [ -z "$D" ] && exit 1
LIM=${LIM:-2}
[[ "$LIM" =~ ^[0-9]+$ ]] || LIM=2

CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+${D} days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${D} days" +"%d %b, %Y")

useradd -e "$EXP" -s /bin/false -M "$U" && echo -e "${P}\n${P}" | passwd "$U" >/dev/null 2>&1
passwd -u "$U" >/dev/null 2>&1
rm -f "/etc/sanggar/lock/${U}.lock"
echo "${U}|${P}|${EXP}|${LIM}" > "/etc/sanggar/ssh/${U}.db"

DETAIL=$(cat << TXT
◇-------------------------------------◇
SSH & OPENVPN Account
◇-------------------------------------◇
Username         : ${U}
Password         : ${P}
Limit IP         : ${LIM} IP (Auto Lock 2 Menit)
◇-------------------------------------◇
IP               : ${IPVPS}
Host             : ${DOM}
Port OpenSSH     : 22
Port Dropbear    : 109, 143
Port SSH WS      : 80
Port SSH SSL WS  : 443
◇-------------------------------------◇
SSH WEBSOCKET    : ${DOM}:80@${U}:${P}
SSH SSL          : ${DOM}:443@${U}:${P}
◇-------------------------------------◇
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
◇-------------------------------------◇
Aktif Selama     : ${D} Hari
Dibuat Pada      : ${CRT_TXT}
Berakhir Pada    : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "SSH WS" "AUTO" "" "$U" "${LIM} IP" "" "${D} HARI" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/trial-ssh
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=30

U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"
P="1"
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${MIN} minutes" +"%d %b, %Y %H:%M")

useradd -e "$EXP" -s /bin/false -M "$U" && echo -e "${P}\n${P}" | passwd "$U" >/dev/null 2>&1
passwd -u "$U" >/dev/null 2>&1
echo "${U}|${P}|${EXP}|1" > "/etc/sanggar/ssh/${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "pkill -u $U; userdel -f $U; rm -f /etc/sanggar/ssh/${U}.db /etc/sanggar/lock/${U}.lock" >/dev/null 2>&1

DETAIL=$(cat << TXT
◇-------------------------------------◇
TRIAL SSH & OPENVPN Account
◇-------------------------------------◇
Username         : ${U}
Password         : ${P}
Limit IP         : 1 IP (Auto Lock 2 Menit)
◇-------------------------------------◇
IP               : ${IPVPS}
Host             : ${DOM}
Port OpenSSH     : 22
Port Dropbear    : 109, 143
Port SSH WS      : 80
Port SSH SSL WS  : 443
◇-------------------------------------◇
SSH WEBSOCKET    : ${DOM}:80@${U}:${P}
SSH SSL          : ${DOM}:443@${U}:${P}
◇-------------------------------------◇
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
◇-------------------------------------◇
Aktif Selama     : ${MIN} Menit
Dibuat Pada      : ${CRT_TXT}
Berakhir Pada    : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "SSH WS" "AUTO" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/del-ssh
#!/bin/bash
ls /etc/sanggar/ssh/*.db 2>/dev/null | xargs -n1 basename 2>/dev/null | sed 's/\.db$//'
read -p " User hapus: " U; pkill -u "$U" 2>/dev/null; userdel -f "$U" 2>/dev/null; rm -f "/etc/sanggar/ssh/${U}.db" "/etc/sanggar/lock/${U}.lock"; echo " [OK] Terhapus."
EOF

cat << 'EOF' > /usr/local/sbin/renew-ssh
#!/bin/bash
read -p " User: " U; read -p " Hari: " D
if [ -f "/etc/sanggar/ssh/${U}.db" ]; then
    IFS='|' read -r _ P CUR LIM < "/etc/sanggar/ssh/${U}.db"
    LIM=${LIM:-2}
    NEW=$(date -d "${CUR} +${D} days" +"%Y-%m-%d")
    chage -E "$NEW" "$U"
    echo "${U}|${P}|${NEW}|${LIM}" > "/etc/sanggar/ssh/${U}.db"
    echo " [OK] Exp: $NEW"
fi
EOF

cat << 'EOF' > /usr/local/sbin/cek-ssh
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
DB_DIR="/etc/sanggar/ssh"
LOCK_DIR="/etc/sanggar/lock"
NOW_TS=$(date +%s)

get_limit_ip() {
    local u="$1"
    local db="$DB_DIR/${u}.db"
    if [ -f "$db" ]; then
        IFS='|' read -r _ _ _ lim < "$db"
        echo "${lim:-2} IP"
    else
        echo "- IP"
    fi
}

get_lock_status() {
    local u="$1"
    local lf="$LOCK_DIR/${u}.lock"
    local st
    st=$(passwd -S "$u" 2>/dev/null | awk '{print $2}')

    if [ -f "$lf" ]; then
        local ts rem
        ts=$(cat "$lf" 2>/dev/null || echo 0)
        rem=$((ts - NOW_TS))
        if [ "$rem" -gt 0 ]; then
            echo "${R}LOCKED (${rem}s)${N}"
        else
            echo "${Y}LOCKED (unlocking)${N}"
        fi
    elif [[ "$st" == L* ]]; then
        echo "${R}LOCKED (manual)${N}"
    else
        echo "${G}UNLOCKED${N}"
    fi
}

echo -e "\n ${B}${C}SSH LOGIN AKTIF${N}"
echo -e " ${D}------------------------------------------------------------${N}"
printf " ${B}%-12s %-8s %-15s %-8s %-15s${N}\n" "USER" "PID" "IP LOGIN" "LIMIT" "STATUS LOCK"
echo -e " ${D}------------------------------------------------------------${N}"

COUNT=0
while IFS= read -r line; do
    [ -z "$line" ] && continue
    PID=$(echo "$line" | awk '{print $1}')
    USER_NAME=$(ps -o user= -p "$PID" 2>/dev/null | xargs)
    [ -z "$USER_NAME" ] || [ "$USER_NAME" = "root" ] && continue

    IP_SRC=$(ss -tnp 2>/dev/null | awk -v p="pid=${PID}," '$0 ~ p {print $5}' | sed 's/:[^:]*$//' | head -n1)
    [ -z "$IP_SRC" ] && IP_SRC=$(who 2>/dev/null | awk -v u="$USER_NAME" '$1==u {print $NF}' | tr -d '()' | head -n1)

    LIM_TXT=$(get_limit_ip "$USER_NAME")
    LOCK_TXT=$(get_lock_status "$USER_NAME")

    printf " ${G}●${N} %-11s %-8s %-15s ${Y}%-8s${N} %b\n" "$USER_NAME" "$PID" "${IP_SRC:-active}" "$LIM_TXT" "$LOCK_TXT"
    COUNT=$((COUNT + 1))
done < <(ps -eo pid,args | grep -E 'dropbear|sshd:' | grep -vE 'grep|root@|-p 143|-p 109|/usr/sbin/sshd')

echo -e " ${D}------------------------------------------------------------${N}"
echo -e " Total SSH Login : ${G}${COUNT}${N}"
EOF

cat << 'EOF' > /usr/local/sbin/member-ssh
#!/bin/bash
for f in /etc/sanggar/ssh/*.db; do [ -e "$f" ] || continue; cat "$f"; done
EOF

# ==========================================================
# 8. MANAJEMEN AKUN XRAY (VMESS, VLESS, TROJAN)
# ==========================================================
cat << 'EOF' > /usr/local/sbin/add-vmess
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ] && [ -n "$2" ]; then U="$1"; D="$2"; else read -p " User: " U; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$D" ] && exit 1

ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+${D} days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${D} days" +"%d %b, %Y")

/usr/local/sbin/xray-helper add "vmess" "$ID" "$U"
systemctl restart xray
rm -f "/etc/sanggar/lock/xray-vmess-${U}.lock"
echo "vmess|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vmess-${U}.db"

TLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"443\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"tls\",\"sni\":\"${DOM}\"}" | base64 -w 0)"
NTLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"80\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"none\"}" | base64 -w 0)"

DETAIL=$(cat << TXT
◇-------------------------------------◇
      XRAY/VMESS
◇-------------------------------------◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
id        : ${ID}
alterId   : 0
Security  : auto
network   : ws
Path      : /vmess
◇-------------------------------------◇
 VMESS WS TLS
◇-------------------------------------◇
${TLS}
◇-------------------------------------◇
VMESS WS NO TLS
◇-------------------------------------◇
${NTLS}
◇-------------------------------------◇
Aktif Selama   : ${D} Hari
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VMESS" "AUTO" "" "$U" "1 IP" "" "${D} HARI" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/add-vless
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ] && [ -n "$2" ]; then U="$1"; D="$2"; else read -p " User: " U; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$D" ] && exit 1

ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+${D} days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${D} days" +"%d %b, %Y")

/usr/local/sbin/xray-helper add "vless" "$ID" "$U"
systemctl restart xray
rm -f "/etc/sanggar/lock/xray-vless-${U}.lock"
echo "vless|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vless-${U}.db"

TLS="vless://${ID}@${DOM}:443?path=%2Fvless&security=tls&encryption=none&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="vless://${ID}@${DOM}:80?path=%2Fvless&security=none&encryption=none&host=${DOM}&type=ws#${U}"

DETAIL=$(cat << TXT
◇-------------------------------------◇
      XRAY/VLESS
◇-------------------------------------◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
id        : ${ID}
Security  : none
network   : ws
Path      : /vless
◇-------------------------------------◇
 VLESS WS TLS
◇-------------------------------------◇
${TLS}
◇-------------------------------------◇
VLESS WS NO TLS
◇-------------------------------------◇
${NTLS}
◇-------------------------------------◇
Aktif Selama   : ${D} Hari
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VLESS" "AUTO" "" "$U" "1 IP" "" "${D} HARI" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/add-trojan
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ] && [ -n "$2" ]; then U="$1"; D="$2"; else read -p " User: " U; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$D" ] && exit 1

PASS=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 12)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+${D} days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${D} days" +"%d %b, %Y")

/usr/local/sbin/xray-helper add "trojan" "$PASS" "$U"
systemctl restart xray
rm -f "/etc/sanggar/lock/xray-trojan-${U}.lock"
echo "trojan|${U}|${PASS}|${EXP}" > "/etc/sanggar/xray/trojan-${U}.db"

TLS="trojan://${PASS}@${DOM}:443?path=%2Ftrojan&security=tls&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="trojan://${PASS}@${DOM}:80?path=%2Ftrojan&security=none&host=${DOM}&type=ws#${U}"

DETAIL=$(cat << TXT
◇-------------------------------------◇
      XRAY/TROJAN
◇-------------------------------------◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
Password  : ${PASS}
network   : ws
Path      : /trojan
◇-------------------------------------◇
 TROJAN WS TLS
◇-------------------------------------◇
${TLS}
◇-------------------------------------◇
TROJAN WS NO TLS
◇-------------------------------------◇
${NTLS}
◇-------------------------------------◇
Aktif Selama   : ${D} Hari
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "TROJAN" "AUTO" "" "$U" "1 IP" "" "${D} HARI" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/trial-vmess
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=30

U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"
ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${MIN} minutes" +"%d %b, %Y %H:%M")

/usr/local/sbin/xray-helper add "vmess" "$ID" "$U"
systemctl restart xray
echo "vmess|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vmess-${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "/usr/local/sbin/xray-helper del vmess '$ID'; rm -f '/etc/sanggar/xray/vmess-${U}.db' '/etc/sanggar/lock/xray-vmess-${U}.lock'; systemctl restart xray" >/dev/null 2>&1

TLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"443\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"tls\",\"sni\":\"${DOM}\"}" | base64 -w 0)"
NTLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"80\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"none\"}" | base64 -w 0)"

DETAIL=$(cat << TXT
◇-------------------------------------◇
    TRIAL XRAY/VMESS
◇-------------------------------------◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
id        : ${ID}
alterId   : 0
Security  : auto
network   : ws
Path      : /vmess
◇-------------------------------------◇
 VMESS WS TLS
◇-------------------------------------◇
${TLS}
◇-------------------------------------◇
VMESS WS NO TLS
◇-------------------------------------◇
${NTLS}
◇-------------------------------------◇
Aktif Selama   : ${MIN} Menit
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VMESS" "AUTO" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/trial-vless
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=30

U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"
ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${MIN} minutes" +"%d %b, %Y %H:%M")

/usr/local/sbin/xray-helper add "vless" "$ID" "$U"
systemctl restart xray
echo "vless|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vless-${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "/usr/local/sbin/xray-helper del vless '$ID'; rm -f '/etc/sanggar/xray/vless-${U}.db' '/etc/sanggar/lock/xray-vless-${U}.lock'; systemctl restart xray" >/dev/null 2>&1

TLS="vless://${ID}@${DOM}:443?path=%2Fvless&security=tls&encryption=none&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="vless://${ID}@${DOM}:80?path=%2Fvless&security=none&encryption=none&host=${DOM}&type=ws#${U}"

DETAIL=$(cat << TXT
◇-------------------------------------◇
    TRIAL XRAY/VLESS
◇-------------------------------------◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
id        : ${ID}
Security  : none
network   : ws
Path      : /vless
◇-------------------------------------◇
 VLESS WS TLS
◇-------------------------------------◇
${TLS}
◇-------------------------------------◇
VLESS WS NO TLS
◇-------------------------------------◇
${NTLS}
◇-------------------------------------◇
Aktif Selama   : ${MIN} Menit
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VLESS" "AUTO" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/trial-trojan
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=30

U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"
PASS=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 10)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${MIN} minutes" +"%d %b, %Y %H:%M")

/usr/local/sbin/xray-helper add "trojan" "$PASS" "$U"
systemctl restart xray
echo "trojan|${U}|${PASS}|${EXP}" > "/etc/sanggar/xray/trojan-${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "/usr/local/sbin/xray-helper del trojan '$PASS'; rm -f '/etc/sanggar/xray/trojan-${U}.db' '/etc/sanggar/lock/xray-trojan-${U}.lock'; systemctl restart xray" >/dev/null 2>&1

TLS="trojan://${PASS}@${DOM}:443?path=%2Ftrojan&security=tls&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="trojan://${PASS}@${DOM}:80?path=%2Ftrojan&security=none&host=${DOM}&type=ws#${U}"

DETAIL=$(cat << TXT
◇-------------------------------------◇
    TRIAL XRAY/TROJAN
◇-------------------------------------◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
Password  : ${PASS}
network   : ws
Path      : /trojan
◇-------------------------------------◇
 TROJAN WS TLS
◇-------------------------------------◇
${TLS}
◇-------------------------------------◇
TROJAN WS NO TLS
◇-------------------------------------◇
${NTLS}
◇-------------------------------------◇
Aktif Selama   : ${MIN} Menit
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "TROJAN" "AUTO" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/del-v2ray
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
echo -e "\n ${B}${C}DELETE AKUN XRAY (VMESS / VLESS)${N}"
echo -e " ${D}------------------------------------------${N}"
for f in /etc/sanggar/xray/vmess-*.db /etc/sanggar/xray/vless-*.db; do
    [ -e "$f" ] || continue
    awk -F'|' '{printf " - %-14s [%s] Exp: %s\n", $2, $1, $4}' "$f"
done
echo -e " ${D}------------------------------------------${N}"
read -p " User yang dihapus: " U
[ -z "$U" ] && echo -e " ${R}Dibatalkan.${N}" && exit 0

F=$(ls /etc/sanggar/xray/vmess-"${U}".db /etc/sanggar/xray/vless-"${U}".db 2>/dev/null | head -n1)
if [ -n "$F" ] && [ -f "$F" ]; then
    P=$(awk -F'|' '{print $1}' "$F")
    ID=$(awk -F'|' '{print $3}' "$F")
    /usr/local/sbin/xray-helper del "$P" "$ID"
    rm -f "$F" "/etc/sanggar/lock/xray-${P}-${U}.lock"
    systemctl restart xray
    echo -e " ${G}[OK] Akun ${Y}${U}${G} (${P}) berhasil dihapus!${N}"
else
    echo -e " ${R}[!] User '${U}' tidak ditemukan.${N}"
fi
EOF

cat << 'EOF' > /usr/local/sbin/del-trojan
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
echo -e "\n ${B}${C}DELETE AKUN TROJAN${N}"
echo -e " ${D}------------------------------------------${N}"
for f in /etc/sanggar/xray/trojan-*.db; do
    [ -e "$f" ] || continue
    awk -F'|' '{printf " - %-14s Exp: %s\n", $2, $4}' "$f"
done
echo -e " ${D}------------------------------------------${N}"
read -p " User yang dihapus: " U
[ -z "$U" ] && echo -e " ${R}Dibatalkan.${N}" && exit 0

F="/etc/sanggar/xray/trojan-${U}.db"
if [ -f "$F" ]; then
    PASS=$(awk -F'|' '{print $3}' "$F")
    /usr/local/sbin/xray-helper del "trojan" "$PASS"
    rm -f "$F" "/etc/sanggar/lock/xray-trojan-${U}.lock"
    systemctl restart xray
    echo -e " ${G}[OK] Akun Trojan ${Y}${U}${G} berhasil dihapus!${N}"
else
    echo -e " ${R}[!] User '${U}' tidak ditemukan.${N}"
fi
EOF

cat << 'EOF' > /usr/local/sbin/lock-xray
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
DB_DIR="/etc/sanggar/xray"
LOCK_DIR="/etc/sanggar/lock"
mkdir -p "$DB_DIR" "$LOCK_DIR"

FILTER="${1:-all}"

echo -e "\n ${B}${C}LOCK AKUN XRAY (${FILTER^^})${N}"
echo -e " ${D}------------------------------------------${N}"
for f in "$DB_DIR"/*.db; do
    [ -e "$f" ] || continue
    IFS='|' read -r P U _ EXP < "$f"
    if [ "$FILTER" = "v2ray" ] && [[ "$P" != "vmess" && "$P" != "vless" ]]; then continue; fi
    if [ "$FILTER" = "trojan" ] && [ "$P" != "trojan" ]; then continue; fi
    ST=""
    [ -f "${LOCK_DIR}/xray-${P}-${U}.lock" ] && ST=" ${R}[LOCKED]${N}"
    printf " - %-14s [${C}%s${N}] Exp: %s%b\n" "$U" "$P" "$EXP" "$ST"
done
echo -e " ${D}------------------------------------------${N}"

read -p " Username di-lock: " U
[ -z "$U" ] && echo -e " ${R}Dibatalkan.${N}" && exit 0

if [ "$FILTER" = "v2ray" ]; then
    F=$(ls "$DB_DIR"/vmess-"${U}".db "$DB_DIR"/vless-"${U}".db 2>/dev/null | head -n1)
elif [ "$FILTER" = "trojan" ]; then
    F="$DB_DIR/trojan-${U}.db"
else
    F=$(ls "$DB_DIR"/vmess-"${U}".db "$DB_DIR"/vless-"${U}".db "$DB_DIR"/trojan-"${U}".db 2>/dev/null | head -n1)
fi

if [ -z "$F" ] || [ ! -f "$F" ]; then
    echo -e " ${R}[!] User '${U}' tidak ditemukan.${N}"
    exit 1
fi

read -p " Durasi lock (menit, 0 = manual, default 2): " DUR
DUR=${DUR:-2}
[[ "$DUR" =~ ^[0-9]+$ ]] || DUR=2

IFS='|' read -r P _ CRED _ < "$F"
/usr/local/sbin/xray-helper del "$P" "$CRED"
systemctl restart xray

if [ "$DUR" -gt 0 ]; then
    UNLOCK_AT=$(( $(date +%s) + (DUR * 60) ))
    echo "$UNLOCK_AT" > "${LOCK_DIR}/xray-${P}-${U}.lock"
    echo -e " ${G}[OK] Akun ${Y}${U}${G} (${P}) di-lock ${DUR} menit (auto-unlock).${N}"
else
    echo "0" > "${LOCK_DIR}/xray-${P}-${U}.lock"
    echo -e " ${G}[OK] Akun ${Y}${U}${G} (${P}) di-lock manual.${N}"
fi
EOF

cat << 'EOF' > /usr/local/sbin/unlock-xray
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
DB_DIR="/etc/sanggar/xray"
LOCK_DIR="/etc/sanggar/lock"
mkdir -p "$DB_DIR" "$LOCK_DIR"

FILTER="${1:-all}"
NOW=$(date +%s)

echo -e "\n ${B}${C}UNLOCK AKUN XRAY (${FILTER^^})${N}"
echo -e " ${D}------------------------------------------${N}"
FOUND=0
for lf in "$LOCK_DIR"/xray-*.lock; do
    [ -e "$lf" ] || continue
    BASE=$(basename "$lf" .lock)
    P=$(echo "$BASE" | cut -d'-' -f2)
    U=$(echo "$BASE" | cut -d'-' -f3-)
    if [ "$FILTER" = "v2ray" ] && [[ "$P" != "vmess" && "$P" != "vless" ]]; then continue; fi
    if [ "$FILTER" = "trojan" ] && [ "$P" != "trojan" ]; then continue; fi
    FOUND=1
    TS=$(cat "$lf" 2>/dev/null || echo 0)
    if [ "$TS" -gt 0 ]; then
        REM=$((TS - NOW))
        [ "$REM" -lt 0 ] && REM=0
        echo -e " - ${Y}${U}${N} [${C}${P}${N}] ${D}(auto-unlock ~${REM}s lagi)${N}"
    else
        echo -e " - ${Y}${U}${N} [${C}${P}${N}] ${D}(locked manual)${N}"
    fi
done
[ "$FOUND" -eq 0 ] && echo -e " ${D}Tidak ada akun Xray yang sedang di-lock.${N}"
echo -e " ${D}------------------------------------------${N}"

read -p " Username di-unlock: " U
[ -z "$U" ] && echo -e " ${R}Dibatalkan.${N}" && exit 0

if [ "$FILTER" = "v2ray" ]; then
    F=$(ls "$DB_DIR"/vmess-"${U}".db "$DB_DIR"/vless-"${U}".db 2>/dev/null | head -n1)
elif [ "$FILTER" = "trojan" ]; then
    F="$DB_DIR/trojan-${U}.db"
else
    F=$(ls "$DB_DIR"/vmess-"${U}".db "$DB_DIR"/vless-"${U}".db "$DB_DIR"/trojan-"${U}".db 2>/dev/null | head -n1)
fi

if [ -z "$F" ] || [ ! -f "$F" ]; then
    echo -e " ${R}[!] User '${U}' tidak ditemukan di database.${N}"
    exit 1
fi

IFS='|' read -r P _ CRED _ < "$F"
/usr/local/sbin/xray-helper add "$P" "$CRED" "$U"
rm -f "${LOCK_DIR}/xray-${P}-${U}.lock"
systemctl restart xray
echo -e " ${G}[OK] Akun ${Y}${U}${G} (${P}) berhasil di-unlock!${N}"
EOF

cat << 'EOF' > /usr/local/sbin/renew-v2ray
#!/bin/bash
read -p " Tipe (vmess/vless): " P; read -p " User: " U; read -p " Hari: " D; F="/etc/sanggar/xray/${P}-${U}.db"
if [ -f "$F" ]; then
    IFS='|' read -r _ _ ID CUR < "$F"; NEW=$(date -d "${CUR} +${D} days" +"%Y-%m-%d")
    echo "${P}|${U}|${ID}|${NEW}" > "$F"; echo " [OK] Exp: $NEW"
fi
EOF

cat << 'EOF' > /usr/local/sbin/renew-trojan
#!/bin/bash
read -p " User: " U; read -p " Hari: " D
F="/etc/sanggar/xray/trojan-${U}.db"
if [ -f "$F" ]; then
    IFS='|' read -r _ _ PASS CUR < "$F"
    NEW=$(date -d "${CUR} +${D} days" +"%Y-%m-%d")
    echo "trojan|${U}|${PASS}|${NEW}" > "$F"
    echo " [OK] Exp: $NEW"
fi
EOF

cat << 'EOF' > /usr/local/sbin/cek-v2ray
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
DB_DIR="/etc/sanggar/xray"
LOCK_DIR="/etc/sanggar/lock"
LOG="/var/log/xray/access.log"
[ ! -s "$LOG" ] && [ -s "/tmp/xray-access.log" ] && LOG="/tmp/xray-access.log"
NOW_TS=$(date +%s)

get_exp_info() {
    local proto="$1" user="$2"
    local db="$DB_DIR/${proto}-${user}.db"
    if [ -f "$db" ]; then
        local exp
        exp=$(awk -F'|' '{print $4}' "$db" | xargs)
        echo "${exp:--}"
    else
        echo "-"
    fi
}

get_xray_lock() {
    local proto="$1" user="$2"
    local lf="$LOCK_DIR/xray-${proto}-${user}.lock"
    if [ -f "$lf" ]; then
        local ts rem
        ts=$(cat "$lf" 2>/dev/null || echo 0)
        if [ "$ts" -gt 0 ]; then
            rem=$((ts - NOW_TS))
            if [ "$rem" -gt 0 ]; then
                echo "${R}LOCKED (${rem}s)${N}"
            else
                echo "${Y}LOCKED (unlocking)${N}"
            fi
        else
            echo "${R}LOCKED (manual)${N}"
        fi
    else
        echo "${G}ACTIVE${N}"
    fi
}

echo -e "\n ${B}${C}XRAY LOGIN AKTIF (VMESS / VLESS / TROJAN)${N}"
echo -e " ${D}--------------------------------------------------------------------${N}"
printf " ${B}%-12s %-8s %-15s %-11s %-13s${N}\n" "USER" "PROTO" "IP LOGIN" "EXP" "STATUS"
echo -e " ${D}--------------------------------------------------------------------${N}"

COUNT=0
if [ -f "$LOG" ]; then
    PARSED=$(tail -n 1000 "$LOG" 2>/dev/null | grep "accepted" | awk '
    {
        ip = ""
        email = ""
        for (i = 1; i <= NF; i++) {
            if ($i == "from") {
                split($(i+1), a, ":")
                ip = a[1]
            }
            if ($i ~ /^email:/) {
                sub(/^email:/, "", $i)
                email = $i
            }
        }
        if (email != "" && email != "default") {
            print email "|" ip
        } else if (ip != "") {
            print "client|" ip
        }
    }' | sort -u)

    if [ -n "$PARSED" ]; then
        while IFS='|' read -r USER_X IP_X; do
            [ -z "$USER_X" ] && continue
            PROTO_X="-"
            PROTO_LOW=""
            if [ -f "$DB_DIR/vmess-${USER_X}.db" ]; then
                PROTO_X="VMESS"; PROTO_LOW="vmess"
            elif [ -f "$DB_DIR/vless-${USER_X}.db" ]; then
                PROTO_X="VLESS"; PROTO_LOW="vless"
            elif [ -f "$DB_DIR/trojan-${USER_X}.db" ]; then
                PROTO_X="TROJAN"; PROTO_LOW="trojan"
            fi

            EXP_X="-"
            ST_X="${G}ACTIVE${N}"
            if [ -n "$PROTO_LOW" ]; then
                EXP_X=$(get_exp_info "$PROTO_LOW" "$USER_X")
                ST_X=$(get_xray_lock "$PROTO_LOW" "$USER_X")
            fi

            printf " ${G}●${N} %-11s ${C}%-8s${N} %-15s ${Y}%-11s${N} %b\n" "$USER_X" "$PROTO_X" "${IP_X:-unknown}" "$EXP_X" "$ST_X"
            COUNT=$((COUNT + 1))
        done <<< "$PARSED"
    else
        echo -e " ${D}Belum ada aktivitas koneksi Xray tercatat.${N}"
    fi
else
    echo -e " ${Y}[!] File access.log tidak ditemukan.${N}"
fi

echo -e " ${D}--------------------------------------------------------------------${N}"
echo -e " Total Xray Login : ${G}${COUNT}${N}"
EOF

cat << 'EOF' > /usr/local/sbin/member-v2ray
#!/bin/bash
for f in /etc/sanggar/xray/vmess-*.db /etc/sanggar/xray/vless-*.db; do [ -e "$f" ] || continue; cat "$f"; done
EOF

cat << 'EOF' > /usr/local/sbin/member-trojan
#!/bin/bash
for f in /etc/sanggar/xray/trojan-*.db; do [ -e "$f" ] || continue; cat "$f"; done
EOF

# ==========================================================
# 9. DOMAIN, SSL, BANNER & SERVICE REPAIR
# ==========================================================
cat << 'EOF' > /usr/local/sbin/fix-domain
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
OLD_DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

echo -e "\n ${B}${C}FIX / GANTI DOMAIN VPS${N}"
echo -e " ${D}------------------------------------------${N}"
echo -e " IP VPS      : ${G}${IPVPS}${N}"
echo -e " Domain Lama : ${Y}${OLD_DOM:--}${N}"
echo -e " ${D}------------------------------------------${N}"
read -p " Domain Baru : " DOM
[ -z "$DOM" ] && echo -e " ${R}[!] Dibatalkan.${N}" && exit 1
if [[ ! "$DOM" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; then
    echo -e " ${R}[!] Format domain tidak valid.${N}"
    exit 1
fi

echo "$DOM" > /etc/xray/domain && echo "$DOM" > /root/domain
echo -e " ${Y}[*] Menghentikan Nginx & meminta sertifikat SSL baru...${N}"
systemctl stop nginx

if [ ! -f /root/.acme.sh/acme.sh ]; then
    curl -s https://get.acme.sh | sh -s email=admin@${DOM}
    /root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
fi

/root/.acme.sh/acme.sh --issue -d "$DOM" --standalone --keylength ec-256 --force
/root/.acme.sh/acme.sh --install-cert -d "$DOM" --ecc --fullchain-file /etc/xray/xray.crt --key-file /etc/xray/xray.key

if [ ! -s /etc/xray/xray.crt ] || [ ! -s /etc/xray/xray.key ]; then
    echo -e " ${Y}[!] SSL Let's Encrypt gagal/limit, membuat SSL fallback agar Nginx tetap aktif...${N}"
    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
      -keyout /etc/xray/xray.key -out /etc/xray/xray.crt \
      -subj "/CN=${DOM}" >/dev/null 2>&1
fi
chmod 644 /etc/xray/xray.crt && chmod 600 /etc/xray/xray.key

sed -i "s/server_name .*/server_name ${DOM};/" /etc/nginx/conf.d/sanggar.conf
if nginx -t >/dev/null 2>&1; then
    systemctl restart nginx xray ws dropbear 2>/dev/null
    echo -e " ${G}[OK] Domain & SSL berhasil diperbarui ke ${DOM}!${N}"
else
    echo -e " ${R}[!] Konfigurasi Nginx bermasalah:${N}"
    nginx -t
fi
EOF

cat << 'EOF' > /usr/local/sbin/fix-banner
#!/bin/bash
echo " Paste banner HTML lalu tekan Enter + Ctrl+D:"
TMP=$(mktemp); cat > "$TMP"
[ -s "$TMP" ] && mv "$TMP" /etc/issue.net && systemctl restart dropbear && echo " [OK] Banner updated!" || rm -f "$TMP"
EOF

cat << 'EOF' > /usr/local/sbin/fix-xray
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
clear
echo -e "\n ${B}${C}CEK & FIX XRAY / NGINX / WS / DROPBEAR${N}"
echo -e " ${D}------------------------------------------${N}"
mkdir -p /var/log/xray && touch /var/log/xray/access.log /var/log/xray/error.log
chown -R nobody:nogroup /var/log/xray && chmod 755 /var/log/xray && chmod 666 /var/log/xray/*.log
systemctl unmask xray nginx dropbear ws 2>/dev/null
systemctl daemon-reload
systemctl restart xray
sleep 1
systemctl is-active --quiet xray && echo -e " Xray    : ${G}ON (active)${N}" || { echo -e " Xray    : ${R}OFF${N}"; journalctl -u xray -n 10 --no-pager; }
if nginx -t >/dev/null 2>&1; then
    systemctl restart nginx && echo -e " Nginx   : ${G}ON (active)${N}"
else
    echo -e " Nginx   : ${R}OFF${N}"; nginx -t
fi
systemctl restart dropbear ws 2>/dev/null
systemctl is-active --quiet dropbear && echo -e " Dropbr  : ${G}ON (active)${N}" || echo -e " Dropbr  : ${R}OFF${N}"
systemctl is-active --quiet ws && echo -e " WS      : ${G}ON (active)${N}" || echo -e " WS      : ${R}OFF${N}"
echo -e " ${D}------------------------------------------${N}"
EOF

# ==========================================================
# 10. BACKUP & RESTORE TELEGRAM (TERPUSAT IP + DATA AKUN)
# ==========================================================
cat << 'EOF' > /usr/local/sbin/backup-tg
#!/bin/bash
set -f
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CFG_TG="/etc/sanggar/tg-backup.conf"
mkdir -p /etc/sanggar /tmp

[ -f "$CFG_TG" ] && source "$CFG_TG"
B_TOKEN="${BACKUP_BOT_TOKEN:-$BOT_TOKEN}"
B_CHAT="${BACKUP_CHAT_ID:-$CHAT_ID}"

if [ -z "$B_TOKEN" ] || [ -z "$B_CHAT" ]; then
    echo -e "\n ${R}[!] Key & ID Bot Backup belum diset.${N}"
    exit 1
fi

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache
IPVPS=$(curl -4sS --max-time 5 ifconfig.me 2>/dev/null | tr -d '[:space:]')
[ -z "$IPVPS" ] && IPVPS=$(hostname -I 2>/dev/null | awk '{print $1}' | tr -d '[:space:]')
[ -z "$IPVPS" ] && IPVPS="unknown-ip"

DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(hostname -f 2>/dev/null | tr -d '[:space:]')

IP_SAFE=$(printf '%s' "$IPVPS" | tr -c '0-9A-Za-z._-' '_')
TGL=$(date +"%Y-%m-%d_%H%M%S")
OUT_NAME="sanggar-backup-${IP_SAFE}-${TGL}.tar.gz"
OUT_PATH="/tmp/${OUT_NAME}"

TARGETS=()
for p in /etc/sanggar /usr/local/etc/xray/config.json /etc/xray/domain /etc/xray/xray.crt /etc/xray/xray.key /etc/issue.net /root/.config/rclone/rclone.conf; do
    [ -e "$p" ] && TARGETS+=("$p")
done

rm -f "$OUT_PATH"
TAR_ERR=$(tar -czf "$OUT_PATH" "${TARGETS[@]}" 2>&1)
if [ ! -f "$OUT_PATH" ] || [ ! -s "$OUT_PATH" ]; then
    echo -e " ${R}[!] Gagal membuat file backup di ${OUT_PATH}:${N} ${TAR_ERR}"
    exit 1
fi

LABEL_BACKUP="backup dari ${IPVPS}"
CAPTION="<b>${LABEL_BACKUP}</b>
• IP VPS : <code>${IPVPS}</code>
• Domain : <code>${DOM:-localhost}</code>
• Waktu  : <code>$(date +"%d %b %Y %H:%M:%S WIB")</code>
• File   : <code>${OUT_NAME}</code>"

RESP=$(curl -4sS --max-time 60 \
  -F "chat_id=${B_CHAT}" \
  --form-string "caption=${CAPTION}" \
  -F "parse_mode=HTML" \
  -F "document=@-;filename=${OUT_NAME}" \
  "https://api.telegram.org/bot${B_TOKEN}/sendDocument" < "$OUT_PATH" 2>&1)
RC=$?
rm -f "$OUT_PATH"

if [ "$RC" -eq 0 ] && printf '%s' "$RESP" | grep -q '"ok":true'; then
    echo -e " ${G}[OK] ${LABEL_BACKUP} berhasil dikirim ke Bot Backup!${N}"
else
    echo -e " ${R}[!] Gagal kirim ${LABEL_BACKUP} (code ${RC}):${N} ${RESP:-tidak ada respon}"
    exit 1
fi
EOF

cat << 'EOF' > /usr/local/sbin/restore-tg
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'

BK_FILE="$1"
if [ -z "$BK_FILE" ]; then
    BK_FILE=$(ls -t /tmp/sanggar-backup-*.tar.gz /root/sanggar-backup-*.tar.gz 2>/dev/null | head -n1)
fi

if [ -z "$BK_FILE" ] || [ ! -f "$BK_FILE" ]; then
    echo -e "\n ${R}[!] File backup .tar.gz tidak ditemukan.${N}"
    echo -e " ${D}Cara pakai: restore-tg /tmp/sanggar-backup-xxxx.tar.gz${N}"
    exit 1
fi

if ! tar -tzf "$BK_FILE" >/dev/null 2>&1; then
    echo -e "\n ${R}[!] File arsip rusak atau bukan format .tar.gz valid.${N}"
    exit 1
fi

DOM_TUJUAN=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM_TUJUAN" ] && DOM_TUJUAN=$(tr -d '[:space:]' < /root/domain 2>/dev/null)

TMP_EXT=$(mktemp -d)
tar -xzf "$BK_FILE" -C "$TMP_EXT"

mkdir -p /etc/sanggar/ssh /etc/sanggar/xray /etc/sanggar/lock
[ -d "$TMP_EXT/etc/sanggar/ssh" ] && cp -f "$TMP_EXT/etc/sanggar/ssh/"*.db /etc/sanggar/ssh/ 2>/dev/null || true
[ -d "$TMP_EXT/etc/sanggar/xray" ] && cp -f "$TMP_EXT/etc/sanggar/xray/"*.db /etc/sanggar/xray/ 2>/dev/null || true
[ -f "$TMP_EXT/etc/sanggar/tg-backup.conf" ] && cp -f "$TMP_EXT/etc/sanggar/tg-backup.conf" /etc/sanggar/tg-backup.conf && chmod 600 /etc/sanggar/tg-backup.conf

CNT_SSH=0
for f in /etc/sanggar/ssh/*.db; do
    [ -e "$f" ] || continue
    IFS='|' read -r U P EXP LIM < "$f"
    [ -z "$U" ] || [ -z "$P" ] && continue
    LIM=${LIM:-2}; EXP=${EXP:-$(date -d "+7 days" +"%Y-%m-%d")}
    if id "$U" >/dev/null 2>&1; then
        usermod -e "$EXP" -s /bin/false "$U" >/dev/null 2>&1 || true
        echo -e "${P}\n${P}" | passwd "$U" >/dev/null 2>&1 || true
    else
        useradd -e "$EXP" -s /bin/false -M "$U" >/dev/null 2>&1 && echo -e "${P}\n${P}" | passwd "$U" >/dev/null 2>&1 || true
    fi
    passwd -u "$U" >/dev/null 2>&1 || true
    CNT_SSH=$((CNT_SSH + 1))
done

CNT_XRAY=0
for f in /etc/sanggar/xray/*.db; do
    [ -e "$f" ] || continue
    IFS='|' read -r P U CRED EXP < "$f"
    [ -z "$P" ] || [ -z "$CRED" ] && continue
    [ -f "/etc/sanggar/lock/xray-${P}-${U}.lock" ] && continue
    /usr/local/sbin/xray-helper add "$P" "$CRED" "$U" && CNT_XRAY=$((CNT_XRAY + 1))
done

if [ -n "$DOM_TUJUAN" ]; then
    echo "$DOM_TUJUAN" > /etc/xray/domain
    echo "$DOM_TUJUAN" > /root/domain
fi

chown -R nobody:nogroup /var/log/xray 2>/dev/null || true
chmod 666 /var/log/xray/*.log 2>/dev/null || true
rm -rf "$TMP_EXT"

systemctl restart xray nginx dropbear ws sanggar-iplimit 2>/dev/null
echo -e "\n ${G}[OK] Restore selesai dari: ${Y}${BK_FILE}${N}"
echo -e " ${D}------------------------------------------${N}"
echo -e " Akun SSH  : ${G}${CNT_SSH} akun${N}"
echo -e " Akun Xray : ${G}${CNT_XRAY} akun${N}"
echo -e " Domain    : ${C}${DOM_TUJUAN:-tetap}${N} (SSL VPS baru dipertahankan)"
echo -e " ${D}------------------------------------------${N}"
EOF

cat << 'EOF' > /usr/local/sbin/m-backup
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CFG_TG="/etc/sanggar/tg-backup.conf"
CRON_TG="/etc/cron.d/sanggar-backup"
pr(){ echo ""; read -p " Enter..."; }

save_conf() {
    cat << CONF > "$CFG_TG"
BACKUP_BOT_TOKEN="${BACKUP_BOT_TOKEN}"
BACKUP_CHAT_ID="${BACKUP_CHAT_ID}"
AKUN_BOT_TOKEN="${AKUN_BOT_TOKEN}"
AKUN_CHAT_ID="${AKUN_CHAT_ID}"
AKUN_AUTO_NOTIF="${AKUN_AUTO_NOTIF:-1}"
BOT_TOKEN="${BACKUP_BOT_TOKEN}"
CHAT_ID="${BACKUP_CHAT_ID}"
CONF
    chmod 600 "$CFG_TG"
}

menu_data_akun() {
    while true; do
        [ -f "$CFG_TG" ] && source "$CFG_TG"
        A_TOKEN="${AKUN_BOT_TOKEN:-${NOTIF_BOT_TOKEN:-}}"
        A_CHAT="${AKUN_CHAT_ID:-${NOTIF_CHAT_ID:-}}"
        AUTO_ST="${G}AKTIF${N}"
        [ "${AKUN_AUTO_NOTIF:-1}" = "0" ] && AUTO_ST="${Y}NONAKTIF${N}"

        clear
        echo -e "\n ${B}${C}PENGATURAN BOT DATA AKUN (3 OPSI)${N}"
        echo -e " ${D}--------------------------------------------------${N}"
        echo -e " ID Akun     : ${Y}${A_CHAT:--}${N}"
        echo -e " Key Akun    : ${D}${A_TOKEN:+terisi}${A_TOKEN:-kosong}${N}"
        echo -e " Auto-Notif  : ${AUTO_ST}"
        echo -e " ${D}--------------------------------------------------${N}"
        echo -e " ${C}[01]${N} Kirim Rekap Data Akun Sekarang"
        echo -e " ${C}[02]${N} Aktifkan / Matikan Auto-Notif Buat Akun"
        echo -e " ${C}[03]${N} Tes Koneksi Bot Data Akun (getMe)"
        echo -e " ${R}[00]${N} Kembali ke Menu Backup"
        echo -e " ${D}--------------------------------------------------${N}"
        echo -ne " ${C}Data Akun ›${N} "; read -r aopt
        case $aopt in
            1|01) clear; /usr/local/sbin/send-akun-rekap; pr ;;
            2|02)
                clear
                if [ "${AKUN_AUTO_NOTIF:-1}" = "0" ]; then
                    AKUN_AUTO_NOTIF="1"
                    save_conf
                    echo -e "\n ${G}[OK] Auto-Notif pembuatan akun DIAKTIFKAN.${N}"
                else
                    AKUN_AUTO_NOTIF="0"
                    save_conf
                    echo -e "\n ${Y}[OK] Auto-Notif pembuatan akun DINONAKTIFKAN.${N}"
                fi
                pr
                ;;
            3|03)
                clear
                if [ -z "$A_TOKEN" ]; then
                    echo -e "\n ${R}[!] Key Bot Data Akun belum diisi.${N}"
                else
                    echo -e "\n ${C}Mengecek Bot Data Akun...${N}"
                    curl -4sS --max-time 10 "https://api.telegram.org/bot${A_TOKEN}/getMe"; echo ""
                fi
                pr
                ;;
            0|00|x|X) return ;;
        esac
    done
}

while true; do
    [ -f "$CFG_TG" ] && source "$CFG_TG"
    B_TOKEN="${BACKUP_BOT_TOKEN:-$BOT_TOKEN}"
    B_CHAT="${BACKUP_CHAT_ID:-$CHAT_ID}"
    A_TOKEN="${AKUN_BOT_TOKEN:-${NOTIF_BOT_TOKEN:-}}"
    A_CHAT="${AKUN_CHAT_ID:-${NOTIF_CHAT_ID:-}}"

    ST_BK="${R}Belum diset${N}"; [ -n "$B_TOKEN" ] && [ -n "$B_CHAT" ] && ST_BK="${G}ID:${B_CHAT}${N}"
    ST_AK="${R}Belum diset${N}"; [ -n "$A_TOKEN" ] && [ -n "$A_CHAT" ] && ST_AK="${G}ID:${A_CHAT}${N}"
    ST_CRON="${Y}Nonaktif${N}"; [ -f "$CRON_TG" ] && ST_CRON="${G}Aktif (00:00 WIB)${N}"
    ST_BOT="${R}OFF${N}"; systemctl is-active --quiet sanggar-tg-bot 2>/dev/null && ST_BOT="${G}ON (Aktif)${N}"

    clear
    echo -e "\n ${B}${C}MENU [07] BOT TELEGRAM (BACKUP & DATA AKUN)${N}"
    echo -e " ${D}--------------------------------------------------${N}"
    echo -e " Bot Backup    : ${ST_BK}"
    echo -e " Bot Data Akun : ${ST_AK}"
    echo -e " Bot Menu Akun : ${ST_BOT}"
    echo -e " Auto-Backup   : ${ST_CRON}"
    echo -e " ${D}--------------------------------------------------${N}"
    echo -e " ${C}[01]${N} Backup Sekarang (Kirim .tar.gz)"
    echo -e " ${C}[02]${N} Set ID & Key Bot Backup (Opsi 1)"
    echo -e " ${C}[03]${N} Set ID & Key Bot Data Akun (Opsi 2)"
    echo -e " ${C}[04]${N} Menu Data Akun (3 Opsi)"
    echo -e " ${C}[05]${N} Aktifkan / Matikan Auto-Backup 00:00"
    echo -e " ${G}[06]${N} Restore Backup Lokal (.tar.gz)"
    echo -e " ${C}[07]${N} Start / Restart Bot Menu Akun Tele"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}--------------------------------------------------${N}"
    echo -ne " ${C}Backup ›${N} "; read -r opt
    case $opt in
        1|01) clear; /usr/local/sbin/backup-tg; pr ;;
        2|02)
            clear
            echo -e "\n ${B}${C}SET ID & KEY BOT BACKUP${N}"
            echo -e " ${D}--------------------------------------------------${N}"
            read -p " ID Backup  [${B_CHAT}]: " IN_BC
            read -p " Key Backup [enter=tetap] : " IN_BT
            [ -n "$IN_BC" ] && BACKUP_CHAT_ID="$IN_BC"
            [ -n "$IN_BT" ] && BACKUP_BOT_TOKEN="$IN_BT"
            if [ -z "$BACKUP_CHAT_ID" ] || [ -z "$BACKUP_BOT_TOKEN" ]; then
                echo -e "\n ${R}[!] ID Backup dan Key Backup wajib terisi.${N}"
            else
                save_conf
                echo -e "\n ${G}[OK] ID & Key Bot Backup tersimpan!${N}"
            fi
            pr
            ;;
        3|03)
            clear
            echo -e "\n ${B}${C}SET ID & KEY BOT DATA AKUN${N}"
            echo -e " ${D}--------------------------------------------------${N}"
            read -p " ID Data Akun  [${A_CHAT}]: " IN_AC
            read -p " Key Data Akun [enter=tetap] : " IN_AT
            [ -n "$IN_AC" ] && AKUN_CHAT_ID="$IN_AC"
            [ -n "$IN_AT" ] && AKUN_BOT_TOKEN="$IN_AT"
            if [ -z "$AKUN_CHAT_ID" ] || [ -z "$AKUN_BOT_TOKEN" ]; then
                echo -e "\n ${R}[!] ID Data Akun dan Key Data Akun wajib terisi.${N}"
            else
                save_conf
                systemctl restart sanggar-tg-bot >/dev/null 2>&1 || true
                echo -e "\n ${G}[OK] ID & Key Bot Data Akun tersimpan & Bot Panel di-restart!${N}"
            fi
            pr
            ;;
        4|04) menu_data_akun ;;
        5|05)
            clear
            if [ -f "$CRON_TG" ]; then
                rm -f "$CRON_TG"
                systemctl restart cron >/dev/null 2>&1
                echo -e "\n ${Y}[OK] Auto-backup harian dimatikan.${N}"
            else
                echo "0 0 * * * root /usr/local/sbin/backup-tg >/var/log/sanggar-backup.log 2>&1" > "$CRON_TG"
                systemctl restart cron >/dev/null 2>&1
                echo -e "\n ${G}[OK] Auto-backup harian aktif tiap 00:00 WIB!${N}"
            fi
            pr
            ;;
        6|06)
            clear
            echo -e "\n ${B}${C}RESTORE BACKUP DARI FILE .TAR.GZ${N}"
            ls -lh /tmp/sanggar-backup-*.tar.gz /root/sanggar-backup-*.tar.gz 2>/dev/null || true
            echo ""
            read -p " Path file .tar.gz [enter=otomatis terbaru]: " BK_PATH
            /usr/local/sbin/restore-tg "$BK_PATH"
            pr
            ;;
        7|07)
            clear
            systemctl enable sanggar-tg-bot >/dev/null 2>&1 || true
            systemctl restart sanggar-tg-bot >/dev/null 2>&1 || true
            sleep 1
            if systemctl is-active --quiet sanggar-tg-bot 2>/dev/null; then
                echo -e "\n ${G}[OK] Bot Menu Akun Telegram aktif! Ketik /menu di bot.${N}"
            else
                echo -e "\n ${R}[!] Bot gagal jalan. Pastikan ID & Key Bot Data Akun sudah diisi.${N}"
            fi
            pr
            ;;
        0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/sanggar-tg-bot
#!/usr/bin/env python3
import os, re, time, json, subprocess, urllib.request, urllib.parse

CFG_PATH = "/etc/sanggar/tg-backup.conf"
STATE = {}

def load_cfg():
    cfg = {}
    if os.path.exists(CFG_PATH):
        with open(CFG_PATH) as f:
            for line in f:
                line = line.strip()
                if "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    cfg[k.strip()] = v.strip().strip('"').strip("'")
    token = cfg.get("AKUN_BOT_TOKEN") or cfg.get("NOTIF_BOT_TOKEN") or cfg.get("BACKUP_BOT_TOKEN") or cfg.get("BOT_TOKEN", "")
    admins = {x for x in [
        cfg.get("AKUN_CHAT_ID", ""),
        cfg.get("NOTIF_CHAT_ID", ""),
        cfg.get("BACKUP_CHAT_ID", ""),
        cfg.get("CHAT_ID", "")
    ] if x}
    return token, admins

def tg_api(token, method, data):
    url = f"https://api.telegram.org/bot{token}/{method}"
    encoded = urllib.parse.urlencode(data).encode("utf-8")
    req = urllib.request.Request(url, data=encoded, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=35) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return {}

def clean_ansi(txt):
    return re.sub(r'\x1b\[[0-9;]*m', '', txt or "").strip()

def run_cmd(args):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=60)
        return clean_ansi(p.stdout or p.stderr)
    except Exception as e:
        return f"[!] Error: {e}"

def get_header():
    dom = "localhost"
    if os.path.exists("/etc/xray/domain"):
        with open("/etc/xray/domain") as f:
            dom = f.read().strip() or dom
    ssh_c = len([x for x in os.listdir("/etc/sanggar/ssh") if x.endswith(".db")]) if os.path.isdir("/etc/sanggar/ssh") else 0
    xray_files = [x for x in os.listdir("/etc/sanggar/xray") if x.endswith(".db")] if os.path.isdir("/etc/sanggar/xray") else []
    vm_c = len([x for x in xray_files if x.startswith("vmess-")])
    vl_c = len([x for x in xray_files if x.startswith("vless-")])
    tr_c = len([x for x in xray_files if x.startswith("trojan-")])
    return (
        "◇-------------------------------------◇\n"
        "PANEL BOT SANGGAR VIP\n"
        "◇-------------------------------------◇\n"
        f"Domain : {dom}\n"
        f"Akun   : SSH:{ssh_c} | VM:{vm_c} | VL:{vl_c} | TR:{tr_c}\n"
        "◇-------------------------------------◇\n"
        "Pilih menu di bawah ini:"
    )

def main_kb():
    return json.dumps({
        "inline_keyboard": [
            [{"text": "➕ Buat SSH", "callback_data": "create_ssh"}, {"text": "⚡ Trial SSH", "callback_data": "trial_ssh"}],
            [{"text": "➕ Buat VMess", "callback_data": "create_vmess"}, {"text": "⚡ Trial VMess", "callback_data": "trial_vmess"}],
            [{"text": "➕ Buat VLESS", "callback_data": "create_vless"}, {"text": "⚡ Trial VLESS", "callback_data": "trial_vless"}],
            [{"text": "➕ Buat Trojan", "callback_data": "create_trojan"}, {"text": "⚡ Trial Trojan", "callback_data": "trial_trojan"}],
            [{"text": "📋 List Akun", "callback_data": "list_all"}, {"text": "🗑 Hapus Akun", "callback_data": "del_menu"}],
            [{"text": "📊 Info Server", "callback_data": "srv_info"}, {"text": "💾 Backup VPS", "callback_data": "srv_backup"}]
        ]
    })

def days_kb():
    return json.dumps({
        "inline_keyboard": [
            [{"text": "3 Hari", "callback_data": "pick_3"}, {"text": "7 Hari", "callback_data": "pick_7"}, {"text": "15 Hari", "callback_data": "pick_15"}],
            [{"text": "30 Hari", "callback_data": "pick_30"}, {"text": "60 Hari", "callback_data": "pick_60"}, {"text": "90 Hari", "callback_data": "pick_90"}],
            [{"text": "« Batal / Menu", "callback_data": "menu"}]
        ]
    })

def limit_kb():
    return json.dumps({
        "inline_keyboard": [
            [{"text": "1 IP", "callback_data": "pick_1"}, {"text": "2 IP", "callback_data": "pick_2"}, {"text": "3 IP", "callback_data": "pick_3"}],
            [{"text": "« Batal / Menu", "callback_data": "menu"}]
        ]
    })

def del_kb():
    return json.dumps({
        "inline_keyboard": [
            [{"text": "🗑 Hapus SSH", "callback_data": "del_ssh"}, {"text": "🗑 Hapus VMess", "callback_data": "del_vmess"}],
            [{"text": "🗑 Hapus VLESS", "callback_data": "del_vless"}, {"text": "🗑 Hapus Trojan", "callback_data": "del_trojan"}],
            [{"text": "« Kembali ke Menu", "callback_data": "menu"}]
        ]
    })

def back_kb():
    return json.dumps({"inline_keyboard": [[{"text": "« Kembali ke Menu", "callback_data": "menu"}]]})

def list_accounts_text():
    lines = ["◇-------------------------------------◇", "DAFTAR AKUN AKTIF", "◇-------------------------------------◇", "[SSH]"]
    ssh_dir = "/etc/sanggar/ssh"
    ssh_found = False
    if os.path.isdir(ssh_dir):
        for fn in sorted(os.listdir(ssh_dir)):
            if fn.endswith(".db"):
                ssh_found = True
                parts = open(os.path.join(ssh_dir, fn)).read().strip().split("|")
                u = parts[0]
                exp = parts[2] if len(parts) > 2 else "-"
                lim = parts[3] if len(parts) > 3 else "2"
                lines.append(f"• {u} | Exp: {exp} | {lim}IP")
    if not ssh_found:
        lines.append("- (kosong)")

    lines.extend(["◇-------------------------------------◇", "[VMESS / VLESS / TROJAN]"])
    xray_dir = "/etc/sanggar/xray"
    xray_found = False
    if os.path.isdir(xray_dir):
        for fn in sorted(os.listdir(xray_dir)):
            if fn.endswith(".db"):
                xray_found = True
                parts = open(os.path.join(xray_dir, fn)).read().strip().split("|")
                pr = parts[0].upper()
                u = parts[1] if len(parts) > 1 else "-"
                exp = parts[3] if len(parts) > 3 else "-"
                lines.append(f"• [{pr}] {u} | Exp: {exp}")
    if not xray_found:
        lines.append("- (kosong)")
    lines.append("◇-------------------------------------◇")
    return "\n".join(lines)

def delete_account(proto, user):
    user = user.strip()
    if not user:
        return "[!] Username kosong."
    if proto == "ssh":
        db = f"/etc/sanggar/ssh/{user}.db"
        if not os.path.exists(db):
            return f"[!] Akun SSH '{user}' tidak ditemukan."
        run_cmd(["pkill", "-u", user])
        run_cmd(["userdel", "-f", user])
        for p in (db, f"/etc/sanggar/lock/{user}.lock"):
            if os.path.exists(p):
                os.remove(p)
        return f"[OK] Akun SSH '{user}' berhasil dihapus."
    else:
        db = f"/etc/sanggar/xray/{proto}-{user}.db"
        if not os.path.exists(db):
            return f"[!] Akun {proto.upper()} '{user}' tidak ditemukan."
        parts = open(db).read().strip().split("|")
        cred = parts[2] if len(parts) > 2 else ""
        run_cmd(["/usr/local/sbin/xray-helper", "del", proto, cred, user])
        for p in (db, f"/etc/sanggar/lock/xray-{proto}-{user}.lock"):
            if os.path.exists(p):
                os.remove(p)
        run_cmd(["systemctl", "restart", "xray"])
        return f"[OK] Akun {proto.upper()} '{user}' berhasil dihapus."

def show_step(token, cid, mid=None):
    st = STATE.get(cid)
    if not st:
        return
    proto = st["proto"].upper()
    step = st["step"]
    data = st["data"]

    if step == "user":
        txt = (
            f"BUAT AKUN {proto} [1/{'4' if st['proto']=='ssh' else '2'}]\n"
            "◇-------------------------------------◇\n"
            "Ketik Username yang diinginkan:\n"
            "(Contoh: budi)"
        )
        kb = back_kb()
    elif step == "pass":
        txt = (
            f"BUAT AKUN {proto} [2/4]\n"
            "◇-------------------------------------◇\n"
            f"Username : {data['user']}\n"
            "◇-------------------------------------◇\n"
            "Ketik Password akun:\n"
            "(Contoh: 123)"
        )
        kb = back_kb()
    elif step == "days":
        n_step = "3/4" if st["proto"] == "ssh" else "2/2"
        info = f"Username : {data['user']}\n"
        if "pass" in data:
            info += f"Password : {data['pass']}\n"
        txt = (
            f"BUAT AKUN {proto} [{n_step}]\n"
            "◇-------------------------------------◇\n"
            f"{info}"
            "◇-------------------------------------◇\n"
            "Pilih atau ketik Masa Aktif (hari):"
        )
        kb = days_kb()
    elif step == "limit":
        txt = (
            f"BUAT AKUN {proto} [4/4]\n"
            "◇-------------------------------------◇\n"
            f"Username : {data['user']}\n"
            f"Password : {data['pass']}\n"
            f"Aktif    : {data['days']} Hari\n"
            "◇-------------------------------------◇\n"
            "Pilih atau ketik Limit IP:"
        )
        kb = limit_kb()
    else:
        return

    if mid:
        tg_api(token, "editMessageText", {"chat_id": cid, "message_id": mid, "text": txt, "reply_markup": kb})
    else:
        res = tg_api(token, "sendMessage", {"chat_id": cid, "text": txt, "reply_markup": kb})
        if res.get("ok"):
            st["mid"] = res["result"]["message_id"]

def execute_create(token, cid, mid=None):
    st = STATE.pop(cid, None)
    if not st:
        return
    proto = st["proto"]
    d = st["data"]
    wait_txt = f"⏳ Membuat akun {proto.upper()} ({d['user']})..."
    if mid:
        tg_api(token, "editMessageText", {"chat_id": cid, "message_id": mid, "text": wait_txt})
    else:
        tg_api(token, "sendMessage", {"chat_id": cid, "text": wait_txt})

    if proto == "ssh":
        out = run_cmd(["/usr/local/sbin/add-ssh", d["user"], d["pass"], str(d["days"]), str(d.get("limit", "2"))])
    else:
        out = run_cmd([f"/usr/local/sbin/add-{proto}", d["user"], str(d["days"])])

    if mid:
        tg_api(token, "editMessageText", {"chat_id": cid, "message_id": mid, "text": (out or "Selesai.")[:4000], "reply_markup": back_kb()})
    else:
        tg_api(token, "sendMessage", {"chat_id": cid, "text": (out or "Selesai.")[:4000], "reply_markup": back_kb()})

def advance_wizard(token, cid, val, mid=None):
    st = STATE.get(cid)
    if not st:
        return
    proto = st["proto"]
    step = st["step"]
    parts = val.strip().split()
    if not parts:
        return

    if step == "user" and proto == "ssh" and len(parts) >= 3:
        st["data"] = {"user": parts[0], "pass": parts[1], "days": parts[2], "limit": parts[3] if len(parts) >= 4 else "2"}
        execute_create(token, cid, mid)
        return
    if step == "user" and proto != "ssh" and len(parts) >= 2:
        st["data"] = {"user": parts[0], "days": parts[1]}
        execute_create(token, cid, mid)
        return

    token_val = parts[0]
    if step == "user":
        st["data"]["user"] = token_val
        st["step"] = "pass" if proto == "ssh" else "days"
        show_step(token, cid, mid)
    elif step == "pass":
        st["data"]["pass"] = token_val
        st["step"] = "days"
        show_step(token, cid, mid)
    elif step == "days":
        if not token_val.isdigit():
            tg_api(token, "sendMessage", {"chat_id": cid, "text": "[!] Masukkan angka hari (contoh: 30).", "reply_markup": back_kb()})
            return
        st["data"]["days"] = token_val
        if proto == "ssh":
            st["step"] = "limit"
            show_step(token, cid, mid)
        else:
            execute_create(token, cid, mid)
    elif step == "limit":
        if not token_val.isdigit():
            tg_api(token, "sendMessage", {"chat_id": cid, "text": "[!] Masukkan angka limit IP (contoh: 2).", "reply_markup": back_kb()})
            return
        st["data"]["limit"] = token_val
        execute_create(token, cid, mid)

def main():
    offset = 0
    while True:
        token, admins = load_cfg()
        if not token:
            time.sleep(5)
            continue

        res = tg_api(token, "getUpdates", {"offset": offset, "timeout": 25})
        for upd in res.get("result", []):
            offset = upd["update_id"] + 1

            if "callback_query" in upd:
                cb = upd["callback_query"]
                cid = str(cb["message"]["chat"]["id"])
                mid = cb["message"]["message_id"]
                data = cb.get("data", "")
                tg_api(token, "answerCallbackQuery", {"callback_query_id": cb["id"]})

                if admins and cid not in admins:
                    continue

                if data.startswith("pick_") and cid in STATE:
                    picked = data.split("_", 1)[1]
                    advance_wizard(token, cid, picked, mid)
                    continue

                STATE.pop(cid, None)

                if data == "menu":
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": get_header(),
                        "reply_markup": main_kb()
                    })
                elif data in ("create_ssh", "create_vmess", "create_vless", "create_trojan"):
                    proto = data.split("_")[1]
                    STATE[cid] = {"proto": proto, "step": "user", "data": {}, "mid": mid}
                    show_step(token, cid, mid)
                elif data.startswith("trial_"):
                    proto = data.split("_")[1]
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": f"⏳ Membuat Trial {proto.upper()} 30 menit..."
                    })
                    out = run_cmd([f"/usr/local/sbin/trial-{proto}", "30"])
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": (out or "Selesai.")[:4000],
                        "reply_markup": back_kb()
                    })
                elif data == "list_all":
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": list_accounts_text()[:4000],
                        "reply_markup": back_kb()
                    })
                elif data == "del_menu":
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": "HAPUS AKUN\n◇-------------------------------------◇\nPilih jenis akun yang akan dihapus:",
                        "reply_markup": del_kb()
                    })
                elif data in ("del_ssh", "del_vmess", "del_vless", "del_trojan"):
                    proto = data.split("_")[1]
                    STATE[cid] = {"del_proto": proto, "mid": mid}
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": f"HAPUS AKUN {proto.upper()}\n◇-------------------------------------◇\nKirim username yang akan dihapus:",
                        "reply_markup": back_kb()
                    })
                elif data == "srv_info":
                    out = run_cmd(["/usr/local/sbin/cek-port"])
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": (out or "Info tidak tersedia.")[:4000],
                        "reply_markup": back_kb()
                    })
                elif data == "srv_backup":
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": "⏳ Mengirim file backup ke Bot Backup..."
                    })
                    out = run_cmd(["/usr/local/sbin/backup-tg"])
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": (out or "Backup selesai.")[:4000],
                        "reply_markup": back_kb()
                    })

            elif "message" in upd and "text" in upd["message"]:
                msg = upd["message"]
                cid = str(msg["chat"]["id"])
                txt = msg["text"].strip()

                if admins and cid not in admins:
                    continue

                if txt in ("/start", "/menu", "menu"):
                    STATE.pop(cid, None)
                    tg_api(token, "sendMessage", {
                        "chat_id": cid,
                        "text": get_header(),
                        "reply_markup": main_kb()
                    })
                elif cid in STATE:
                    st = STATE[cid]
                    if "del_proto" in st:
                        STATE.pop(cid, None)
                        out = delete_account(st["del_proto"], txt.split()[0])
                        tg_api(token, "sendMessage", {"chat_id": cid, "text": out, "reply_markup": back_kb()})
                    else:
                        advance_wizard(token, cid, txt, None)

if __name__ == "__main__":
    main()
EOF

# ==========================================================
# 11. MONITORING SISTEM, BANDWIDTH, CLEAN RAM & AUTO-REBOOT
# ==========================================================
cat << 'EOF' > /usr/local/sbin/cek-port
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
CRT="/etc/xray/xray.crt"

clear
echo -e "\n ${B}${C}INFO SISTEM, PORT & SSL${N}"
echo -e " ${D}------------------------------------------${N}"

echo -e " ${B}SERVIS${N}"
if systemctl is-active --quiet ssh 2>/dev/null || systemctl is-active --quiet sshd 2>/dev/null; then
    printf "  ${G}●${N} %-16s ${G}ACTIVE${N}\n" "ssh/sshd"
else
    printf "  ${R}○${N} %-16s ${R}OFF${N}\n" "ssh/sshd"
fi

for svc in dropbear ws nginx xray sanggar-iplimit sanggar-tg-bot cron; do
    if systemctl is-active --quiet "$svc" 2>/dev/null; then
        printf "  ${G}●${N} %-16s ${G}ACTIVE${N}\n" "$svc"
    else
        printf "  ${R}○${N} %-16s ${R}OFF${N}\n" "$svc"
    fi
done

if ufw status 2>/dev/null | grep -q "Status: active"; then
    printf "  ${G}●${N} %-16s ${G}ACTIVE${N}\n" "ufw"
else
    printf "  ${R}○${N} %-16s ${R}OFF${N}\n" "ufw"
fi

echo -e "\n ${B}PORT LISTENING${N}"
PORTS_INFO=(
    "22|OpenSSH"
    "80|Nginx HTTP/WS"
    "443|Nginx HTTPS/TLS"
    "109|Dropbear Alt"
    "143|Dropbear Main"
    "8080|WS-SSH Backend"
    "10001|Xray VMess WS"
    "10002|Xray VLESS WS"
    "10003|Xray Trojan WS"
)
SS_OUT=$(ss -tulpn 2>/dev/null)
for item in "${PORTS_INFO[@]}"; do
    P="${item%%|*}"
    DESC="${item##*|}"
    if echo "$SS_OUT" | grep -qE ":${P}\b"; then
        printf "  ${G}●${N} %-6s %-18s ${G}OPEN${N}\n" "$P" "$DESC"
    else
        printf "  ${R}○${N} %-6s %-18s ${R}CLOSED${N}\n" "$P" "$DESC"
    fi
done

echo -e "\n ${B}SERTIFIKAT SSL (${DOM})${N}"
if [ -f "$CRT" ]; then
    END_RAW=$(openssl x509 -enddate -noout -in "$CRT" 2>/dev/null | cut -d= -f2)
    if [ -n "$END_RAW" ]; then
        END_TS=$(date -d "$END_RAW" +%s 2>/dev/null)
        NOW_TS=$(date +%s)
        DAYS_LEFT=$(( (END_TS - NOW_TS) / 86400 ))
        if [ "$DAYS_LEFT" -gt 15 ]; then
            COL="$G"
        elif [ "$DAYS_LEFT" -gt 0 ]; then
            COL="$Y"
        else
            COL="$R"
        fi
        echo -e "  Exp   : ${C}${END_RAW}${N}"
        echo -e "  Sisa  : ${COL}${DAYS_LEFT} hari lagi${N}"
    else
        echo -e "  ${R}[!] Gagal membaca tanggal sertifikat.${N}"
    fi
else
    echo -e "  ${R}[!] File ${CRT} tidak ditemukan.${N}"
fi

echo -e "\n ${B}RESOURCE VPS${N}"
RAM_INFO=$(free -h | awk '/Mem:/ {printf "%s terpakai / %s total (Sisa: %s)", $3, $2, $7}')
DISK_INFO=$(df -h / | awk 'NR==2 {printf "%s terpakai / %s total (Sisa: %s, %s)", $3, $2, $4, $5}')
LOAD_INFO=$(uptime | awk -F'load average:' '{print $2}' | xargs)
echo -e "  RAM   : ${Y}${RAM_INFO}${N}"
echo -e "  Disk  : ${C}${DISK_INFO}${N}"
echo -e "  Load  : ${D}${LOAD_INFO}${N}"
echo -e " ${D}------------------------------------------${N}"
EOF

cat << 'EOF' > /usr/local/sbin/cek-bw
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; W='\033[97m'; D='\033[90m'; N='\033[0m'; B='\033[1m'

fmt_bytes() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b >= 1073741824) printf "%.2f GB", b/1073741824;
        else if (b >= 1048576) printf "%.2f MB", b/1048576;
        else if (b >= 1024) printf "%.2f KB", b/1024;
        else printf "%d B", b;
    }'
}

clear
echo -e "\n ${B}${C}MONITORING PENGGUNAAN BANDWIDTH (BW)${N}"
echo -e " ${D}----------------------------------------------------${N}"
echo -e " ${B}${W}1. TRAFIK VPS (HARI INI & KEMARIN)${N}"
if command -v vnstat >/dev/null 2>&1; then
    vnstat -d 2 2>/dev/null | grep -E "^\s*(20[0-9]{2}-[0-9]{2}-[0-9]{2}|today|yesterday)" | awk '
    {
        tgl=$1
        rx=$2 " " $3
        tx=$5 " " $6
        tot=$8 " " $9
        printf "  • %-11s | RX: %-10s | TX: %-10s | Total: %s\n", tgl, rx, tx, tot
    }'
    if ! vnstat -d 2 2>/dev/null | grep -qE "^\s*(20[0-9]{2}-[0-9]{2}-[0-9]{2}|today|yesterday)"; then
        TODAY_ONELINE=$(vnstat --oneline 2>/dev/null | awk -F';' '{print "RX: "$2" | TX: "$3" | Total: "$4}')
        echo -e "  • Hari Ini   | ${G}${TODAY_ONELINE:-Menunggu data vnstat}${N}"
    fi
else
    echo -e "  ${R}[!] vnstat belum terpasang.${N}"
fi

echo -e " ${D}----------------------------------------------------${N}"
echo -e " ${B}${W}2. TOP USER BW TERBESAR (VMESS / VLESS / TROJAN)${N}"
printf "  ${B}%-4s %-13s %-8s %-11s %-11s${N}\n" "NO" "USER" "PROTO" "UPLOAD" "DOWNLOAD"

XRAY_BIN=$(command -v xray || echo "/usr/local/bin/xray")
RAW_STATS=$($XRAY_BIN api statsquery --server=127.0.0.1:10085 2>/dev/null)

if [ -n "$RAW_STATS" ]; then
    RANK_DATA=$(echo "$RAW_STATS" | awk '
    /"name":/ {
        gsub(/[",]/, "", $2)
        name=$2
    }
    /"value":/ {
        gsub(/[",]/, "", $2)
        val=$2+0
        if (name ~ /^user>>>/) {
            split(name, a, ">>>")
            u=a[2]
            dir=a[4]
            if (u != "" && u != "default") {
                if (dir == "uplink") up[u]+=val
                if (dir == "downlink") dn[u]+=val
                tot[u]+=val
            }
        }
    }
    END {
        for (u in tot) {
            printf "%d|%s|%d|%d\n", tot[u], u, up[u]+0, dn[u]+0
        }
    }' | sort -t'|' -k1 -nr | head -n 10)

    if [ -n "$RANK_DATA" ]; then
        NO=1
        while IFS='|' read -r TOT_B USR_X UP_B DN_B; do
            [ -z "$USR_X" ] && continue
            PROTO_X="-"
            [ -f "/etc/sanggar/xray/vmess-${USR_X}.db" ] && PROTO_X="VMESS"
            [ -f "/etc/sanggar/xray/vless-${USR_X}.db" ] && PROTO_X="VLESS"
            [ -f "/etc/sanggar/xray/trojan-${USR_X}.db" ] && PROTO_X="TROJAN"

            UP_FMT=$(fmt_bytes "$UP_B")
            DN_FMT=$(fmt_bytes "$DN_B")
            TOT_FMT=$(fmt_bytes "$TOT_B")

            if [ "$NO" -eq 1 ]; then COL="$R"
            elif [ "$NO" -le 3 ]; then COL="$Y"
            else COL="$G"; fi
            printf "  ${COL}#%-3s${N} %-13s ${C}%-8s${N} %-11s %-11s (${B}%s${N})\n" "$NO" "$USR_X" "$PROTO_X" "$UP_FMT" "$DN_FMT" "$TOT_FMT"
            NO=$((NO + 1))
        done <<< "$RANK_DATA"
    else
        echo -e "  ${D}Belum ada trafik user Xray tercatat sejak restart terakhir.${N}"
    fi
else
    echo -e "  ${Y}[!] API Stats Xray (10085) belum aktif / tidak merespon.${N}"
fi

echo -e " ${D}----------------------------------------------------${N}"
echo -e " ${B}${W}3. AKTIVITAS USER SSH TERBANYAK (SESI / LOGIN)${N}"
SSH_RANK=$(journalctl -u dropbear -u ssh --since "yesterday" 2>/dev/null | grep -iE "Password auth succeeded|Accepted password" | awk '{
    for(i=1;i<=NF;i++){
        if($i=="for"){print $(i+1)}
    }
}' | tr -d "'" | grep -v "^root$" | sort | uniq -c | sort -nr | head -n 5)

if [ -n "$SSH_RANK" ]; then
    NO_S=1
    while read -r CNT_S USR_S; do
        [ -z "$USR_S" ] && continue
        printf "  ${Y}#%-3s${N} %-15s : ${G}%s kali login${N} (sejak kemarin)\n" "$NO_S" "$USR_S" "$CNT_S"
        NO_S=$((NO_S + 1))
    done <<< "$SSH_RANK"
else
    echo -e "  ${D}Belum ada riwayat login user SSH sejak kemarin.${N}"
fi
echo -e " ${D}----------------------------------------------------${N}"
EOF

cat << 'EOF' > /usr/local/sbin/clean-ram
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'

RAM_BEFORE=$(free -m | awk '/Mem:/ {print $3}')
sync
echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true

for lg in /var/log/xray/access.log /var/log/xray/error.log /var/log/nginx/access.log /var/log/nginx/error.log /var/log/sanggar-backup.log; do
    [ -f "$lg" ] && truncate -s 0 "$lg" 2>/dev/null || true
done
chown -R nobody:nogroup /var/log/xray 2>/dev/null || true
chmod 666 /var/log/xray/*.log 2>/dev/null || true

journalctl --vacuum-time=2d >/dev/null 2>&1 || true
RAM_AFTER=$(free -m | awk '/Mem:/ {print $3}')
RAM_TOT=$(free -m | awk '/Mem:/ {print $2}')

echo -e "\n ${G}[OK] Cache RAM & Log berhasil dibersihkan!${N}"
echo -e " ${D}------------------------------------------${N}"
echo -e " RAM Sebelum : ${Y}${RAM_BEFORE} MiB${N} / ${RAM_TOT} MiB"
echo -e " RAM Sesudah : ${G}${RAM_AFTER} MiB${N} / ${RAM_TOT} MiB"
echo -e " ${D}------------------------------------------${N}"
EOF

cat << 'EOF' > /usr/local/sbin/m-reboot
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CRON_RB="/etc/cron.d/sanggar-reboot"
pr(){ echo ""; read -p " Enter..."; }

while true; do
    clear
    if [ -f "$CRON_RB" ]; then
        JAM_CUR=$(awk '{printf "%02d:%02d", $2, $1}' "$CRON_RB" 2>/dev/null)
        ST_RB="${G}AKTIF (${JAM_CUR} WIB)${N}"
    else
        ST_RB="${Y}NONAKTIF${N}"
    fi
    RAM_NOW=$(free -m | awk '/Mem:/ {printf "%s / %s MiB", $3, $2}')

    echo -e "\n ${B}${C}AUTO-REBOOT & BERSIH RAM / LOG${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " Status Reboot : ${ST_RB}"
    echo -e " RAM Terpakai  : ${Y}${RAM_NOW}${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Aktifkan / Matikan Auto-Reboot (03:00 WIB)"
    echo -e " ${C}[02]${N} Atur Jam Auto-Reboot Custom"
    echo -e " ${C}[03]${N} Bersihkan Cache RAM & Log Sekarang"
    echo -e " ${R}[04]${N} Reboot VPS Sekarang"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}Pilih ›${N} "; read -r opt
    case $opt in
        1|01)
            clear
            if [ -f "$CRON_RB" ]; then
                rm -f "$CRON_RB"
                systemctl restart cron >/dev/null 2>&1
                echo -e "\n ${Y}[OK] Auto-Reboot harian dimatikan.${N}"
            else
                cat << 'CRN' > "$CRON_RB"
0 3 * * * root /usr/local/sbin/clean-ram >/dev/null 2>&1 && /sbin/reboot
CRN
                systemctl restart cron >/dev/null 2>&1
                echo -e "\n ${G}[OK] Auto-Reboot + Bersih Log aktif tiap jam 03:00 WIB!${N}"
            fi
            pr
            ;;
        2|02)
            clear
            echo -e "\n ${B}${C}ATUR JAM AUTO-REBOOT (WIB)${N}"
            read -p " Jam (0-23, contoh 3 untuk jam 03:00): " H_RB
            read -p " Menit (0-59, default 0): " M_RB
            M_RB=${M_RB:-0}
            if [[ "$H_RB" =~ ^[0-9]+$ ]] && [ "$H_RB" -ge 0 ] && [ "$H_RB" -le 23 ] && [[ "$M_RB" =~ ^[0-9]+$ ]] && [ "$M_RB" -ge 0 ] && [ "$M_RB" -le 59 ]; then
                cat << CRN > "$CRON_RB"
${M_RB} ${H_RB} * * * root /usr/local/sbin/clean-ram >/dev/null 2>&1 && /sbin/reboot
CRN
                systemctl restart cron >/dev/null 2>&1
                printf "\n ${G}[OK] Auto-Reboot diset ke jam %02d:%02d WIB!${N}\n" "$H_RB" "$M_RB"
            else
                echo -e "\n ${R}[!] Format jam/menit tidak valid.${N}"
            fi
            pr
            ;;
        3|03) clear; /usr/local/sbin/clean-ram; pr ;;
        4|04)
            clear
            read -p " Yakin reboot VPS sekarang? (y/n): " YN
            [[ "$YN" =~ ^[Yy]$ ]] && echo -e " ${Y}Rebooting VPS...${N}" && /sbin/reboot
            ;;
        0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/xp
#!/bin/bash
NOW=$(date +%s)
for f in /etc/sanggar/ssh/*.db; do
    [ -e "$f" ] || continue; IFS='|' read -r U P E L < "$f"; TS=$(date -d "$E" +%s 2>/dev/null)
    [ -n "$TS" ] && [ "$NOW" -ge "$TS" ] && pkill -u "$U" 2>/dev/null && userdel -f "$U" 2>/dev/null && rm -f "$f" "/etc/sanggar/lock/${U}.lock"
done
for f in /etc/sanggar/xray/*.db; do
    [ -e "$f" ] || continue; IFS='|' read -r P U ID E < "$f"; TS=$(date -d "$E" +%s 2>/dev/null)
    if [ -n "$TS" ] && [ "$NOW" -ge "$TS" ]; then
        /usr/local/sbin/xray-helper del "$P" "$ID"
        rm -f "$f" "/etc/sanggar/lock/xray-${P}-${U}.lock"
    fi
done
systemctl restart xray 2>/dev/null
EOF

# ==========================================================
# 12. UI UTAMA & SUBMENU
# ==========================================================
cat << 'EOF' > /usr/local/sbin/sanggar-ui
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; W='\033[97m'; D='\033[90m'; N='\033[0m'; B='\033[1m'

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache

SYS_NAME=$(awk -F= '/^ID=/{gsub(/"/, "", $2); print $2}' /etc/os-release 2>/dev/null)
[ -z "$SYS_NAME" ] && SYS_NAME="ubuntu"

RAM_USED=$(free -m 2>/dev/null | awk '/Mem:/ {print $3}')
RAM_TOT=$(free -m 2>/dev/null | awk '/Mem:/ {print $2}')
[ -z "$RAM_USED" ] && RAM_USED=0; [ -z "$RAM_TOT" ] && RAM_TOT=0

UP_TIME=$(uptime -p 2>/dev/null | sed 's/^up //; s/ hours/h/; s/ hour/h/; s/ minutes/m/; s/ minute/m/; s/,//g')
[ -z "$UP_TIME" ] && UP_TIME=$(awk '{printf "%dm", int($1/60)}' /proc/uptime 2>/dev/null)

DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(tr -d '[:space:]' < /root/domain 2>/dev/null)
[ -z "$DOM" ] && DOM="localhost"
[ -z "$IPVPS" ] && IPVPS=$(hostname -I 2>/dev/null | awk '{print $1}')

svc_st() {
    local s1="$1" s2="${2:-}"
    if systemctl is-active --quiet "$s1" 2>/dev/null || { [ -n "$s2" ] && systemctl is-active --quiet "$s2" 2>/dev/null; }; then
        printf "${G}⬤ %s${N}" "$3"
    else
        printf "${R}◯ %s${N}" "$3"
    fi
}

count_proto() {
    local pat="$1" dir="$2" c=0
    [ -d "$dir" ] && c=$(find "$dir" -maxdepth 2 -type f -name "$pat" 2>/dev/null | wc -l)
    [ "$c" -eq 0 ] && [ -d /etc/sanggar ] && c=$(find /etc/sanggar -maxdepth 2 -type f -name "$pat" 2>/dev/null | wc -l)
    echo "$c"
}

CNT_SSH=$(count_proto "*ssh*" "/etc/sanggar/ssh")
[ "$CNT_SSH" -eq 0 ] && CNT_SSH=$(awk -F: '$3 >= 1000 && $1 != "nobody" {c++} END {print c+0}' /etc/passwd 2>/dev/null)
CNT_VLESS=$(count_proto "*vless*" "/etc/sanggar/xray")
CNT_VMESS=$(count_proto "*vmess*" "/etc/sanggar/xray")
CNT_TRJAN=$(count_proto "*trojan*" "/etc/sanggar/xray")

BW_TODAY="0.00 MiB"
if command -v vnstat >/dev/null 2>&1; then
    t_val=$(vnstat --oneline 2>/dev/null | awk -F';' '{print $4}' | xargs)
    [ -n "$t_val" ] && BW_TODAY="$t_val"
fi

clear
echo ""
echo -e " ${B}${C}SANGGAR VIP${N}"
echo -e " ${D}────────────────────────────${N}"
printf " ${W}%-8s${N}: %s\n" "IP VPS" "$IPVPS"
printf " ${W}%-8s${N}: %s\n" "Domain" "$DOM"
printf " ${W}%-8s${N}: %s (%s/%s MiB)\n" "System" "$SYS_NAME" "$RAM_USED" "$RAM_TOT"
printf " ${W}%-8s${N}: %s\n" "Uptime" "$UP_TIME"
printf " ${W}%-8s${N}: %s\n" "Traffic" "$BW_TODAY"
echo -e " ${D}────────────────────────────${N}"
printf " "
svc_st "dropbear" "" "DROP"; printf "   "
svc_st "ws" "" "WS"; printf "   "
svc_st "nginx" "" "NGX"; printf "   "
svc_st "xray" "" "XRAY"
echo ""
printf " ${Y}SSH:%s${N}  ${Y}VMess:%s${N}  ${Y}VLESS:%s${N}  ${Y}Trojan:%s${N}\n" "$CNT_SSH" "$CNT_VMESS" "$CNT_VLESS" "$CNT_TRJAN"
echo -e " ${D}────────────────────────────${N}"
EOF
ln -sf /usr/local/sbin/sanggar-ui /usr/bin/welcome
chmod +x /usr/local/sbin/sanggar-ui /usr/bin/welcome
sed -i '/^welcome$/d' ~/.bashrc
grep -qxF '/usr/local/sbin/menu' ~/.bashrc || echo '/usr/local/sbin/menu' >> ~/.bashrc

cat << 'EOF' > /usr/local/sbin/m-ssh
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -n 1 -s -r -p "Tekan tombol apa saja untuk kembali..."; echo ""; }
while true; do
    clear
    echo -e "\n ${B}${C}SSH WEBSOCKET${N}"
    echo -e " ${D}-------------------------------------${N}"
    echo -e " ${C}[01]${N} Create Akun"
    echo -e " ${C}[02]${N} Trial Akun"
    echo -e " ${C}[03]${N} Renew Akun"
    echo -e " ${C}[04]${N} Delete Akun"
    echo -e " ${C}[05]${N} Check Online"
    echo -e " ${C}[06]${N} List Member"
    echo -e " ${C}[07]${N} Clean Expired"
    echo -e " ${C}[08]${N} Lock User"
    echo -e " ${C}[09]${N} Unlock User"
    echo -e " ${C}[10]${N} Cek User Login"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}-------------------------------------${N}"
    echo -ne " ${C}SSH ›${N} "; read o
    case $o in
        1|01) clear; add-ssh; pr ;;
        2|02) clear; trial-ssh; pr ;;
        3|03) clear; renew-ssh; pr ;;
        4|04) clear; del-ssh; pr ;;
        5|05) clear; cek-ssh; pr ;;
        6|06) clear; member-ssh; pr ;;
        7|07) clear; xp; pr ;;
        8|08) clear; lock-ssh; pr ;;
        9|09) clear; unlock-ssh; pr ;;
        10) clear; cek-ssh; pr ;;
        0|00) clear; exit 0 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/m-v2ray
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -p " Enter..."; }
while true; do
    clear
    echo -e "\n ${B}${C}V2RAY (VMESS & VLESS)${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Create VMess   ${C}[06]${N} Delete Akun"
    echo -e " ${C}[02]${N} Trial VMess    ${C}[07]${N} Check Online"
    echo -e " ${C}[03]${N} Create VLESS   ${C}[08]${N} List Member"
    echo -e " ${C}[04]${N} Trial VLESS    ${C}[09]${N} Lock User"
    echo -e " ${C}[05]${N} Renew Akun     ${C}[10]${N} Unlock User"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}V2Ray ›${N} "; read o
    case $o in
        1|01) clear; add-vmess; pr ;;
        2|02) clear; trial-vmess; pr ;;
        3|03) clear; add-vless; pr ;;
        4|04) clear; trial-vless; pr ;;
        5|05) clear; renew-v2ray; pr ;;
        6|06) clear; del-v2ray; pr ;;
        7|07) clear; cek-v2ray; pr ;;
        8|08) clear; member-v2ray; pr ;;
        9|09) clear; lock-xray v2ray; pr ;;
        10) clear; unlock-xray v2ray; pr ;;
        0|00) clear; exit 0 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/m-trojan
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -p " Enter..."; }
while true; do
    clear
    echo -e "\n ${B}${C}TROJAN WEBSOCKET${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Create Trojan"
    echo -e " ${C}[02]${N} Trial Trojan"
    echo -e " ${C}[03]${N} Renew Trojan"
    echo -e " ${C}[04]${N} Delete Trojan"
    echo -e " ${C}[05]${N} Check Online"
    echo -e " ${C}[06]${N} List Member"
    echo -e " ${C}[07]${N} Lock User"
    echo -e " ${C}[08]${N} Unlock User"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}Trojan ›${N} "; read o
    case $o in
        1|01) clear; add-trojan; pr ;;
        2|02) clear; trial-trojan; pr ;;
        3|03) clear; renew-trojan; pr ;;
        4|04) clear; del-trojan; pr ;;
        5|05) clear; cek-v2ray; pr ;;
        6|06) clear; member-trojan; pr ;;
        7|07) clear; lock-xray trojan; pr ;;
        8|08) clear; unlock-xray trojan; pr ;;
        0|00) clear; exit 0 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/m-scan
#!/bin/bash

C_CYAN='\033[1;36m'
C_GREEN='\033[1;32m'
C_YELLOW='\033[1;33m'
C_RED='\033[1;31m'
C_WHITE='\033[1;37m'
C_GRAY='\033[0;37m'
NC='\033[0m'

scan_domain() {
    clear
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_CYAN}     SANGGAR SCAN DOMAIN, BUG & SUBDO     ${NC}"
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -ne "${C_WHITE} Masukkan Domain / Bug (tanpa https://): ${NC}"
    read -r TARGET
    TARGET=$(echo "$TARGET" | sed -e 's|^[^/]*//||' -e 's|/.*$||' | tr -d ' ')

    if [[ -z "$TARGET" ]]; then
        echo -e "\n${C_RED} [!] Domain tidak boleh kosong.${NC}"
        sleep 2
        return
    fi

    echo -e "\n${C_YELLOW} ⏳ Memindai $TARGET & subdomain aktif...${NC}\n"

    IP_ADDR=$(getent ahosts "$TARGET" | awk '{print $1; exit}')
    if [[ -z "$IP_ADDR" ]]; then
        echo -e "${C_RED} ⬤ Status DNS  : Tidak ditemukan / NXDOMAIN${NC}"
        read -n 1 -s -r -p " Tekan sembarang tombol untuk kembali..."
        return
    fi

    IP_INFO=$(curl -s --max-time 5 "http://ip-api.com/json/${IP_ADDR}?fields=isp,country")
    ISP=$(echo "$IP_INFO" | grep -oP '"isp":"\K[^"]+')
    COUNTRY=$(echo "$IP_INFO" | grep -oP '"country":"\K[^"]+')

    HTTP_HEAD=$(curl -sI --max-time 5 "http://${TARGET}")
    HTTP_LINE=$(echo "$HTTP_HEAD" | head -n 1 | tr -d '\r')
    HTTP_NUM=$(echo "$HTTP_LINE" | awk '{print $2}')
    SERVER_HDR=$(echo "$HTTP_HEAD" | grep -i "^Server:" | cut -d' ' -f2- | tr -d '\r')
    CF_RAY=$(echo "$HTTP_HEAD" | grep -i "^CF-RAY:" | tr -d '\r')

    HTTPS_HEAD=$(curl -skI --max-time 5 "https://${TARGET}")
    HTTPS_LINE=$(echo "$HTTPS_HEAD" | head -n 1 | tr -d '\r')
    HTTPS_NUM=$(echo "$HTTPS_LINE" | awk '{print $2}')

    WS_LINE=$(curl -skI --max-time 5 -H "Connection: Upgrade" -H "Upgrade: websocket" "https://${TARGET}" | head -n 1 | tr -d '\r')

    STATUS_200="${C_YELLOW}Cek Header / Redirect${NC}"
    if [[ "$HTTP_NUM" == "200" || "$HTTPS_NUM" == "200" ]]; then
        STATUS_200="${C_GREEN}AKTIF (200 OK)${NC}"
    elif [[ "$WS_LINE" == *"101"* ]]; then
        STATUS_200="${C_GREEN}AKTIF (101 WS)${NC}"
    fi

    echo -e "${C_WHITE} ⬤ Target      :${NC} ${C_CYAN}$TARGET${NC}"
    echo -e "${C_WHITE} ⬤ Status Bug  :${NC} $STATUS_200"
    echo -e "${C_WHITE} ⬤ IP Address  :${NC} $IP_ADDR"
    echo -e "${C_WHITE} ⬤ ISP / Cloud :${NC} ${ISP:-Unknown} (${COUNTRY:-N/A})"
    echo -e "${C_WHITE} ⬤ Server      :${NC} ${SERVER_HDR:-Hidden}"
    [[ -n "$CF_RAY" ]] && echo -e "${C_GREEN} ⬤ Cloudflare  : Terdeteksi (Support CDN/WS)${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_WHITE} ⬤ HTTP (80)   :${NC} ${C_YELLOW}${HTTP_LINE:-Timeout / Blocked}${NC}"
    echo -e "${C_WHITE} ⬤ HTTPS (443) :${NC} ${C_GREEN}${HTTPS_LINE:-Timeout / Blocked}${NC}"
    echo -e "${C_WHITE} ⬤ WS Check    :${NC} ${C_CYAN}${WS_LINE:-No Upgrade Response}${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_WHITE} ⬤ Subdomain Aktif di Bawah ${C_CYAN}$TARGET${C_WHITE}:${NC}"

    ROOT_DOM=$(echo "$TARGET" | awk -F. '{if (NF>=2) print $(NF-1)"."$NF; else print $0}')
    SUBS=(www api cdn app m static ws dev portal auth login mail blog id sg vip store shop)
    FOUND_SUB=0

    for sub in "${SUBS[@]}"; do
        FQDN="${sub}.${ROOT_DOM}"
        [[ "$FQDN" == "$TARGET" ]] && continue
        SUB_IP=$(getent ahosts "$FQDN" 2>/dev/null | awk '{print $1; exit}')
        if [[ -n "$SUB_IP" ]]; then
            CODE=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 3 "https://${FQDN}")
            [[ "$CODE" == "000" ]] && CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 3 "http://${FQDN}")
            if [[ "$CODE" == "200" ]]; then
                echo -e "   ${C_GREEN}● [200 OK]${NC} ${C_WHITE}${FQDN}${NC} (${SUB_IP})"
                FOUND_SUB=$((FOUND_SUB + 1))
            elif [[ "$CODE" != "000" && -n "$CODE" ]]; then
                echo -e "   ${C_YELLOW}● [${CODE}]${NC}    ${C_GRAY}${FQDN}${NC} (${SUB_IP})"
                FOUND_SUB=$((FOUND_SUB + 1))
            fi
        fi
    done

    [[ "$FOUND_SUB" -eq 0 ]] && echo -e "   ${C_GRAY}- Tidak ada subdomain umum yang merespon.${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}\n"
    read -n 1 -s -r -p " Tekan sembarang tombol untuk kembali..."
}

info_admin() {
    clear
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_CYAN}        INFO ADMIN SANGGAR PREMIUM        ${NC}"
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_WHITE} ⬤ Brand       :${NC} ${C_GREEN}SANGGAR PREMIUM / VIP${NC}"
    echo -e "${C_WHITE} ⬤ WhatsApp    :${NC} ${C_CYAN}083100661823${NC}"
    echo -e "${C_WHITE} ⬤ Link WA     :${NC} https://wa.me/6283100661823"
    echo -e "${C_WHITE} ⬤ Website     :${NC} ${C_YELLOW}https://www.sanggarr.my.id/${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_WHITE} ⬤ Layanan     :${NC} SSH WS, VMess, VLESS, Trojan"
    echo -e "${C_WHITE} ⬤ Server      :${NC} Singapore (SG) & Indonesia (ID)"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}\n"
    read -n 1 -s -r -p " Tekan sembarang tombol untuk kembali..."
}

shield_status() {
    if iptables -L SANGGAR_OUT -n >/dev/null 2>&1; then
        echo -e "${C_GREEN}AKTIF${NC}"
    else
        echo -e "${C_RED}OFF${NC}"
    fi
}

bbr_status() {
    local cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
    if [[ "$cc" == "bbr" ]]; then
        echo -e "${C_GREEN}BBR ON${NC}"
    else
        echo -e "${C_YELLOW}${cc:-OFF}${NC}"
    fi
}

menu_shield() {
    while true; do
        clear
        local PKT=0
        if iptables -L SANGGAR_OUT -n >/dev/null 2>&1; then
            PKT=$(iptables -L SANGGAR_OUT -v -n | awk 'NR>2 {sum+=$1} END {print sum+0}')
        fi
        echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
        echo -e "${C_CYAN}     ANTI-TORRENT & OUTBOUND DDOS GUARD   ${NC}"
        echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
        echo -e "${C_WHITE} ⬤ Status Guard :${NC} $(shield_status)"
        echo -e "${C_WHITE} ⬤ Cakupan      :${NC} SSH WS, SlowDNS & Xray"
        echo -e "${C_WHITE} ⬤ Terblokir    :${NC} ${C_YELLOW}${PKT} paket${NC}"
        echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
        echo -e "  ${C_GREEN}[01]${C_WHITE} Aktifkan Anti-Torrent & DDoS Keluar${NC}"
        echo -e "  ${C_RED}[02]${C_WHITE} Matikan Anti-Torrent & DDoS Keluar${NC}"
        echo -e "  ${C_GRAY}[00]${C_WHITE} Kembali${NC}"
        echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
        echo -ne "${C_WHITE} Pilih menu [00-02]: ${NC}"
        read -r SOPT

        case "$SOPT" in
            1|01)
                echo -e "\n${C_YELLOW} ⏳ Mengaktifkan proteksi SSH WS & Xray...${NC}"
                for c in /etc/xray/config.json /usr/local/etc/xray/config.json; do
                    if [[ -f "$c" ]]; then
                        cp "$c" "${c}.bak-shield"
                        python3 - "$c" << "PY"
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d.setdefault("outbounds", [])
if not any(o.get("tag") == "blocked" for o in d["outbounds"]):
    d["outbounds"].append({"protocol": "blackhole", "tag": "blocked"})
r = d.setdefault("routing", {})
r.setdefault("domainStrategy", "AsIs")
rules = r.setdefault("rules", [])
if not any("bittorrent" in x.get("protocol", []) for x in rules):
    rules.insert(0, {"type": "field", "protocol": ["bittorrent"], "outboundTag": "blocked"})
json.dump(d, open(p, "w"), indent=2)
PY
                        if xray run -test -config "$c" >/dev/null 2>&1; then
                            systemctl restart xray 2>/dev/null || true
                        else
                            cp "${c}.bak-shield" "$c"
                        fi
                    fi
                done

                cat << "FWEOF" > /usr/local/sbin/sanggar-fw
#!/bin/bash
iptables -N SANGGAR_OUT 2>/dev/null || iptables -F SANGGAR_OUT
iptables -D OUTPUT -j SANGGAR_OUT 2>/dev/null || true
iptables -I OUTPUT 1 -j SANGGAR_OUT
iptables -A SANGGAR_OUT -o lo -j RETURN
iptables -A SANGGAR_OUT -p tcp -m multiport --dports 25,465,587 -j DROP
for kw in "BitTorrent" "BitTorrent protocol" "peer_id=" ".torrent" "announce.php?passkey=" "torrent" "announce" "info_hash"; do
  iptables -A SANGGAR_OUT -p tcp -m string --string "$kw" --algo bm -j DROP
  iptables -A SANGGAR_OUT -p udp -m string --string "$kw" --algo bm -j DROP
done
iptables -A SANGGAR_OUT -p tcp --syn -m limit --limit 80/sec --limit-burst 150 -j RETURN
iptables -A SANGGAR_OUT -p tcp --syn -j DROP
iptables -A SANGGAR_OUT -p udp -m multiport --dports 53,5300 -j RETURN
iptables -A SANGGAR_OUT -p udp -m limit --limit 150/sec --limit-burst 300 -j RETURN
iptables -A SANGGAR_OUT -p udp -j DROP
FWEOF
                chmod +x /usr/local/sbin/sanggar-fw
                /usr/local/sbin/sanggar-fw

                cat << "SVCEOF" > /etc/systemd/system/sanggar-fw.service
[Unit]
Description=Sanggar Anti-Torrent & Outbound DDoS Firewall
After=network.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/sanggar-fw
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
SVCEOF
                systemctl daemon-reload
                systemctl enable sanggar-fw >/dev/null 2>&1
                echo -e "${C_GREEN} [OK] Anti-Torrent & Anti-DDoS Keluar AKTIF permanen!${NC}"
                sleep 2
                ;;
            2|02)
                iptables -D OUTPUT -j SANGGAR_OUT 2>/dev/null || true
                iptables -F SANGGAR_OUT 2>/dev/null || true
                iptables -X SANGGAR_OUT 2>/dev/null || true
                systemctl disable sanggar-fw >/dev/null 2>&1 || true
                echo -e "${C_YELLOW} [OFF] Anti-Torrent & Anti-DDoS Keluar dimatikan.${NC}"
                sleep 2
                ;;
            0|00|x|X) return ;;
            *) echo -e "${C_RED} Pilihan salah!${NC}"; sleep 1 ;;
        esac
    done
}

fast_connect_tune() {
    clear
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_CYAN}     SANGGAR FAST CONNECT TUNING (WS)     ${NC}"
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_YELLOW} ⏳ Mengoptimalkan BBR, TFO, Nginx, WS & Xray...${NC}\n"

    cat << "SYSEOF" > /etc/sysctl.d/99-sanggar-fast.conf
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_keepalive_time = 120
net.ipv4.tcp_keepalive_probes = 3
net.ipv4.tcp_keepalive_intvl = 15
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 4096
net.ipv4.tcp_slow_start_after_idle = 0
SYSEOF
    sysctl --system >/dev/null 2>&1 || true
    echo -e "${C_GREEN} [OK] Kernel BBR & TCP Fast Open aktif${NC}"

    if [[ -f /usr/local/bin/ws-ssh.py ]]; then
        python3 - << "PY"
p = "/usr/local/bin/ws-ssh.py"
code = open(p).read()
if "TCP_NODELAY" not in code:
    hook = """import socket as _s_fast
_orig_sock = _s_fast.socket
class _FastSocket(_orig_sock):
    def __init__(self, *a, **kw):
        super().__init__(*a, **kw)
        try:
            self.setsockopt(_s_fast.IPPROTO_TCP, _s_fast.TCP_NODELAY, 1)
        except Exception:
            pass
_s_fast.socket = _FastSocket
"""
    lines = code.splitlines(True)
    idx = 1 if (lines and lines[0].startswith("#!")) else 0
    lines.insert(idx, hook)
    open(p, "w").writelines(lines)
PY
        echo -e "${C_GREEN} [OK] ws-ssh.py TCP_NODELAY aktif${NC}"
    fi

    if [[ -d /etc/nginx/conf.d ]]; then
        cat << "NGEOF" > /etc/nginx/conf.d/00-sanggar-fast.conf
proxy_buffering off;
proxy_request_buffering off;
tcp_nodelay on;
tcp_nopush off;
proxy_read_timeout 3600s;
proxy_send_timeout 3600s;
NGEOF
        if nginx -t >/dev/null 2>&1; then
            echo -e "${C_GREEN} [OK] Nginx No-Buffering aktif${NC}"
        else
            rm -f /etc/nginx/conf.d/00-sanggar-fast.conf
        fi
    fi

    for c in /etc/xray/config.json /usr/local/etc/xray/config.json; do
        if [[ -f "$c" ]]; then
            cp "$c" "${c}.bak-fast"
            python3 - "$c" << "PY"
import json, sys
p = sys.argv[1]
d = json.load(open(p))
for inb in d.get("inbounds", []):
    so = inb.setdefault("streamSettings", {}).setdefault("sockopt", {})
    so["tcpFastOpen"] = True
    so["tcpNoDelay"] = True
for outb in d.get("outbounds", []):
    if outb.get("protocol") == "freedom":
        so = outb.setdefault("streamSettings", {}).setdefault("sockopt", {})
        so["tcpFastOpen"] = True
        so["tcpNoDelay"] = True
json.dump(d, open(p, "w"), indent=2)
PY
            if xray run -test -config "$c" >/dev/null 2>&1; then
                echo -e "${C_GREEN} [OK] Xray TFO & NoDelay aktif${NC}"
            else
                cp "${c}.bak-fast" "$c"
            fi
        fi
    done

    for svc in ws ws-ssh dropbear nginx xray haproxy; do
        systemctl list-unit-files | grep -q "^${svc}.service" && systemctl restart "$svc" 2>/dev/null || true
    done

    echo -e "${C_GRAY} ────────────────────────────────────────${NC}\n"
    read -n 1 -s -r -p " Tekan sembarang tombol untuk kembali..."
}

light_cleaner() {
    clear
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_CYAN}     SANGGAR LIGHT RAM & LOG CLEANER      ${NC}"
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"

    RAM_BEFORE=$(free -m | awk '/Mem:/ {print $3}')
    RAM_TOTAL=$(free -m | awk '/Mem:/ {print $2}')
    DISK_BEFORE=$(df -m / | awk 'NR==2 {print $4}')

    echo -e "${C_YELLOW} ⏳ Membersihkan cache RAM & file log...${NC}\n"

    for logfile in /var/log/nginx/*.log /var/log/xray/*.log /var/log/syslog /var/log/auth.log; do
        [[ -f "$logfile" ]] && : > "$logfile" 2>/dev/null || true
    done

    chown -R nobody:nogroup /var/log/xray 2>/dev/null || true
    chmod 666 /var/log/xray/*.log 2>/dev/null || true

    journalctl --vacuum-time=1d >/dev/null 2>&1 || true
    apt-get clean >/dev/null 2>&1 || true

    sync
    echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true

    RAM_AFTER=$(free -m | awk '/Mem:/ {print $3}')
    DISK_AFTER=$(df -m / | awk 'NR==2 {print $4}')
    RAM_SAVED=$((RAM_BEFORE - RAM_AFTER))
    [[ "$RAM_SAVED" -lt 0 ]] && RAM_SAVED=0
    DISK_SAVED=$((DISK_AFTER - DISK_BEFORE))
    [[ "$DISK_SAVED" -lt 0 ]] && DISK_SAVED=0

    echo -e "${C_GREEN} [OK] Cache RAM & Log berhasil dibersihkan!${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_WHITE} ⬤ RAM Sebelum :${NC} ${C_YELLOW}${RAM_BEFORE} MB / ${RAM_TOTAL} MB${NC}"
    echo -e "${C_WHITE} ⬤ RAM Sesudah :${NC} ${C_GREEN}${RAM_AFTER} MB / ${RAM_TOTAL} MB${NC}"
    echo -e "${C_WHITE} ⬤ RAM Lega    :${NC} ${C_CYAN}+${RAM_SAVED} MB${NC}"
    echo -e "${C_WHITE} ⬤ Disk Lega   :${NC} ${C_CYAN}+${DISK_SAVED} MB${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}\n"
    read -n 1 -s -r -p " Tekan sembarang tombol untuk kembali..."
}

payload_gen() {
    clear
    local DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_CYAN}    SANGGAR GENERATOR PAYLOAD & BUG SNI   ${NC}"
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_WHITE} ⬤ Domain VPS  :${NC} ${C_GREEN}${DOM}${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -ne "${C_WHITE} Masukkan Bug Host / SNI: ${NC}"
    read -r BUG
    BUG=$(echo "$BUG" | sed -e 's|^[^/]*//||' -e 's|/.*$||' | tr -d ' ')

    if [[ -z "$BUG" ]]; then
        echo -e "\n${C_RED} [!] Bug Host tidak boleh kosong.${NC}"
        sleep 2
        return
    fi

    clear
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_CYAN}       HASIL PAYLOAD SIAP PAKAI           ${NC}"
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_WHITE} ⬤ Bug / SNI   :${NC} ${C_YELLOW}${BUG}${NC}"
    echo -e "${C_WHITE} ⬤ Host VPS    :${NC} ${C_GREEN}${DOM}${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_CYAN} [1] PAYLOAD SSH WS (PORT 80)${NC}"
    echo -e "${C_WHITE}GET / HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_CYAN} [2] PAYLOAD SSH WSS / SSL (PORT 443)${NC}"
    echo -e "${C_WHITE}GET wss://${BUG}/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_CYAN} [3] PAYLOAD HTTP CUSTOM ENHANCED${NC}"
    echo -e "${C_WHITE}GET wss://${BUG}/ HTTP/1.1[crlf]Host: ${DOM}[crlf]X-Online-Host: ${BUG}[crlf]X-Forward-Host: ${BUG}[crlf]Connection: Upgrade[crlf]Upgrade: websocket[crlf][crlf]${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -e "${C_CYAN} [4] SETTING XRAY (VMESS / VLESS / TROJAN)${NC}"
    echo -e "${C_WHITE} ⬤ Address     :${NC} ${BUG}"
    echo -e "${C_WHITE} ⬤ Port        :${NC} 443 (TLS) / 80 (NTLS)"
    echo -e "${C_WHITE} ⬤ Host / SNI  :${NC} ${DOM}"
    echo -e "${C_WHITE} ⬤ Path WS     :${NC} /vmess  |  /vless  |  /trojan"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}\n"
    read -n 1 -s -r -p " Tekan sembarang tombol untuk kembali..."
}

audit_security() {
    while true; do
        clear
        echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
        echo -e "${C_CYAN}    AUDIT KEAMANAN & BLOKIR BRUTEFORCE    ${NC}"
        echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"

        local BLOCKED_CNT=0
        if iptables -L SANGGAR_BAN -n >/dev/null 2>&1; then
            BLOCKED_CNT=$(iptables -L SANGGAR_BAN -n | awk 'NR>2 && $1=="DROP" {c++} END {print c+0}')
        fi

        echo -e "${C_WHITE} ⬤ IP Terblokir :${NC} ${C_RED}${BLOCKED_CNT} IP${NC}"
        echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
        echo -e "${C_WHITE} ⬤ Top IP Gagal Login SSH / Dropbear:${NC}"

        local RAW_IPS=""
        if [[ -f /var/log/auth.log ]]; then
            RAW_IPS=$(grep -iE "Failed password|Invalid user|Bad password attempt|Login attempt for nonexistent user" /var/log/auth.log 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | sort | uniq -c | sort -nr | head -n 10)
        fi
        if [[ -z "$RAW_IPS" ]] && command -v journalctl >/dev/null 2>&1; then
            RAW_IPS=$(journalctl -u ssh -u sshd -u dropbear -n 2000 --no-pager 2>/dev/null | grep -iE "Failed password|Invalid user|Bad password attempt|Login attempt for nonexistent user" | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | sort | uniq -c | sort -nr | head -n 10)
        fi

        if [[ -n "$RAW_IPS" ]]; then
            while read -r CNT IP_BAD; do
                [[ -z "$IP_BAD" ]] && continue
                [[ "$IP_BAD" == "127.0.0.1" ]] && continue
                local ST_BAN="${C_YELLOW}[BEBAS]${NC}"
                if iptables -C SANGGAR_BAN -s "$IP_BAD" -j DROP 2>/dev/null; then
                    ST_BAN="${C_RED}[BANNED]${NC}"
                fi
                printf "   ${C_CYAN}●${NC} %-16s ${C_WHITE}(%sx gagal)${NC} %b\n" "$IP_BAD" "$CNT" "$ST_BAN"
            done <<< "$RAW_IPS"
        else
            echo -e "   ${C_GRAY}- Tidak ada percobaan brute-force terdeteksi.${NC}"
        fi

        echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
        echo -e "  ${C_RED}[01]${C_WHITE} Blokir IP Manual${NC}"
        echo -e "  ${C_RED}[02]${C_WHITE} Blokir Otomatis Semua IP (>= 5x Gagal)${NC}"
        echo -e "  ${C_GREEN}[03]${C_WHITE} Buka Blokir IP / Reset Daftar Ban${NC}"
        echo -e "  ${C_GRAY}[00]${C_WHITE} Kembali${NC}"
        echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
        echo -ne "${C_WHITE} Pilih menu [00-03]: ${NC}"
        read -r AOPT

        case "$AOPT" in
            1|01)
                echo -ne "\n${C_WHITE} Masukkan IP yang ingin diblokir: ${NC}"
                read -r TARGET_IP
                TARGET_IP=$(echo "$TARGET_IP" | tr -d ' ')
                if [[ "$TARGET_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ && "$TARGET_IP" != "127.0.0.1" ]]; then
                    iptables -N SANGGAR_BAN 2>/dev/null || true
                    iptables -C INPUT -j SANGGAR_BAN 2>/dev/null || iptables -I INPUT 1 -j SANGGAR_BAN
                    iptables -C SANGGAR_BAN -s "$TARGET_IP" -j DROP 2>/dev/null || iptables -A SANGGAR_BAN -s "$TARGET_IP" -j DROP
                    echo -e "${C_GREEN} [OK] IP ${TARGET_IP} berhasil diblokir!${NC}"
                else
                    echo -e "${C_RED} [!] Format IP tidak valid.${NC}"
                fi
                sleep 2
                ;;
            2|02)
                iptables -N SANGGAR_BAN 2>/dev/null || true
                iptables -C INPUT -j SANGGAR_BAN 2>/dev/null || iptables -I INPUT 1 -j SANGGAR_BAN
                local NEW_BANS=0
                if [[ -n "$RAW_IPS" ]]; then
                    while read -r CNT IP_BAD; do
                        [[ -z "$IP_BAD" || "$IP_BAD" == "127.0.0.1" ]] && continue
                        if [[ "$CNT" -ge 5 ]]; then
                            if ! iptables -C SANGGAR_BAN -s "$IP_BAD" -j DROP 2>/dev/null; then
                                iptables -A SANGGAR_BAN -s "$IP_BAD" -j DROP
                                NEW_BANS=$((NEW_BANS + 1))
                            fi
                        fi
                    done <<< "$RAW_IPS"
                fi
                echo -e "\n${C_GREEN} [OK] ${NEW_BANS} IP baru (>= 5x gagal login) berhasil diblokir!${NC}"
                sleep 2
                ;;
            3|03)
                echo -ne "\n${C_WHITE} Masukkan IP yang dibuka (atau ketik ALL untuk hapus semua): ${NC}"
                read -r UNBAN_IP
                UNBAN_IP=$(echo "$UNBAN_IP" | tr -d ' ')
                if [[ "${UNBAN_IP^^}" == "ALL" ]]; then
                    iptables -F SANGGAR_BAN 2>/dev/null || true
                    echo -e "${C_GREEN} [OK] Semua blokir IP berhasil dihapus!${NC}"
                elif [[ -n "$UNBAN_IP" ]]; then
                    iptables -D SANGGAR_BAN -s "$UNBAN_IP" -j DROP 2>/dev/null && echo -e "${C_GREEN} [OK] IP ${UNBAN_IP} dibuka.${NC}" || echo -e "${C_RED} [!] IP tidak ada di daftar ban.${NC}"
                fi
                sleep 2
                ;;
            0|00|x|X) return ;;
            *) echo -e "${C_RED} Pilihan salah!${NC}"; sleep 1 ;;
        esac
    done
}

while true; do
    clear
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "${C_CYAN}           [14] SANGGAR SCANNER           ${NC}"
    echo -e "${C_CYAN}◇────────────────────────────────────────◇${NC}"
    echo -e "  ${C_GREEN}[01]${C_WHITE} Scan Domain (200 OK & Subdomain)${NC}"
    echo -e "  ${C_GREEN}[02]${C_WHITE} Info Admin & Website Sanggar${NC}"
    echo -e "  ${C_GREEN}[03]${C_WHITE} Anti-Torrent & DDoS [$(shield_status)${C_WHITE}]${NC}"
    echo -e "  ${C_GREEN}[04]${C_WHITE} Fast Connect WS/Xray [$(bbr_status)${C_WHITE}]${NC}"
    echo -e "  ${C_GREEN}[05]${C_WHITE} Bersihkan Cache RAM & Log${NC}"
    echo -e "  ${C_GREEN}[06]${C_WHITE} Generator Payload & Bug SNI${NC}"
    echo -e "  ${C_GREEN}[07]${C_WHITE} Audit Keamanan & Blokir Bruteforce${NC}"
    echo -e "  ${C_RED}[00]${C_WHITE} Kembali ke Menu Utama${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -ne "${C_WHITE} Pilih menu [00-07]: ${NC}"
    read -r OPT

    case "$OPT" in
        1|01) scan_domain ;;
        2|02) info_admin ;;
        3|03) menu_shield ;;
        4|04) fast_connect_tune ;;
        5|05) light_cleaner ;;
        6|06) payload_gen ;;
        7|07) audit_security ;;
        0|00|x|X) exit 0 ;;
        *) echo -e "${C_RED} Pilihan salah!${NC}"; sleep 1 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/menu
#!/bin/bash
C='\033[36m'; Y='\033[33m'; R='\033[31m'; W='\033[97m'; D='\033[90m'; N='\033[0m'; B='\033[1m'

while true; do
    /usr/local/sbin/sanggar-ui
    printf " ${C}[01]${N} ${W}%-16s${N} ${C}[08]${N} ${W}%s${N}\n" "SSH Websocket" "Fix Xray & Nginx"
    printf " ${C}[02]${N} ${W}%-16s${N} ${C}[09]${N} ${W}%s${N}\n" "VMess & VLESS" "Restart Servis"
    printf " ${C}[03]${N} ${W}%-16s${N} ${C}[10]${N} ${W}%s${N}\n" "Trojan WS" "Info Port & SSL"
    printf " ${C}[04]${N} ${W}%-16s${N} ${C}[11]${N} ${W}%s${N}\n" "Fix Domain" "Cek Bandwidth"
    printf " ${C}[05]${N} ${W}%-16s${N} ${C}[12]${N} ${W}%s${N}\n" "Ganti Banner" "Auto-Reboot & RAM"
    printf " ${C}[06]${N} ${W}%-16s${N} ${Y}[13]${N} ${W}%s${N}\n" "Hapus Expired" "Refresh IP VPS"
    printf " ${C}[07]${N} ${W}%-16s${N} ${C}[14]${N} ${W}%s${N}\n" "Backup Telegram" "Scan Sanggar"
    printf " ${R}[00]${N} ${W}%-16s${N}\n" "Keluar"
    echo -e " ${D}────────────────────────────────────────────${N}"
    echo -ne "\n ${B}${C}Menu ›${N} "; read -r opt
    case $opt in
        1|01) clear; m-ssh ;;
        2|02) clear; m-v2ray ;;
        3|03) clear; m-trojan ;;
        4|04) clear; fix-domain; read -p " Enter..." ;;
        5|05) clear; fix-banner; read -p " Enter..." ;;
        6|06) clear; xp; sleep 1 ;;
        7|07) clear; m-backup ;;
        8|08) clear; fix-xray; read -p " Enter..." ;;
        9|09) systemctl restart dropbear ws nginx xray 2>/dev/null; sleep 1 ;;
        10) clear; cek-port; read -p " Enter..." ;;
        11) clear; cek-bw; read -p " Enter..." ;;
        12) clear; m-reboot ;;
        13) rm -f /etc/sanggar-net.cache; sleep 1 ;;
        14) clear; m-scan ;;
        0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

# ==========================================================
# 13. SYSTEMD SERVICE, PERMISSIONS, UFW & CRON
# ==========================================================
cat << 'EOF' > /etc/systemd/system/sanggar-iplimit.service
[Unit]
Description=Sanggar SSH IP Limit & Auto Lock/Unlock Watcher
After=network.target dropbear.service ssh.service xray.service

[Service]
Type=simple
ExecStart=/bin/bash -c 'while true; do /usr/local/sbin/limit-ssh-ip >/dev/null 2>&1; sleep 5; done'
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

cat << 'EOF' > /etc/systemd/system/sanggar-tg-bot.service
[Unit]
Description=Sanggar VIP Telegram Account & Menu Bot
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/sbin/sanggar-tg-bot
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

chmod +x /usr/local/sbin/{sanggar-tg-bot,add-ssh,trial-ssh,del-ssh,renew-ssh,cek-ssh,member-ssh,lock-ssh,unlock-ssh,limit-ssh-ip,add-vmess,add-vless,add-trojan,trial-vmess,trial-vless,trial-trojan,del-v2ray,del-trojan,lock-xray,unlock-xray,renew-v2ray,renew-trojan,cek-v2ray,member-v2ray,member-trojan,fix-domain,fix-banner,fix-xray,backup-tg,restore-tg,m-backup,cek-port,cek-bw,clean-ram,m-reboot,send-nota-tg,send-akun-rekap,xray-helper,xp,sanggar-ui,m-ssh,m-v2ray,m-trojan,m-scan,menu}
ln -sf /usr/local/sbin/menu /usr/bin/menu
chmod 755 /usr/local/sbin/m-scan && chattr +i /usr/local/sbin/m-scan 2>/dev/null || true

systemctl daemon-reload
systemctl enable sanggar-iplimit sanggar-tg-bot && systemctl restart sanggar-iplimit sanggar-tg-bot

SSH_PORT_CUR=$(ss -tulpn 2>/dev/null | awk '/sshd/ {print $5}' | sed 's/.*://' | head -n1)
[ -n "$SSH_PORT_CUR" ] && ufw allow "${SSH_PORT_CUR}/tcp"
ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 109/tcp && ufw allow 143/tcp && echo "y" | ufw enable

echo "0 0 * * * root /usr/local/sbin/xp >/dev/null 2>&1" > /etc/cron.d/sanggar-xp
systemctl restart cron

exec /usr/local/sbin/menu
