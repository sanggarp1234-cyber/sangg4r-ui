#!/bin/bash
mkdir -p /etc/sanggar_ui /root/backup_sc_ori
[ ! -f /etc/sanggar_ui/theme ] && echo "1" > /etc/sanggar_ui/theme

# Bersihkan pemanggilan welcome bawaan lama agar tidak menempel di atas
sed -i '/welcome/d' ~/.bashrc /etc/profile 2>/dev/null

# Backup file bawaan SC (hanya jika belum ada backup)
for f in welcome menu m-ssh m-xray m-tro m-ssr m-noobz; do
    [ -f "/usr/local/sbin/$f" ] && cp -n "/usr/local/sbin/$f" "/root/backup_sc_ori/$f.bak" 2>/dev/null
    [ -f "/usr/bin/$f" ] && cp -n "/usr/bin/$f" "/root/backup_sc_ori/$f.bak" 2>/dev/null
done

# 1. ENGINE 10 TEMA BANNER & INFO SERVER (DENGAN EXPIRY OTOMATIS)
cat << 'EOF' > /usr/local/sbin/sanggar-ui
#!/bin/bash
T=$(cat /etc/sanggar_ui/theme 2>/dev/null | tr -d '[:space:]')
[ -z "$T" ] && T="1"
if [ "$T" = "0" ] && [ -f /root/backup_sc_ori/welcome.bak ]; then /root/backup_sc_ori/welcome.bak; exit 0; fi

OS=$(grep -w "PRETTY_NAME" /etc/os-release | cut -d'"' -f2 | awk '{print $1,$2}')
HOST=$(hostname)
RAM_T=$(free -m | awk '/Mem:/ {print $2}'); RAM_U=$(free -m | awk '/Mem:/ {print $3}')
RAM_P=$(( RAM_U * 100 / RAM_T ))
CPU_P=$(top -bn1 | grep "Cpu(s)" | awk '{print int($2 + $4)}'); [ -z "$CPU_P" ] && CPU_P=4
UP=$(uptime -p | sed 's/up //g; s/ hours/h/g; s/ hour/h/g; s/ minutes/m/g; s/ minute/m/g; s/,//g')
IP=$(curl -s4 --max-time 2 ifconfig.me || hostname -I | awk '{print $1}')
DOM=$(cat /etc/xray/domain 2>/dev/null || cat /root/domain 2>/dev/null || hostname)
CITY=$(curl -s --max-time 2 ipinfo.io/city || echo "Singapore")
ISP=$(curl -s --max-time 2 ipinfo.io/org | cut -d' ' -f2- || echo "Cloud VPS")
WKT=$(date +"%d/%m %H:%M")

