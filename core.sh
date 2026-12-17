#!/bin/bash
export DEBIAN_FRONTEND=noninteractive

# Wajib root
if [ "$(id -u)" -ne 0 ]; then
    echo "Script ini harus dijalankan sebagai root!"; exit 1
fi

# ==========================================================
# SANGGAR VIP - FULL SERVER INSTALLER & MANAGEMENT SCRIPT
# ==========================================================

read -p " Subdomain VPS: " DOMAIN
[ -z "$DOMAIN" ] && echo "Domain kosong!" && exit 1
if [[ ! "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; then
    echo "Format domain tidak valid!"; exit 1
fi

timedatectl set-timezone Asia/Jakarta
apt-get update -y && apt-get install -y curl wget socat cron vnstat jq uuid-runtime python3 nginx dropbear ufw iproute2 procps iptables iptables-persistent fail2ban zip unzip openssl

mkdir -p /etc/sanggar/ssh /etc/sanggar/xray /etc/sanggar/lock /etc/sanggar/slowdns /etc/xray /var/log/xray /root/backup-sanggar
echo "$DOMAIN" > /etc/xray/domain && echo "$DOMAIN" > /root/domain

IPVPS=$(curl -4sS --max-time 4 ifconfig.me || hostname -I | awk '{print $1}')
ISP=$(curl -4sS --max-time 4 ipinfo.io/org | cut -d' ' -f2-)
echo -e "IPVPS=\"$IPVPS\"\nISP=\"${ISP:-Cloud VPS}\"" > /etc/sanggar-net.cache

# ==========================================================
# 1. KONFIGURASI DEFAULT TELEGRAM (BACKUP & DATA AKUN)
# ==========================================================
echo ""
echo " Konfigurasi Telegram (boleh dikosongkan, bisa diisi nanti lewat menu Backup)"
read -r -p " Bot Token Telegram : " TG_TOKEN
read -r -p " Chat ID Telegram   : " TG_CHAT
cat << CONF > /etc/sanggar/tg-backup.conf
BACKUP_BOT_TOKEN="${TG_TOKEN}"
BACKUP_CHAT_ID="${TG_CHAT}"
AKUN_BOT_TOKEN=""
AKUN_CHAT_ID=""
AKUN_AUTO_NOTIF="1"
BOT_TOKEN="${TG_TOKEN}"
CHAT_ID="${TG_CHAT}"
CONF
chmod 600 /etc/sanggar/tg-backup.conf

cat << 'GDCONF' > /etc/sanggar/gdrive.conf
GDRIVE_URL="https://script.google.com/macros/s/AKfycbxqQ-MNQPmfn_DCwGmBFRC8WHrG-i6W-_qioSzhNYKcmvBBVNkdBSrPOJ9OM5ssXcQCig/exec"
GDCONF
chmod 600 /etc/sanggar/gdrive.conf

# ==========================================================
# 2. DROPBEAR & BANNER SSH
# ==========================================================
cat << 'DB' > /etc/default/dropbear
NO_START=0
DROPBEAR_PORT=143
DROPBEAR_EXTRA_ARGS="-p 109 -b /etc/issue.net -K 30 -I 0"
DROPBEAR_BANNER="/etc/issue.net"
DROPBEAR_RECEIVE_WINDOW=65536
DB

cat << 'BNR' > /etc/issue.net
<br> <font color='#06A116'>  </font>
</font><p style="text-align:center">
<br><fg><font color='#06A116'><n> 🇮🇩 PT Karya Anak Bangsa

<br>
<br>Update  : https://website.sanggarz.biz.id/<br>
 <b>
<br>☣ S A N G G A R   -   P R E M I U M ☣</b></font>
<br>
<big><big><big><big><big><big><big><big><big><big> 🚀<br><small><small><small><small><small><small><small><small><small><small><small><small><br></font><font color='#FF0000'> Silahkan gunakan dengan bijak & bermanfaat bro !<br>

<br>Config ini akan eror kapan saja !<br>

<br>Terimakasih sudah menjadi langganan kami :) <br>

<br><small><small></font>© copyright sgp group 2016
BNR

[ -f /etc/issue.net ] && [ -s /etc/issue.net ] || echo "<b>SANGGAR - PREMIUM</b>" > /etc/issue.net
if grep -q '^DROPBEAR_EXTRA_ARGS=' /etc/default/dropbear 2>/dev/null; then
  sed -i '/^DROPBEAR_EXTRA_ARGS=/{ /-b \/etc\/issue.net/! s/\(["'\'']\)$/\ -b \/etc\/issue.net\1/ }' /etc/default/dropbear
else
  echo 'DROPBEAR_EXTRA_ARGS="-p 109 -b /etc/issue.net -K 30 -I 0"' >> /etc/default/dropbear
fi
grep -q '^DROPBEAR_BANNER=' /etc/default/dropbear 2>/dev/null || echo 'DROPBEAR_BANNER="/etc/issue.net"' >> /etc/default/dropbear

grep -qxF '/bin/false' /etc/shells || echo '/bin/false' >> /etc/shells
grep -qxF '/usr/sbin/nologin' /etc/shells || echo '/usr/sbin/nologin' >> /etc/shells
systemctl enable dropbear && systemctl restart dropbear

# ==========================================================
# 3. WEBSOCKET PYTHON PROXY (PORT 8080 -> DROPBEAR 143 - SUPPORT ENHANCED)
# ==========================================================
mkdir -p /run/sanggar-ws
cat << 'PYWS' > /usr/local/bin/ws-ssh.py
#!/usr/bin/env python3
import socket, threading, time

RES = b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n'

HTTP_STARTS = (
    b'GET ', b'POST ', b'HEAD ', b'PUT ', b'PATCH ', b'DELETE ',
    b'OPTIONS ', b'CONNECT ', b'GET-RAY ', b'BMOVE ', b'HTTP/1.'
)

def strip_leading_http(data: bytes) -> bytes:
    if not data:
        return b''
    for marker in (b'SSH-2.0-', b'SSH-1.'):
        idx = data.find(marker)
        if idx != -1:
            return data[idx:]

    out = bytearray()
    for line in data.splitlines(keepends=True):
        s = line.lstrip(b'\r\n ')
        u = s.upper()
        if any(u.startswith(p) for p in HTTP_STARTS):
            continue
        # Hanya buang baris header HTTP jika baris tersebut ASCII murni berformat Nama-Header: nilai
        if b':' in s and line.endswith(b'\r\n'):
            hn, hv = s.split(b':', 1)
            hn = hn.strip()
            if hn and all(c in b'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-' for c in hn):
                try:
                    hv.decode('ascii')
                    continue
                except UnicodeDecodeError:
                    pass
        out.extend(line)
    return bytes(out)

def pump(src, dst, stop_evt, is_early_ssh=False):
    try:
        src.settimeout(None)
        dst.settimeout(None)
        first = True
        while not stop_evt.is_set():
            data = src.recv(65536)
            if not data:
                break
            if first and is_early_ssh:
                first = False
                data = strip_leading_http(data)
                if not data:
                    continue
            dst.sendall(data)
    except (BrokenPipeError, ConnectionResetError, OSError):
        pass
    finally:
        stop_evt.set()

def hdl(c):
    dst = None
    stop_evt = threading.Event()
    try:
        c.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        c.settimeout(15)
        buf = bytearray()
        while b'\r\n\r\n' not in buf and len(buf) < 65536:
            ch = c.recv(4096)
            if not ch:
                return
            buf.extend(ch)

        raw_buf = bytes(buf)
        _, rem = raw_buf.split(b'\r\n\r\n', 1) if b'\r\n\r\n' in raw_buf else (raw_buf, b'')

        c.settimeout(0.2)
        extra = bytearray()
        try:
            while len(extra) < 65536:
                ch = c.recv(4096)
                if not ch:
                    break
                extra.extend(ch)
                if b'SSH-' in extra:
                    break
        except socket.timeout:
            pass
        except OSError:
            pass

        dst = socket.create_connection(('127.0.0.1', 143), timeout=10)
        dst.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

        c.sendall(RES)
        time.sleep(0.03)

        early = strip_leading_http(rem + bytes(extra))
        if early:
            try:
                dst.sendall(early)
            except OSError:
                return

        t1 = threading.Thread(target=pump, args=(c, dst, stop_evt, True), daemon=True)
        t2 = threading.Thread(target=pump, args=(dst, c, stop_evt, False), daemon=True)
        t1.start()
        t2.start()

        while not stop_evt.is_set() and (t1.is_alive() or t2.is_alive()):
            stop_evt.wait(1.0)
    except (BrokenPipeError, ConnectionResetError, OSError):
        pass
    finally:
        stop_evt.set()
        for k in (c, dst):
            if k:
                try:
                    k.shutdown(socket.SHUT_RDWR)
                except Exception:
                    pass
                try:
                    k.close()
                except Exception:
                    pass

srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(('127.0.0.1', 8080))
srv.listen(512)

while True:
    try:
        c, _ = srv.accept()
        threading.Thread(target=hdl, args=(c,), daemon=True).start()
    except Exception:
        time.sleep(0.1)
PYWS
chmod +x /usr/local/bin/ws-ssh.py

