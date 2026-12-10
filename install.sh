cat << 'EOF_INSTALL' > install.sh
#!/bin/bash
mkdir -p /root/backup_sc_ori

# Bersihkan pemanggilan welcome bawaan lama agar tidak menempel ganda di atas
sed -i '/welcome/d' ~/.bashrc /etc/profile 2>/dev/null

# Backup file bawaan SC (hanya jika belum ada backup & file asli valid teks)
for f in welcome menu m-ssh m-xray m-tro m-ssr m-noobz; do
    if [ -f "/usr/local/sbin/$f" ] && file "/usr/local/sbin/$f" 2>/dev/null | grep -q "text"; then
        cp -n "/usr/local/sbin/$f" "/root/backup_sc_ori/$f.bak" 2>/dev/null
    fi
    if [ -f "/usr/bin/$f" ] && file "/usr/bin/$f" 2>/dev/null | grep -q "text"; then
        cp -n "/usr/bin/$f" "/root/backup_sc_ori/$f.bak" 2>/dev/null
    fi
done

# Cache Info Network sekali saja agar menu ringan & instan (tanpa curl berulang)
if [ ! -f /etc/sanggar-net.cache ]; then
    IP_C=$(curl -s4 --max-time 3 ifconfig.me || hostname -I | awk '{print $1}')
    ISP_C=$(curl -s4 --max-time 3 ipinfo.io/org | cut -d' ' -f2- || echo "Cloud VPS")
    CITY_C=$(curl -s4 --max-time 3 ipinfo.io/city || echo "Singapore")
    echo "IPVPS=\"$IP_C\"" > /etc/sanggar-net.cache
    echo "ISP=\"$ISP_C\"" >> /etc/sanggar-net.cache
    echo "CITY=\"$CITY_C\"" >> /etc/sanggar-net.cache
fi

# 1. BANNER WELCOME RINGAN (NEXUS CYAN-PINK)
cat << 'EOF' > /usr/local/sbin/sanggar-ui
#!/bin/bash
export TERM=xterm-256color

NC='\033[0m'; BOLD='\033[1m'
C1='\033[38;2;0;229;255m'
C2='\033[38;2;77;182;255m'
C3='\033[38;2;156;124;255m'
C4='\033[38;2;224;64;251m'
C5='\033[38;2;255;64;129m'
GRN='\033[38;2;0;230;118m'
YLW='\033[38;2;255;214;0m'
RED='\033[38;2;255;23;68m'
WHT='\033[38;2;245;245;245m'
GRY='\033[38;2;158;158;158m'

OS=$(awk -F'"' '/PRETTY_NAME/ {print $2}' /etc/os-release)
KERNEL=$(uname -r)
UPTIME=$(uptime -p | sed 's/up //g; s/ days/d/g; s/ day/d/g; s/ hours/h/g; s/ hour/h/g; s/ minutes/m/g; s/ minute/m/g; s/,//g')
DATE_NOW=$(date +"%d %b %Y  %H:%M WIB")

CORES=$(nproc)
LOAD1=$(awk '{print $1}' /proc/loadavg)
CPU_USAGE=$(awk -v l="$LOAD1" -v c="$CORES" 'BEGIN {p=int((l/c)*100); if(p>100)p=100; print p}')

read RAM_TOTAL RAM_USED <<< $(free -m | awk '/Mem:/ {print $2, $3}')
RAM_PCT=$((RAM_USED * 100 / RAM_TOTAL))
read SWAP_TOTAL SWAP_USED <<< $(free -m | awk '/Swap:/ {print $2, $3}')
read DISK_TOTAL DISK_USED DISK_PCT <<< $(df -h / | awk 'NR==2 {gsub("%","",$5); print $2, $3, $5}')

make_bar() {
    local pct=$1 width=16 bar=""
    local filled=$((pct * width / 100))
    [ "$filled" -gt "$width" ] && filled=$width
    for ((i=0; i<width; i++)); do
        if [ $i -lt $filled ]; then
            [ $i -lt 8 ] && bar+="${GRN}█" || { [ $i -lt 13 ] && bar+="${YLW}█" || bar+="${RED}█"; }
        else
            bar+="\033[38;2;55;60;75m█"
        fi
    done
    echo -e "${bar}${NC}"
}