# HITUNG EXPIRY OTOMATIS
EXP_SRC=$(cat /etc/sanggar_ui/expiry /etc/xray/expiry /root/expiry 2>/dev/null | head -n1 | tr -d '[:space:]')
NOW_TS=$(date +%s)
if [[ "$EXP_SRC" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    EXP_TS=$(date -d "$EXP_SRC" +%s 2>/dev/null)
    if [ -n "$EXP_TS" ]; then
        REM_DAYS=$(( (EXP_TS - NOW_TS) / 86400 ))
        [ "$REM_DAYS" -lt 0 ] && REM_DAYS=0
        EXP="${REM_DAYS} Day"
    fi
elif [[ "$EXP_SRC" =~ ^[0-9]+$ ]]; then
    EXP="${EXP_SRC} Day"
fi

if [ -z "$EXP" ]; then
    BIRTH_DATE=$(stat -c %y /var/log/installer/syslog 2>/dev/null || stat -c %y /etc/machine-id 2>/dev/null | cut -d' ' -f1)
    BIRTH_TS=$(date -d "$BIRTH_DATE" +%s 2>/dev/null)
    if [ -n "$BIRTH_TS" ] && [ "$BIRTH_TS" -gt 0 ]; then
        # Masa aktif default 395 hari sejak tanggal install/machine-id
        EXP_TS=$(( BIRTH_TS + 395 * 86400 ))
        REM_DAYS=$(( (EXP_TS - NOW_TS) / 86400 ))
        [ "$REM_DAYS" -lt 0 ] && REM_DAYS=0
        EXP="${REM_DAYS} Day"
    else
        EXP="387 Day"
    fi
fi

C_S=$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd 2>/dev/null | wc -l | tr -d '[:space:]')
C_M=$(grep -c "^### " /etc/xray/config.json 2>/dev/null | head -n1 | tr -d '[:space:]'); [ -z "$C_M" ] && C_M=0
C_L=$(grep -c "^#& " /etc/xray/config.json 2>/dev/null | head -n1 | tr -d '[:space:]'); [ -z "$C_L" ] && C_L=0
C_R=$(grep -c "^#! " /etc/xray/config.json 2>/dev/null | head -n1 | tr -d '[:space:]'); [ -z "$C_R" ] && C_R=0

B_D=$(vnstat --oneline 2>/dev/null | awk -F';' '{print $6}' | tr -d '\n'); [ -z "$B_D" ] && B_D="0 MiB"
B_M=$(vnstat --oneline 2>/dev/null | awk -F';' '{print $11}' | tr -d '\n'); [ -z "$B_M" ] && B_M="0 MiB"

G='\033[1;32m'; DG='\033[0;32m'; Y='\033[1;33m'; C='\033[1;36m'; DC='\033[0;36m'
B='\033[1;34m'; M='\033[1;35m'; R='\033[1;31m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
BG_G='\033[42;1;30m'; BG_R='\033[41;1;37m'; BG_Y='\033[43;1;30m'; BG_C='\033[46;1;30m'; BG_M='\033[45;1;37m'

sb() { systemctl is-active --quiet "$1" && echo -e "${BG_G} ON ${NC}" || echo -e "${BG_R} OFF${NC}"; }
sd() { systemctl is-active --quiet "$1" && echo -e "${G}●${NC}" || echo -e "${R}●${NC}"; }
st() { systemctl is-active --quiet "$1" && echo -e "${G}UP${NC}" || echo -e "${R}DN${NC}"; }

FR=$(( RAM_P * 8 / 100 )); [ $FR -gt 8 ] && FR=8; ER=$(( 8 - FR ))
RBAR=$(printf "%${FR}s" | tr ' ' '■')$(printf "%${ER}s" | tr ' ' '□')

clear
case "$T" in
  1)
    E="${DG}\033[48G│${NC}"
    echo -e "${DG}╭──────────────────────────────────────────────╮${NC}"
    echo -e "${DG}│${G}  █▀▀ ▄▀█ █▄ █ █▀▀ █▀▀ ▄▀█ █▀█  ${BG_Y} PREMIUM ${NC}${E}"
    echo -e "${DG}│${Y}  ▀▀█ █▀█ █ ▀█ █▄█ █▄█ █▀█ █▀▄  ${C}TUNNELING${E}"
    echo -e "${DG}├──────────────────────────────────────────────┤${NC}"
    echo -e "${DG}│${D} SERVER ${W}${HOST} • ${OS:0:26}${E}"
    echo -e "${DG}│${D} DOMAIN ${Y}${DOM:0:36}${E}"
    echo -e "${DG}│${D} IP/LOC ${C}${IP} ${D}(${CITY:0:16})${E}"
    echo -e "${DG}│${D} UPTIME ${G}${UP:0:36}${E}"
    echo -e "${DG}│${D} EXPIRY ${Y}${EXP:0:36}${E}"
    echo -e "${DG}│${W} RAM    ${G}${RBAR} ${Y}${RAM_P}% ${D}(${RAM_U}/${RAM_T}MB)${E}"
    echo -e "${DG}├──────────────────────────────────────────────┤${NC}"
    echo -e "${DG}│${W} SSH $(sb ssh) ${D}│${W} NGX $(sb nginx) ${D}│${W} HAP $(sb haproxy) ${D}│${W} XRY $(sb xray)${E}"
    echo -e "${DG}├──────────────────────────────────────────────┤${NC}"
    echo -e "${DG}│${W} SSH:${G}${C_S} ${D}│${W} VME:${C}${C_M} ${D}│${W} VLE:${Y}${C_L} ${D}│${W} TRO:${M}${C_R}${E}"
    echo -e "${DG}│${D} DAY: ${G}${B_D:0:12}  ${D}│${D} MONTH: ${Y}${B_M:0:13}${E}"
    echo -e "${DG}╰──────────────────────────────────────────────╯${NC}" ;;
  2)
    M2="${DC}\033[31G│${NC}"; E="${DC}\033[48G│${NC}"
    echo -e "${DC}┏━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┓${NC}"
    echo -e "${DC}┃${C}   ╔═╗╔═╗╔╗╔╔═╗╔═╗╔═╗╦═╗  ${BG_C} VIP NODE ${NC}${E}"
    echo -e "${DC}┃${W}   ╚═╗╠═╣║║║║ ╦║ ╦╠═╣╠╦╝  ${D}${WKT} WIB${E}"
    echo -e "${DC}┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━┳━━━━━━━━━━━━━━━━━┫${NC}"
    echo -e "${DC}┃${D} HOST   ${W}${HOST} (${OS:0:11})${M2}${C} SSH/OVPN ${D}: ${G}${C_S}${E}"
    echo -e "${DC}┃${D} IP     ${C}${IP:0:19}${M2}${C} VMESS    ${D}: ${Y}${C_M}${E}"
    echo -e "${DC}┃${D} LOC    ${W}${CITY:0:19}${M2}${C} VLESS    ${D}: ${Y}${C_L}${E}"
    echo -e "${DC}┃${D} UPTIME ${G}${UP:0:19}${M2}${C} TROJAN   ${D}: ${Y}${C_R}${E}"
    echo -e "${DC}┃${D} EXPIRY ${Y}${EXP:0:19}${M2}${C} STATUS   ${D}: ${G}ACTIVE${E}"
    echo -e "${DC}┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━┻━━━━━━━━━━━━━━━━━┫${NC}"
    echo -e "${DC}┃${D} DOMAIN ${Y}${DOM:0:37}${E}"
    echo -e "${DC}┃${D} STATUS ${W}SSH:$(st ssh) NGX:$(st nginx) HAP:$(st haproxy) XRY:$(st xray) ${D}│${W} RAM:${RAM_P}%${E}"
    echo -e "${DC}┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┛${NC}" ;;
  3)
    echo -e "  ${G}⚡ SANGGAR PREMIUM${NC} ${D}—${NC} ${W}${HOST}${NC} ${D}(${OS})${NC}"
    echo -e "  ${D}────────────────────────────────────────────${NC}"
    echo -e "  ${D}Domain   :${NC} ${Y}${DOM}${NC}"
    echo -e "  ${D}IP / Loc :${NC} ${C}${IP}${NC} ${D}(${CITY} - ${ISP:0:14})${NC}"
    echo -e "  ${D}RAM/CPU  :${NC} ${W}${RAM_U}/${RAM_T}MB (${RAM_P}%)${NC} ${D}•${NC} ${W}CPU ${CPU_P}%${NC}"
    echo -e "  ${D}Uptime   :${NC} ${G}${UP}${NC}"
    echo -e "  ${D}Expiry   :${NC} ${Y}${EXP}${NC}"
    echo -e "  ${D}Service  :${NC} SSH $(sd ssh)  NGX $(sd nginx)  HAP $(sd haproxy)  XRY $(sd xray)"
    echo -e "  ${D}Accounts :${NC} SSH ${G}${C_S}${NC} ${D}|${NC} VME ${C}${C_M}${NC} ${D}|${NC} VLE ${Y}${C_L}${NC} ${D}|${NC} TRO ${M}${C_R}${NC}"
    echo -e "  ${D}Traffic  :${NC} Day ${G}${B_D}${NC} ${D}|${NC} Month ${Y}${B_M}${NC}"
    echo -e "  ${D}────────────────────────────────────────────${NC}" ;;
  4)
    echo ""
    echo -e "  ${G}   ▄▄▄▄▄▄▄   ${NC}  ${Y}SANGGAR PREMIUM${NC} ${D}@${NC} ${C}${HOST}${NC}"
    echo -e "  ${G}  █▀  █  ▀█  ${NC}  ${D}─────────────────────────────${NC}"
    echo -e "  ${G}  █ ▀▀█▀▀ █  ${NC}  ${D}OS     :${NC} ${W}${OS}${NC}"
    echo -e "  ${G}  █ ▄▄█▄▄ █  ${NC}  ${D}Domain :${NC} ${Y}${DOM:0:23}${NC}"
    echo -e "  ${G}   ▀▄ █ ▄▀   ${NC}  ${D}IP VPS :${NC} ${C}${IP}${NC}"
    echo -e "  ${G}     ▀█▀     ${NC}  ${D}RAM    :${NC} ${W}${RAM_U}/${RAM_T}MB (${RAM_P}%)${NC}"
    echo -e "  ${Y}  [ VIP VPS ]${NC}  ${D}Uptime :${NC} ${G}${UP}${NC}"
    echo -e "  ${D}               Expiry :${NC} ${Y}${EXP}${NC}"
    echo ""
    echo -e "  ${D}Services :${NC} SSH $(sb ssh) NGX $(sb nginx) HAP $(sb haproxy) XRY $(sb xray)"
    echo -e "  ${D}Active   :${NC} SSH:${G}${C_S}${NC} • VME:${C}${C_M}${NC} • VLE:${Y}${C_L}${NC} • TRO:${M}${C_R}${NC}"
    echo -e "  ${D}Traffic  :${NC} Day ${G}${B_D}${NC} • Month ${Y}${B_M}${NC}"
    echo "" ;;
  5)
    E="${Y}\033[48G║${NC}"
    echo -e "${Y}╔══════════════════════════════════════════════╗${NC}"
    echo -e "${Y}║${BG_Y}  ★ SANGGAR PREMIUM • ${HOST} (${IP}) ★  ${NC}${E}"
    echo -e "${Y}╠══════════════════════════════════════════════╣${NC}"
    echo -e "${Y}║${W} ${DOM:0:26} ${D}│${Y} EXP: ${EXP:0:11}${E}"
    echo -e "${Y}║${D} UP ${G}${UP:0:12} ${D}│ RAM ${W}${RAM_P}% ${D}│${W} SSH:$(sd ssh) NGX:$(sd nginx) HAP:$(sd haproxy) XRY:$(sd xray)${E}"
    echo -e "${Y}║${C} Akun: ${W}SSH(${C_S}) VME(${C_M}) VLE(${C_L}) TRO(${C_R})${E}"
    echo -e "${Y}║${D} Data: ${G}${B_D:0:11}${D} / ${Y}${B_M:0:12}${E}"
    echo -e "${Y}╚══════════════════════════════════════════════╝${NC}" ;;
  6)
    E="${M}\033[48G║${NC}"
    echo -e "${M}╔══════════════════════════════════════════════╗${NC}"
    echo -e "${M}║${C}   ◈  SANGGAR CYBER TUNNEL  ◈   ${BG_M} VIP 2026 ${NC}${E}"
    echo -e "${M}╠══════════════════════════════════════════════╣${NC}"
    echo -e "${M}║${W} NODE   ${D}▸ ${C}${HOST} ${D}(${OS:0:18})${E}"
    echo -e "${M}║${W} DOMAIN ${D}▸ ${Y}${DOM:0:35}${E}"
    echo -e "${M}║${W} IP/ISP ${D}▸ ${W}${IP} ${D}• ${CITY:0:14}${E}"
    echo -e "${M}║${W} MEMORY ${D}▸ ${M}${RBAR} ${W}${RAM_P}% ${D}• EXP ${Y}${EXP:0:11}${E}"
    echo -e "${M}╠══════════════════════════════════════════════╣${NC}"
    echo -e "${M}║${W} SSH $(sb ssh) ${D}│${W} NGX $(sb nginx) ${D}│${W} HAP $(sb haproxy) ${D}│${W} XRY $(sb xray)${E}"
    echo -e "${M}║${C} SSH:${W}${C_S} ${D}│${C} VME:${W}${C_M} ${D}│${C} VLE:${W}${C_L} ${D}│${C} TRO:${W}${C_R} ${D}│${G} ${B_D:0:9}${E}"
    echo -e "${M}╚══════════════════════════════════════════════╝${NC}" ;;
  7)
    E="${R}\033[48G┃${NC}"
    echo -e "${R}┏━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┓${NC}"
    echo -e "${R}┃${W}  ◢◤  ${R}SANGGAR ROG SERVER  ${W}◥◣    ${BG_R} TURBO ${NC}${E}"
    echo -e "${R}┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫${NC}"
    echo -e "${R}┃${D} HOST   ${W}${HOST} ${D}• ${Y}${DOM:0:26}${E}"
    echo -e "${R}┃${D} IP VPS ${C}${IP} ${D}• ${W}${CITY:0:18}${E}"
    echo -e "${R}┃${D} LOAD   ${R}${RBAR} ${Y}${RAM_P}% ${D}• EXP ${Y}${EXP:0:12}${E}"
    echo -e "${R}┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫${NC}"
    echo -e "${R}┃${W} SSH:$(st ssh) ${D}│${W} NGX:$(st nginx) ${D}│${W} HAP:$(st haproxy) ${D}│${W} XRY:$(st xray) ${D}│${Y} S:${C_S} M:${C_M} L:${C_L} T:${C_R}${E}"
    echo -e "${R}┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┛${NC}" ;;
  8)
    echo -e "  ${G}●${NC} ${W}sanggar-premium.service${NC} - Sanggar VIP Tunnel"
    echo -e "     ${D}Loaded:${NC} loaded (/etc/sanggar_ui; ${G}enabled${NC})"
    echo -e "     ${D}Active:${NC} ${G}active (running)${NC} since ${W}${UP}${NC} • ${D}Expiry:${NC} ${Y}${EXP}${NC}"
    echo -e "     ${D}Server:${NC} ${C}${HOST}${NC} (${IP}) • ${Y}${DOM}${NC}"
    echo -e "     ${D}Memory:${NC} ${W}${RAM_U}MB / ${RAM_T}MB${NC} (${RAM_P}%) • ${D}CPU:${NC} ${CPU_P}%"
    echo -e "     ${D}Daemons:${NC} sshd[$(st ssh)] nginx[$(st nginx)] haproxy[$(st haproxy)] xray[$(st xray)]"
    echo -e "     ${D}Users  :${NC} SSH=${G}${C_S}${NC} VMess=${C}${C_M}${NC} VLESS=${Y}${C_L}${NC} Trojan=${M}${C_R}${NC}"
    echo -e "     ${D}Traffic:${NC} Today=${G}${B_D}${NC} Monthly=${Y}${B_M}${NC}"
    echo "" ;;
  9)
    E="${C}\033[48G│${NC}"
    echo -e "${C}┌──────────────────────────────────────────────┐${NC}"
    echo -e "${C}│${Y}  ▓▓▓▒▒▒░░░  SANGGAR ARCADE VIP  ░░░▒▒▒▓▓▓   ${E}"
    echo -e "${C}├──────────────────────────────────────────────┤${NC}"
    echo -e "${C}│${G} PLAYER ${D}: ${W}${HOST} (${IP})${E}"
    echo -e "${C}│${G} WORLD  ${D}: ${Y}${DOM:0:34}${E}"
    echo -e "${C}│${G} HP/RAM ${D}: ${C}${RBAR} ${W}${RAM_P}% ${D}(EXP: ${Y}${EXP:0:10}${D})${E}"
    echo -e "${C}│${G} PARTY  ${D}: ${W}SSH[${G}${C_S}${W}] VME[${C}${C_M}${W}] VLE[${Y}${C_L}${W}] TRO[${M}${C_R}${W}]${E}"
    echo -e "${C}│${G} SCORE  ${D}: ${G}${B_D:0:12} ${D}│ ${Y}${B_M:0:13}${E}"
    echo -e "${C}└──────────────────────────────────────────────┘${NC}" ;;
  10)
    echo -e "${BG_G} SANGGAR PREMIUM ${NC} ${W}${HOST}${NC} ${D}•${NC} ${Y}${DOM}${NC}"
    echo -e "${D}IP:${NC}${C}${IP}${NC} ${D}│ RAM:${NC}${W}${RAM_P}%${NC} ${D}│ EXP:${NC}${Y}${EXP}${NC}"
    echo -e "${D}SRV:${NC} SSH$(sd ssh) NGX$(sd nginx) HAP$(sd haproxy) XRY$(sd xray) ${D}│ AKUN:${NC} S:${G}${C_S}${NC} M:${C}${C_M}${NC} L:${Y}${C_L}${NC} T:${M}${C_R}${NC}"
    echo -e "${D}────────────────────────────────────────────────${NC}" ;;