cat << 'SVC' > /etc/systemd/system/ws.service
[Unit]
Description=Sanggar WS
After=network.target dropbear.service
[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/ws-ssh.py
Restart=always
RestartSec=2
LimitNOFILE=1048576
[Install]
WantedBy=multi-user.target
SVC
systemctl daemon-reload && systemctl enable ws && systemctl restart ws

# ==========================================================
# 4. XRAY CORE, SSL ACME.SH & NGINX REVERSE PROXY
# ==========================================================
XRAY_INSTALLER=$(mktemp)
if ! curl -fsSL -o "$XRAY_INSTALLER" https://github.com/XTLS/Xray-install/raw/main/install-release.sh; then
    echo "Gagal mengunduh installer Xray!"; exit 1
fi
bash "$XRAY_INSTALLER" install
rm -f "$XRAY_INSTALLER"
mkdir -p /var/log/xray /usr/local/etc/xray
touch /var/log/xray/access.log /var/log/xray/error.log
chown -R nobody:nogroup /var/log/xray
chmod 775 /var/log/xray
chmod 666 /var/log/xray/access.log /var/log/xray/error.log

UID0=$(uuidgen)
cat << XCFG > /usr/local/etc/xray/config.json
{
  "log": {"access": "/var/log/xray/access.log", "error": "/var/log/xray/error.log", "loglevel": "warning"},
  "stats": {},
  "api": {"tag": "api", "services": ["StatsService"]},
  "policy": {
    "levels": {"0": {"statsUserUplink": true, "statsUserDownlink": true}},
    "system": {"statsInboundUplink": true, "statsInboundDownlink": true}
  },
  "inbounds": [
    {"listen": "127.0.0.1", "port": 10085, "protocol": "dokodemo-door", "settings": {"address": "127.0.0.1"}, "tag": "api"},
    {"listen": "127.0.0.1", "port": 10001, "protocol": "vmess", "settings": {"clients": [{"id": "$UID0", "alterId": 0, "email": "default"}]}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/vmess"}}},
    {"listen": "127.0.0.1", "port": 10002, "protocol": "vless", "settings": {"clients": [{"id": "$UID0", "email": "default"}], "decryption": "none"}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/vless"}}},
    {"listen": "127.0.0.1", "port": 10003, "protocol": "trojan", "settings": {"clients": []}, "streamSettings": {"network": "ws", "wsSettings": {"path": "/trojan"}}}
  ],
  "outbounds": [
    {"protocol": "freedom", "tag": "direct"},
    {"protocol": "blackhole", "tag": "blocked"}
  ],
  "routing": {
    "rules": [
      {"type": "field", "inboundTag": ["api"], "outboundTag": "api"}
    ]
  }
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
if [ ! -s /etc/xray/xray.crt ] || [ ! -s /etc/xray/xray.key ]; then
    echo " [!] Sertifikat Let's Encrypt gagal (cek DNS domain -> IP VPS). Memakai sertifikat sementara."
    openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -days 365 \
        -subj "/CN=${DOMAIN}" -keyout /etc/xray/xray.key -out /etc/xray/xray.crt >/dev/null 2>&1
fi
chmod 644 /etc/xray/xray.crt && chmod 600 /etc/xray/xray.key

rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf
if [ -f /proc/net/if_inet6 ]; then
    L80_6="listen [::]:80;"; L443_6="listen [::]:443 ssl;"
else
    L80_6=""; L443_6=""
fi

# tuning nginx utama (koneksi banyak & ringan)
grep -q worker_rlimit_nofile /etc/nginx/nginx.conf || sed -i '1i worker_rlimit_nofile 65535;' /etc/nginx/nginx.conf
sed -i 's/worker_connections [0-9]*;/worker_connections 8192;/' /etc/nginx/nginx.conf

cat << NGX > /etc/nginx/conf.d/sanggar.conf
server {
    listen 80; ${L80_6}
    listen 443 ssl; ${L443_6}
    server_name ${DOMAIN};
    ssl_certificate /etc/xray/xray.crt; ssl_certificate_key /etc/xray/xray.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m; ssl_session_timeout 1d;
    tcp_nodelay on; tcp_nopush off;
    keepalive_timeout 3600s;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host; proxy_set_header X-Real-IP \$remote_addr;
        proxy_buffering off; proxy_request_buffering off;
        proxy_connect_timeout 10s; proxy_read_timeout 86400s; proxy_send_timeout 86400s;
    }
    location /vmess {
        proxy_pass http://127.0.0.1:10001; proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host;
        proxy_buffering off; proxy_read_timeout 86400s; proxy_send_timeout 86400s;
    }
    location /vless {
        proxy_pass http://127.0.0.1:10002; proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host;
        proxy_buffering off; proxy_read_timeout 86400s; proxy_send_timeout 86400s;
    }
    location /trojan {
        proxy_pass http://127.0.0.1:10003; proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host;
        proxy_buffering off; proxy_read_timeout 86400s; proxy_send_timeout 86400s;
    }
}
NGX
nginx -t && systemctl enable nginx && systemctl restart nginx && systemctl enable vnstat && systemctl restart vnstat

# ==========================================================
# 4b. TUNING KERNEL (BBR, KEEPALIVE, BUFFER) - supaya SSH ringan & lancar
# ==========================================================
modprobe tcp_bbr 2>/dev/null || true
cat << 'SYSC' > /etc/sysctl.d/99-sanggar.conf
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_keepalive_time = 120
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 4096
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
fs.file-max = 1048576
SYSC
sysctl --system >/dev/null 2>&1 || true

# ==========================================================
# 4c. ANTI-DDOS, SYSCTL HARDENING & FAIL2BAN
# ==========================================================
cat << 'EOF' > /etc/sysctl.d/99-sanggar-ddos.conf
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_max_syn_backlog = 4096
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_syn_retries = 2
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.core.somaxconn = 65535
EOF
sysctl -p /etc/sysctl.d/99-sanggar-ddos.conf >/dev/null 2>&1

cat << 'EOF' > /etc/fail2ban/jail.local
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5
backend = systemd
ignoreip = 127.0.0.1/8 ::1

[sshd]
enabled = true
port = ssh,22,2223
filter = sshd
maxretry = 4
bantime = 7200
EOF
systemctl enable fail2ban && systemctl restart fail2ban

cat << 'EOF' > /usr/local/sbin/sanggar-ddos
#!/bin/bash
ACTION="${1:-on}"
if [ "$ACTION" = "off" ]; then
    iptables -D INPUT -j SANGGAR_DDOS 2>/dev/null || true
    iptables -F SANGGAR_DDOS 2>/dev/null || true
    iptables -X SANGGAR_DDOS 2>/dev/null || true
    netfilter-persistent save >/dev/null 2>&1 || true
    exit 0
fi

iptables -N SANGGAR_DDOS 2>/dev/null || iptables -F SANGGAR_DDOS
iptables -D INPUT -j SANGGAR_DDOS 2>/dev/null || true
iptables -I INPUT 1 -j SANGGAR_DDOS

iptables -A SANGGAR_DDOS -i lo -j RETURN
iptables -A SANGGAR_DDOS -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -A SANGGAR_DDOS -m conntrack --ctstate INVALID -j DROP
iptables -A SANGGAR_DDOS -p tcp ! --syn -m conntrack --ctstate NEW -j DROP
iptables -A SANGGAR_DDOS -p tcp --tcp-flags ALL ALL -j DROP
iptables -A SANGGAR_DDOS -p tcp --tcp-flags ALL NONE -j DROP
iptables -A SANGGAR_DDOS -p tcp --syn -m limit --limit 40/s --limit-burst 80 -j RETURN
iptables -A SANGGAR_DDOS -p tcp --syn -j DROP
iptables -A SANGGAR_DDOS -p tcp -m multiport --dports 80,443,8080,2082 -m connlimit --connlimit-above 60 --connlimit-mask 32 -j REJECT --reject-with tcp-reset
iptables -A SANGGAR_DDOS -p icmp --icmp-type echo-request -m limit --limit 2/s --limit-burst 5 -j RETURN
iptables -A SANGGAR_DDOS -p icmp --icmp-type echo-request -j DROP
iptables -A SANGGAR_DDOS -j RETURN

netfilter-persistent save >/dev/null 2>&1 || true
EOF
chmod +x /usr/local/sbin/sanggar-ddos && /usr/local/sbin/sanggar-ddos on

# ==========================================================
# 4d. HELPER HAPROXY UNIVERSAL (OPSIONAL - TIDAK DIJALANKAN OTOMATIS AGAR TIDAK BENTROK NGINX)
# ==========================================================
cat <<'EOF' > /usr/local/sbin/setup-haproxy-universal.sh
#!/bin/bash
set -e

DOMAIN=$(cat /etc/xray/domain 2>/dev/null | tr -d '[:space:]')
[ -z "$DOMAIN" ] && DOMAIN=$(hostname -f 2>/dev/null | tr -d '[:space:]')
[ -z "$DOMAIN" ] && DOMAIN="localhost"

# Deteksi port backend yang sedang aktif (fallback ke port umum)
detect_port() {
  local pattern="$1"
  local fallback="$2"
  local found
  found=$(ss -tulpn 2>/dev/null | awk -v pat="$pattern" '$0 ~ pat {
    split($5, a, ":");
    p = a[length(a)];
    if (p ~ /^[0-9]+$/) { print p; exit }
  }')
  echo "${found:-$fallback}"
}

DROPBEAR_PORT=$(detect_port "dropbear" "143")
WS_PORT=$(detect_port "ws-ssh\.py|ws-nontls|/usr/bin/ws" "8080")
XRAY_WS_PORT=$(detect_port "xray" "1010")
GRPC_PORT=$(detect_port "xray" "1013")

# Pastikan direktori & file PEM sertifikat tersedia agar HAProxy tidak gagal start
mkdir -p /etc/haproxy
if [ ! -s /etc/haproxy/hap.pem ]; then
  if [ -s /etc/xray/xray.crt ] && [ -s /etc/xray/xray.key ]; then
    cat /etc/xray/xray.crt /etc/xray/xray.key > /etc/haproxy/hap.pem
  elif [ -s /etc/ssl/xray/xray.crt ] && [ -s /etc/ssl/xray/xray.key ]; then
    cat /etc/ssl/xray/xray.crt /etc/ssl/xray/xray.key > /etc/haproxy/hap.pem
  else
    openssl req -x509 -newkey rsa:2048 -nodes \
      -keyout /tmp/hap.key -out /tmp/hap.crt -days 365 \
      -subj "/CN=${DOMAIN}" >/dev/null 2>&1
    cat /tmp/hap.crt /tmp/hap.key > /etc/haproxy/hap.pem
    rm -f /tmp/hap.crt /tmp/hap.key
  fi
  chmod 600 /etc/haproxy/hap.pem
fi

# Matikan Apache2 jika memakai port 80/443
systemctl stop apache2 2>/dev/null || true
systemctl disable apache2 2>/dev/null || true

cat <<CFG > /etc/haproxy/haproxy.cfg
# CFG LOADBALANCER UNIVERSAL [ ${DOMAIN} ]
global
    stats socket /run/haproxy/admin.sock mode 660 level admin expose-fd listeners
    stats timeout 1d

    tune.h2.initial-window-size 2147483647
    tune.ssl.default-dh-param 2048

    pidfile /run/haproxy.pid
    chroot /var/lib/haproxy

    user haproxy
    group haproxy
    daemon

    ssl-default-bind-ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384
    ssl-default-bind-ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20-POLY1305_SHA256
    ssl-default-bind-options no-sslv3 no-tlsv10 no-tlsv11

    ca-base /etc/ssl/certs
    crt-base /etc/ssl/private

defaults
    log global
    mode tcp
    option dontlognull
    timeout connect 60s
    timeout client  300s
    timeout server  300s

frontend http_frontend
    mode tcp
    bind *:80 tfo
    bind *:8080 tfo
    bind *:8880 tfo
    bind *:2080 tfo
    bind *:2082 tfo

    tcp-request inspect-delay 500ms
    tcp-request content accept if HTTP

    acl is_websocket hdr(Upgrade) -i websocket
    acl is_xray_path path_beg -i /vless /vmess /trojan-ws /ss-ws

    use_backend xray_ws_backend if is_websocket is_xray_path
    use_backend ws_backend if is_websocket
    default_backend dropbear_backend

frontend https_frontend
    bind *:443 ssl crt /etc/haproxy/hap.pem tfo alpn http/1.1,h2
    mode tcp

    tcp-request inspect-delay 500ms
    tcp-request content accept if HTTP

    acl is_websocket_ssl hdr(Upgrade) -i websocket
    acl is_xray_path path_beg -i /vless /vmess /trojan-ws /ss-ws
    acl is_http2 ssl_fc_alpn -i h2

    use_backend xray_ws_backend if is_websocket_ssl is_xray_path
    use_backend ws_backend if is_websocket_ssl
    use_backend grpc_backend if is_http2
    default_backend dropbear_backend

backend dropbear_backend
    mode tcp
    server dropbear_server 127.0.0.1:${DROPBEAR_PORT}

backend ws_backend
    mode tcp
    server ws_server 127.0.0.1:${WS_PORT}

backend xray_ws_backend
    mode tcp
    server xray_ws_server 127.0.0.1:${XRAY_WS_PORT}

backend grpc_backend
    mode tcp
    server grpc_server 127.0.0.1:${GRPC_PORT}
CFG

echo "Terdeteksi -> Domain: ${DOMAIN} | Dropbear: ${DROPBEAR_PORT} | WS: ${WS_PORT} | Xray WS: ${XRAY_WS_PORT} | gRPC: ${GRPC_PORT}"
haproxy -c -f /etc/haproxy/haproxy.cfg
systemctl enable haproxy >/dev/null 2>&1 || true
systemctl restart haproxy
systemctl is-active haproxy
EOF
chmod +x /usr/local/sbin/setup-haproxy-universal.sh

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
cat << 'EOF' > /usr/local/sbin/ssh-conn-list
#!/bin/bash
# Output per baris: PID USER IP  (IP asli klien, juga untuk koneksi lewat WebSocket)
MAPDIR="${SANGGAR_WS_MAP:-/run/sanggar-ws}"
declare -A PU
while read -r pid user; do PU[$pid]="$user"; done < <(ps -eo pid=,user=,comm= | awk '($3=="dropbear"||$3=="sshd") && $2!="root"{print $1, $2}')
[ "${#PU[@]}" -eq 0 ] && exit 0
while read -r _ _ _ peer proc; do
    [[ "$proc" =~ pid=([0-9]+) ]] || continue
    pid="${BASH_REMATCH[1]}"
    U="${PU[$pid]}"
    [ -z "$U" ] && continue
    port="${peer##*:}"; ip="${peer%:*}"
    ip="${ip#[}"; ip="${ip%]}"; ip="${ip#::ffff:}"
    if [ "$ip" = "127.0.0.1" ] && [ -s "$MAPDIR/$port" ]; then
        ip=$(head -c 64 "$MAPDIR/$port" | tr -d '[:space:]')
    fi
    echo "$pid $U $ip"
done < <(ss -Htnp state established 2>/dev/null | grep -E '"(dropbear|sshd)"')
EOF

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
while read -r _pid U IPS; do
    [ -z "$U" ] || [ -z "$IPS" ] && continue
    case " ${USER_IPS[$U]} " in *" $IPS "*) ;; *) USER_IPS[$U]="${USER_IPS[$U]} $IPS" ;; esac
done < <(/usr/local/sbin/ssh-conn-list)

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
SSH OVPN Account     
◇-------------------------------------◇
Username         :  ${U}
Password         :  ${P}
Limit IP         :  ${LIM} IP (Auto Lock 2 Menit)
Limit Quota      :  0
◇-------------------------------------◇
IP               : ${IPVPS}
Host             :  ${DOM}
Port OpenSSH     : 22
Port Dropbear    : 109, 143
Port SSH WS      : 80
Port SSH SSL WS  : 443
Port SlowDNS     : 53, 5300 (Opsional)
◇-------------------------------------◇
SSH WEBSOCKET    : ${DOM}:80@${U}:${P}
SSH SSL          : ${DOM}:443@${U}:${P}
◇-------------------------------------◇
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
◇-------------------------------------◇
Aktif Selama         : ${D} Hari
Dibuat Pada          : ${CRT_TXT}
Berakhir Pada        : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "SSH" "AUTO" "" "$U" "${LIM} IP" "" "${D} HARI" "$EXP_TXT"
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
TRIAL SSH OVPN Account
◇-------------------------------------◇
Username         :  ${U}
Password         :  ${P}
Limit IP         :  1 IP (Auto Lock 2 Menit)
Limit Quota      :  0
◇-------------------------------------◇
IP               : ${IPVPS}
Host             :  ${DOM}
Port OpenSSH     : 22
Port Dropbear    : 109, 143
Port SSH WS      : 80
Port SSH SSL WS  : 443
Port SlowDNS     : 53, 5300 (Opsional)
◇-------------------------------------◇
SSH WEBSOCKET    : ${DOM}:80@${U}:${P}
SSH SSL          : ${DOM}:443@${U}:${P}
◇-------------------------------------◇
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
◇-------------------------------------◇
Aktif Selama         : ${MIN} Menit
Dibuat Pada          : ${CRT_TXT}
Berakhir Pada        : ${EXP_TXT}
◇-------------------------------------◇
TXT
)

