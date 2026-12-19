#!/bin/bash
# ==============================================================================
# SANGGAR VPS MANAGEMENT - CORE SAFETY PATCH
# Menggabungkan semua modul yang sudah di-DONE-kan:
# - m-scan (Scan List IP VPS paralel cepat + Copy ON + Anti-DDoS [05])
# Catatan: ini memasang menu/modul manajemen; bukan installer Xray/SSH/Nginx.
# - sanggar-ddos (ON/OFF Anti-DDoS + Whitelist Aman + Auto-Block Keluar)
# - detail-akun & m-v2ray ([11] Detail Akun Xray & SSH)
# - detail-ssh & m-ssh (2 kolom + [11] Detail Akun khusus SSH)
# - detail-trojan & m-trojan (2 kolom + [11] Detail Akun khusus Trojan)
# ==============================================================================

set -u

if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Jalankan sebagai root: bash core.sh"
    exit 1
fi
for bin in bash python3 awk sed grep iptables iptables-save ss timeout; do
    if ! command -v "$bin" >/dev/null 2>&1; then
        echo "[ERROR] Dependensi wajib belum tersedia: $bin"
        echo "[INFO] Tidak ada perubahan yang dilakukan."
        exit 1
    fi
done

TARGET="/root/core_2.sh"
[ -f "$TARGET" ] || TARGET="/root/core.sh"
TS=$(date +%F_%H%M%S)
mkdir -p /etc/sanggar/fix-bak /etc/sanggar/ddos-bak /usr/local/sbin

for f in m-scan sanggar-ddos detail-akun m-v2ray detail-ssh m-ssh detail-trojan m-trojan; do
    [ -f "/usr/local/sbin/${f}" ] && cp -f "/usr/local/sbin/${f}" "/etc/sanggar/fix-bak/${f}.${TS}.bak"
done
[ -f "$TARGET" ] && cp -f "$TARGET" "${TARGET}.final.${TS}.bak"

# ------------------------------------------------------------------------------
# 1. /usr/local/sbin/sanggar-ddos
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/sanggar-ddos
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
SEP="--------------------------------------------------"
ALLOW="/etc/sanggar/ddos-allow.txt"
BLOCKED="/etc/sanggar/ddos-blocked.txt"
mkdir -p /etc/sanggar /etc/sanggar/ddos-bak
touch "$ALLOW" "$BLOCKED"

valid_ipv4() {
    python3 - "$1" <<'PYIP' 2>/dev/null
import ipaddress, sys
try:
    ip = ipaddress.ip_address(sys.argv[1])
    raise SystemExit(0 if ip.version == 4 else 1)
except ValueError:
    raise SystemExit(1)
PYIP
}

protect_self() {
    local cur
    cur=$(echo "${SSH_CLIENT:-}" | awk '{print $1}')
    grep -qx "127.0.0.1" "$ALLOW" || echo "127.0.0.1" >> "$ALLOW"
    [ -n "$cur" ] && { grep -qx "$cur" "$ALLOW" || echo "$cur" >> "$ALLOW"; }
}

status_ddos() {
    if iptables -C INPUT -j SANGGAR_DDOS 2>/dev/null; then
        echo -e "${G}ON${N}"
    else
        echo -e "${R}OFF${N}"
    fi
}

ddos_on() {
    protect_self
    command -v iptables-save >/dev/null 2>&1 && iptables-save > "/etc/sanggar/ddos-bak/rules.$(date +%F_%H%M%S).v4" 2>/dev/null || true
    iptables -N SANGGAR_DDOS 2>/dev/null || iptables -F SANGGAR_DDOS
    iptables -F SANGGAR_DDOS
    iptables -A SANGGAR_DDOS -i lo -j RETURN
    iptables -A SANGGAR_DDOS -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    while IFS= read -r ip; do
        ip=$(printf '%s' "$ip" | tr -d '\r ')
        [ -z "$ip" ] && continue
        valid_ipv4 "$ip" || { echo "[WARN] Abaikan IP whitelist tidak valid: $ip"; continue; }
        iptables -C SANGGAR_DDOS -s "$ip" -j RETURN 2>/dev/null || iptables -A SANGGAR_DDOS -s "$ip" -j RETURN
    done < "$ALLOW"
    # Batasi SYN per sumber, bukan limit global seluruh pelanggan.
    if iptables -m hashlimit -h >/dev/null 2>&1; then
        iptables -A SANGGAR_DDOS -p tcp --syn -m hashlimit \
            --hashlimit-above 30/second --hashlimit-burst 60 \
            --hashlimit-mode srcip --hashlimit-name sanggar_syn -j DROP
    else
        echo "[WARN] iptables hashlimit tidak tersedia; aturan rate-limit dilewati."
    fi
    iptables -A SANGGAR_DDOS -j RETURN
    iptables -C INPUT -j SANGGAR_DDOS 2>/dev/null || iptables -I INPUT 1 -j SANGGAR_DDOS
    # Daftar blocked hanya diterapkan ke OUTPUT setelah validasi IPv4.
    while IFS= read -r bip; do
        bip=$(printf '%s' "$bip" | tr -d '\r ')
        [ -z "$bip" ] && continue
        valid_ipv4 "$bip" || { echo "[WARN] Abaikan IP block tidak valid: $bip"; continue; }
        iptables -C OUTPUT -d "$bip" -j DROP 2>/dev/null || iptables -A OUTPUT -d "$bip" -j DROP
    done < "$BLOCKED"
    echo -e "\n ${G}[OK] Anti-DDoS ON.${N}"; sleep 1
}