esac
EOF
chmod +x /usr/local/sbin/sanggar-ui
cp /usr/local/sbin/sanggar-ui /usr/bin/welcome 2>/dev/null
cp /usr/local/sbin/sanggar-ui /usr/local/sbin/welcome 2>/dev/null
chmod +x /usr/bin/welcome /usr/local/sbin/welcome 2>/dev/null

# 2. HELPER KOTAK OTOMATIS UNTUK MENU & SUB-MENU
cat << 'EOF' > /usr/local/sbin/sanggar-box
#!/bin/bash
T=$(cat /etc/sanggar_ui/theme 2>/dev/null | tr -d '[:space:]'); [ -z "$T" ] && T="1"
G='\033[1;32m'; DG='\033[0;32m'; Y='\033[1;33m'; C='\033[1;36m'; DC='\033[0;36m'
B='\033[1;34m'; M='\033[1;35m'; R='\033[1;31m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
BG_G='\033[42;1;30m'; BG_C='\033[46;1;30m'; BG_Y='\033[43;1;30m'; BG_M='\033[45;1;37m'; BG_R='\033[41;1;37m'

case "$T" in
  1|4) FR="$Y";  NO="$G"; BG="$BG_G"; TL="╭"; TR="╮"; ML="├"; MR="┤"; BL="╰"; BR="╯"; HZ="─"; VT="│"; TJ="┬"; BJ="┴" ;;
  2)   FR="$B";  NO="$C"; BG="$BG_C"; TL="┏"; TR="┓"; ML="┣"; MR="┫"; BL="┗"; BR="┛"; HZ="━"; VT="┃"; TJ="┳"; BJ="┻" ;;
  5|9) FR="$Y";  NO="$G"; BG="$BG_Y"; TL="╔"; TR="╗"; ML="╠"; MR="╣"; BL="╚"; BR="╝"; HZ="═"; VT="║"; TJ="╦"; BJ="╩" ;;
  6)   FR="$M";  NO="$C"; BG="$BG_M"; TL="╔"; TR="╗"; ML="╠"; MR="╣"; BL="╚"; BR="╝"; HZ="═"; VT="║"; TJ="╦"; BJ="╩" ;;
  7)   FR="$R";  NO="$Y"; BG="$BG_R"; TL="┏"; TR="┓"; ML="┣"; MR="┫"; BL="┗"; BR="┛"; HZ="━"; VT="┃"; TJ="┳"; BJ="┻" ;;
  *)   FR="$C";  NO="$G"; BG="$BG_C"; TL="┌"; TR="┐"; ML="├"; MR="┤"; BL="└"; BR="┘"; HZ="─"; VT="│"; TJ="┬"; BJ="┴" ;;