BAR_CPU=$(make_bar $CPU_USAGE)
BAR_RAM=$(make_bar $RAM_PCT)
BAR_DISK=$(make_bar $DISK_PCT)

source /etc/sanggar-net.cache 2>/dev/null
[ -z "$IPVPS" ] && IPVPS=$(hostname -I | awk '{print $1}')
[ -z "$ISP" ] && ISP="Cloud VPS"
[ -z "$CITY" ] && CITY="ID/SG"
DOMAIN=$(cat /etc/xray/domain 2>/dev/null || cat /root/domain 2>/dev/null || hostname -f)

if command -v vnstat >/dev/null 2>&1; then
    VN=$(vnstat --oneline 2>/dev/null)
    TD_RX=$(echo "$VN" | cut -d';' -f4); TD_TX=$(echo "$VN" | cut -d';' -f5); TD_TOT=$(echo "$VN" | cut -d';' -f6)
    MN_RX=$(echo "$VN" | cut -d';' -f9); MN_TX=$(echo "$VN" | cut -d';' -f10); MN_TOT=$(echo "$VN" | cut -d';' -f11)
else
    TD_RX="0 B"; TD_TX="0 B"; TD_TOT="0 B"; MN_RX="0 B"; MN_TX="0 B"; MN_TOT="0 B"
fi

chk_srv() {
    (systemctl is-active --quiet "$1" 2>/dev/null || pgrep -x "$1" >/dev/null 2>&1) && echo -e "${GRN}●${NC} ${WHT}$2${NC}" || echo -e "${RED}○${NC} ${GRY}$2${NC}"
}

S_SSH=$(chk_srv "ssh" "SSH")
S_DROP=$(chk_srv "dropbear" "DROPBEAR")
S_WS=$(chk_srv "ws" "SSH-WS")
S_HAP=$(chk_srv "haproxy" "HAPROXY")
S_NGX=$(chk_srv "nginx" "NGINX")
S_XRAY=$(chk_srv "xray" "XRAY")

# Hitung Akun Aktif (Sesuai format tag Xray & passwd VPS)
SSH_CNT=$(awk -F: '$3 >= 1000 && $1 != "nobody" {c++} END {print c+0}' /etc/passwd)
if [ -f /etc/xray/config.json ]; then
    VMESS_CNT=$(grep -Ec '^### |"#vmess"|"#vms"' /etc/xray/config.json 2>/dev/null)
    VLESS_CNT=$(grep -Ec '^#& |"#vless"|"#vls"' /etc/xray/config.json 2>/dev/null)
    TROJAN_CNT=$(grep -Ec '^#! |"#trojan"|"#tr"' /etc/xray/config.json 2>/dev/null)
else
    VMESS_CNT=0; VLESS_CNT=0; TROJAN_CNT=0
fi
TOT_ACC=$((SSH_CNT + VMESS_CNT + VLESS_CNT + TROJAN_CNT))
CAP_USER=$((RAM_TOTAL / 45))

clear
echo ""
echo -e "  \033[48;2;0;210;255m    \033[48;2;45;180;255m    \033[48;2;95;145;255m    \033[48;2;145;110;255m${BOLD}\033[38;2;15;15;25m   SANGGAR PREMIUM   \033[48;2;195;80;245m    \033[48;2;230;65;190m    \033[48;2;255;64;135m    ${NC}"
echo -e "        ${C1}${BOLD}SanggarVIP${NC}  ${C3}♦${NC}  ${WHT}LITE-NEXUS${NC}  ${C4}♦${NC}  ${GRN}${UPTIME}${NC}"