ddos_off() {
    while iptables -C INPUT -j SANGGAR_DDOS 2>/dev/null; do
        iptables -D INPUT -j SANGGAR_DDOS 2>/dev/null || break
    done
    iptables -F SANGGAR_DDOS 2>/dev/null || true
    iptables -X SANGGAR_DDOS 2>/dev/null || true
    # Hapus hanya OUTPUT DROP yang tercatat oleh modul ini; aturan lain tidak disentuh.
    while IFS= read -r bip; do
        bip=$(printf '%s' "$bip" | tr -d '\r ')
        [ -z "$bip" ] && continue
        valid_ipv4 "$bip" || continue
        while iptables -C OUTPUT -d "$bip" -j DROP 2>/dev/null; do
            iptables -D OUTPUT -d "$bip" -j DROP 2>/dev/null || break
        done
    done < "$BLOCKED"
    echo -e "\n ${Y}[OK] Anti-DDoS OFF. Aturan modul ini sudah dilepas; daftar IP tersimpan.${N}"; sleep 1
}

scan_and_block() {
    clear
    protect_self
    echo -e "\n ${B}${C}CEK KONEKSI KELUAR (KANDIDAT PERLU DITINJAU)${N}"
    echo -e " ${D}${SEP}${N}"
    local found=0
    if command -v ss >/dev/null 2>&1; then
        while read -r ip conn ports; do
            [ -z "$ip" ] && continue
            grep -qx "$ip" "$ALLOW" && continue
            if [ "$conn" -ge 15 ] || [ "$ports" -ge 10 ]; then
                found=1
                echo -e " ${Y}[PERIKSA]${N} $ip (conn=$conn, port=$ports) - kandidat, tidak diblokir otomatis"
                found=1
            else
                echo -e " ${G}[AMAN]${N}   $ip (conn=$conn, port=$ports)"
            fi
        done < <(ss -tn state syn-sent established 2>/dev/null \
            | awk 'NR>1 {print $5}' \
            | sed -E 's/\[(.*)\]:([0-9]+)$/\1 \2/; s/:([0-9]+)$/ \1/' \
            | awk '$1!="" {ip=$1; port=$2; c[ip]++; if (!(ip SUBSEP port in seen)) {seen[ip SUBSEP port]=1; p[ip]++}} END {
                for (ip in c) if (c[ip]>=5 || p[ip]>=5) print ip, c[ip], p[ip]
            }')
    fi
    [ "$found" -eq 0 ] && echo -e " ${G}Tidak ada aktivitas keluar mencurigakan.${N}"
    echo -e " ${D}${SEP}${N}"
    read -n 1 -s -r -p " Tekan tombol apa saja..."
}

show_blocked() {
    clear
    echo -e "\n ${B}${C}DAFTAR IP TERBLOKIR${N}"
    echo -e " ${D}${SEP}${N}"
    if [ -s "$BLOCKED" ]; then
        nl -ba "$BLOCKED"
    else
        echo " Kosong."
    fi
    echo -e " ${D}${SEP}${N}"
    read -n 1 -s -r -p " Tekan tombol apa saja..."
}

while true; do
    clear
    echo -e "\n ${B}${C}ANTI-DDOS SANGGAR${N}  Status: $(status_ddos)"
    echo -e " ${D}${SEP}${N}"
    echo -e "  ${G}[01]${N} Cek Koneksi Keluar"
    echo -e "  ${G}[02]${N} ON Anti-DDoS"
    echo -e "  ${R}[03]${N} OFF Anti-DDoS"
    echo -e "  ${C}[04]${N} Lihat IP Terblokir"
    echo -e "  ${D}[00]${N} Kembali"
    echo -e " ${D}${SEP}${N}"
    echo -ne " Pilih [00-04]: "; read -r opt
    case "$opt" in
        1|01) scan_and_block ;;
        2|02) ddos_on ;;
        3|03) ddos_off ;;
        4|04) show_blocked ;;
        0|00) exit 0 ;;
    esac