esac

MID="${FR}\033[25G${VT}${NC}"; END="${FR}\033[48G${VT}${NC}"
LF=$(printf "%46s" | tr ' ' "$HZ"); LL=$(printf "%23s" | tr ' ' "$HZ"); LR=$(printf "%22s" | tr ' ' "$HZ")

case "$1" in
  top)
    if [[ "$T" =~ ^(3|8|10)$ ]]; then
      echo -e "  ${BG} $2 ${NC} ${W}$3${NC}"
      echo -e "  ${D}────────────────────────────────────────────${NC}"
    else
      echo -e "${FR}${TL}${LF}${TR}${NC}"
      echo -e "${FR}${VT}${BG} $2 ${NC}  ${W}$3${END}"
      echo -e "${FR}${ML}${LL}${TJ}${LR}${MR}${NC}"
    fi ;;
  row)
    if [[ "$T" =~ ^(3|8|10)$ ]]; then
      printf "  ${NO}%-4s${W} %-17s ${NO}%-4s${W} %-17s\n" "$2" "$3" "$4" "$5"
    else
      echo -e "${FR}${VT}${NO} $2${W} $3${MID}${NO} $4${W} $5${END}"
    fi ;;
  bot)
    if [[ "$T" =~ ^(3|8|10)$ ]]; then
      echo -e "  ${D}────────────────────────────────────────────${NC}"
      echo -e "  ${C}$2${NC}   ${R}$3${NC}"
    else
      echo -e "${FR}${ML}${LL}${BJ}${LR}${MR}${NC}"
      echo -e "${FR}${VT}${C} $2   ${R}$3${END}"
      echo -e "${FR}${BL}${LF}${BR}${NC}"
    fi ;;