clear
printf "\n%s\n\n" "$DETAIL"
/usr/local/sbin/send-nota-tg "$DETAIL" "SSH" "AUTO" "" "$U" "1 IP" "GRATIS" "${MIN} MENIT" "$EXP_TXT"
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
while read -r PID USER_NAME IP_SRC; do
    [ -z "$USER_NAME" ] && continue
    LIM_TXT=$(get_limit_ip "$USER_NAME")
    LOCK_TXT=$(get_lock_status "$USER_NAME")
    printf " ${G}●${N} %-11s %-8s %-15s ${Y}%-8s${N} %b\n" "$USER_NAME" "$PID" "${IP_SRC:-active}" "$LIM_TXT" "$LOCK_TXT"
    COUNT=$((COUNT + 1))
done < <(/usr/local/sbin/ssh-conn-list)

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
    F=$(ls "$DB_DIR"/vmess-"${U}".db "$DB_DIR"/vless-"${U}".db "$DB_DIR"/trojan-"${U}.db 2>/dev/null | head -n1)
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
    F=$(ls "$DB_DIR"/vmess-"${U}".db "$DB_DIR"/vless-"${U}".db "$DB_DIR"/trojan-"${U}.db 2>/dev/null | head -n1)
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
# 9. SLOWDNS, DOMAIN & SSL MANAGEMENT
# ==========================================================
cat << 'EOF' > /usr/local/sbin/setup-slowdns
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
SDNS_DIR="/etc/sanggar/slowdns"
BIN_PATH="/usr/local/bin/dnstt-server"
SVC_PATH="/etc/systemd/system/sanggar-slowdns.service"
mkdir -p "$SDNS_DIR"

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache
DEF_DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

echo -e "\n ${B}${C}SETUP / UBAH NS DOMAIN SLOWDNS${N}"
echo -e " ${D}------------------------------------------${N}"
echo -e " IP VPS     : ${Y}${IPVPS}${N}"
echo -e " Domain VPS : ${Y}${DEF_DOM:--}${N}"
if [ -f "${SDNS_DIR}/slowdns.conf" ]; then
    source "${SDNS_DIR}/slowdns.conf"
    echo -e " NS Aktif   : ${G}${NS_DOM:--}${N}"
fi
echo -e " ${D}------------------------------------------${N}"

read -p " NS Domain (contoh: ns.sanggarr.my.id): " NS_DOM
[ -z "$NS_DOM" ] && echo -e " ${R}[!] NS Domain wajib diisi.${N}" && exit 1

read -p " Target lokal SSH/Dropbear [127.0.0.1:143]: " TARGET_ADDR
TARGET_ADDR=${TARGET_ADDR:-127.0.0.1:143}

if [ ! -x "$BIN_PATH" ]; then
    echo -e " ${C}Mengunduh dnstt-server...${N}"
    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64|amd64) URL="https://dnstt.bamsoftware.com/dnstt-server-linux-amd64" ;;
        aarch64|arm64) URL="https://dnstt.bamsoftware.com/dnstt-server-linux-arm64" ;;
        *) echo -e " ${R}[!] Arsitektur ${ARCH} belum didukung otomatis.${N}"; exit 1 ;;
    esac
    curl -fsSL --max-time 30 "$URL" -o "$BIN_PATH" && chmod +x "$BIN_PATH"
    if [ ! -x "$BIN_PATH" ]; then
        echo -e " ${R}[!] Gagal mengunduh dnstt-server.${N}"
        exit 1
    fi