done
EOF
chmod +x /usr/local/sbin/sanggar-ddos

# ------------------------------------------------------------------------------
# 2. /usr/local/sbin/m-scan
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/m-scan
#!/bin/bash

C_CYAN='\033[1;36m'
C_GREEN='\033[1;32m'
C_YELLOW='\033[1;33m'
C_RED='\033[1;31m'
C_WHITE='\033[1;37m'
C_GRAY='\033[0;90m'
NC='\033[0m'

VPS_LIST="/etc/sanggar/vps-list.txt"
mkdir -p /etc/sanggar

if [ ! -f "$VPS_LIST" ]; then
cat << 'DEFVPS' > "$VPS_LIST"
### ID1 2027-12-30 206.189.44.73
### ID2 2027-12-30 172.232.241.51
### SG1 2027-12-30 172.232.228.236
### SG2 2027-12-30 152.42.163.131
### SG3 2027-12-30 167.71.218.47
### SG4 2027-12-30 168.144.137.21
### SG5 2027-12-30 191.222.33.121
### SG6 2027-12-30 167.99.72.189
### SG7 2027-12-30 172.232.241.65
### SG8 2027-12-28 172.232.224.89
### SG9 2027-12-30
### SG10 2026-12-30 159.223.67.179
DEFVPS
fi

probe_ip() {
    local idx="$1" node="$2" exp="$3" ip="$4" out_dir="$5"
    local out_file="${out_dir}/${idx}.row"

    if [ -z "$ip" ]; then
        printf "EMPTY|%s|%s|-\n" "$node" "${exp:--}" > "$out_file"
        return 0
    fi

    local t0 t1 ms ports="" p
    t0=$(date +%s%3N 2>/dev/null || echo 0)

    for p in 443 80 22; do
        if timeout 1 bash -c "exec 3<>/dev/tcp/${ip}/${p}" 2>/dev/null; then
            exec 3<&- 3>&- 2>/dev/null || true
            ports="${ports}${p},"
        fi
    done
    ports="${ports%,}"

    t1=$(date +%s%3N 2>/dev/null || echo 0)
    ms="-"
    if [ "$t0" -gt 0 ] && [ "$t1" -ge "$t0" ]; then
        ms="$((t1 - t0))ms"
    fi

    if [ -n "$ports" ]; then
        printf "ON|%s|%s|%s|%s|%s\n" "$node" "${exp:--}" "$ip" "$ports" "$ms" > "$out_file"
    else
        printf "OFF|%s|%s|%s|-|%s\n" "$node" "${exp:--}" "$ip" "$ms" > "$out_file"
    fi
}

scan_vps_list() {
    clear
    echo -e "${C_CYAN}SCAN LIST IP VPS (PARALEL CEPAT)${NC}"
    echo -e "${C_GRAY}----------------------------------------------------------------${NC}"
    printf "${C_WHITE}%-7s %-11s %-16s %-7s %-11s %s${NC}\n" "NODE" "EXP" "IP VPS" "STATUS" "PORT" "RTT"
    echo -e "${C_GRAY}----------------------------------------------------------------${NC}"

    local tmp_dir idx=0
    tmp_dir=$(mktemp -d)

    while IFS= read -r line || [ -n "$line" ]; do
        line=$(echo "$line" | sed 's/\r$//')
        case "$line" in "### "*) ;; *) continue ;; esac
        set -- $line
        shift
        local node="$1" exp="$2" ip="$3"
        [ -z "$node" ] && continue
        idx=$((idx + 1))
        probe_ip "$idx" "$node" "$exp" "$ip" "$tmp_dir" &
    done < "$VPS_LIST"

    wait

    local on_c=0 off_c=0 empty_c=0 i=1
    while [ "$i" -le "$idx" ]; do
        local row_file="${tmp_dir}/${i}.row"
        if [ -f "$row_file" ]; then
            IFS='|' read -r st node exp ip ports ms < "$row_file"
            case "$st" in
                ON)
                    printf "${C_WHITE}%-7s${NC} ${C_GRAY}%-11s${NC} ${C_CYAN}%-16s${NC} ${C_GREEN}%-7s${NC} ${C_WHITE}%-11s${NC} %s\n" \
                        "$node" "$exp" "$ip" "ON" "$ports" "$ms"
                    on_c=$((on_c + 1))
                    ;;
                OFF)
                    printf "${C_WHITE}%-7s${NC} ${C_GRAY}%-11s${NC} ${C_CYAN}%-16s${NC} ${C_RED}%-7s${NC} ${C_GRAY}%-11s${NC} %s\n" \
                        "$node" "$exp" "$ip" "OFF" "-" "$ms"
                    off_c=$((off_c + 1))
                    ;;
                *)
                    printf "${C_WHITE}%-7s${NC} ${C_GRAY}%-11s${NC} ${C_GRAY}%-16s${NC} ${C_YELLOW}%-7s${NC} ${C_GRAY}%-11s${NC} %s\n" \
                        "$node" "$exp" "-" "KOSONG" "-" "-"
                    empty_c=$((empty_c + 1))
                    ;;
            esac
        fi
        i=$((i + 1))
    done

    echo -e "${C_GRAY}----------------------------------------------------------------${NC}"
    echo -e " Ringkasan: ${C_GREEN}ON: ${on_c}${NC} | ${C_RED}OFF: ${off_c}${NC} | ${C_YELLOW}KOSONG: ${empty_c}${NC}"
    echo -e "${C_GRAY}----------------------------------------------------------------${NC}"

    if [ "$on_c" -gt 0 ]; then
        echo -e " ${C_GREEN}Copy yang ON ini ke list IP:${NC}"
        i=1
        while [ "$i" -le "$idx" ]; do
            local row_file="${tmp_dir}/${i}.row"
            if [ -f "$row_file" ]; then
                IFS='|' read -r st node exp ip ports ms < "$row_file"
                [ "$st" = "ON" ] && printf "### %s %s %s\n" "$node" "$exp" "$ip"
            fi
            i=$((i + 1))
        done
        echo -e "${C_GRAY}----------------------------------------------------------------${NC}"
    fi

    rm -rf "$tmp_dir"
    read -n 1 -s -r -p " Tekan tombol apa saja untuk kembali..."
}