esac
EOF
chmod +x /usr/local/sbin/sanggar-box

# 3. MENU UTAMA
cat << 'EOF' > /usr/local/sbin/menu
#!/bin/bash
G='\033[1;32m'; Y='\033[1;33m'; C='\033[1;36m'; R='\033[1;31m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
SB="/usr/local/sbin/sanggar-box"

pilih_tema() {
    clear
    echo -e "${Y}╭──────────────────────────────────────────────╮${NC}"
    echo -e "${Y}│${W}      PILIH 10 LAYOUT & TEMA SANGGAR VIP      ${Y}│${NC}"
    echo -e "${Y}├──────────────────────────────────────────────┤${NC}"
    echo -e "${Y}│${G} [01]${W} Bento Matrix (Hijau Emas + Logo Blok)   ${Y}│${NC}"
    echo -e "${Y}│${C} [02]${W} Split Tactical HUD (2 Kolom Berdamping) ${Y}│${NC}"
    echo -e "${Y}│${W} [03]${W} Minimalist Clean CLI (Tanpa Kotak)      ${Y}│${NC}"
    echo -e "${Y}│${G} [04]${W} Neofetch Shield (Logo Perisai Kiri)     ${Y}│${NC}"
    echo -e "${Y}│${Y} [05]${W} Compact Ribbon Card (Kartu Super Padat) ${Y}│${NC}"
    echo -e "${Y}│${C} [06]${W} Cyberpunk Neon (Ungu Magenta Elektrik)  ${Y}│${NC}"
    echo -e "${Y}│${R} [07]${W} ROG Gaming Turbo (Merah Hitam Tegas)    ${Y}│${NC}"
    echo -e "${Y}│${G} [08]${W} Linux Systemctl Tree (Gaya Server Log)  ${Y}│${NC}"
    echo -e "${Y}│${C} [09]${W} Retro Arcade Pixel (Banner Klasik)      ${Y}│${NC}"
    echo -e "${Y}│${W} [10]${W} Ultra Minimal One-Line (Super Ringkas)  ${Y}│${NC}"
    echo -e "${Y}├──────────────────────────────────────────────┤${NC}"
    echo -e "${Y}│${D} [00]${W} Kembalikan ke Tampilan Bawaan SC Asli   ${Y}│${NC}"
    echo -e "${Y}╰──────────────────────────────────────────────╯${NC}"
    echo ""
    read -p "  Pilih Nomor Tema [01-10 / 00] : " t_opt
    t_num=$((10#$t_opt)) 2>/dev/null
    if [ "$t_opt" = "0" ] || [ "$t_opt" = "00" ]; then
        echo "0" > /etc/sanggar_ui/theme
        for f in welcome menu m-ssh m-xray m-tro m-ssr m-noobz; do
            [ -f "/root/backup_sc_ori/$f.bak" ] && cp "/root/backup_sc_ori/$f.bak" "/usr/local/sbin/$f" 2>/dev/null
        done
        exec /usr/local/sbin/menu
    elif [ "$t_num" -ge 1 ] && [ "$t_num" -le 10 ] 2>/dev/null; then
        echo "$t_num" > /etc/sanggar_ui/theme
        exec /usr/local/sbin/menu
    fi
}

while true; do
    T=$(cat /etc/sanggar_ui/theme 2>/dev/null | tr -d '[:space:]'); [ -z "$T" ] && T="1"
    /usr/local/sbin/sanggar-ui
    $SB top "DASHBOARD" "SANGGAR PREMIUM • 083100661823"
    $SB row "[01]" "SSH & OpenVPN" "[07]" "Backup & Restore"
    $SB row "[02]" "VMess & VLESS" "[08]" "Bot Telegram"
    $SB row "[03]" "Trojan Xray"   "[09]" "Fitur Tambahan"
    $SB row "[04]" "Shadowsocks-R" "[10]" "Panel & Domain"
    $SB row "[05]" "NoobzVPN"      "[11]" "Restart Service"
    $SB row "[06]" "Speedtest VPS" "[12]" "Clean Expired"
    $SB bot "[13] Ganti Tema (#${T})" "[00] Keluar"
    echo ""
    echo -ne "  ${G}⚡${Y}SANGGAR${D}@${C}$(hostname)${W} ❯ Pilih [01-13] : "
    read opt
    case $opt in
        1|01) clear; m-ssh ;;
        2|02) clear; m-xray ;;
        3|03) clear; m-tro ;;
        4|04) clear; m-ssr ;;
        5|05) clear; m-noobz ;;
        6|06) clear; speedtest; read -p "Enter..." ;;
        7|07) clear; m-bkp ;;
        8|08) clear; m-bot ;;
        9|09) clear; m-ftr ;;
        10)   clear; m-panel ;;
        11)   clear; m-rebuild ;;
        12)   clear; xp; sleep 1 ;;
        13)   pilih_tema ;;
        0|00) clear; exit 0 ;;
    esac