fi

if [ ! -f "${SDNS_DIR}/server.key" ] || [ ! -f "${SDNS_DIR}/server.pub" ]; then
    "$BIN_PATH" -gen-key -privkey-file "${SDNS_DIR}/server.key" -pubkey-file "${SDNS_DIR}/server.pub" >/dev/null 2>&1
    chmod 600 "${SDNS_DIR}/server.key"
    chmod 644 "${SDNS_DIR}/server.pub"
fi

PUB_KEY=$(tr -d '[:space:]' < "${SDNS_DIR}/server.pub")
printf 'NS_DOM="%s"\nTARGET_ADDR="%s"\n' "$NS_DOM" "$TARGET_ADDR" > "${SDNS_DIR}/slowdns.conf"

cat << SVC > "$SVC_PATH"
[Unit]
Description=Sanggar SlowDNS (DNSTT)
After=network.target dropbear.service
Wants=network.target

[Service]
Type=simple
ExecStartPre=/bin/sh -c 'iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || iptables -t nat -A PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300'
ExecStart=${BIN_PATH} -udp :5300 -privkey-file ${SDNS_DIR}/server.key ${NS_DOM} ${TARGET_ADDR}
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
SVC

ufw allow 5300/udp >/dev/null 2>&1 || true
systemctl daemon-reload
systemctl enable sanggar-slowdns >/dev/null 2>&1
systemctl restart sanggar-slowdns

echo -e " ${G}[OK] SlowDNS aktif di UDP :5300 (redirect dari :53).${N}"
echo -e " ${D}------------------------------------------${N}"
echo -e " NS Domain : ${C}${NS_DOM}${N}"
echo -e " Target    : ${Y}${TARGET_ADDR}${N}"
echo -e " PubKey    : ${G}${PUB_KEY}${N}"
echo -e " ${D}------------------------------------------${N}"
EOF

cat << 'EOF' > /usr/local/sbin/cek-slowdns
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
SDNS_DIR="/etc/sanggar/slowdns"

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$IPVPS" ] && IPVPS=$(curl -4sS --max-time 4 ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')

NS_DOM="-"
TARGET_ADDR="127.0.0.1:143"
[ -f "${SDNS_DIR}/slowdns.conf" ] && source "${SDNS_DIR}/slowdns.conf"

PUB_KEY="-"
[ -f "${SDNS_DIR}/server.pub" ] && PUB_KEY=$(tr -d '[:space:]' < "${SDNS_DIR}/server.pub")

if systemctl is-active --quiet sanggar-slowdns 2>/dev/null; then
    ST_SDNS="${G}ACTIVE (UDP 53 -> 5300)${N}"
else
    ST_SDNS="${R}OFF / BELUM DISETUP${N}"
fi