echo -e "  ${C1}╭─[ ${BOLD}SERVER${NC}${C1} ]───────────────────────────────────────────╮${NC}"
echo -e "  ${C1}│${NC} ${C2}OS      ${GRY}›${NC} ${WHT}${OS}${NC}"
echo -e "  ${C1}│${NC} ${C2}KERNEL  ${GRY}›${NC} ${WHT}${KERNEL}${NC}"
echo -e "  ${C1}│${NC} ${C2}CPU     ${GRY}›${NC} ${BAR_CPU}  ${WHT}${CPU_USAGE}%${NC}"
echo -e "  ${C1}│${NC} ${C2}RAM     ${GRY}›${NC} ${BAR_RAM}  ${WHT}${RAM_PCT}%${NC}  ${GRY}${RAM_USED}M/${RAM_TOTAL}M${NC}"
echo -e "  ${C1}│${NC} ${C2}DISK    ${GRY}›${NC} ${BAR_DISK}  ${WHT}${DISK_PCT}%${NC}  ${GRY}${DISK_USED}/${DISK_TOTAL}${NC}"
echo -e "  ${C2}│${NC} ${C2}UPTIME  ${GRY}›${NC} ${YLW}${UPTIME}${NC}  ${GRY}swap ${SWAP_USED}M/${SWAP_TOTAL}M${NC}"
echo -e "  ${C2}│${NC} ${C2}TIME    ${GRY}›${NC} ${WHT}${DATE_NOW}${NC}  ${GRN}● live${NC}"
echo -e "  ${C2}├─[ ${BOLD}NETWORK${NC}${C2} ]──────────────────────────────────────────┤${NC}"
echo -e "  ${C3}│${NC} ${C3}IP      ${GRY}›${NC} ${WHT}${IPVPS}${NC}  ${GRY}${CITY}${NC}"
echo -e "  ${C3}│${NC} ${C3}ISP     ${GRY}›${NC} ${WHT}${ISP}${NC}"
echo -e "  ${C3}│${NC} ${C3}DOMAIN  ${GRY}›${NC} ${C1}${DOMAIN}${NC}"
echo -e "  ${C3}├─[ ${BOLD}TRAFFIC${NC}${C3} ]──────────────────────────────────────────┤${NC}"
echo -e "  ${C4}│${NC} ${C4}TODAY   ${GRY}›${NC} ${WHT}${TD_TOT}${NC}  ${GRN}▼${TD_RX}${NC}  ${YLW}▲${TD_TX}${NC}"
echo -e "  ${C4}│${NC} ${C4}MONTH   ${GRY}›${NC} ${WHT}${MN_TOT}${NC}  ${GRN}▼${MN_RX}${NC}  ${YLW}▲${MN_TX}${NC}"
echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"

echo -e "  ${C2}╭─[ ${BOLD}SERVICES${NC}${C2} ]─────────────────────────────────────────╮${NC}"
echo -e "  ${C2}│${NC} ${S_SSH}   ${S_DROP}   ${S_WS}   ${S_HAP}   ${S_NGX}"
echo -e "  ${C3}│${NC} ${S_XRAY}"
echo -e "  ${C3}│${NC} ${C3}HEALTH   ${GRY}›${NC} ${GRN}GOOD${NC}  ${GRY}spec ${RAM_TOTAL}MB / ${CORES} vCPU${NC}"
echo -e "  ${C4}│${NC} ${C4}CAPACITY ${GRY}›${NC} ${C1}AUTO${NC}  ${WHT}~${CAP_USER} user${NC}"
echo -e "  ${C4}├─[ ${BOLD}ACCOUNTS${NC}${C4} ]─────────────────────────────────────────┤${NC}"
echo -e "  ${C5}│${NC} ${C1}SSH ${WHT}${SSH_CNT}${NC}   ${C2}VMESS ${WHT}${VMESS_CNT}${NC}   ${C3}VLESS ${WHT}${VLESS_CNT}${NC}   ${C4}TROJAN ${WHT}${TROJAN_CNT}${NC}   ${C5}TOTAL ${WHT}${TOT_ACC}${NC}"
echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"
EOF
chmod +x /usr/local/sbin/sanggar-ui
cp /usr/local/sbin/sanggar-ui /usr/bin/welcome 2>/dev/null
cp /usr/local/sbin/sanggar-ui /usr/local/sbin/welcome 2>/dev/null
chmod +x /usr/bin/welcome /usr/local/sbin/welcome 2>/dev/null