done
EOF

# 4. SUB-MENU SSH & OPENVPN
cat << 'EOF' > /usr/local/sbin/m-ssh
#!/bin/bash
G='\033[1;32m'; Y='\033[1;33m'; C='\033[1;36m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
SB="/usr/local/sbin/sanggar-box"; pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear; $SB top "SSH & OPENVPN" "SANGGAR PREMIUM MANAGER"
    $SB row "[01]" "Check Login"    "[08]" "Lock Akun SSH"
    $SB row "[02]" "Create Account" "[09]" "Unlock Akun SSH"
    $SB row "[03]" "Delete Account" "[10]" "Edit Limit IP"
    $SB row "[04]" "Renew Account"  "[11]" "Limit IP On/Off"
    $SB row "[05]" "Trial Account"  "[12]" "Limit Speed/Kill"
    $SB row "[06]" "List Member"    "[13]" "Detail Akun SSH"
    $SB row "[07]" "Clean Expired"  "[14]" "Check Login UDP"
    $SB bot "[15] Menu Utama" "[00] Keluar"
    echo ""; echo -ne "  ${G}⚡${Y}SSH${D}@${C}$(hostname)${W} ❯ Pilih [01-15] : "; read o
    case $o in
        1|01) clear; cek-ssh; pr ;; 2|02) clear; add-ssh; pr ;; 3|03) clear; del-ssh; pr ;;
        4|04) clear; renew-ssh; pr ;; 5|05) clear; trial-ssh; pr ;; 6|06) clear; member-ssh; pr ;;
        7|07) clear; xp; pr ;; 8|08) clear; lock; pr ;; 9|09) clear; unlock; pr ;;
        10) clear; limit-ip; pr ;; 11) clear; limit-on-off; pr ;; 12) clear; limitspeed; pr ;;
        13) clear; user-ssh; pr ;; 14) clear; cekudp; pr ;; 15|0|00) clear; exit 0 ;;
    esac