edit_vps_list() {
    clear
    echo -e "${C_CYAN}PASTE / UPDATE LIST IP VPS${NC}"
    echo -e "${C_GRAY}----------------------------------------------------------------${NC}"
    echo -e " Format: ${C_WHITE}### ID1 2027-12-30 206.189.44.73${NC}"
    echo -e " Paste lalu tekan ${C_YELLOW}Enter + Ctrl+D${NC} (kosongkan untuk batal):"
    echo -e "${C_GRAY}----------------------------------------------------------------${NC}"
    local tmp
    tmp=$(mktemp)
    cat > "$tmp"
    if [ -s "$tmp" ]; then
        cp -f "$VPS_LIST" "${VPS_LIST}.bak.$(date +%F_%H%M%S)" 2>/dev/null || true
        mv "$tmp" "$VPS_LIST"
        echo -e "\n${C_GREEN} [OK] List IP VPS tersimpan.${NC}"
    else
        rm -f "$tmp"
        echo -e "\n${C_YELLOW} [!] Dibatalkan.${NC}"
    fi
    sleep 1
}

while true; do
    clear
    echo -e "${C_CYAN}[14] SANGGAR SCANNER${NC}"
    echo -e "${C_GRAY}----------------------------------------${NC}"
    echo "  [03] Scan List IP VPS (ON/OFF)"
    echo "  [04] Paste / Edit List IP VPS"
    echo "  [05] Anti-DDoS (ON/OFF & Auto-Block)"
    echo "  [00] Keluar"
    echo -e "${C_GRAY}----------------------------------------${NC}"
    echo -ne " Pilih [00/03/04/05]: "; read -r opt
    case "$opt" in
        3|03) scan_vps_list ;;
        4|04) edit_vps_list ;;
        5|05) sanggar-ddos ;;
        0|00|x|X) exit 0 ;;
    esac
done
EOF
chmod +x /usr/local/sbin/m-scan