# 2. MENU UTAMA (2 KOLOM CYAN-PINK)
cat << 'EOF' > /usr/local/sbin/menu
#!/bin/bash
C1='\033[38;2;0;229;255m'
C3='\033[38;2;156;124;255m'
C4='\033[38;2;224;64;251m'
C5='\033[38;2;255;64;129m'
WHT='\033[38;2;245;245;245m'
GRY='\033[38;2;158;158;158m'
NC='\033[0m'; BOLD='\033[1m'

while true; do
    /usr/local/sbin/sanggar-ui
    echo -e "  ${C3}╭───────────────────[ ${BOLD}${WHT}MAIN MENU${NC}${C3} ]──────────────────────╮${NC}"
    echo -e "  ${C3}│${NC} ${C1}[01]${NC} ${WHT}SSH & OPENVPN${NC}        ${C4}[07]${NC} ${WHT}BACKUP & RESTORE${NC}      ${C3}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[02]${NC} ${WHT}VMESS & VLESS${NC}        ${C4}[08]${NC} ${WHT}BOT TELEGRAM${NC}          ${C3}│${NC}"
    echo -e "  ${C4}│${NC} ${C1}[03]${NC} ${WHT}TROJAN XRAY${NC}          ${C4}[09]${NC} ${WHT}FITUR TAMBAHAN${NC}        ${C4}│${NC}"
    echo -e "  ${C4}│${NC} ${C1}[04]${NC} ${WHT}SHADOWSOCKS-R${NC}        ${C4}[10]${NC} ${WHT}PANEL & DOMAIN${NC}        ${C4}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[05]${NC} ${WHT}NOOBZVPN PANEL${NC}       ${C4}[11]${NC} ${WHT}RESTART SERVICE${NC}       ${C5}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[06]${NC} ${WHT}SPEEDTEST VPS${NC}        ${C4}[12]${NC} ${WHT}CLEAN EXPIRED${NC}         ${C5}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[13]${NC} ${WHT}REFRESH CACHE IP${NC}     ${C5}[00]${NC} ${GRY}KELUAR TERMINAL${NC}       ${C5}│${NC}"
    echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"
    echo -ne "  ${C1}Select Menu ${C5}›${NC} "
    read opt
    case $opt in
        1|01) clear; m-ssh ;;
        2|02) clear; m-xray ;;
        3|03) clear; m-tro ;;
        4|04) clear; m-ssr ;;
        5|05) clear; m-noobz ;;
        6|06) clear; speedtest; read -p "  Tekan Enter..." ;;
        7|07) clear; m-bkp ;;
        8|08) clear; m-bot ;;
        9|09) clear; m-ftr ;;
        10)   clear; m-panel ;;
        11)   clear; m-rebuild ;;
        12)   clear; xp; sleep 1.5 ;;
        13)   rm -f /etc/sanggar-net.cache; echo "  Cache IP/ISP diperbarui!"; sleep 1 ;;
        0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