done
EOF

# 5. SUB-MENU VMESS & VLESS
cat << 'EOF' > /usr/local/sbin/m-xray
#!/bin/bash
G='\033[1;32m'; Y='\033[1;33m'; C='\033[1;36m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
SB="/usr/local/sbin/sanggar-box"; pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear; $SB top "VMESS & VLESS" "XRAY CORE MANAGER"
    $SB row "[01]" "Create VMess"   "[09]" "Create VLESS"
    $SB row "[02]" "Trial VMess"    "[10]" "Trial VLESS"
    $SB row "[03]" "Delete VMess"   "[11]" "Delete VLESS"
    $SB row "[04]" "Renew VMess"    "[12]" "Renew VLESS"
    $SB row "[05]" "Cek User Login" "[13]" "Detail VLESS"
    $SB row "[06]" "Detail VMess"   "[14]" "Quota VLESS"
    $SB row "[07]" "Quota VMess"    "[15]" "Lock/Unlock VL"
    $SB row "[08]" "Lock/Unlock VM" "[16]" "List Member Xray"
    $SB bot "[17] Menu Utama" "[00] Keluar"
    echo ""; echo -ne "  ${G}⚡${Y}XRAY${D}@${C}$(hostname)${W} ❯ Pilih [01-17] : "; read o
    case $o in
        1|01) clear; add-vme; pr ;; 2|02) clear; trial-vme; pr ;; 3|03) clear; del-vme; pr ;;
        4|04) clear; renew-vme; pr ;; 5|05) clear; cek-vme; pr ;; 6|06) clear; check-vme; pr ;;
        7|07) clear; change-vmess-qouta; pr ;; 8|08) clear; read -p "1)Lock 2)Unlock: " u; [ "$u" = "1" ] && lock-vm || unlock-vm; pr ;;
        9|09) clear; add-vle; pr ;; 10) clear; trial-vle; pr ;; 11) clear; del-vle; pr ;;
        12) clear; renew-vle; pr ;; 13) clear; check-vle; pr ;; 14) clear; change-vless-qouta; pr ;;
        15) clear; read -p "1)Lock 2)Unlock: " u; [ "$u" = "1" ] && lock-vl || unlock-vl; pr ;;
        16) clear; member-vme; pr ;; 17|0|00) clear; exit 0 ;;
    esac