# ------------------------------------------------------------------------------
# 3. /usr/local/sbin/detail-akun (Xray & SSH untuk m-v2ray [11])
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/detail-akun
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; D='\033[90m'; W='\033[97m'; N='\033[0m'; B='\033[1m'
LINE="◇-------------------------------------◇"

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(tr -d '[:space:]' < /root/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(hostname -f 2>/dev/null)
[ -z "$IPVPS" ] && IPVPS=$(hostname -I 2>/dev/null | awk '{print $1}')

echo -e "\n ${B}${C}DETAIL AKUN (XRAY & SSH)${N}"
echo -e " ${D}-------------------------------------${N}"
echo -e " ${B}${W}USER TERDAFTAR:${N}"

LIST_FOUND=0
for f in /etc/sanggar/xray/*.db; do
    [ -e "$f" ] || continue
    LIST_FOUND=1
    IFS='|' read -r PR USR _ EXP < "$f"
    printf "  ${C}[%-6s]${N} %-14s ${D}Exp: %s${N}\n" "${PR^^}" "$USR" "${EXP:--}"
done
for f in /etc/sanggar/ssh/*.db; do
    [ -e "$f" ] || continue
    LIST_FOUND=1
    IFS='|' read -r SU _ SEXP SLIM < "$f"
    printf "  ${G}[SSH   ]${N} %-14s ${D}Exp: %s | %sIP${N}\n" "$SU" "${SEXP:--}" "${SLIM:-2}"
done
[ "$LIST_FOUND" -eq 0 ] && echo -e "  ${D}- (belum ada akun terdaftar)${N}"

echo -e " ${D}-------------------------------------${N}"
read -r -p " Masukkan Nama / Username: " U
[ -z "$U" ] && echo -e " ${R}[!] Nama kosong.${N}" && exit 1

FOUND=0
clear

for f in /etc/sanggar/xray/vmess-"${U}".db /etc/sanggar/xray/vless-"${U}".db /etc/sanggar/xray/trojan-"${U}".db; do
    [ -f "$f" ] || continue
    FOUND=1
    IFS='|' read -r PR USR CRED EXP < "$f"
    EXP_TXT=$(date -d "$EXP" +"%d %b, %Y" 2>/dev/null || echo "$EXP")
    LOCK_ST="ACTIVE"
    [ -f "/etc/sanggar/lock/xray-${PR}-${USR}.lock" ] && LOCK_ST="LOCKED"

    if [ "$PR" = "vmess" ]; then
        TLS_LINK="vmess://$(printf '{"v":"2","ps":"%s","add":"%s","port":"443","id":"%s","aid":"0","scy":"auto","net":"ws","type":"none","host":"%s","path":"/vmess","tls":"tls","sni":"%s"}' "$USR" "$DOM" "$CRED" "$DOM" "$DOM" | base64 -w 0)"
        NTLS_LINK="vmess://$(printf '{"v":"2","ps":"%s","add":"%s","port":"80","id":"%s","aid":"0","scy":"auto","net":"ws","type":"none","host":"%s","path":"/vmess","tls":"none"}' "$USR" "$DOM" "$CRED" | base64 -w 0)"
        cat << TXT
${LINE}
      XRAY/VMESS
${LINE}
Remarks   : ${USR}
Domain    : ${DOM}
IP VPS    : ${IPVPS:-unknown}
Port TLS  : 443
Port NTLS : 80
id        : ${CRED}
alterId   : 0
Security  : auto
network   : ws
Path      : /vmess
Status    : ${LOCK_ST}
${LINE}
 VMESS WS TLS
${LINE}
${TLS_LINK}
${LINE}
VMESS WS NO TLS
${LINE}
${NTLS_LINK}
${LINE}
Berakhir Pada  : ${EXP_TXT}
${LINE}

TXT
    elif [ "$PR" = "vless" ]; then
        TLS_LINK="vless://${CRED}@${DOM}:443?path=%2Fvless&security=tls&encryption=none&host=${DOM}&type=ws&sni=${DOM}#${USR}"
        NTLS_LINK="vless://${CRED}@${DOM}:80?path=%2Fvless&security=none&encryption=none&host=${DOM}&type=ws#${USR}"
        cat << TXT
${LINE}
      XRAY/VLESS
${LINE}
Remarks   : ${USR}
Domain    : ${DOM}
IP VPS    : ${IPVPS:-unknown}
Port TLS  : 443
Port NTLS : 80
id        : ${CRED}
Security  : none
network   : ws
Path      : /vless
Status    : ${LOCK_ST}
${LINE}
 VLESS WS TLS
${LINE}
${TLS_LINK}
${LINE}
VLESS WS NO TLS
${LINE}
${NTLS_LINK}
${LINE}
Berakhir Pada  : ${EXP_TXT}
${LINE}

TXT
    elif [ "$PR" = "trojan" ]; then
        TLS_LINK="trojan://${CRED}@${DOM}:443?path=%2Ftrojan&security=tls&host=${DOM}&type=ws&sni=${DOM}#${USR}"
        NTLS_LINK="trojan://${CRED}@${DOM}:80?path=%2Ftrojan&security=none&host=${DOM}&type=ws#${USR}"
        cat << TXT
${LINE}
      XRAY/TROJAN
${LINE}
Remarks   : ${USR}
Domain    : ${DOM}
IP VPS    : ${IPVPS:-unknown}
Port TLS  : 443
Port NTLS : 80
Password  : ${CRED}
network   : ws
Path      : /trojan
Status    : ${LOCK_ST}
${LINE}
 TROJAN WS TLS
${LINE}
${TLS_LINK}
${LINE}
TROJAN WS NO TLS
${LINE}
${NTLS_LINK}
${LINE}
Berakhir Pada  : ${EXP_TXT}
${LINE}

TXT
    fi
done

SSH_DB="/etc/sanggar/ssh/${U}.db"
if [ -f "$SSH_DB" ]; then
    FOUND=1
    IFS='|' read -r SU SP SEXP SLIM < "$SSH_DB"
    SLIM=${SLIM:-2}
    SEXP_TXT=$(date -d "$SEXP" +"%d %b, %Y" 2>/dev/null || echo "$SEXP")
    SLOCK="UNLOCKED"
    [ -f "/etc/sanggar/lock/${SU}.lock" ] && SLOCK="LOCKED"

    cat << TXT
${LINE}
SSH OVPN Account
${LINE}
Username         : ${SU}
Password         : ${SP}
Limit IP         : ${SLIM} IP (Auto Lock 2 Menit)
Limit Quota      : 0
Status           : ${SLOCK}
${LINE}
IP               : ${IPVPS:-unknown}
Host             : ${DOM}
Port OpenSSH     : 22
Port Dropbear    : 109, 143
Port SSH WS      : 80
Port SSH SSL WS  : 443
Port SlowDNS     : 53, 5300 (Opsional)
${LINE}
SSH WEBSOCKET    : ${DOM}:80@${SU}:${SP}
SSH SSL          : ${DOM}:443@${SU}:${SP}
${LINE}
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
${LINE}
Berakhir Pada    : ${SEXP_TXT}
${LINE}

TXT
fi

if [ "$FOUND" -eq 0 ]; then
    echo -e " ${R}[!] Akun '${U}' tidak ditemukan di Xray maupun SSH.${N}"
    echo -e " ${D}-------------------------------------${N}"
fi
EOF
chmod +x /usr/local/sbin/detail-akun

# ------------------------------------------------------------------------------
# 4. /usr/local/sbin/m-v2ray
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/m-v2ray
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -r -p " Enter..."; }
run_if_available(){
    local cmd="$1"; shift
    if command -v "$cmd" >/dev/null 2>&1; then "$cmd" "$@"; else
        echo "[ERROR] Modul '$cmd' belum terpasang. Tidak ada perubahan akun.";
    fi
}
while true; do
    clear
    echo -e "\n ${B}${C}V2RAY (VMESS & VLESS)${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Create VMess   ${C}[06]${N} Delete Akun"
    echo -e " ${C}[02]${N} Trial VMess    ${C}[07]${N} Check Online"
    echo -e " ${C}[03]${N} Create VLESS   ${C}[08]${N} List Member"
    echo -e " ${C}[04]${N} Trial VLESS    ${C}[09]${N} Lock User"
    echo -e " ${C}[05]${N} Renew Akun     ${C}[10]${N} Unlock User"
    echo -e " ${C}[11]${N} Detail Akun"
    echo -e " ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}V2Ray ›${N} "; read -r o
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
        11) clear; detail-akun; pr ;;
        0|00) clear; exit 0 ;;
    esac
done
EOF
chmod +x /usr/local/sbin/m-v2ray

# ------------------------------------------------------------------------------
# 5. /usr/local/sbin/detail-ssh (Khusus SSH)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/detail-ssh
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; D='\033[90m'; W='\033[97m'; N='\033[0m'; B='\033[1m'
LINE="◇-------------------------------------◇"

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(tr -d '[:space:]' < /root/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(hostname -f 2>/dev/null)
[ -z "$IPVPS" ] && IPVPS=$(hostname -I 2>/dev/null | awk '{print $1}')

echo -e "\n ${B}${C}DETAIL AKUN SSH${N}"
echo -e " ${D}-------------------------------------${N}"
echo -e " ${B}${W}USER SSH TERDAFTAR:${N}"

LIST_FOUND=0
for f in /etc/sanggar/ssh/*.db; do
    [ -e "$f" ] || continue
    LIST_FOUND=1
    IFS='|' read -r SU _ SEXP SLIM < "$f"
    printf "  ${G}[SSH]${N} %-14s ${D}Exp: %s | %sIP${N}\n" "$SU" "${SEXP:--}" "${SLIM:-2}"
done
[ "$LIST_FOUND" -eq 0 ] && echo -e "  ${D}- (belum ada akun SSH terdaftar)${N}"

echo -e " ${D}-------------------------------------${N}"
read -r -p " Masukkan Username SSH: " U
[ -z "$U" ] && echo -e " ${R}[!] Username kosong.${N}" && exit 1

SSH_DB="/etc/sanggar/ssh/${U}.db"
if [ ! -f "$SSH_DB" ]; then
    echo -e " ${R}[!] Akun SSH '${U}' tidak ditemukan.${N}"
    echo -e " ${D}-------------------------------------${N}"
    exit 1
fi

IFS='|' read -r SU SP SEXP SLIM < "$SSH_DB"
SLIM=${SLIM:-2}
SEXP_TXT=$(date -d "$SEXP" +"%d %b, %Y" 2>/dev/null || echo "$SEXP")
SLOCK="UNLOCKED"
[ -f "/etc/sanggar/lock/${SU}.lock" ] && SLOCK="LOCKED"

clear
cat << TXT
${LINE}
SSH OVPN Account
${LINE}
Username         : ${SU}
Password         : ${SP}
Limit IP         : ${SLIM} IP (Auto Lock 2 Menit)
Limit Quota      : 0
Status           : ${SLOCK}
${LINE}
IP               : ${IPVPS:-unknown}
Host             : ${DOM}
Port OpenSSH     : 22
Port Dropbear    : 109, 143
Port SSH WS      : 80
Port SSH SSL WS  : 443
Port SlowDNS     : 53, 5300 (Opsional)
${LINE}
SSH WEBSOCKET    : ${DOM}:80@${SU}:${SP}
SSH SSL          : ${DOM}:443@${SU}:${SP}
${LINE}
Payload WSS      : GET wss://BUG.COM/ HTTP/1.1[crlf]Host: ${DOM}[crlf]Upgrade: websocket[crlf][crlf]
${LINE}
Berakhir Pada    : ${SEXP_TXT}
${LINE}
TXT
EOF
chmod +x /usr/local/sbin/detail-ssh

# ------------------------------------------------------------------------------
# 6. /usr/local/sbin/m-ssh (2 kolom rata kanan)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/m-ssh
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -n 1 -s -r -p "Tekan tombol apa saja untuk kembali..."; echo ""; }
while true; do
    clear
    echo -e "\n ${B}${C}SSH WEBSOCKET${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Create Akun    ${C}[07]${N} Clean Expired"
    echo -e " ${C}[02]${N} Trial Akun     ${C}[08]${N} Lock User"
    echo -e " ${C}[03]${N} Renew Akun     ${C}[09]${N} Unlock User"
    echo -e " ${C}[04]${N} Delete Akun    ${C}[10]${N} Info SlowDNS"
    echo -e " ${C}[05]${N} Check Online   ${C}[11]${N} Detail Akun"
    echo -e " ${C}[06]${N} List Member    ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}SSH ›${N} "; read -r o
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
        11) clear; detail-ssh; pr ;;
        0|00) clear; exit 0 ;;
    esac
done
EOF
chmod +x /usr/local/sbin/m-ssh

# ------------------------------------------------------------------------------
# 7. /usr/local/sbin/detail-trojan (Khusus Trojan)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/detail-trojan
#!/bin/bash
C='\033[36m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; D='\033[90m'; W='\033[97m'; N='\033[0m'; B='\033[1m'
LINE="◇-------------------------------------◇"

[ -f /etc/sanggar-net.cache ] && source /etc/sanggar-net.cache
DOM=$(tr -d '[:space:]' < /etc/xray/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(tr -d '[:space:]' < /root/domain 2>/dev/null)
[ -z "$DOM" ] && DOM=$(hostname -f 2>/dev/null)
[ -z "$IPVPS" ] && IPVPS=$(hostname -I 2>/dev/null | awk '{print $1}')

echo -e "\n ${B}${C}DETAIL AKUN TROJAN${N}"
echo -e " ${D}-------------------------------------${N}"
echo -e " ${B}${W}USER TROJAN TERDAFTAR:${N}"

LIST_FOUND=0
for f in /etc/sanggar/xray/trojan-*.db; do
    [ -e "$f" ] || continue
    LIST_FOUND=1
    IFS='|' read -r _ USR _ EXP < "$f"
    printf "  ${C}[TROJAN]${N} %-14s ${D}Exp: %s${N}\n" "$USR" "${EXP:--}"
done
[ "$LIST_FOUND" -eq 0 ] && echo -e "  ${D}- (belum ada akun Trojan terdaftar)${N}"

echo -e " ${D}-------------------------------------${N}"
read -r -p " Masukkan Nama / Remarks Trojan: " U
[ -z "$U" ] && echo -e " ${R}[!] Nama kosong.${N}" && exit 1

DB="/etc/sanggar/xray/trojan-${U}.db"
if [ ! -f "$DB" ]; then
    echo -e " ${R}[!] Akun Trojan '${U}' tidak ditemukan.${N}"
    echo -e " ${D}-------------------------------------${N}"
    exit 1
fi

IFS='|' read -r _ USR CRED EXP < "$DB"
EXP_TXT=$(date -d "$EXP" +"%d %b, %Y" 2>/dev/null || echo "$EXP")
LOCK_ST="ACTIVE"
[ -f "/etc/sanggar/lock/xray-trojan-${USR}.lock" ] && LOCK_ST="LOCKED"

TLS_LINK="trojan://${CRED}@${DOM}:443?path=%2Ftrojan&security=tls&host=${DOM}&type=ws&sni=${DOM}#${USR}"
NTLS_LINK="trojan://${CRED}@${DOM}:80?path=%2Ftrojan&security=none&host=${DOM}&type=ws#${USR}"

clear
cat << TXT
${LINE}
      XRAY/TROJAN
${LINE}
Remarks   : ${USR}
Domain    : ${DOM}
IP VPS    : ${IPVPS:-unknown}
Port TLS  : 443
Port NTLS : 80
Password  : ${CRED}
network   : ws
Path      : /trojan
Status    : ${LOCK_ST}
${LINE}
 TROJAN WS TLS
${LINE}
${TLS_LINK}
${LINE}
TROJAN WS NO TLS
${LINE}
${NTLS_LINK}
${LINE}
Berakhir Pada  : ${EXP_TXT}
${LINE}
TXT
EOF
chmod +x /usr/local/sbin/detail-trojan

# ------------------------------------------------------------------------------
# 8. /usr/local/sbin/m-trojan (2 kolom rata kanan)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/sbin/m-trojan
#!/bin/bash
C='\033[36m'; R='\033[31m'; D='\033[90m'; N='\033[0m'; B='\033[1m'
pr(){ echo ""; read -n 1 -s -r -p "Tekan tombol apa saja untuk kembali..."; echo ""; }
while true; do
    clear
    echo -e "\n ${B}${C}TROJAN WEBSOCKET${N}"
    echo -e " ${D}------------------------------------------${N}"
    echo -e " ${C}[01]${N} Create Akun    ${C}[07]${N} List Member"
    echo -e " ${C}[02]${N} Trial Akun     ${C}[08]${N} Lock User"
    echo -e " ${C}[03]${N} Renew Akun     ${C}[09]${N} Unlock User"
    echo -e " ${C}[04]${N} Delete Akun    ${C}[11]${N} Detail Akun"
    echo -e " ${C}[05]${N} Check Online   ${R}[00]${N} Kembali"
    echo -e " ${D}------------------------------------------${N}"
    echo -ne " ${C}Trojan ›${N} "; read -r o
    case $o in
        1|01) clear; add-trojan; pr ;;
        2|02) clear; trial-trojan; pr ;;
        3|03) clear; renew-trojan; pr ;;
        4|04) clear; del-trojan; pr ;;
        5|05) clear; cek-trojan; pr ;;
        7|07) clear; member-trojan; pr ;;
        8|08) clear; lock-xray trojan; pr ;;
        9|09) clear; unlock-xray trojan; pr ;;
        11) clear; detail-trojan; pr ;;
        0|00) clear; exit 0 ;;
    esac
done
EOF
chmod +x /usr/local/sbin/m-trojan

# ------------------------------------------------------------------------------
# 9. Validasi syntax semua modul & sinkron ke core_2.sh / core.sh
# ------------------------------------------------------------------------------
echo "=== Validasi Syntax ==="
SYNTAX_OK=1
for f in sanggar-ddos m-scan detail-akun m-v2ray detail-ssh m-ssh detail-trojan m-trojan; do
    if bash -n "/usr/local/sbin/${f}"; then
        echo "[OK] /usr/local/sbin/${f}"
    else
        echo "[ERR] /usr/local/sbin/${f}"
        SYNTAX_OK=0
    fi
done
if [ "$SYNTAX_OK" -ne 1 ]; then
    echo "[ERROR] Ada modul dengan syntax error. Sinkronisasi core dibatalkan."
    exit 1
fi

if [ -f "$TARGET" ]; then
    python3 - <<PY
from pathlib import Path
p = Path("$TARGET")
txt = p.read_text()
mods = ["sanggar-ddos", "m-scan", "detail-akun", "m-v2ray", "detail-ssh", "m-ssh", "detail-trojan", "m-trojan"]
updated = 0
for m in mods:
    mp = Path("/usr/local/sbin/" + m)
    if not mp.exists():
        continue
    start = f"cat << 'EOF' > /usr/local/sbin/{m}\n"
    end = "\nEOF\n"
    i = txt.find(start)
    if i != -1:
        j = txt.find(end, i + len(start))
        if j != -1:
            txt = txt[:i] + start + mp.read_text() + end[1:] + txt[j+len(end):]
            updated += 1
if updated > 0:
    p.write_text(txt)
    print(f"[OK] {updated} blok tersinkron ke {p}")
else:
    print(f"[INFO] Tidak ada blok lama yang cocok di {p}; semua modul sudah terpasang di /usr/local/sbin/")
PY
fi

echo "[DONE] Modul menu SANGGAR selesai dipasang dan lolos bash -n."
echo "[INFO] Script ini tidak memasang atau mengubah Xray, SSH, Nginx, SSL, akun, maupun port VPN."
echo "[INFO] Pastikan command pendukung akun (add-vmess, add-vless, add-ssh, add-trojan, dll.) tersedia."