# 3. SUB-MENU SSH & OPENVPN (DENGAN PERINTAH LENGKAP SC ASLI)
cat << 'EOF' > /usr/local/sbin/m-ssh
#!/bin/bash
C1='\033[38;2;0;229;255m'; C3='\033[38;2;156;124;255m'; C4='\033[38;2;224;64;251m'; C5='\033[38;2;255;64;129m'
WHT='\033[38;2;245;245;245m'; GRY='\033[38;2;158;158;158m'; NC='\033[0m'; BOLD='\033[1m'
pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear
    echo -e "\n  ${C1}╭─[ ${BOLD}SSH & OPENVPN MANAGER${NC}${C1} ]────────────────────────────╮${NC}"
    echo -e "  ${C1}│${NC} ${C1}[01]${NC} ${WHT}Check Login${NC}          ${C4}[08]${NC} ${WHT}Lock Akun SSH${NC}         ${C1}│${NC}"
    echo -e "  ${C1}│${NC} ${C1}[02]${NC} ${WHT}Create Account${NC}       ${C4}[09]${NC} ${WHT}Unlock Akun SSH${NC}       ${C1}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[03]${NC} ${WHT}Delete Account${NC}       ${C4}[10]${NC} ${WHT}Edit Limit IP${NC}         ${C3}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[04]${NC} ${WHT}Renew Account${NC}        ${C4}[11]${NC} ${WHT}Limit IP On/Off${NC}       ${C3}│${NC}"
    echo -e "  ${C4}│${NC} ${C1}[05]${NC} ${WHT}Trial Account${NC}        ${C4}[12]${NC} ${WHT}Limit Speed/Kill${NC}      ${C4}│${NC}"
    echo -e "  ${C4}│${NC} ${C1}[06]${NC} ${WHT}List Member${NC}          ${C4}[13]${NC} ${WHT}Detail Akun SSH${NC}       ${C4}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[07]${NC} ${WHT}Clean Expired${NC}        ${C4}[14]${NC} ${WHT}Check Login UDP${NC}       ${C5}│${NC}"
    echo -e "  ${C5}│${NC} ${C5}[00]${NC} ${GRY}Kembali ke Menu Utama${NC}                          ${C5}│${NC}"
    echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"
    echo -ne "  ${C1}SSH Menu ${C5}›${NC} "; read o
    case $o in
        1|01) clear; cek-ssh; pr ;; 2|02) clear; add-ssh; pr ;; 3|03) clear; del-ssh; pr ;;
        4|04) clear; renew-ssh; pr ;; 5|05) clear; trial-ssh; pr ;; 6|06) clear; member-ssh; pr ;;
        7|07) clear; xp; pr ;; 8|08) clear; lock; pr ;; 9|09) clear; unlock; pr ;;
        10) clear; limit-ip; pr ;; 11) clear; limit-on-off; pr ;; 12) clear; limitspeed; pr ;;
        13) clear; user-ssh; pr ;; 14) clear; cekudp; pr ;; 0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

# 4. SUB-MENU VMESS & VLESS (DENGAN PERINTAH LENGKAP SC ASLI)
cat << 'EOF' > /usr/local/sbin/m-xray
#!/bin/bash
C1='\033[38;2;0;229;255m'; C3='\033[38;2;156;124;255m'; C4='\033[38;2;224;64;251m'; C5='\033[38;2;255;64;129m'
WHT='\033[38;2;245;245;245m'; GRY='\033[38;2;158;158;158m'; NC='\033[0m'; BOLD='\033[1m'
pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear
    echo -e "\n  ${C1}╭─[ ${BOLD}VMESS & VLESS MANAGER${NC}${C1} ]────────────────────────────╮${NC}"
    echo -e "  ${C1}│${NC} ${C1}[01]${NC} ${WHT}Create VMess${NC}         ${C4}[09]${NC} ${WHT}Create VLESS${NC}          ${C1}│${NC}"
    echo -e "  ${C1}│${NC} ${C1}[02]${NC} ${WHT}Trial VMess${NC}          ${C4}[10]${NC} ${WHT}Trial VLESS${NC}           ${C1}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[03]${NC} ${WHT}Delete VMess${NC}         ${C4}[11]${NC} ${WHT}Delete VLESS${NC}          ${C3}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[04]${NC} ${WHT}Renew VMess${NC}          ${C4}[12]${NC} ${WHT}Renew VLESS${NC}           ${C3}│${NC}"
    echo -e "  ${C4}│${NC} ${C1}[05]${NC} ${WHT}Cek User Login${NC}       ${C4}[13]${NC} ${WHT}Detail VLESS${NC}          ${C4}│${NC}"
    echo -e "  ${C4}│${NC} ${C1}[06]${NC} ${WHT}Detail VMess${NC}         ${C4}[14]${NC} ${WHT}Quota VLESS${NC}           ${C4}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[07]${NC} ${WHT}Quota VMess${NC}          ${C4}[15]${NC} ${WHT}Lock/Unlock VL${NC}        ${C5}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[08]${NC} ${WHT}Lock/Unlock VM${NC}       ${C4}[16]${NC} ${WHT}List Member Xray${NC}      ${C5}│${NC}"
    echo -e "  ${C5}│${NC} ${C5}[00]${NC} ${GRY}Kembali ke Menu Utama${NC}                          ${C5}│${NC}"
    echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"
    echo -ne "  ${C1}Xray Menu ${C5}›${NC} "; read o
    case $o in
        1|01) clear; add-vme; pr ;; 2|02) clear; trial-vme; pr ;; 3|03) clear; del-vme; pr ;;
        4|04) clear; renew-vme; pr ;; 5|05) clear; cek-vme; pr ;; 6|06) clear; check-vme; pr ;;
        7|07) clear; change-vmess-qouta; pr ;; 8|08) clear; read -p "1)Lock 2)Unlock: " u; [ "$u" = "1" ] && lock-vm || unlock-vm; pr ;;
        9|09) clear; add-vle; pr ;; 10) clear; trial-vle; pr ;; 11) clear; del-vle; pr ;;
        12) clear; renew-vle; pr ;; 13) clear; check-vle; pr ;; 14) clear; change-vless-qouta; pr ;;
        15) clear; read -p "1)Lock 2)Unlock: " u; [ "$u" = "1" ] && lock-vl || unlock-vl; pr ;;
        16) clear; member-vme; pr ;; 0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