done
EOF

# 6. SUB-MENU TROJAN
cat << 'EOF' > /usr/local/sbin/m-tro
#!/bin/bash
G='\033[1;32m'; Y='\033[1;33m'; C='\033[1;36m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
SB="/usr/local/sbin/sanggar-box"; pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear; $SB top "TROJAN XRAY" "SANGGAR PREMIUM MANAGER"
    $SB row "[01]" "Create Trojan" "[07]" "Edit Quota"
    $SB row "[02]" "Trial Trojan"  "[08]" "Edit Limit IP"
    $SB row "[03]" "Delete Trojan" "[09]" "Lock Trojan"
    $SB row "[04]" "Renew Trojan"  "[10]" "Unlock Trojan"
    $SB row "[05]" "Check Login"   "[11]" "List Member"
    $SB row "[06]" "Detail Trojan" "[12]" "Menu Utama"
    $SB bot "[12] Menu Utama" "[00] Keluar"
    echo ""; echo -ne "  ${G}⚡${Y}TROJAN${D}@${C}$(hostname)${W} ❯ Pilih [01-12] : "; read o
    case $o in
        1|01) clear; add-tro; pr ;; 2|02) clear; trial-tro; pr ;; 3|03) clear; del-tro; pr ;;
        4|04) clear; renew-tro; pr ;; 5|05) clear; cek-tro; pr ;; 6|06) clear; check-tro; pr ;;
        7|07) clear; trojan-qouta; pr ;; 8|08) clear; ganti-ip-trojan; pr ;; 9|09) clear; lock-tr; pr ;;
        10) clear; unlock-tr; pr ;; 11) clear; member-tro; pr ;; 12|0|00) clear; exit 0 ;;
    esac
done
EOF

# 7. SUB-MENU SHADOWSOCKS-R
cat << 'EOF' > /usr/local/sbin/m-ssr
#!/bin/bash
G='\033[1;32m'; Y='\033[1;33m'; C='\033[1;36m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
SB="/usr/local/sbin/sanggar-box"; pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear; $SB top "SHADOWSOCKS-R" "SANGGAR PREMIUM MANAGER"
    $SB row "[01]" "Create SSR" "[04]" "Renew SSR"
    $SB row "[02]" "Trial SSR"  "[05]" "Check Login"
    $SB row "[03]" "Delete SSR" "[06]" "List Member"
    $SB bot "[07] Menu Utama" "[00] Keluar"
    echo ""; echo -ne "  ${G}⚡${Y}SSR${D}@${C}$(hostname)${W} ❯ Pilih [01-07] : "; read o
    case $o in
        1|01) clear; add-ssr; pr ;; 2|02) clear; trial-ssr; pr ;; 3|03) clear; del-ssr; pr ;;
        4|04) clear; renew-ssr; pr ;; 5|05) clear; cek-ssr; pr ;; 6|06) clear; member-ssr; pr ;;
        7|07|0|00) clear; exit 0 ;;
    esac
done
EOF

# 8. SUB-MENU NOOBZVPN
cat << 'EOF' > /usr/local/sbin/m-noobz
#!/bin/bash
G='\033[1;32m'; Y='\033[1;33m'; C='\033[1;36m'; W='\033[1;37m'; D='\033[0;90m'; NC='\033[0m'
SB="/usr/local/sbin/sanggar-box"; pr(){ echo ""; read -p "  Tekan Enter..."; }
while true; do
    clear; $SB top "NOOBZVPN PANEL" "SANGGAR PREMIUM MANAGER"
    $SB row "[01]" "Create Account" "[03]" "Delete Account"
    $SB row "[02]" "Trial Account"  "[04]" "Renew Account"
    $SB bot "[05] Menu Utama" "[00] Keluar"
    echo ""; echo -ne "  ${G}⚡${Y}NOOBZ${D}@${C}$(hostname)${W} ❯ Pilih [01-05] : "; read o
    case $o in
        1|01) clear; add-nob; pr ;; 2|02) clear; trial-nob; pr ;; 3|03) clear; del-nob; pr ;;
        4|04) clear; renew-nob; pr ;; 5|05|0|00) clear; exit 0 ;;
    esac
done
EOF

for f in menu m-ssh m-xray m-tro m-ssr m-noobz; do
    chmod +x "/usr/local/sbin/$f"
    [ -f "/usr/bin/$f" ] && cp "/usr/local/sbin/$f" "/usr/bin/$f" && chmod +x "/usr/bin/$f"
done

echo -e "\033[1;32m[OK] SANGGAR PREMIUM UI (10 TEMA + EXPIRY OTOMATIS) BERHASIL TERPASANG!\033[0m"
exec /usr/local/sbin/menu