echo -e "\n ${B}${C}INFO SLOWDNS & DOMAIN VPS${N}"
echo -e " ${D}------------------------------------------${N}"
echo -e " Status SlowDNS : ${ST_SDNS}"
echo -e " IP VPS         : ${Y}${IPVPS}${N}"
echo -e " Domain VPS     : ${C}${DOM:--}${N}"
echo -e " NS Domain      : ${C}${NS_DOM}${N}"
echo -e " Target Lokal   : ${Y}${TARGET_ADDR}${N}"
echo -e " Public Key     : ${G}${PUB_KEY}${N}"
echo -e " ${D}------------------------------------------${N}"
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
echo -e "\n ${B}${C}CEK & FIX XRAY / NGINX / WS / SLOWDNS${N}"
echo -e " ${D}------------------------------------------${N}"
mkdir -p /var/log/xray && touch /var/log/xray/access.log /var/log/xray/error.log
chown -R nobody:nogroup /var/log/xray && chmod 775 /var/log/xray && chmod 666 /var/log/xray/*.log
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
if [ -f /etc/systemd/system/sanggar-slowdns.service ]; then
    systemctl is-active --quiet sanggar-slowdns && echo -e " SlowDNS : ${G}ON (active)${N}" || echo -e " SlowDNS : ${Y}OFF${N}"
fi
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

cat << 'EOF' > /usr/local/sbin/backup-gdrive
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'
CONF_GD="/etc/sanggar/gdrive.conf"
DEFAULT_GD_URL="https://script.google.com/macros/s/AKfycbxqQ-MNQPmfn_DCwGmBFRC8WHrG-i6W-_qioSzhNYKcmvBBVNkdBSrPOJ9OM5ssXcQCig/exec"

[ -f "$CONF_GD" ] && source "$CONF_GD"
GDRIVE_URL="${GDRIVE_URL:-$DEFAULT_GD_URL}"

HOST_TAG=$(curl -4sS --max-time 5 ifconfig.me 2>/dev/null | tr -d '[:space:]')
[ -z "$HOST_TAG" ] && HOST_TAG=$(hostname -I 2>/dev/null | awk '{print $1}' | tr -d '[:space:]')
[ -z "$HOST_TAG" ] && HOST_TAG="unknown-ip"

FNAME="${HOST_TAG}.zip"
TMP_DIR="/tmp/sg-pack-$$"
OUT_FILE="/root/backup-sanggar/${FNAME}"

mkdir -p "$TMP_DIR/etc" "$TMP_DIR/passwd" /root/backup-sanggar
[ -d /etc/sanggar ] && cp -a /etc/sanggar "$TMP_DIR/etc/"
[ -d /etc/xray ] && cp -a /etc/xray "$TMP_DIR/etc/"
[ -d /usr/local/etc/xray ] && mkdir -p "$TMP_DIR/usr/local/etc" && cp -a /usr/local/etc/xray "$TMP_DIR/usr/local/etc/"
[ -d /etc/nginx/conf.d ] && mkdir -p "$TMP_DIR/etc/nginx" && cp -a /etc/nginx/conf.d "$TMP_DIR/etc/nginx/"
[ -f /etc/issue.net ] && cp -a /etc/issue.net "$TMP_DIR/etc/"
[ -f /root/domain ] && cp -a /root/domain "$TMP_DIR/"
[ -f /root/core.sh ] && cp -a /root/core.sh "$TMP_DIR/"

awk -F: '$3>=1000 && $1!="nobody"{print $1}' /etc/passwd > "$TMP_DIR/passwd/users.list"
grep -Ff "$TMP_DIR/passwd/users.list" /etc/passwd > "$TMP_DIR/passwd/passwd.bak" 2>/dev/null || true
grep -Ff "$TMP_DIR/passwd/users.list" /etc/shadow > "$TMP_DIR/passwd/shadow.bak" 2>/dev/null || true
grep -Ff "$TMP_DIR/passwd/users.list" /etc/group > "$TMP_DIR/passwd/group.bak" 2>/dev/null || true

rm -f "$OUT_FILE"
(cd "$TMP_DIR" && zip -rq "$OUT_FILE" .)
rm -rf "$TMP_DIR"

if [ ! -s "$OUT_FILE" ]; then
    echo -e " ${R}[!] Gagal membuat file ZIP lokal.${N}"
    exit 1
fi

echo -e " ${C}[*] Mengupload ${FNAME} ke Google Drive...${N}"
RESP=$(base64 -w 0 "$OUT_FILE" | curl -sL --max-time 90 -H "Content-Type: text/plain" -X POST --data-binary @- "${GDRIVE_URL}?name=${FNAME}" 2>&1)

LINK=""
if [[ "$RESP" == SUKSES\|* ]]; then
    LINK=$(echo "$RESP" | cut -d'|' -f2)
fi

if [ -z "$LINK" ]; then
    LINE=$(curl -sL --max-time 30 "${GDRIVE_URL}?action=list" | grep -F "|${FNAME}|" | head -n 1)
    [ -n "$LINE" ] && LINK=$(echo "$LINE" | cut -d'|' -f4)
fi

if [ -n "$LINK" ]; then
    echo -e " ${G}[OK] Berhasil backup ZIP ke Google Drive!${N}"
    echo -e "      File : ${Y}${FNAME}${N}"
    echo -e "      Link : ${C}${LINK}${N}"
    echo "$(date '+%Y-%m-%d %H:%M:%S') | OK | ${FNAME} | ${LINK}" >> /var/log/sanggar-backup.log
else
    echo -e " ${R}[!] Gagal upload ke Google Drive:${N} ${RESP:-tidak ada respon}"
    echo "$(date '+%Y-%m-%d %H:%M:%S') | FAIL | ${FNAME}" >> /var/log/sanggar-backup.log
    exit 1
fi
EOF

cat << 'EOF' > /usr/local/sbin/restore-gdrive
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CONF_GD="/etc/sanggar/gdrive.conf"
DEFAULT_GD_URL="https://script.google.com/macros/s/AKfycbxqQ-MNQPmfn_DCwGmBFRC8WHrG-i6W-_qioSzhNYKcmvBBVNkdBSrPOJ9OM5ssXcQCig/exec"
[ -f "$CONF_GD" ] && source "$CONF_GD"
GDRIVE_URL="${GDRIVE_URL:-$DEFAULT_GD_URL}"

download_gdrive_link() {
    local RAW_URL="$1"
    local DEST="$2"
    local FID=""
    if [[ "$RAW_URL" =~ id=([a-zA-Z0-9_-]+) ]]; then
        FID="${BASH_REMATCH[1]}"
    elif [[ "$RAW_URL" =~ /d/([a-zA-Z0-9_-]+) ]]; then
        FID="${BASH_REMATCH[1]}"
    fi
    if [ -n "$FID" ]; then
        curl -sL --max-time 60 "https://drive.usercontent.google.com/download?id=${FID}&export=download&confirm=t" -o "$DEST"
        if ! unzip -tq "$DEST" >/dev/null 2>&1 && ! tar -tzf "$DEST" >/dev/null 2>&1; then
            curl -sL --max-time 60 "https://drive.google.com/uc?export=download&confirm=t&id=${FID}" -o "$DEST"
        fi
    else
        curl -sL --max-time 60 "$RAW_URL" -o "$DEST"
    fi
}

do_extract_restore() {
    local ARCHIVE="$1"
    if [ ! -s "$ARCHIVE" ]; then
        echo -e "\n ${R}[!] File backup kosong atau gagal diunduh!${N}"
        return 1
    fi

    local EXT_DIR="/tmp/sanggar-restore-$$"
    mkdir -p "$EXT_DIR"

    if unzip -tq "$ARCHIVE" >/dev/null 2>&1; then
        unzip -oq "$ARCHIVE" -d "$EXT_DIR"
    elif tar -tzf "$ARCHIVE" >/dev/null 2>&1; then
        tar -xzf "$ARCHIVE" -C "$EXT_DIR"
    else
        echo -e "\n ${R}[!] File bukan arsip .zip / .tar.gz yang valid!${N}"
        rm -rf "$EXT_DIR"
        return 1
    fi

    DOM_TUJUAN=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
    [ -z "$DOM_TUJUAN" ] && DOM_TUJUAN=$(tr -d '[:space:]' < /root/domain 2>/dev/null)

    echo -e " ${C}[*] Memulihkan database akun & konfigurasi...${N}"
    mkdir -p /etc/sanggar/ssh /etc/sanggar/xray /etc/sanggar/lock
    [ -d "$EXT_DIR/etc/sanggar/ssh" ] && cp -af "$EXT_DIR/etc/sanggar/ssh/." /etc/sanggar/ssh/ 2>/dev/null || true
    [ -d "$EXT_DIR/etc/sanggar/xray" ] && cp -af "$EXT_DIR/etc/sanggar/xray/." /etc/sanggar/xray/ 2>/dev/null || true
    [ -d "$EXT_DIR/etc/sanggar/slowdns" ] && cp -af "$EXT_DIR/etc/sanggar/slowdns/." /etc/sanggar/slowdns/ 2>/dev/null || true
    [ -f "$EXT_DIR/etc/sanggar/tg-backup.conf" ] && cp -f "$EXT_DIR/etc/sanggar/tg-backup.conf" /etc/sanggar/tg-backup.conf && chmod 600 /etc/sanggar/tg-backup.conf
    [ -f "$EXT_DIR/etc/issue.net" ] && cp -f "$EXT_DIR/etc/issue.net" /etc/issue.net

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
    rm -rf "$EXT_DIR"

    systemctl restart xray nginx dropbear ws sanggar-iplimit 2>/dev/null
    echo -e "\n ${G}[OK] Restore selesai! Semua akun SSH & Xray dipulihkan.${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " Akun SSH  : ${G}${CNT_SSH} akun${N}"
    echo -e " Akun Xray : ${G}${CNT_XRAY} akun${N}"
    echo -e " Domain    : ${C}${DOM_TUJUAN:-tetap}${N}"
    echo -e " ${D}------------------------------------------${N}"
}

if [ -n "$1" ]; then
    DL_FILE="/tmp/sanggar-link-$$.zip"
    echo -e " ${C}[*] Mengunduh backup dari link...${N}"
    download_gdrive_link "$1" "$DL_FILE"
    do_extract_restore "$DL_FILE"
    rm -f "$DL_FILE"
    exit $?
fi

clear
echo -e "\n ${B}${C}RESTORE DATA SANGGAR VIP${N}"
echo -e " ${D}------------------------------------------${N}"
echo -e " ${C}[01]${N} Tempel Link Google Drive (Direct URL)"
echo -e " ${C}[02]${N} Pilih dari Folder Google Drive"
echo -e " ${C}[03]${N} Restore dari Backup Lokal (.zip / .tar.gz)"
echo -e " ${R}[00]${N} Kembali"
echo -e " ${D}------------------------------------------${N}"
echo -ne " ${C}Pilih ›${N} "; read -r r_opt

case $r_opt in
    1|01)
        echo ""
        read -p " Tempel Link Google Drive: " IN_LINK
        [ -z "$IN_LINK" ] && echo -e " ${R}[!] Link tidak boleh kosong.${N}" && exit 1
        DL_FILE="/tmp/sanggar-link-$$.zip"
        echo -e " ${C}[*] Mengunduh file dari link...${N}"
        download_gdrive_link "$IN_LINK" "$DL_FILE"
        do_extract_restore "$DL_FILE"
        rm -f "$DL_FILE"
        ;;
    2|02)
        echo -e "\n ${C}[*] Mengambil daftar file dari Google Drive...${N}"
        LIST_RAW=$(curl -sL --max-time 30 "${GDRIVE_URL}?action=list")
        if [ -z "$LIST_RAW" ] || [[ "$LIST_RAW" == ERROR* ]] || [[ "$LIST_RAW" == \<* ]]; then
            echo -e " ${R}[!] Gagal membaca daftar Drive atau folder masih kosong.${N}"
            exit 1
        fi
        mapfile -t ITEMS <<< "$LIST_RAW"
        echo -e " ${D}------------------------------------------${N}"
        idx=1
        for line in "${ITEMS[@]}"; do
            IFS='|' read -r fid fname fsize flink <<< "$line"
            printf " ${C}[%02d]${N} %s ${D}(%s)${N}\n" "$idx" "$fname" "$fsize"
            idx=$((idx + 1))
        done
        echo -e " ${D}------------------------------------------${N}"
        echo -ne " ${C}Pilih nomor file ›${N} "; read -r fnum
        if [[ "$fnum" =~ ^[0-9]+$ ]] && [ "$fnum" -ge 1 ] && [ "$fnum" -le "${#ITEMS[@]}" ]; then
            SEL="${ITEMS[$((fnum-1))]}"
            IFS='|' read -r SEL_ID SEL_NAME _ _ <<< "$SEL"
            echo -ne " Yakin restore ${Y}${SEL_NAME}${N}? (y/n): "; read -r YN
            if [[ "$YN" =~ ^[Yy]$ ]]; then
                DL_FILE="/tmp/${SEL_NAME}"
                echo -e " ${C}[*] Mengunduh ${SEL_NAME} dari Google Drive...${N}"
                curl -sL --max-time 60 "${GDRIVE_URL}?action=download&id=${SEL_ID}" | base64 -d > "$DL_FILE"
                do_extract_restore "$DL_FILE"
                rm -f "$DL_FILE"
            fi
        fi
        ;;
    3|03)
        mapfile -t LOCALS < <(ls -1t /root/backup-sanggar/*.zip /tmp/sanggar-backup-*.tar.gz /root/sanggar-backup-*.tar.gz 2>/dev/null)
        [ "${#LOCALS[@]}" -eq 0 ] && echo -e "\n ${Y}[!] Tidak ada file backup lokal.${N}" && exit 1
        idx=1
        for lf in "${LOCALS[@]}"; do
            printf " ${C}[%02d]${N} %s\n" "$idx" "$(basename "$lf")"
            idx=$((idx + 1))
        done
        echo -ne " ${C}Pilih nomor file ›${N} "; read -r lnum
        if [[ "$lnum" =~ ^[0-9]+$ ]] && [ "$lnum" -ge 1 ] && [ "$lnum" -le "${#LOCALS[@]}" ]; then
            do_extract_restore "${LOCALS[$((lnum-1))]}"
        fi
        ;;
esac
EOF

cat << 'EOF' > /usr/local/sbin/m-backup
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
CFG_TG="/etc/sanggar/tg-backup.conf"
CRON_GD="/etc/cron.d/sanggar-gdrive-backup"
CRON_TG="/etc/cron.d/sanggar-backup"
CONF_GD="/etc/sanggar/gdrive.conf"
DEFAULT_GD_URL="https://script.google.com/macros/s/AKfycbxqQ-MNQPmfn_DCwGmBFRC8WHrG-i6W-_qioSzhNYKcmvBBVNkdBSrPOJ9OM5ssXcQCig/exec"
pr(){ echo ""; read -n 1 -s -r -p "Tekan tombol apa saja untuk kembali..."; echo ""; }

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

menu_telegram() {
    while true; do
        [ -f "$CFG_TG" ] && source "$CFG_TG"
        B_TOKEN="${BACKUP_BOT_TOKEN:-$BOT_TOKEN}"
        B_CHAT="${BACKUP_CHAT_ID:-$CHAT_ID}"
        A_TOKEN="${AKUN_BOT_TOKEN:-${NOTIF_BOT_TOKEN:-}}"
        A_CHAT="${AKUN_CHAT_ID:-${NOTIF_CHAT_ID:-}}"

        ST_BK="${R}◯ Belum diset${N}"; [ -n "$B_TOKEN" ] && [ -n "$B_CHAT" ] && ST_BK="${G}⬤ ID:${B_CHAT}${N}"
        ST_AK="${R}◯ Belum diset${N}"; [ -n "$A_TOKEN" ] && [ -n "$A_CHAT" ] && ST_AK="${G}⬤ ID:${A_CHAT}${N}"
        ST_BOT="${R}◯ OFF${N}"; systemctl is-active --quiet sanggar-tg-bot 2>/dev/null && ST_BOT="${G}⬤ ON${N}"
        AUTO_ST="${G}AKTIF${N}"; [ "${AKUN_AUTO_NOTIF:-1}" = "0" ] && AUTO_ST="${Y}NONAKTIF${N}"

        clear
        echo -e "\n ${B}${C}PENGATURAN BOT TELEGRAM & DATA AKUN${N}"
        echo -e " ${D}------------------------------------------${N}"
        echo -e " Bot Backup    : ${ST_BK}"
        echo -e " Bot Data Akun : ${ST_AK}"
        echo -e " Bot Menu Akun : ${ST_BOT}"
        echo -e " Auto-Notif    : ${AUTO_ST}"
        echo -e " ${D}------------------------------------------${N}"
        echo -e " ${C}[01]${N} Backup Sekarang via Telegram (.tar.gz)"
        echo -e " ${C}[02]${N} Set ID & Key Bot Backup"
        echo -e " ${C}[03]${N} Set ID & Key Bot Data Akun"
        echo -e " ${C}[04]${N} Kirim Rekap Data Akun Sekarang"
        echo -e " ${C}[05]${N} Aktif / Matikan Auto-Notif Buat Akun"
        echo -e " ${C}[06]${N} Start / Restart Bot Menu Akun Tele"
        echo -e " ${R}[00]${N} Kembali"
        echo -e " ${D}------------------------------------------${N}"
        echo -ne " ${C}Telegram ›${N} "; read -r topt
        case $topt in
            1|01) clear; /usr/local/sbin/backup-tg; pr ;;
            2|02)
                clear
                read -p " ID Backup  [${B_CHAT}]: " IN_BC
                read -p " Key Backup [enter=tetap]: " IN_BT
                [ -n "$IN_BC" ] && BACKUP_CHAT_ID="$IN_BC"
                [ -n "$IN_BT" ] && BACKUP_BOT_TOKEN="$IN_BT"
                [ -n "$BACKUP_CHAT_ID" ] && [ -n "$BACKUP_BOT_TOKEN" ] && save_conf && echo -e "\n ${G}[OK] Tersimpan!${N}" || echo -e "\n ${R}[!] Gagal simpan.${N}"
                pr ;;
            3|03)
                clear
                read -p " ID Data Akun  [${A_CHAT}]: " IN_AC
                read -p " Key Data Akun [enter=tetap]: " IN_AT
                [ -n "$IN_AC" ] && AKUN_CHAT_ID="$IN_AC"
                [ -n "$IN_AT" ] && AKUN_BOT_TOKEN="$IN_AT"
                if [ -n "$AKUN_CHAT_ID" ] && [ -n "$AKUN_BOT_TOKEN" ]; then
                    save_conf
                    systemctl restart sanggar-tg-bot >/dev/null 2>&1 || true
                    echo -e "\n ${G}[OK] Tersimpan & Bot di-restart!${N}"
                else
                    echo -e "\n ${R}[!] Gagal simpan.${N}"
                fi
                pr ;;
            4|04) clear; /usr/local/sbin/send-akun-rekap; pr ;;
            5|05)
                clear
                if [ "${AKUN_AUTO_NOTIF:-1}" = "0" ]; then AKUN_AUTO_NOTIF="1"; else AKUN_AUTO_NOTIF="0"; fi
                save_conf
                echo -e "\n ${G}[OK] Status Auto-Notif diubah.${N}"
                pr ;;
            6|06)
                clear
                systemctl enable sanggar-tg-bot >/dev/null 2>&1 || true
                systemctl restart sanggar-tg-bot >/dev/null 2>&1 || true
                sleep 1
                systemctl is-active --quiet sanggar-tg-bot && echo -e "\n ${G}[OK] Bot Menu Akun aktif!${N}" || echo -e "\n ${R}[!] Bot gagal jalan.${N}"
                pr ;;
            0|00|x|X) return ;;
        esac
    done
}

while true; do
    clear
    [ -f "$CONF_GD" ] && source "$CONF_GD"
    GDRIVE_URL="${GDRIVE_URL:-$DEFAULT_GD_URL}"
    if [ -n "$GDRIVE_URL" ]; then ST_URL="${G}⬤ TERHUBUNG${N}"; else ST_URL="${R}◯ BELUM DIATUR${N}"; fi
    if [ -f "$CRON_GD" ]; then
        JAM_GD=$(awk '{printf "%02d:%02d", $2, $1}' "$CRON_GD" 2>/dev/null)
        ST_AUTO="${G}⬤ AKTIF (${JAM_GD} WIB)${N}"
    else
        ST_AUTO="${R}◯ NONAKTIF${N}"
    fi
    LAST_LOG=$(tail -n 1 /var/log/sanggar-backup.log 2>/dev/null)
    [ -z "$LAST_LOG" ] && LAST_LOG="-"

    echo -e "\n ${B}${C}BACKUP & RESTORE GOOGLE DRIVE${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " Status Drive : ${ST_URL}"
    echo -e " Auto-Backup  : ${ST_AUTO}"
    echo -e " Terakhir     : ${D}${LAST_LOG}${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Backup Sekarang ke Google Drive (.zip)"
    echo -e " ${C}[02]${N} Restore Data (Link / Drive / Lokal)"
    echo -e " ${C}[03]${N} Aktif / Matikan Auto-Backup (02:00 WIB)"
    echo -e " ${C}[04]${N} Atur Jam Auto-Backup Custom"
    echo -e " ${C}[05]${N} Cek Daftar File di Google Drive"
    echo -e " ${C}[06]${N} Ubah URL Web App Google Drive"
    echo -e " ${C}[07]${N} Pengaturan Bot Telegram & Data Akun"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}Backup ›${N} "; read -r opt

    case $opt in
        1|01) clear; /usr/local/sbin/backup-gdrive; pr ;;
        2|02) clear; /usr/local/sbin/restore-gdrive; pr ;;
        3|03)
            clear
            if [ -f "$CRON_GD" ]; then
                rm -f "$CRON_GD"; systemctl restart cron >/dev/null 2>&1
                echo -e "\n ${Y}[OK] Auto-Backup Google Drive dimatikan.${N}"
            else
                echo "0 2 * * * root /usr/local/sbin/backup-gdrive >/dev/null 2>&1" > "$CRON_GD"
                systemctl restart cron >/dev/null 2>&1
                echo -e "\n ${G}[OK] Auto-Backup Google Drive aktif tiap jam 02:00 WIB!${N}"
            fi
            pr ;;
        4|04)
            clear
            echo -e "\n ${B}${C}ATUR JAM AUTO-BACKUP GOOGLE DRIVE${N}"
            read -p " Jam (0-23, contoh 2 untuk jam 02:00): " H_GD
            read -p " Menit (0-59, default 0): " M_GD
            M_GD=${M_GD:-0}
            if [[ "$H_GD" =~ ^[0-9]+$ ]] && [ "$H_GD" -ge 0 ] && [ "$H_GD" -le 23 ] && [[ "$M_GD" =~ ^[0-9]+$ ]] && [ "$M_GD" -ge 0 ] && [ "$M_GD" -le 59 ]; then
                echo "${M_GD} ${H_GD} * * * root /usr/local/sbin/backup-gdrive >/dev/null 2>&1" > "$CRON_GD"
                systemctl restart cron >/dev/null 2>&1
                printf "\n ${G}[OK] Auto-Backup diset ke jam %02d:%02d WIB!${N}\n" "$H_GD" "$M_GD"
            else
                echo -e "\n ${R}[!] Format jam/menit tidak valid.${N}"
            fi
            pr ;;
        5|05)
            clear
            echo -e "\n ${B}${C}DAFTAR BACKUP DI GOOGLE DRIVE${N}"
            echo -e " ${D}------------------------------------------${N}"
            RAW_L=$(curl -sL --max-time 30 "${GDRIVE_URL}?action=list")
            if [ -z "$RAW_L" ] || [[ "$RAW_L" == ERROR* ]] || [[ "$RAW_L" == \<* ]]; then
                echo -e " ${D}Folder kosong atau gagal terhubung.${N}"
            else
                echo "$RAW_L" | awk -F'|' '{printf "  • %-24s (%s)\n", $2, $3}'
            fi
            echo -e " ${D}------------------------------------------${N}"
            pr ;;
        6|06)
            clear
            echo -e "\n ${B}${C}UBAH URL WEB APP GOOGLE DRIVE${N}"
            echo -e " ${D}URL Saat Ini: ${GDRIVE_URL}${N}"
            read -p " URL Baru (kosong=batal): " NEW_GD
            if [ -n "$NEW_GD" ]; then
                echo "GDRIVE_URL=\"${NEW_GD}\"" > "$CONF_GD"
                chmod 600 "$CONF_GD"
                echo -e "\n ${G}[OK] URL Web App Google Drive diperbarui!${N}"
            fi
            pr ;;
        7|07) menu_telegram ;;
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
    # Prioritaskan token & chat_id bot notip pembelian / data akun (AKUN_BOT_TOKEN & AKUN_CHAT_ID)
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

def run_cmd(args, stdin_text=None):
    try:
        p = subprocess.run(args, input=stdin_text, capture_output=True, text=True, timeout=60)
        out = clean_ansi(p.stdout or p.stderr)
        return out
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

                STATE.pop(cid, None)

                if data == "menu":
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": get_header(),
                        "reply_markup": main_kb()
                    })
                elif data == "create_ssh":
                    STATE[cid] = ("create_ssh", mid)
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": "BUAT AKUN SSH\n◇-------------------------------------◇\nKirim format:\nuser pass hari limit_ip\n\nContoh:\nbudi 123 30 2",
                        "reply_markup": back_kb()
                    })
                elif data in ("create_vmess", "create_vless", "create_trojan"):
                    proto = data.split("_")[1]
                    STATE[cid] = (data, mid)
                    tg_api(token, "editMessageText", {
                        "chat_id": cid, "message_id": mid,
                        "text": f"BUAT AKUN {proto.upper()}\n◇-------------------------------------◇\nKirim format:\nuser hari\n\nContoh:\nbudi 30",
                        "reply_markup": back_kb()
                    })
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
                    STATE[cid] = (data, mid)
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
                    mode, _ = STATE.pop(cid)
                    parts = txt.split()
                    if mode == "create_ssh" and len(parts) >= 3:
                        u, p, d = parts[0], parts[1], parts[2]
                        lim = parts[3] if len(parts) >= 4 else "2"
                        out = run_cmd(["/usr/local/sbin/add-ssh", u, p, d, lim])
                        tg_api(token, "sendMessage", {"chat_id": cid, "text": (out or "Selesai.")[:4000], "reply_markup": back_kb()})
                    elif mode in ("create_vmess", "create_vless", "create_trojan") and len(parts) >= 2:
                        proto = mode.split("_")[1]
                        u, d = parts[0], parts[1]
                        out = run_cmd([f"/usr/local/sbin/add-{proto}", u, d])
                        tg_api(token, "sendMessage", {"chat_id": cid, "text": (out or "Selesai.")[:4000], "reply_markup": back_kb()})
                    elif mode.startswith("del_"):
                        proto = mode.split("_")[1]
                        out = delete_account(proto, parts[0])
                        tg_api(token, "sendMessage", {"chat_id": cid, "text": out, "reply_markup": back_kb()})
                    else:
                        tg_api(token, "sendMessage", {
                            "chat_id": cid,
                            "text": "[!] Format salah. Ketik /menu untuk mengulang.",
                            "reply_markup": back_kb()
                        })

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

for svc in dropbear ws nginx xray sanggar-iplimit sanggar-slowdns fail2ban cron; do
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
    "5300|SlowDNS UDP"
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

CNT_SSH=$(count_proto "*.db" "/etc/sanggar/ssh")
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
    echo -e " ${C}[10]${N} Info SlowDNS & Port"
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
        10) clear; cek-slowdns; pr ;;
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

cat << 'EOF' > /usr/local/sbin/m-slowdns
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -n 1 -s -r -p "Tekan tombol apa saja untuk kembali..."; echo ""; }

while true; do
    clear
    ST_SDNS="${R}OFF${N}"
    systemctl is-active --quiet sanggar-slowdns 2>/dev/null && ST_SDNS="${G}ON${N}"
    DOM_CUR=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
    NS_CUR="-"
    [ -f /etc/sanggar/slowdns/slowdns.conf ] && source /etc/sanggar/slowdns/slowdns.conf && NS_CUR="${NS_DOM:--}"

    echo -e "\n ${B}${C}SLOWDNS & DOMAIN MANAGER${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " Status SlowDNS : ${ST_SDNS}"
    echo -e " Domain VPS     : ${Y}${DOM_CUR:--}${N}"
    echo -e " NS Domain      : ${C}${NS_CUR}${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Setup / Ubah NS SlowDNS"
    echo -e " ${C}[02]${N} Info & PubKey SlowDNS"
    echo -e " ${C}[03]${N} Perbaiki / Ganti Domain VPS"
    echo -e " ${C}[04]${N} Restart SlowDNS"
    echo -e " ${C}[05]${N} Stop / Matikan SlowDNS"
    echo -e " ${C}[06]${N} Reset / Buat Ulang Key SlowDNS"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}SlowDNS ›${N} "; read o
    case $o in
        1|01) clear; setup-slowdns; pr ;;
        2|02) clear; cek-slowdns; pr ;;
        3|03) clear; fix-domain; pr ;;
        4|04)
            clear
            systemctl restart sanggar-slowdns 2>/dev/null
            echo -e "\n ${G}[OK] Service SlowDNS di-restart.${N}"
            pr
            ;;
        5|05)
            clear
            systemctl stop sanggar-slowdns 2>/dev/null
            systemctl disable sanggar-slowdns 2>/dev/null
            echo -e "\n ${Y}[OK] Service SlowDNS dimatikan.${N}"
            pr
            ;;
        6|06)
            clear
            rm -f /etc/sanggar/slowdns/server.key /etc/sanggar/slowdns/server.pub
            setup-slowdns
            pr
            ;;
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
    echo -e "${C_CYAN}╭────────────────────────────────────────╮${NC}"
    echo -e "${C_CYAN}│   SANGGAR SCAN DOMAIN, BUG & SUBDO     │${NC}"
    echo -e "${C_CYAN}╰────────────────────────────────────────╯${NC}"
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
    echo -e "${C_CYAN}╭────────────────────────────────────────╮${NC}"
    echo -e "${C_CYAN}│       INFO ADMIN SANGGAR PREMIUM       │${NC}"
    echo -e "${C_CYAN}╰────────────────────────────────────────╯${NC}"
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

while true; do
    clear
    echo -e "${C_CYAN}╭────────────────────────────────────────╮${NC}"
    echo -e "${C_CYAN}│          [14] SANGGAR SCANNER          │${NC}"
    echo -e "${C_CYAN}╰────────────────────────────────────────╯${NC}"
    echo -e "  ${C_GREEN}[01]${C_WHITE} Scan Domain (200 OK & Subdomain)${NC}"
    echo -e "  ${C_GREEN}[02]${C_WHITE} Info Admin & Website Sanggar${NC}"
    echo -e "  ${C_RED}[00]${C_WHITE} Kembali ke Menu Utama${NC}"
    echo -e "${C_GRAY} ────────────────────────────────────────${NC}"
    echo -ne "${C_WHITE} Pilih menu [00-02]: ${NC}"
    read -r OPT

    case "$OPT" in
        1|01) scan_domain ;;
        2|02) info_admin ;;
        0|00|x|X) exit 0 ;;
        *) echo -e "${C_RED} Pilihan salah!${NC}"; sleep 1 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/m-ddos
#!/bin/bash
C='\033[36m'; G='\033[32m'; R='\033[31m'; Y='\033[33m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -p " Enter..."; }

while true; do
    clear
    ST_FW="${R}OFF${N}"
    iptables -C INPUT -j SANGGAR_DDOS >/dev/null 2>&1 && ST_FW="${G}ACTIVE${N}"
    ST_F2B="${R}OFF${N}"
    systemctl is-active --quiet fail2ban 2>/dev/null && ST_F2B="${G}ACTIVE${N}"

    echo -e "\n ${B}${C}ANTI-DDOS & KEAMANAN IP${N}"
    echo -e " ${D}-------------------------------------${N}"
    echo -e " Firewall DDoS : ${ST_FW}"
    echo -e " Fail2Ban SSH  : ${ST_F2B}"
    echo -e " ${D}-------------------------------------${N}"
    echo -e " ${C}[01]${N} Aktifkan Anti-DDoS & Fail2Ban"
    echo -e " ${C}[02]${N} Matikan Firewall Anti-DDoS"
    echo -e " ${C}[03]${N} Cek Status & Top IP Koneksi"
    echo -e " ${C}[04]${N} Blokir Manual IP Penyerang"
    echo -e " ${C}[05]${N} Unban / Buka Blokir IP"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}-------------------------------------${N}"
    echo -ne " ${C}Anti-DDoS ›${N} "; read -r opt
    case $opt in
        1|01)
            clear
            /usr/local/sbin/sanggar-ddos on
            systemctl enable fail2ban >/dev/null 2>&1 && systemctl restart fail2ban >/dev/null 2>&1
            echo -e "\n ${G}[OK] Proteksi Anti-DDoS & Fail2Ban DIAKTIFKAN!${N}"
            pr
            ;;
        2|02)
            clear
            /usr/local/sbin/sanggar-ddos off
            echo -e "\n ${Y}[OK] Firewall Anti-DDoS DINONAKTIFKAN.${N}"
            pr
            ;;
        3|03)
            clear
            echo -e "\n ${B}${C}STATUS FAIL2BAN & PAKET DIBLOKIR${N}"
            echo -e " ${D}-------------------------------------${N}"
            fail2ban-client status sshd 2>/dev/null || echo " Fail2Ban belum aktif"
            echo -e "\n ${Y}Paket Diblokir (DROP/REJECT):${N}"
            iptables -L SANGGAR_DDOS -v -n 2>/dev/null | grep -E "DROP|REJECT" || echo " Tidak ada aturan aktif"
            echo -e "\n ${G}Top 10 IP Koneksi Terbanyak:${N}"
            ss -ntu | awk 'NR>1 {print $5}' | sed 's/:[^:]*$//' | sort | uniq -c | sort -nr | head -n 10
            pr
            ;;
        4|04)
            clear
            read -p " Masukkan IP yang mau diblokir: " BAN_IP
            if [ -n "$BAN_IP" ]; then
                iptables -C INPUT -s "$BAN_IP" -j DROP 2>/dev/null || iptables -I INPUT 1 -s "$BAN_IP" -j DROP
                netfilter-persistent save >/dev/null 2>&1 || true
                echo -e "\n ${G}[OK] IP ${Y}${BAN_IP}${G} berhasil diblokir permanen!${N}"
            fi
            pr
            ;;
        5|05)
            clear
            echo -e "\n ${B}${C}DAFTAR IP TERBLOKIR${N}"
            fail2ban-client status sshd 2>/dev/null | grep "Banned IP" || true
            iptables -L INPUT -n | awk '$1=="DROP" {print " - " $4}'
            echo ""
            read -p " Masukkan IP yang mau di-unban: " UNBAN_IP
            if [ -n "$UNBAN_IP" ]; then
                fail2ban-client set sshd unbanip "$UNBAN_IP" >/dev/null 2>&1 || true
                iptables -D INPUT -s "$UNBAN_IP" -j DROP 2>/dev/null || true
                netfilter-persistent save >/dev/null 2>&1 || true
                echo -e "\n ${G}[OK] IP ${Y}${UNBAN_IP}${G} sudah dilepas dari blokir.${N}"
            fi
            pr
            ;;
        0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

cat << 'EOF' > /usr/local/sbin/menu
#!/bin/bash
C='\033[36m'; Y='\033[33m'; R='\033[31m'; W='\033[97m'; D='\033[90m'; N='\033[0m'; B='\033[1m'

while true; do
    /usr/local/sbin/sanggar-ui
    printf " ${C}[01]${N} ${W}%-16s${N} ${C}[09]${N} ${W}%s${N}\n" "SSH Websocket" "Restart Servis"
    printf " ${C}[02]${N} ${W}%-16s${N} ${C}[10]${N} ${W}%s${N}\n" "VMess & VLESS" "Info Port & SSL"
    printf " ${C}[03]${N} ${W}%-16s${N} ${C}[11]${N} ${W}%s${N}\n" "Trojan WS" "Cek Bandwidth"
    printf " ${C}[04]${N} ${W}%-16s${N} ${C}[12]${N} ${W}%s${N}\n" "SlowDNS & Domain" "Auto-Reboot & RAM"
    printf " ${C}[05]${N} ${W}%-16s${N} ${Y}[13]${N} ${W}%s${N}\n" "Ganti Banner" "Refresh IP VPS"
    printf " ${C}[06]${N} ${W}%-16s${N} ${C}[14]${N} ${W}%s${N}\n" "Hapus Expired" "Scan Sanggar"
    printf " ${C}[07]${N} ${W}%-16s${N} ${C}[15]${N} ${W}%s${N}\n" "Backup & Restore" "Anti-DDoS"
    printf " ${C}[08]${N} ${W}%-16s${N} ${R}[00]${N} ${W}%s${N}\n" "Fix Xray & Nginx" "Keluar"
    echo -e " ${D}────────────────────────────────────────────${N}"
    echo -ne "\n ${B}${C}Menu ›${N} "; read -r opt
    case $opt in
        1|01) clear; m-ssh ;;
        2|02) clear; m-v2ray ;;
        3|03) clear; m-trojan ;;
        4|04) clear; m-slowdns ;;
        5|05) clear; fix-banner; read -p " Enter..." ;;
        6|06) clear; xp; sleep 1 ;;
        7|07) clear; m-backup ;;
        8|08) clear; fix-xray; read -p " Enter..." ;;
        9|09)
            clear
            systemctl daemon-reload
            for s in ssh dropbear ws nginx xray sanggar-iplimit sanggar-slowdns; do
                systemctl restart "$s" 2>/dev/null || true
            done
            systemctl --no-pager --full status ssh dropbear ws nginx xray sanggar-iplimit
            read -p " Enter..."
            ;;
        10) clear; cek-port; read -p " Enter..." ;;
        11) clear; cek-bw; read -p " Enter..." ;;
        12) clear; m-reboot ;;
        13) rm -f /etc/sanggar-net.cache; sleep 1 ;;
        14) clear; m-scan ;;
        15) clear; m-ddos ;;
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

chmod +x /usr/local/sbin/{ssh-conn-list,sanggar-tg-bot,add-ssh,trial-ssh,del-ssh,renew-ssh,cek-ssh,member-ssh,lock-ssh,unlock-ssh,limit-ssh-ip,add-vmess,add-vless,add-trojan,trial-vmess,trial-vless,trial-trojan,del-v2ray,del-trojan,lock-xray,unlock-xray,renew-v2ray,renew-trojan,cek-v2ray,member-v2ray,member-trojan,setup-slowdns,cek-slowdns,fix-domain,fix-banner,fix-xray,backup-gdrive,restore-gdrive,backup-tg,restore-tg,m-backup,cek-port,cek-bw,clean-ram,m-reboot,send-nota-tg,send-akun-rekap,xray-helper,xp,sanggar-ui,sanggar-ddos,m-ddos,m-ssh,m-v2ray,m-trojan,m-slowdns,m-scan,menu}
ln -sf /usr/local/sbin/menu /usr/bin/menu
ln -sf /usr/local/sbin/restore-gdrive /usr/local/sbin/restore-link

systemctl daemon-reload
systemctl enable sanggar-iplimit sanggar-tg-bot && systemctl restart sanggar-iplimit sanggar-tg-bot

SSH_PORT_CUR=$(ss -tulpn 2>/dev/null | awk '/sshd/ {print $5}' | sed 's/.*://' | head -n1)
[ -n "$SSH_PORT_CUR" ] && ufw allow "${SSH_PORT_CUR}/tcp"
ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 109/tcp && ufw allow 143/tcp && ufw allow 5300/udp && ufw --force enable

echo "0 0 * * * root /usr/local/sbin/xp >/dev/null 2>&1" > /etc/cron.d/sanggar-xp
echo "0 2 * * * root /usr/local/sbin/backup-gdrive >/dev/null 2>&1" > /etc/cron.d/sanggar-gdrive-backup
systemctl restart cron

exec /usr/local/sbin/menu