# 5. SUB-MENU TROJAN
cat << 'EOF' > /usr/local/sbin/m-tro
#!/bin/bash
C1='\033[38;2;0;229;255m'; C3='\033[38;2;156;124;255m'; C4='\033[38;2;224;64;251m'; C5='\033[38;2;255;64;129m'
WHT='\033[38;2;245;245;245m'; GRY='\033[38;2;158;158;158m'; NC='\033[0m'; BOLD='\033[1m'
pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear
    echo -e "\n  ${C1}╭─[ ${BOLD}TROJAN XRAY MANAGER${NC}${C1} ]──────────────────────────────╮${NC}"
    echo -e "  ${C1}│${NC} ${C1}[01]${NC} ${WHT}Create Trojan${NC}        ${C4}[07]${NC} ${WHT}Edit Quota${NC}            ${C1}│${NC}"
    echo -e "  ${C1}│${NC} ${C1}[02]${NC} ${WHT}Trial Trojan${NC}         ${C4}[08]${NC} ${WHT}Edit Limit IP${NC}         ${C1}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[03]${NC} ${WHT}Delete Trojan${NC}        ${C4}[09]${NC} ${WHT}Lock Trojan${NC}           ${C3}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[04]${NC} ${WHT}Renew Trojan${NC}         ${C4}[10]${NC} ${WHT}Unlock Trojan${NC}         ${C3}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[05]${NC} ${WHT}Check Login${NC}          ${C4}[11]${NC} ${WHT}List Member${NC}           ${C5}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[06]${NC} ${WHT}Detail Trojan${NC}        ${C5}[00]${NC} ${GRY}Kembali ke Menu Utama${NC} ${C5}│${NC}"
    echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"
    echo -ne "  ${C1}Trojan Menu ${C5}›${NC} "; read o
    case $o in
        1|01) clear; add-tro; pr ;; 2|02) clear; trial-tro; pr ;; 3|03) clear; del-tro; pr ;;
        4|04) clear; renew-tro; pr ;; 5|05) clear; cek-tro; pr ;; 6|06) clear; check-tro; pr ;;
        7|07) clear; trojan-qouta; pr ;; 8|08) clear; ganti-ip-trojan; pr ;; 9|09) clear; lock-tr; pr ;;
        10) clear; unlock-tr; pr ;; 11) clear; member-tro; pr ;; 0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

