#!/bin/bash
export DEBIAN_FRONTEND=noninteractive
read -p " Subdomain VPS: " DOMAIN
[ -z "$DOMAIN" ] && echo "Domain kosong!" && exit 1
if [[ ! "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; then
    echo "Format domain tidak valid!"; exit 1
fi

timedatectl set-timezone Asia/Jakarta
apt-get update -y && apt-get install -y curl wget socat cron vnstat jq uuid-runtime python3 nginx dropbear ufw iproute2 procps
mkdir -p /etc/sanggar/ssh /etc/sanggar/xray /etc/sanggar/lock /etc/xray /var/log/xray
echo "$DOMAIN" > /etc/xray/domain && echo "$DOMAIN" > /root/domain

IPVPS=$(curl -4sS --max-time 4 ifconfig.me || hostname -I | awk '{print $1}')
ISP=$(curl -4sS --max-time 4 ipinfo.io/org | cut -d' ' -f2-)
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
import socket, threading, hashlib, base64, select, struct
GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
def send_frame(c, payload, opcode=2):
    n=len(payload); head=bytes([0x80|opcode])
    if n<126: head+=bytes([n])
    elif n<65536: head+=bytes([126])+struct.pack('!H',n)
    else: head+=bytes([127])+struct.pack('!Q',n)
    c.sendall(head+payload)
def read_exact(c,n):
    b=b''
    while len(b)<n:
        x=c.recv(n-len(b))
        if not x: raise EOFError
        b+=x
    return b
def read_frame(c):
    h=read_exact(c,2); fin=h[0]&128; op=h[0]&15; masked=h[1]&128; n=h[1]&127
    if n==126: n=struct.unpack('!H',read_exact(c,2))[0]
    elif n==127: n=struct.unpack('!Q',read_exact(c,8))[0]
    if n>2*1024*1024: raise ValueError('frame too large')
    mask=read_exact(c,4) if masked else b''; data=read_exact(c,n)
    if masked: data=bytes(v^mask[i%4] for i,v in enumerate(data))
    return fin,op,data
def client_to_tcp(c,t):
    try:
        while True:
            fin,op,data=read_frame(c)
            if op==8: break
            if op==9: send_frame(c,data,10); continue
            if op in (1,2,0):
                if data: t.sendall(data)
    except Exception: pass
    finally:
        try:t.shutdown(socket.SHUT_RDWR)
        except Exception:pass
        t.close(); c.close()
def tcp_to_client(c,t):
    try:
        while True:
            data=t.recv(8192)
            if not data: break
            send_frame(c,data,2)
    except Exception: pass
    finally:
        c.close(); t.close()
def hdl(c):
    try:
        c.settimeout(10); raw=b''
        while b'\r\n\r\n' not in raw and len(raw)<16384:
            part=c.recv(2048)
            if not part: return
            raw+=part
        lines=raw.decode('latin1').split('\r\n'); headers={}
        for line in lines[1:]:
            if ':' in line:
                k,v=line.split(':',1); headers[k.strip().lower()]=v.strip()
        key=headers.get('sec-websocket-key'); upgrade=headers.get('upgrade','').lower()
        if not key or upgrade!='websocket':
            c.sendall(b'HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n'); return
        accept=base64.b64encode(hashlib.sha1((key+GUID).encode()).digest()).decode()
        c.sendall(('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '+accept+'\r\n\r\n').encode())
        c.settimeout(None); t=socket.create_connection(('127.0.0.1',143),timeout=10); t.settimeout(None)
        threading.Thread(target=tcp_to_client,args=(c,t),daemon=True).start(); client_to_tcp(c,t)
    except Exception:
        try:c.close()
        except Exception:pass
srv=socket.socket(); srv.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
srv.bind(('127.0.0.1',8080)); srv.listen(256)
while True:
    c,_=srv.accept(); threading.Thread(target=hdl,args=(c,),daemon=True).start()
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
mkdir -p /var/log/xray
touch /var/log/xray/access.log /var/log/xray/error.log
chown -R nobody:nogroup /var/log/xray
chmod 750 /var/log/xray
chmod 640 /var/log/xray/access.log /var/log/xray/error.log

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

cat << 'EOF' > /usr/local/sbin/send-nota-tg
#!/bin/bash
CFG_TG="/etc/sanggar/tg-backup.conf"
[ -f "$CFG_TG" ] || exit 0
source "$CFG_TG"
[ -z "$BOT_TOKEN" ] || [ -z "$CHAT_ID" ] && exit 0

DETAIL_MSG="$1"
PROD="$2"
REGION="$3"
REQ_CFG="$4"
REQ_NAMA="$5"
DEV="$6"
HARGA="$7"
AKTIF="$8"
TGL_EXP="$9"

NOTA_MSG=$(cat << TXT
◇━━━━━━━━━━━━━━━━━◇
*_PEMBELIAN BERHASIL_*
◇━━━━━━━━━━━━━━━━━◇
-» PRODUK : ${PROD}
-» REGION : ${REGION}
-» REQ CONFIG : ${REQ_CFG}
-» REQ NAMA : ${REQ_NAMA}
-» DEVICE : ${DEV}
-» HARGA : ${HARGA}
-» AKTIF : ${AKTIF}
-» TGL EXP : ${TGL_EXP}
◇━━━━━━━━━━━━━━━━━◇
.::. SANGGAR PREMIUM .::.
TXT
)

if [ -n "$DETAIL_MSG" ]; then
    curl -4sS --max-time 15 -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
      --data-urlencode "chat_id=${CHAT_ID}" \
      --data-urlencode "text=${DETAIL_MSG}" >/dev/null 2>&1 || true
    sleep 1
fi

curl -4sS --max-time 15 -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${CHAT_ID}" \
  --data-urlencode "text=${NOTA_MSG}" >/dev/null 2>&1 || true
EOF

cat << 'EOF' > /usr/local/sbin/limit-ssh-ip
#!/bin/bash
DB_DIR="/etc/sanggar/ssh"
LOCK_DIR="/etc/sanggar/lock"
mkdir -p "$DB_DIR" "$LOCK_DIR"

NOW=$(date +%s)
for lf in "$LOCK_DIR"/*.lock; do
    [ -e "$lf" ] || continue
    U_LOCK=$(basename "$lf" .lock)
    UNLOCK_AT=$(cat "$lf" 2>/dev/null || echo 0)
    if [ "$NOW" -ge "$UNLOCK_AT" ]; then
        passwd -u "$U_LOCK" >/dev/null 2>&1 || true
        rm -f "$lf"
    fi
done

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
    FOUND=1
    UL=$(basename "$lf" .lock)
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
◇━━━━━━━━━━━━━━━━━◇
SSH OVPN Account     
◇━━━━━━━━━━━━━━━━━◇
Username         :  ${U}
Password         :  ${P}
Limit IP         :  ${LIM} IP (Auto Lock 2 Menit)
Limit Quota      :  0
◇━━━━━━━━━━━━━━━━━◇
IP               : ${IPVPS}
Host             :  ${DOM}
Port OpenSSH     : 443, 80, 22
Port Dropbear    : 443, 109
Port SSH WS      : 80, 8080, 8081-9999 
Port SSH UDP     : 1-65535 
Port SSH SSL WS  : 443
Port SSL/TLS     : 400-900
Port OVPN WS SSL : 443
Port OVPN SSL    : 443
Port OVPN TCP    : 443, 1194
Port OVPN UDP    : 2200
BadVPN UDP       : 7100, 7300, 7300
◇━━━━━━━━━━━━━━━━━◇
SSH WEBSOCKET    : ${DOM}:80@${U}:${P}
SSH SSL          : ${DOM}:443@${U}:${P}
SSH UDP          : ${DOM}:1-65535@${U}:${P}
◇━━━━━━━━━━━━━━━━━◇
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
◇━━━━━━━━━━━━━━━━━◇
OVPN Download : https://${DOM}:81/
◇━━━━━━━━━━━━━━━━━◇
Save Link Account: https://${DOM}:81/ssh-${U}.txt
◇━━━━━━━━━━━━━━━━━◇
Aktif Selama         : ${D} Hari
Dibuat Pada          : ${CRT_TXT}
Berakhir Pada        : ${EXP_TXT}
◇━━━━━━━━━━━━━━━━━◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "SSH" "Jakarta" "" "$U" "${LIM} IP" "" "${D} HARI" "$EXP_TXT"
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
◇━━━━━━━━━━━━━━━━━◇
TRIAL SSH OVPN Account
◇━━━━━━━━━━━━━━━━━◇
Username         :  ${U}
Password         :  ${P}
Limit IP         :  1 IP (Auto Lock 2 Menit)
Limit Quota      :  0
◇━━━━━━━━━━━━━━━━━◇
IP               : ${IPVPS}
Host             :  ${DOM}
Port OpenSSH     : 443, 80, 22
Port Dropbear    : 443, 109
Port SSH WS      : 80, 8080, 8081-9999 
Port SSH UDP     : 1-65535 
Port SSH SSL WS  : 443
Port SSL/TLS     : 400-900
Port OVPN WS SSL : 443
Port OVPN SSL    : 443
Port OVPN TCP    : 443, 1194
Port OVPN UDP    : 2200
BadVPN UDP       : 7100, 7300, 7300
◇━━━━━━━━━━━━━━━━━◇
SSH WEBSOCKET    : ${DOM}:80@${U}:${P}
SSH SSL          : ${DOM}:443@${U}:${P}
SSH UDP          : ${DOM}:1-65535@${U}:${P}
◇━━━━━━━━━━━━━━━━━◇
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
◇━━━━━━━━━━━━━━━━━◇
OVPN Download : https://${DOM}:81/
◇━━━━━━━━━━━━━━━━━◇
Save Link Account: https://${DOM}:81/ssh-${U}.txt
◇━━━━━━━━━━━━━━━━━◇
Aktif Selama         : ${MIN} Menit
Dibuat Pada          : ${CRT_TXT}
Berakhir Pada        : ${EXP_TXT}
◇━━━━━━━━━━━━━━━━━◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "SSH" "Jakarta" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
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
C='\033[36m'; G='\033[32m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
echo -e "\n ${B}${C}SSH LOGIN AKTIF${N}"
echo -e " ${D}------------------------------------------${N}"
COUNT=0
while IFS= read -r line; do
    [ -z "$line" ] && continue
    PID=$(echo "$line" | awk '{print $1}')
    USER_NAME=$(ps -o user= -p "$PID" 2>/dev/null | xargs)
    [ -z "$USER_NAME" ] && continue
    [ "$USER_NAME" = "root" ] && continue
    IP_SRC=$(ss -tnp 2>/dev/null | awk -v p="pid=${PID}," '$0 ~ p {print $5}' | sed 's/:[^:]*$//' | head -n1)
    [ -z "$IP_SRC" ] && IP_SRC=$(who 2>/dev/null | awk -v u="$USER_NAME" '$1==u {print $NF}' | tr -d '()' | head -n1)
    echo -e " ${G}●${N} ${B}${USER_NAME}${N} ${D}(PID:${PID})${N} ${Y}${IP_SRC:-active}${N}"
    COUNT=$((COUNT + 1))
done < <(ps -eo pid,args | grep -E 'dropbear|sshd:' | grep -vE 'grep|root@|-p 143|-p 109|/usr/sbin/sshd')
echo -e " ${D}------------------------------------------${N}"
echo -e " Total SSH Login : ${G}${COUNT}${N}"
EOF

cat << 'EOF' > /usr/local/sbin/member-ssh
#!/bin/bash
for f in /etc/sanggar/ssh/*.db; do [ -e "$f" ] || continue; cat "$f"; done
EOF

cat << 'EOF' > /usr/local/sbin/add-vmess
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')
CFG="/usr/local/etc/xray/config.json"

if [ -n "$1" ] && [ -n "$2" ]; then U="$1"; D="$2"; else read -p " User: " U; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$D" ] && exit 1

ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+${D} days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${D} days" +"%d %b, %Y")

jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vmess") | .settings.clients) += [{"id": $u, "alterId": 0, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray
echo "vmess|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vmess-${U}.db"

TLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"443\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"tls\",\"sni\":\"${DOM}\"}" | base64 -w 0)"
NTLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"80\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"none\"}" | base64 -w 0)"

DETAIL=$(cat << TXT
◇━━━━━━━━━━━━━━━━━◇
      XRAY/VMESS
◇━━━━━━━━━━━━━━━━━◇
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
◇━━━━━━━━━━━━━━━━━◇
 VMESS WS TLS
◇━━━━━━━━━━━━━━━━━◇
${TLS}
◇━━━━━━━━━━━━━━━━━◇
VMESS WS NO TLS
◇━━━━━━━━━━━━━━━━━◇
${NTLS}
◇━━━━━━━━━━━━━━━━━◇
Aktif Selama   : ${D} Hari
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇━━━━━━━━━━━━━━━━━◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VMESS" "Singapore" "" "$U" "1 IP" "" "${D} HARI" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/add-vless
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')
CFG="/usr/local/etc/xray/config.json"

if [ -n "$1" ] && [ -n "$2" ]; then U="$1"; D="$2"; else read -p " User: " U; read -p " Hari: " D; fi
[ -z "$U" ] || [ -z "$D" ] && exit 1

ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+${D} days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${D} days" +"%d %b, %Y")

jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vless") | .settings.clients) += [{"id": $u, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray
echo "vless|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vless-${U}.db"

TLS="vless://${ID}@${DOM}:443?path=%2Fvless&security=tls&encryption=none&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="vless://${ID}@${DOM}:80?path=%2Fvless&security=none&encryption=none&host=${DOM}&type=ws#${U}"

DETAIL=$(cat << TXT
◇━━━━━━━━━━━━━━━━━◇
      XRAY/VLESS
◇━━━━━━━━━━━━━━━━━◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
id        : ${ID}
Security  : none
network   : ws
Path      : /vless
◇━━━━━━━━━━━━━━━━━◇
 VLESS WS TLS
◇━━━━━━━━━━━━━━━━━◇
${TLS}
◇━━━━━━━━━━━━━━━━━◇
VLESS WS NO TLS
◇━━━━━━━━━━━━━━━━━◇
${NTLS}
◇━━━━━━━━━━━━━━━━━◇
Aktif Selama   : ${D} Hari
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇━━━━━━━━━━━━━━━━━◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VLESS" "Singapore" "" "$U" "1 IP" "" "${D} HARI" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/trial-vmess
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')
CFG="/usr/local/etc/xray/config.json"

if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=30

U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"
ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${MIN} minutes" +"%d %b, %Y %H:%M")

jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vmess") | .settings.clients) += [{"id": $u, "alterId": 0, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray
echo "vmess|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vmess-${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "jq --arg u '$ID' '(.inbounds[].settings.clients) |= map(select(.id != \$u))' $CFG > /tmp/x.tmp && mv /tmp/x.tmp $CFG && rm -f /etc/sanggar/xray/vmess-${U}.db && systemctl restart xray" >/dev/null 2>&1

TLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"443\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"tls\",\"sni\":\"${DOM}\"}" | base64 -w 0)"
NTLS="vmess://$(echo -n "{\"v\":\"2\",\"ps\":\"${U}\",\"add\":\"${DOM}\",\"port\":\"80\",\"id\":\"${ID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"ws\",\"type\":\"none\",\"host\":\"${DOM}\",\"path\":\"/vmess\",\"tls\":\"none\"}" | base64 -w 0)"

DETAIL=$(cat << TXT
◇━━━━━━━━━━━━━━━━━◇
    TRIAL XRAY/VMESS
◇━━━━━━━━━━━━━━━━━◇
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
◇━━━━━━━━━━━━━━━━━◇
 VMESS WS TLS
◇━━━━━━━━━━━━━━━━━◇
${TLS}
◇━━━━━━━━━━━━━━━━━◇
VMESS WS NO TLS
◇━━━━━━━━━━━━━━━━━◇
${NTLS}
◇━━━━━━━━━━━━━━━━━◇
Aktif Selama   : ${MIN} Menit
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇━━━━━━━━━━━━━━━━━◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VMESS" "Singapore" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/trial-vless
#!/bin/bash
source /etc/sanggar-net.cache 2>/dev/null
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null || hostname -f)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')
CFG="/usr/local/etc/xray/config.json"

if [ -n "$1" ]; then MIN="$1"; else read -p " Durasi Trial (menit, misal 1/30/60): " MIN; fi
[ -z "$MIN" ] && MIN=30

U="trial$(tr -dc 0-9 </dev/urandom | head -c 4)"
ID=$(uuidgen)
CRT_TXT=$(date +"%d %b, %Y")
EXP=$(date -d "+1 days" +"%Y-%m-%d")
EXP_TXT=$(date -d "+${MIN} minutes" +"%d %b, %Y %H:%M")

jq --arg u "$ID" --arg e "$U" '(.inbounds[] | select(.protocol=="vless") | .settings.clients) += [{"id": $u, "email": $e}]' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
systemctl restart xray
echo "vless|${U}|${ID}|${EXP}" > "/etc/sanggar/xray/vless-${U}.db"
systemd-run --unit="del-${U}" --on-active="${MIN}m" /bin/bash -c "jq --arg u '$ID' '(.inbounds[].settings.clients) |= map(select(.id != \$u))' $CFG > /tmp/x.tmp && mv /tmp/x.tmp $CFG && rm -f /etc/sanggar/xray/vless-${U}.db && systemctl restart xray" >/dev/null 2>&1

TLS="vless://${ID}@${DOM}:443?path=%2Fvless&security=tls&encryption=none&host=${DOM}&type=ws&sni=${DOM}#${U}"
NTLS="vless://${ID}@${DOM}:80?path=%2Fvless&security=none&encryption=none&host=${DOM}&type=ws#${U}"

DETAIL=$(cat << TXT
◇━━━━━━━━━━━━━━━━━◇
    TRIAL XRAY/VLESS
◇━━━━━━━━━━━━━━━━━◇
Remarks   : ${U}
Domain    : ${DOM}
IP VPS    : ${IPVPS}
Port TLS  : 443
Port NTLS : 80
id        : ${ID}
Security  : none
network   : ws
Path      : /vless
◇━━━━━━━━━━━━━━━━━◇
 VLESS WS TLS
◇━━━━━━━━━━━━━━━━━◇
${TLS}
◇━━━━━━━━━━━━━━━━━◇
VLESS WS NO TLS
◇━━━━━━━━━━━━━━━━━◇
${NTLS}
◇━━━━━━━━━━━━━━━━━◇
Aktif Selama   : ${MIN} Menit
Dibuat Pada    : ${CRT_TXT}
Berakhir Pada  : ${EXP_TXT}
◇━━━━━━━━━━━━━━━━━◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "VLESS" "Singapore" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
EOF

cat << 'EOF' > /usr/local/sbin/del-v2ray
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CFG="/usr/local/etc/xray/config.json"
echo -e "\n ${B}${C}DELETE AKUN XRAY (VMESS / VLESS)${N}"
echo -e " ${D}------------------------------------------${N}"
for f in /etc/sanggar/xray/*.db; do
    [ -e "$f" ] || continue
    awk -F'|' '{printf " - %-14s [%s] Exp: %s\n", $2, $1, $4}' "$f"
done
echo -e " ${D}------------------------------------------${N}"
read -p " User yang dihapus: " U
[ -z "$U" ] && echo -e " ${R}Dibatalkan.${N}" && exit 0

F=$(ls /etc/sanggar/xray/*-"${U}".db 2>/dev/null | head -n1)
if [ -n "$F" ] && [ -f "$F" ]; then
    P=$(awk -F'|' '{print $1}' "$F")
    ID=$(awk -F'|' '{print $3}' "$F")
    [ -f "$CFG" ] && command -v jq >/dev/null 2>&1 && jq --arg u "$ID" '(.inbounds[].settings.clients) |= map(select(.id != $u))' "$CFG" > /tmp/x.tmp && mv /tmp/x.tmp "$CFG"
    rm -f "$F"
    systemctl restart xray
    echo -e " ${G}[OK] Akun ${Y}${U}${G} (${P}) berhasil dihapus!${N}"
else
    echo -e " ${R}[!] User '${U}' tidak ditemukan.${N}"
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
C='\033[36m'; G='\033[32m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
LOG="/var/log/xray/access.log"
[ ! -s "$LOG" ] && [ -s "/tmp/xray-access.log" ] && LOG="/tmp/xray-access.log"

echo -e "\n ${B}${C}XRAY LOGIN AKTIF (VMESS / VLESS)${N}"
echo -e " ${D}------------------------------------------${N}"
if [ ! -f "$LOG" ]; then
    echo -e " ${Y}[!] File access.log tidak ditemukan.${N}"
    echo -e " Total Xray Login : ${G}0${N}"
    exit 0
fi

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

COUNT=0
if [ -n "$PARSED" ]; then
    while IFS='|' read -r USER_X IP_X; do
        [ -z "$USER_X" ] && continue
        echo -e " ${G}●${N} ${B}${USER_X}${N} ${Y}${IP_X:-unknown}${N}"
        COUNT=$((COUNT + 1))
    done <<< "$PARSED"
else
    echo -e " ${D}Belum ada aktivitas koneksi Xray tercatat.${N}"
fi
echo -e " ${D}------------------------------------------${N}"
echo -e " Total Xray Login : ${G}${COUNT}${N}"
EOF

cat << 'EOF' > /usr/local/sbin/member-v2ray
#!/bin/bash
for f in /etc/sanggar/xray/*.db; do [ -e "$f" ] || continue; cat "$f"; done
EOF

cat << 'EOF' > /usr/local/sbin/fix-domain
#!/bin/bash
read -p " Domain Baru: " DOM; [ -z "$DOM" ] && exit 1
[[ "$DOM" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]] || { echo "Format domain tidak valid"; exit 1; }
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

cat << 'EOF' > /usr/local/sbin/fix-xray
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
clear
echo -e "\n ${B}${C}CEK & FIX XRAY / NGINX / WS${N}"
echo -e " ${D}------------------------------------------${N}"
mkdir -p /var/log/xray && touch /var/log/xray/access.log /var/log/xray/error.log
chown -R nobody:nogroup /var/log/xray && chmod 750 /var/log/xray && chmod 640 /var/log/xray/*.log
systemctl unmask xray nginx dropbear ws 2>/dev/null
systemctl daemon-reload
systemctl restart xray
sleep 1
systemctl is-active --quiet xray && echo -e " Xray   : ${G}ON (active)${N}" || { echo -e " Xray   : ${R}OFF${N}"; journalctl -u xray -n 10 --no-pager; }
if nginx -t >/dev/null 2>&1; then
    systemctl restart nginx && echo -e " Nginx  : ${G}ON (active)${N}"
else
    echo -e " Nginx  : ${R}OFF${N}"; nginx -t
fi
systemctl restart dropbear ws 2>/dev/null
systemctl is-active --quiet dropbear && echo -e " Dropbr : ${G}ON (active)${N}" || echo -e " Dropbr : ${R}OFF${N}"
systemctl is-active --quiet ws && echo -e " WS     : ${G}ON (active)${N}" || echo -e " WS     : ${R}OFF${N}"
echo -e " ${D}------------------------------------------${N}"
EOF

cat << 'EOF' > /usr/local/sbin/backup-tg
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CFG_TG="/etc/sanggar/tg-backup.conf"
mkdir -p /etc/sanggar

if [ "$1" = "setup" ] || [ ! -f "$CFG_TG" ]; then
    echo -e "\n ${B}${C}SETUP BACKUP OTOMATIS TELEGRAM${N}"
    echo -e " ${D}------------------------------------------${N}"
    read -p " Bot Token Telegram : " BOT_TOKEN
    read -p " Chat ID / Group ID : " CHAT_ID
    [ -z "$BOT_TOKEN" ] || [ -z "$CHAT_ID" ] && echo -e " ${R}[!] Token atau Chat ID kosong!${N}" && exit 1
    printf 'BOT_TOKEN="%s"\nCHAT_ID="%s"\n' "$BOT_TOKEN" "$CHAT_ID" > "$CFG_TG"
    chmod 600 "$CFG_TG"
    echo -e " ${G}[OK] Konfigurasi Telegram tersimpan!${N}"
    [ "$1" = "setup" ] && exit 0
fi

source "$CFG_TG"
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(hostname -f | tr -d '[:space:]')
IPVPS=$(curl -4sS --max-time 5 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')
TGL=$(date +"%Y-%m-%d_%H%M%S")
OUT_NAME="sanggar-backup-${TGL}.tar.gz"
OUT_PATH="/tmp/${OUT_NAME}"

TARGETS=()
for p in /etc/sanggar /usr/local/etc/xray/config.json /etc/xray/domain /etc/xray/xray.crt /etc/xray/xray.key /etc/issue.net; do
    [ -e "$p" ] && TARGETS+=("$p")
done

rm -f "$OUT_PATH"
tar -czf "$OUT_PATH" "${TARGETS[@]}" 2>/dev/null
if [ ! -s "$OUT_PATH" ]; then
    echo -e " ${R}[!] Gagal membuat file backup.${N}"
    exit 1
fi

CAPTION="<b>BACKUP SANGGAR VIP</b>%0A• Host: <code>${DOM}</code> (${IPVPS})%0A• Waktu: <code>$(date +"%d %b %Y %H:%M:%S WIB")</code>"
RESP=$(cd /tmp && curl -4sS --max-time 30 -F "chat_id=${CHAT_ID}" -F "caption=${CAPTION}" -F "parse_mode=HTML" -F "document=@${OUT_NAME}" "https://api.telegram.org/bot${BOT_TOKEN}/sendDocument" 2>&1)
RC=$?
rm -f "$OUT_PATH"

if [ "$RC" -eq 0 ] && echo "$RESP" | grep -q '"ok":true'; then
    echo -e " ${G}[OK] Backup berhasil dikirim ke Telegram!${N}"
else
    echo -e " ${R}[!] Gagal kirim ke Telegram (code ${RC}):${N} ${RESP:-tidak ada respon}"
    exit 1
fi
EOF

cat << 'EOF' > /usr/local/sbin/m-backup
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CFG_TG="/etc/sanggar/tg-backup.conf"
CRON_TG="/etc/cron.d/sanggar-backup"
pr(){ echo ""; read -p " Enter..."; }

while true; do
    clear
    ST_TG="${R}Belum diset${N}"
    [ -f "$CFG_TG" ] && ST_TG="${G}Terpasang${N}"
    ST_CRON="${Y}Nonaktif${N}"
    [ -f "$CRON_TG" ] && ST_CRON="${G}Aktif (00:00 WIB)${N}"

    echo -e "\n ${B}${C}BACKUP OTOMATIS TELEGRAM${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " Status Bot  : ${ST_TG}"
    echo -e " Auto-Backup : ${ST_CRON}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Backup Sekarang (Kirim .tar.gz)"
    echo -e " ${C}[02]${N} Set Token & Chat ID Telegram"
    echo -e " ${C}[03]${N} Aktifkan / Matikan Auto Harian"
    echo -e " ${C}[04]${N} Tes Koneksi Bot (getMe)"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}Backup ›${N} "; read opt
    case $opt in
        1|01) clear; /usr/local/sbin/backup-tg; pr ;;
        2|02) clear; /usr/local/sbin/backup-tg setup; pr ;;
        3|03)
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
        4|04)
            clear
            if [ ! -f "$CFG_TG" ]; then
                echo -e "\n ${R}[!] Token belum diset. Pilih [02] dulu.${N}"
            else
                source "$CFG_TG"
                echo -e "\n ${C}Mengecek bot ke api.telegram.org...${N}"
                curl -4sS --max-time 10 "https://api.telegram.org/bot${BOT_TOKEN}/getMe"; echo ""
            fi
            pr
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

ON_SSH=0
while IFS= read -r line; do
    [ -z "$line" ] && continue
    PID=$(echo "$line" | awk '{print $1}')
    USER_NAME=$(ps -o user= -p "$PID" 2>/dev/null | xargs)
    [ -n "$USER_NAME" ] && [ "$USER_NAME" != "root" ] && ON_SSH=$((ON_SSH + 1))
done < <(ps -eo pid,args | grep -E 'dropbear|sshd:' | grep -vE 'grep|root@|-p 143|-p 109|/usr/sbin/sshd')

LOG="/var/log/xray/access.log"
[ ! -s "$LOG" ] && [ -s "/tmp/xray-access.log" ] && LOG="/tmp/xray-access.log"
ON_XRAY=$(tail -n 1000 "$LOG" 2>/dev/null | grep "accepted" | awk '
{
    email = ""; ip = ""
    for (i = 1; i <= NF; i++) {
        if ($i == "from") { split($(i+1), a, ":"); ip = a[1] }
        if ($i ~ /^email:/) { sub(/^email:/, "", $i); email = $i }
    }
    if (email != "" && email != "default") print email;
    else if (ip != "") print ip;
}' | sort -u | wc -l)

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
        0|00) clear; exit 0 ;;
    esac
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
    echo -e " ${C}[01]${N} SSH WEBSOCKET  ${C}[05]${N} CLEAN EXPIRED"
    echo -e " ${C}[02]${N} VMESS & VLESS  ${C}[06]${N} BACKUP TELEGRAM"
    echo -e " ${C}[03]${N} FIX DOMAIN     ${C}[07]${N} FIX XRAY / NGX"
    echo -e " ${C}[04]${N} GANTI BANNER   ${C}[08]${N} RESTART SERVIS"
    echo -e " ${Y}[09]${N} REFRESH IP     ${R}[00]${N} KELUAR"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}Menu ›${N} "; read opt
    case $opt in
        1|01) clear; m-ssh ;;
        2|02) clear; m-v2ray ;;
        3|03) clear; fix-domain; read -p " Enter..." ;;
        4|04) clear; fix-banner; read -p " Enter..." ;;
        5|05) clear; xp; sleep 1 ;;
        6|06) clear; m-backup ;;
        7|07) clear; fix-xray; read -p " Enter..." ;;
        8|08) systemctl restart dropbear ws nginx xray; sleep 1 ;;
        9|09) rm -f /etc/sanggar-net.cache; sleep 1 ;;
        0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

cat << 'EOF' > /etc/systemd/system/sanggar-iplimit.service
[Unit]
Description=Sanggar SSH IP Limit & 2-Min Auto Lock Watcher
After=network.target dropbear.service ssh.service

[Service]
Type=simple
ExecStart=/bin/bash -c 'while true; do /usr/local/sbin/limit-ssh-ip >/dev/null 2>&1; sleep 5; done'
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

chmod +x /usr/local/sbin/{add-ssh,trial-ssh,del-ssh,renew-ssh,cek-ssh,member-ssh,lock-ssh,unlock-ssh,limit-ssh-ip,add-vmess,add-vless,trial-vmess,trial-vless,del-v2ray,renew-v2ray,cek-v2ray,member-v2ray,fix-domain,fix-banner,fix-xray,backup-tg,m-backup,send-nota-tg,xp,sanggar-ui,m-ssh,m-v2ray,menu}
ln -sf /usr/local/sbin/menu /usr/bin/menu
systemctl daemon-reload
systemctl enable sanggar-iplimit && systemctl restart sanggar-iplimit
ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 109/tcp && ufw allow 143/tcp && echo "y" | ufw enable
echo "0 0 * * * root /usr/local/sbin/xp >/dev/null 2>&1" > /etc/cron.d/sanggar-xp && systemctl restart cron
exec /usr/local/sbin/menu