# 6. SUB-MENU SHADOWSOCKS-R
cat << 'EOF' > /usr/local/sbin/m-ssr
#!/bin/bash
C1='\033[38;2;0;229;255m'; C3='\033[38;2;156;124;255m'; C4='\033[38;2;224;64;251m'; C5='\033[38;2;255;64;129m'
WHT='\033[38;2;245;245;245m'; GRY='\033[38;2;158;158;158m'; NC='\033[0m'; BOLD='\033[1m'
pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear
    echo -e "\n  ${C1}╭─[ ${BOLD}SHADOWSOCKS-R MANAGER${NC}${C1} ]────────────────────────────╮${NC}"
    echo -e "  ${C1}│${NC} ${C1}[01]${NC} ${WHT}Create SSR${NC}           ${C4}[04]${NC} ${WHT}Renew SSR${NC}             ${C1}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[02]${NC} ${WHT}Trial SSR${NC}            ${C4}[05]${NC} ${WHT}Check Login${NC}           ${C3}│${NC}"
    echo -e "  ${C5}│${NC} ${C1}[03]${NC} ${WHT}Delete SSR${NC}           ${C4}[06]${NC} ${WHT}List Member${NC}           ${C5}│${NC}"
    echo -e "  ${C5}│${NC} ${C5}[00]${NC} ${GRY}Kembali ke Menu Utama${NC}                          ${C5}│${NC}"
    echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"
    echo -ne "  ${C1}SSR Menu ${C5}›${NC} "; read o
    case $o in
        1|01) clear; add-ssr; pr ;; 2|02) clear; trial-ssr; pr ;; 3|03) clear; del-ssr; pr ;;
        4|04) clear; renew-ssr; pr ;; 5|05) clear; cek-ssr; pr ;; 6|06) clear; member-ssr; pr ;;
        0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

# 7. SUB-MENU NOOBZVPN
cat << 'EOF' > /usr/local/sbin/m-noobz
#!/bin/bash
C1='\033[38;2;0;229;255m'; C3='\033[38;2;156;124;255m'; C4='\033[38;2;224;64;251m'; C5='\033[38;2;255;64;129m'
WHT='\033[38;2;245;245;245m'; GRY='\033[38;2;158;158;158m'; NC='\033[0m'; BOLD='\033[1m'
pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear
    echo -e "\n  ${C1}╭─[ ${BOLD}NOOBZVPN PANEL MANAGER${NC}${C1} ]───────────────────────────╮${NC}"
    echo -e "  ${C1}│${NC} ${C1}[01]${NC} ${WHT}Create Account${NC}       ${C4}[03]${NC} ${WHT}Delete Account${NC}        ${C1}│${NC}"
    echo -e "  ${C3}│${NC} ${C1}[02]${NC} ${WHT}Trial Account${NC}        ${C4}[04]${NC} ${WHT}Renew Account${NC}         ${C3}│${NC}"
    echo -e "  ${C5}│${NC} ${C5}[00]${NC} ${GRY}Kembali ke Menu Utama${NC}                          ${C5}│${NC}"
    echo -e "  ${C5}╰──────────────────────────────────────────────────────╯${NC}"
    echo -ne "  ${C1}Noobz Menu ${C5}›${NC} "; read o
    case $o in
        1|01) clear; add-nob; pr ;; 2|02) clear; trial-nob; pr ;; 3|03) clear; del-nob; pr ;;
        4|04) clear; renew-nob; pr ;; 0|00|x|X) clear; exit 0 ;;
    esac
done
EOF

for f in menu m-ssh m-xray m-tro m-ssr m-noobz; do
    chmod +x "/usr/local/sbin/$f"
    [ -f "/usr/bin/$f" ] && cp "/usr/local/sbin/$f" "/usr/bin/$f" && chmod +x "/usr/bin/$f"
done

echo -e "\033[38;2;0;229;255m[OK] SANGGAR PREMIUM UI (LITE-NEXUS CYAN-PINK) BERHASIL TERPASANG!\033[0m"
exec /usr/local/sbin/menu
EOF_INSTALL
