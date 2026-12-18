#!/usr/bin/env bash
# CoreX Tunnel — Xray VLESS reverse tunnel (Iran entry <- Kharej exit)
#
# The Kharej (foreign) server dials INTO the Iran server and keeps the
# connection open. User traffic that reaches the Iran server is sent back
# through that connection and leaves from the Kharej server.
#
# Easiest:  bash <(curl -Ls <RAW_URL>)          -> interactive menu
# Scripted: corex iran | kharej --token T | status | token | link | uninstall
#
# License: MIT

set -Eeuo pipefail

VERSION="2.0.0"
# Set this to your repo's raw URL after publishing, so printed commands are one-liners.
RAW_URL="https://raw.githubusercontent.com/kouroxsh/corex-tunnel/main/corex.sh"

STATE_DIR="/etc/corex"
XRAY_CONFIG="/etc/corex/exit.json"
EXIT_UNIT="/etc/systemd/system/corex-exit.service"
SYSCTL_FILE="/etc/sysctl.d/99-corex.conf"
SELF_BIN="/usr/local/bin/corex"
XRAY_INSTALLER="https://github.com/XTLS/Xray-install/raw/main/install-release.sh"
PLACEHOLDER="<YOUR""-USER>"   # split so a search-and-replace of the URL leaves it alone
LOG="/tmp/corex.log"

# ---------- defaults (overridable by flags) ----------
TUNNEL_PORT=8443;  TUNNEL_PORT_SET=0
DIRECTION="reverse"   # reverse: Kharej dials Iran | direct: Iran dials Kharej
LINK="xray"           # xray: VLESS tunnel | ikev2: IPsec tunnel in the kernel (personal use)
TUNNEL_TRANSPORT=xhttp; TUNNEL_PATH=""  # independent of user transport
KHAREJ_IP=""
PANEL=""              # panel mode: auto | marzban | marzneshin | pasarguard | xui
PUBLIC_IP=""
TOKEN=""
DO_TUNE=0
DRY_RUN_DIR=""
XRAY_ZIP=""
PANEL_DETACHED=0
XRAY_BIN="${XRAY_BIN:-}"

# ---------- look & feel ----------
if [[ -t 1 && "${NO_COLOR:-}" == "" ]]; then
  R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; B=$'\e[34m'; M=$'\e[35m'; C=$'\e[36m'
  W=$'\e[97m'; D=$'\e[2m'; BOLD=$'\e[1m'; N=$'\e[0m'
else
  R=""; G=""; Y=""; B=""; M=""; C=""; W=""; D=""; BOLD=""; N=""
fi
TICK="${G}✔${N}"; CROSS="${R}✘${N}"; ARROW="${C}➜${N}"

info() { printf '  %s %s\n' "$ARROW" "$*"; }
ok()   { printf '  %s %s\n' "$TICK" "$*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*" >&2; }
die()  { printf '\n  %s %s%s%s\n\n' "$CROSS" "$R" "$*" "$N" >&2; exit 1; }
# a failure inside $(...) exits quietly; the caller's line reports it once
ERR_TRAP='[[ $BASH_SUBSHELL -gt ${ERR_LEVEL:-0} ]] && exit 1; die "unexpected error at line $LINENO: $BASH_COMMAND (log: $LOG)"'
trap "$ERR_TRAP" ERR

hr()    { printf '  %s%s%s\n' "$D" "──────────────────────────────────────────────────────────" "$N"; }
title() { echo; printf '  %s%s%s\n' "$BOLD$W" "$*" "$N"; hr; }
label() { echo; printf '  %s%s%s\n\n' "$BOLD$C" "$*" "$N"; }

banner() {
  [[ -t 1 ]] && clear 2>/dev/null || true
  printf '%s' "$C"
  cat <<'EOF'

    ┏━╸┏━┓┏━┓┏━╸╻ ╻
    ┃  ┃ ┃┣┳┛┣╸ ┏╋┛
    ┗━╸┗━┛╹┗╸┗━╸╹ ╹
EOF
  printf '%s' "$N"
  printf '    %sCoreX Tunnel%s %s·%s %sIran ⇠ Kharej%s %s· v%s%s\n' \
    "$BOLD" "$N" "$D" "$N" "$M" "$N" "$D" "$VERSION" "$N"
  hr
}

# spinner for long external commands: run_step "label" cmd args...
run_step() {
  local msg="$1"; shift
  if [[ -t 1 ]]; then
    local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) i=0
    ( "$@" ) >>"$LOG" 2>&1 &
    local pid=$!
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r  %s%s%s %s' "$C" "${frames[i % 10]}" "$N" "$msg"; i=$((i + 1)); sleep 0.1
    done
    if wait "$pid"; then printf '\r\e[K  %s %s\n' "$TICK" "$msg"
    else
      printf '\r\e[K  %s %s\n' "$CROSS" "$msg"
      printf '%s' "$D"; tail -n 12 "$LOG" | sed 's/^/      /'; printf '%s' "$N"
      die "step failed — full log: $LOG"
    fi
  else
    "$@" >>"$LOG" 2>&1 || die "$msg failed — full log: $LOG"
    ok "$msg"
  fi
}

usage() {
  cat <<EOF

  ${BOLD}CoreX Tunnel $VERSION${N} — Xray tunnel, Iran entry ⇄ Kharej exit (reverse or direct)

  ${BOLD}Easiest:${N} run with no arguments for the interactive menu.

  ${BOLD}Commands${N}
    iran                 set up the Iran (entry) server, prints a token
    kharej --token T     set up the Kharej (exit) server with that token
    status               show transport state (not a user traffic test)
    token                print the Kharej command again   (Iran)
    panel-snippet        print tunnel-only integration settings (Iran)
    uninstall [--panel-detached]   remove CoreX-owned tunnel only

  ${BOLD}Options for iran${N}
    --direct --kharej-ip IP   direct tunnel: Iran connects to Kharej (default: reverse)
    --ikev2                   IKEv2/IPsec tunnel instead of Xray (personal use, see below)
    --panel NAME              marzban | marzneshin | pasarguard | xui  (default: auto-detect)
    --tunnel-port N           tunnel port (on Iran; on Kharej if --direct) (default 8443)
    --tunnel-transport xhttp|grpc|mkcp   inter-server transport (default xhttp, mKCP uses UDP)
    --public-ip IP            Iran IP for the token (auto-detected)

  ${BOLD}Common${N}
    --tune            opt in to host-wide BBR / TCP tuning (off by default)
    --no-tune         keep existing host networking settings
    --xray-zip FILE   install Xray from a local zip (GitHub blocked)
    --dry-run DIR     only write config + state into DIR, change nothing

  ${BOLD}IKEv2 tunnel${N}
    The link between the servers runs in the Linux kernel (strongSwan), so it is fast
    and light on CPU. But IKE and ESP are easy for filtering systems to recognize.
    Recommended for personal use, not for selling to many users. Users still connect
    to Xray on the Iran server as usual.

EOF
}

# ---------- arg parsing ----------
CMD="${1:-menu}"; shift || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tunnel-port) TUNNEL_PORT="${2:?}"; TUNNEL_PORT_SET=1; shift 2 ;;
    --tunnel-transport) TUNNEL_TRANSPORT="${2:?}"; shift 2 ;;
    --mode)        [[ "${2:?}" == panel ]] || die "standalone mode removed; existing panel required"; shift 2 ;;
    --panel)       PANEL="${2:?}"; shift 2 ;;
    --public-ip)   PUBLIC_IP="${2:?}"; shift 2 ;;
    --direct)      DIRECTION=direct; shift ;;
    --ikev2)       LINK=ikev2; shift ;;
    --kharej-ip)   KHAREJ_IP="${2:?}"; DIRECTION=direct; shift 2 ;;
    --token)       TOKEN="${2:?}"; shift 2 ;;
    --tune)        DO_TUNE=1; shift ;;
    --no-tune)     DO_TUNE=0; shift ;;
    --xray-zip)    XRAY_ZIP="${2:?}"; shift 2 ;;
    --dry-run)     DRY_RUN_DIR="${2:?}"; shift 2 ;;
    --panel-detached) PANEL_DETACHED=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) die "unknown option: $1 (see: corex help)" ;;
  esac
done

if [[ -n "$DRY_RUN_DIR" ]]; then
  mkdir -p "$DRY_RUN_DIR"
  STATE_DIR="$DRY_RUN_DIR"
  XRAY_CONFIG="$DRY_RUN_DIR/exit.json"
  LOG="$DRY_RUN_DIR/install.log"
else
  LOG="/var/log/corex.log"
  [[ $EUID -eq 0 ]] || LOG="/tmp/corex.log"
fi
STATE_FILE="$STATE_DIR/corex.env"
dry() { [[ -n "$DRY_RUN_DIR" ]]; }

# how to call this script again (shown in hints)
self_cmd() {
  if [[ -x "$SELF_BIN" ]] && ! dry; then echo "corex"
  elif [[ "$RAW_URL" != *"$PLACEHOLDER"* ]]; then echo "bash <(curl -Ls $RAW_URL)"
  else echo "bash corex.sh"; fi
}
# command for the Kharej server: it does not have the script yet
remote_cmd() {
  if [[ "$RAW_URL" != *"$PLACEHOLDER"* ]]; then echo "bash <(curl -Ls $RAW_URL)"
  else echo "bash corex.sh"; fi
}

# ---------- validation ----------
is_port() { [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 65535 )); }
is_ipv4() {
  [[ "$1" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  local o; for o in "${BASH_REMATCH[@]:1}"; do (( 10#$o <= 255 )) || return 1; done
}
validate_common() {
  is_port "$TUNNEL_PORT" || die "invalid tunnel port: $TUNNEL_PORT"
  case "$TUNNEL_TRANSPORT" in xhttp|grpc|mkcp) ;; *) die "invalid inter-server transport (choose xhttp, grpc, mkcp)" ;; esac
  case "$LINK" in xray|ikev2) ;; *) die "invalid tunnel type: $LINK (xray, ikev2)" ;; esac
}
need_root() { dry || [[ $EUID -eq 0 ]] || die "please run as root:  sudo -i  then run the command again"; }

port_in_use() {
  dry && return 1
  command -v ss >/dev/null || return 1
  ss -Hltn "sport = :$1" 2>/dev/null | grep -q .
}
tunnel_is_udp() { [[ "$LINK" == xray && "$TUNNEL_TRANSPORT" == mkcp ]]; }
tunnel_port_in_use() {
  if tunnel_is_udp; then
    dry && return 1
    ss -Hlun "sport = :$1" 2>/dev/null | grep -q .
  else port_in_use "$1"; fi
}
wait_port() {
  local i; for (( i=0; i<$2; i++ )); do tunnel_port_in_use "$1" && return 0; sleep 1; done; return 1
}
open_tunnel_firewall() {
  if tunnel_is_udp; then open_firewall_udp "$1"; else open_firewall "$1"; fi
}
next_free_tunnel_port() {
  local p="$1"
  while tunnel_port_in_use "$p"; do p=$((p + 1)); (( p <= 65535 )) || die "no free tunnel port"; done
  echo "$p"
}
# ---------- system setup ----------
pkg_install() {
  if command -v apt-get >/dev/null; then
    DEBIAN_FRONTEND=noninteractive apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@"
  elif command -v dnf >/dev/null; then dnf install -y -q "$@"
  elif command -v yum >/dev/null; then yum install -y -q "$@"
  else return 1; fi
}

install_deps() {
  dry && return 0
  local missing=() b
  for b in curl unzip openssl ss base64; do command -v "$b" >/dev/null || missing+=("$b"); done
  if [[ ${#missing[@]} -gt 0 ]]; then
    command -v apt-get >/dev/null || command -v dnf >/dev/null || command -v yum >/dev/null \
      || die "unsupported distro: install ${missing[*]} manually"
    local pkgs=(curl unzip openssl coreutils)
    if command -v apt-get >/dev/null; then pkgs+=(iproute2); else pkgs+=(iproute); fi
    run_step "Installing dependencies" pkg_install "${pkgs[@]}"
  fi

}

find_xray() {
  if [[ -n "$XRAY_BIN" && -x "$XRAY_BIN" ]]; then return 0; fi
  if command -v xray >/dev/null; then XRAY_BIN="$(command -v xray)"; return 0; fi
  if [[ -x /usr/local/bin/xray ]]; then XRAY_BIN=/usr/local/bin/xray; return 0; fi
  local f   # x-ui / 3x-ui bundled binary (used by panel mode)
  for f in /usr/local/x-ui/bin/xray-linux-*; do
    if [[ -x "$f" ]]; then XRAY_BIN="$f"; return 0; fi
  done
  return 1
}

xray_installer() {
  local tmp; tmp="$(mktemp)"
  curl -fsSL --max-time 90 -o "$tmp" "$XRAY_INSTALLER"
  if [[ -n "$XRAY_ZIP" ]]; then bash "$tmp" install --local "$XRAY_ZIP"
  else bash "$tmp" install; fi
  rm -f "$tmp"
}

install_exit_xray() {
  if find_xray; then return 0; fi
  dry && die "dry-run needs an existing Xray binary (set XRAY_BIN=/path/to/xray)"
  systemctl cat xray.service >/dev/null 2>&1 && die "existing Xray service without a usable binary; repair it yourself first"
  [[ -z "$XRAY_ZIP" || -f "$XRAY_ZIP" ]] || die "zip not found: $XRAY_ZIP"
  run_step "Installing Xray for the tunnel exit" xray_installer
  XRAY_BIN=/usr/local/bin/xray
  [[ -x "$XRAY_BIN" ]] || die "Xray install failed (log: $LOG)"
  # Stop only the default service just created by this installation.
  systemctl disable --now xray.service >/dev/null 2>&1 || true
}

apply_sysctl() {
  modprobe tcp_bbr 2>/dev/null || true
  cat > "$SYSCTL_FILE" <<'EOF'
# written by corex
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_notsent_lowat = 131072
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.core.somaxconn = 65535
net.core.netdev_max_backlog = 16384
net.ipv4.tcp_max_syn_backlog = 8192
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
EOF
  sysctl --system >/dev/null 2>&1 || true
  local dev; dev="$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}')"
  if [[ -n "$dev" ]]; then tc qdisc replace dev "$dev" root fq 2>/dev/null || true; fi
}
tune_network() {
  [[ $DO_TUNE -eq 1 ]] || return 0
  dry && return 0
  apply_sysctl >>"$LOG" 2>&1
  if [[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" == bbr ]]; then
    ok "Network tuned ${D}(BBR + larger TCP buffers)${N}"
  else
    warn "BBR is not available on this kernel (tuning partly applied)"
  fi
}

open_firewall() {
  dry && return 0
  local p
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    for p in "$@"; do ufw allow "$p/tcp" >/dev/null; done
    ok "Firewall (ufw): opened ${*}"
  elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    for p in "$@"; do firewall-cmd -q --permanent --add-port="$p/tcp"; done
    firewall-cmd -q --reload
    ok "Firewall (firewalld): opened ${*}"
  fi
}

apply_exit_config() {
  local new="$1"
  if ! "$XRAY_BIN" run -test -config "$new" >>"$LOG" 2>&1; then
    rm -f "$new"; die "generated tunnel exit config is invalid (log: $LOG)"
  fi
  install -m 600 "$new" "$XRAY_CONFIG"; rm -f "$new"
  if dry; then ok "dry-run: wrote $XRAY_CONFIG"; return 0; fi
  cat > "$EXIT_UNIT" <<EOF
[Unit]
Description=CoreX dedicated tunnel exit (not a user proxy)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
DynamicUser=yes
LoadCredential=exit.json:$XRAY_CONFIG
ExecStart="$XRAY_BIN" run -config \${CREDENTIALS_DIRECTORY}/exit.json
Restart=on-failure
RestartSec=3
NoNewPrivileges=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable --now corex-exit.service
  sleep 2
  systemctl is-active --quiet corex-exit.service || die "CoreX exit service failed (journalctl -u corex-exit)"
  ok "CoreX tunnel exit running in its own service"
}

install_self() {
  dry && return 0
  local src="${BASH_SOURCE[0]:-}"
  if [[ -f "$src" && "$src" != /dev/* && "$src" != /proc/* ]]; then
    [[ "$(readlink -f "$src")" == "$SELF_BIN" ]] || install -m 755 "$src" "$SELF_BIN"
  elif [[ "$RAW_URL" != *"$PLACEHOLDER"* ]]; then
    local tmp; tmp="$(mktemp)"
    if curl -fsSL --max-time 30 -o "$tmp" "$RAW_URL"; then install -m 755 "$tmp" "$SELF_BIN"; fi
    rm -f "$tmp"
  fi
  return 0
}

# ---------- IKEv2 tunnel (strongSwan, route-based with an XFRM interface) ----------
# Iran's Xray sends user traffic from 10.88.0.1; a policy route puts it into corex0,
# the kernel encrypts it to Kharej, and Kharej NATs it out to the internet.
IKE_IF="corex0"; IKE_IFID=136; IKE_TABLE=188; IKE_PREF=3188
IKE_IRAN_ADDR="10.88.0.1"; IKE_KHAREJ_ADDR="10.88.0.2"
IKE_NET_BIN="/usr/local/sbin/corex-ike-net"
IKE_NET_UNIT="/etc/systemd/system/corex-ike-net.service"
IKE_CHECK_UNIT="/etc/systemd/system/corex-ike-check"   # .service + .timer, initiator only
IKE_PERSONAL_NOTE="IKEv2 is easy for filtering systems to recognize: use it for personal use, not for selling to many users."

swan_dir() {
  if dry; then echo "$STATE_DIR"; return; fi
  if [[ -d /etc/swanctl ]]; then echo /etc/swanctl; elif [[ -d /etc/strongswan/swanctl ]]; then echo /etc/strongswan/swanctl
  else echo /etc/swanctl; fi
}
swan_conf() { if dry; then echo "$STATE_DIR/swanctl-corex.conf"; else echo "$(swan_dir)/conf.d/corex.conf"; fi; }
swan_svc() {
  local u
  for u in strongswan strongswan-swanctl; do
    systemctl cat "$u.service" >/dev/null 2>&1 && { echo "$u"; return 0; }
  done
  echo strongswan
}

install_strongswan() {
  dry && return 0
  if command -v swanctl >/dev/null && systemctl cat "$(swan_svc).service" >/dev/null 2>&1 && command -v iptables >/dev/null; then
    ok "strongSwan already installed"; return 0
  fi
  if command -v apt-get >/dev/null; then
    run_step "Installing strongSwan" pkg_install strongswan-swanctl charon-systemd iptables
  else
    run_step "Installing strongSwan" pkg_install strongswan iptables \
      || die "could not install strongSwan (on RHEL-like systems enable EPEL first)"
  fi
  command -v swanctl >/dev/null || die "strongSwan install failed (log: $LOG)"
}

# 1 if this server starts the IKE connection
ike_initiator() { [[ ( "$ROLE" == iran && "$DIRECTION" == direct ) || ( "$ROLE" == kharej && "$DIRECTION" == reverse ) ]]; }

ike_conf() {
  local my_id peer_id lts rts raddr start dpd extra=""
  if [[ "$ROLE" == iran ]]; then
    my_id=@corex-iran; peer_id=@corex-kharej; lts="$IKE_IRAN_ADDR/32"; rts=0.0.0.0/0
    if [[ "$DIRECTION" == direct ]]; then raddr="$KHAREJ_IP"; else raddr=%any; fi
  else
    my_id=@corex-kharej; peer_id=@corex-iran; lts=0.0.0.0/0; rts="$IKE_IRAN_ADDR/32"; raddr="$IRAN_IP"
  fi
  if ike_initiator; then start=start; dpd=restart; extra=$'\n    keyingtries = 0'
  else start=none; dpd=clear; fi
  cat <<EOF
# written by corex — IKEv2 tunnel between the Iran and Kharej servers
connections {
  corex {
    version = 2
    remote_addrs = $raddr
    proposals = aes128gcm16-prfsha256-ecp256,aes256gcm16-prfsha384-ecp384,aes256-sha256-modp2048,default
    encap = yes
    dpd_delay = 10s
    unique = replace$extra
    local {
      auth = psk
      id = $my_id
    }
    remote {
      auth = psk
      id = $peer_id
    }
    children {
      corex {
        local_ts = $lts
        remote_ts = $rts
        esp_proposals = aes128gcm16,aes256gcm16,aes256-sha256,default
        if_id_in = $IKE_IFID
        if_id_out = $IKE_IFID
        start_action = $start
        close_action = $start
        dpd_action = $dpd
      }
    }
  }
}
secrets {
  ike-corex {
    id-iran = @corex-iran
    id-kharej = @corex-kharej
    secret = 0x$IKE_PSK
  }
}
EOF
}

# the XFRM interface, routes and (Kharej) NAT; run by a systemd unit at boot
ike_net_script() {
  cat <<EOF
#!/bin/sh
# written by corex — network side of the IKEv2 tunnel ($ROLE)
IF=$IKE_IF; IFID=$IKE_IFID
wan() { ip -4 route show default | awk '{for(i=1;i<NF;i++) if(\$i=="dev"){print \$(i+1); exit}}'; }
case "\$1" in
  check)   # reconnect if the tunnel is down (the other side may not have been ready)
    swanctl --list-sas --ike corex 2>/dev/null | grep -q INSTALLED || swanctl --initiate --child corex --timeout 20 >/dev/null 2>&1
    exit 0
    ;;
  up)
    set -e
    modprobe xfrm_interface 2>/dev/null || true
    # at boot the default route may come a little later than network-online
    i=0; WAN=\$(wan); while [ -z "\$WAN" ] && [ \$i -lt 30 ]; do sleep 1; i=\$((i + 1)); WAN=\$(wan); done
    ip link del \$IF 2>/dev/null || true
    if [ -n "\$WAN" ]; then ip link add \$IF type xfrm dev "\$WAN" if_id \$IFID
    else ip link add \$IF type xfrm if_id \$IFID; fi
    ip link set \$IF mtu 1400 up
    sysctl -qw net.ipv4.conf.\$IF.rp_filter=2
EOF
  if [[ "$ROLE" == iran ]]; then
    cat <<EOF
    ip addr add $IKE_IRAN_ADDR/32 dev \$IF
    ip route replace default dev \$IF table $IKE_TABLE
    ip rule del pref $IKE_PREF 2>/dev/null || true
    ip rule add pref $IKE_PREF from $IKE_IRAN_ADDR lookup $IKE_TABLE
    ;;
  down)
    ip rule del pref $IKE_PREF 2>/dev/null || true
    ip route flush table $IKE_TABLE 2>/dev/null || true
    ip link del \$IF 2>/dev/null || true
    ;;
esac
EOF
  else
    cat <<EOF
    ip addr add $IKE_KHAREJ_ADDR/32 dev \$IF
    ip route replace $IKE_IRAN_ADDR/32 dev \$IF
    sysctl -qw net.ipv4.ip_forward=1
    iptables -t nat -C POSTROUTING -s $IKE_IRAN_ADDR/32 ! -o \$IF -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -s $IKE_IRAN_ADDR/32 ! -o \$IF -j MASQUERADE
    for d in -i -o; do
      iptables -C FORWARD \$d \$IF -j ACCEPT 2>/dev/null || iptables -I FORWARD \$d \$IF -j ACCEPT
      iptables -t mangle -C FORWARD \$d \$IF -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || iptables -t mangle -A FORWARD \$d \$IF -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    done
    ;;
  down)
    iptables -t nat -D POSTROUTING -s $IKE_IRAN_ADDR/32 ! -o \$IF -j MASQUERADE 2>/dev/null || true
    for d in -i -o; do
      iptables -D FORWARD \$d \$IF -j ACCEPT 2>/dev/null || true
      iptables -t mangle -D FORWARD \$d \$IF -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
    done
    ip link del \$IF 2>/dev/null || true
    ;;
esac
EOF
  fi
}

ike_setup() {
  if dry; then
    ike_conf > "$(swan_conf)"; ike_net_script > "$STATE_DIR/corex-ike-net"
    ok "dry-run: wrote $(swan_conf) and $STATE_DIR/corex-ike-net"; return 0
  fi
  local conf; conf="$(swan_conf)"
  mkdir -p "${conf%/*}"
  ( umask 077; ike_conf > "$conf" )
  ike_net_script > "$IKE_NET_BIN"; chmod 755 "$IKE_NET_BIN"
  cat > "$IKE_NET_UNIT" <<EOF
[Unit]
Description=CoreX IKEv2 tunnel interface
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$IKE_NET_BIN up
ExecStop=$IKE_NET_BIN down
[Install]
WantedBy=multi-user.target
EOF
  if ike_initiator; then
    printf '[Unit]\nDescription=CoreX IKEv2 tunnel reconnect\n[Service]\nType=oneshot\nExecStart=%s check\n' "$IKE_NET_BIN" > "$IKE_CHECK_UNIT.service"
    printf '[Unit]\nDescription=CoreX IKEv2 tunnel reconnect\n[Timer]\nOnBootSec=30s\nOnUnitActiveSec=20s\n[Install]\nWantedBy=timers.target\n' > "$IKE_CHECK_UNIT.timer"
  fi
  systemctl daemon-reload
  if ike_initiator; then systemctl enable --now corex-ike-check.timer >/dev/null 2>&1 || true; fi
  systemctl enable corex-ike-net >/dev/null 2>&1 || true
  systemctl restart corex-ike-net || die "could not create the $IKE_IF interface (log: journalctl -u corex-ike-net)"
  local svc; svc="$(swan_svc)"
  systemctl enable "$svc" >/dev/null 2>&1 || true
  if systemctl is-active --quiet "$svc"; then
    swanctl --load-all >>"$LOG" 2>&1 || die "strongSwan rejected the tunnel config (log: $LOG)"
  else
    systemctl restart "$svc" || die "strongSwan failed to start (journalctl -u $svc)"
    sleep 2
  fi
  ok "IKEv2 tunnel configured ${D}($IKE_IF · $(ike_initiator && echo "this server connects" || echo "waiting for the other server"))${N}"
}

ike_is_up() { swanctl --list-sas --ike corex 2>/dev/null | grep -q 'INSTALLED'; }

ike_wait() {  # ike_wait SECONDS
  local i frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  ike_initiator && swanctl --initiate --child corex --timeout "$1" >>"$LOG" 2>&1 &
  for (( i = 0; i < $1 * 5; i++ )); do
    ike_is_up && { [[ -t 1 ]] && printf '\r\e[K'; return 0; }
    [[ -t 1 ]] && printf '\r  %s%s%s Waiting for the IKEv2 tunnel ...' "$C" "${frames[i % 10]}" "$N"
    sleep 0.2
  done
  [[ -t 1 ]] && printf '\r\e[K'
  return 1
}

ike_status() {
  local sa peer bytes
  sa="$(swanctl --list-sas --ike corex 2>/dev/null || true)"
  if grep -q INSTALLED <<<"$sa"; then
    peer="$(grep -oE "remote '[^']+' @ [0-9.]+" <<<"$sa" | head -1 | awk '{print $NF}')"
    bytes="$(awk '$1=="in"||$1=="out"{for(k=2;k<=NF;k++) if($k ~ /^bytes,?$/){t[$1]+=$(k-1); break}}
      END{printf "in %.1f MB · out %.1f MB", t["in"]/1048576, t["out"]/1048576}' <<<"$sa")"
    ok "IKEv2 tunnel is up ${D}(peer $peer · $bytes)${N}"
  elif grep -q ESTABLISHED <<<"$sa"; then
    printf '  %s IKEv2 connected, but the tunnel is not installed yet\n' "$CROSS"
  else
    printf '  %s IKEv2 tunnel is DOWN  %s(journalctl -u %s -n 30)%s\n' "$CROSS" "$D" "$(swan_svc)" "$N"
    if ike_initiator; then
      printf '    %sUDP 500 and 4500 must be open on the other server, and the route must allow IPsec.%s\n' "$D" "$N"
    fi
  fi
  ip link show "$IKE_IF" >/dev/null 2>&1 || printf '  %s interface %s is missing  %s(systemctl restart corex-ike-net)%s\n' "$CROSS" "$IKE_IF" "$D" "$N"
}

ike_remove() {
  dry && return 0
  systemctl disable --now corex-ike-check.timer >/dev/null 2>&1 || true
  rm -f "$(swan_conf)"
  swanctl --terminate --ike corex --force >>"$LOG" 2>&1 || true
  if systemctl is-active --quiet "$(swan_svc)"; then
    swanctl --load-conns >>"$LOG" 2>&1 || true
    swanctl --load-creds --clear >>"$LOG" 2>&1 || true
  fi
  systemctl disable --now corex-ike-net >/dev/null 2>&1 || true
  rm -f "$IKE_NET_UNIT" "$IKE_NET_BIN" "$IKE_CHECK_UNIT.service" "$IKE_CHECK_UNIT.timer"
  systemctl daemon-reload
  ok "Removed the IKEv2 tunnel ${D}(strongSwan itself is left installed)${N}"
}

open_firewall_udp() {
  dry && return 0
  local p
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    for p in "$@"; do ufw allow "$p/udp" >/dev/null; done
    ok "Firewall (ufw): opened UDP ${*}"
  elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    for p in "$@"; do firewall-cmd -q --permanent --add-port="$p/udp"; done
    firewall-cmd -q --reload
    ok "Firewall (firewalld): opened UDP ${*}"
  fi
}

# ---------- panels: Marzban / Marzneshin / PasarGuard / x-ui ----------
MIN_XRAY="25.10.15"        # first Xray with the VLESS reverse proxy
PANEL_CT=""; PANEL_XRAY=""; PANEL_CFG=""; PANEL_CFG_IN=""; PANEL_DIR=""; PANEL_ENV=""; NO_XRAY=0


panel_name() {
  case "$1" in
    marzban) echo Marzban ;; marzneshin) echo Marzneshin ;; pasarguard) echo PasarGuard ;;
    xui) echo "3x-ui / x-ui" ;; *) echo "$1" ;;
  esac
}
have_docker() { command -v docker >/dev/null && docker info >/dev/null 2>&1; }
ct_by_image() {  # first running container whose image matches the regex
  docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk -v p="$1" '$2 ~ p {print $1; exit}'
}
ct_env() {       # ct_env CONTAINER VAR
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null \
    | sed -n "s/^$2=//p" | head -1 | tr -d "\"'"
}
ct_label() { docker inspect -f "{{index .Config.Labels \"$2\"}}" "$1" 2>/dev/null; }
host_path() {    # host_path CONTAINER PATH-IN-CONTAINER -> path on this server
  local src dst
  while read -r src dst; do
    [[ -n "$dst" ]] || continue
    if [[ "$2" == "$dst" || "$2" == "$dst/"* ]]; then echo "$src${2#"$dst"}"; return 0; fi
  done < <(docker inspect -f '{{range .Mounts}}{{.Source}} {{.Destination}}{{println}}{{end}}' "$1")
  return 1
}
dc() { if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi; }

RE_MARZBAN='(^|/)marzban(:|$)'
RE_MARZNODE='marznode'
RE_PG_NODE='pasarguard/node'
RE_PG_PANEL='pasarguard/panel'

detect_panel() {
  [[ "${PANEL:-auto}" != auto ]] && return 0
  PANEL=""
  if have_docker; then
    if   [[ -n "$(ct_by_image "$RE_MARZBAN")" ]]; then PANEL=marzban
    elif [[ -n "$(ct_by_image "$RE_MARZNODE")" ]]; then PANEL=marzneshin
    elif [[ -n "$(ct_by_image "$RE_PG_NODE")$(ct_by_image "$RE_PG_PANEL")" ]]; then PANEL=pasarguard
    fi
  fi
  [[ -z "$PANEL" && -d /usr/local/x-ui ]] && PANEL=xui
  [[ -n "$PANEL" ]] || die "no supported panel found on this server (Marzban, Marzneshin, PasarGuard, 3x-ui/x-ui).
      Install and configure a supported panel before running CoreX."
}

# run the panel's own Xray (inside its container when it has one)
xr() { if [[ -n "$PANEL_CT" ]]; then docker exec "$PANEL_CT" "$PANEL_XRAY" "$@"; else "$XRAY_BIN" "$@"; fi; }
ver_ge() { [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" == "$2" ]]; }

# find the panel's container, config file and Xray binary
panel_locate() {
  local inner
  if dry; then
    case "$PANEL" in marzban|marzneshin|pasarguard|xui) ;; *) die "dry-run requires explicit --panel NAME";; esac
    find_xray || die "dry-run needs an Xray binary (set XRAY_BIN=/path/to/xray)"
    return 0
  fi
  case "$PANEL" in
    marzban|marzneshin)
      have_docker || die "$(panel_name "$PANEL") runs in Docker, but Docker is not reachable"
      if [[ "$PANEL" == marzban ]]; then
        PANEL_CT="$(ct_by_image "$RE_MARZBAN")"; inner="$(ct_env "$PANEL_CT" XRAY_JSON)"
        [[ "$inner" == /* ]] || inner=/var/lib/marzban/xray_config.json
      else
        PANEL_CT="$(ct_by_image "$RE_MARZNODE")"; inner="$(ct_env "$PANEL_CT" XRAY_CONFIG_PATH)"
        [[ "$inner" == /* ]] || inner=/var/lib/marznode/xray_config.json
      fi
      [[ -n "$PANEL_CT" ]] || die "$(panel_name "$PANEL") container is not running"
      PANEL_XRAY="$(ct_env "$PANEL_CT" XRAY_EXECUTABLE_PATH)"; PANEL_XRAY="${PANEL_XRAY:-/usr/local/bin/xray}"
      PANEL_CFG_IN="$inner"
      PANEL_CFG="$(host_path "$PANEL_CT" "$inner" || true)"
      PANEL_DIR="$(ct_label "$PANEL_CT" com.docker.compose.project.working_dir)"
      [[ "$PANEL" == marzban && -n "$PANEL_DIR" ]] && PANEL_ENV="$PANEL_DIR/.env"
      ;;
    pasarguard)
      have_docker || die "PasarGuard not found in Docker"
      PANEL_CT="$(ct_by_image "$RE_PG_NODE")"
      if [[ -n "$PANEL_CT" ]]; then PANEL_XRAY=/usr/local/bin/xray; elif [[ -n "$(ct_by_image "$RE_PG_PANEL")" ]]; then NO_XRAY=1; else die "PasarGuard not found"; fi
      ;;
    xui)
      [[ -d /usr/local/x-ui ]] || systemctl cat x-ui.service >/dev/null 2>&1 || die "x-ui not found on this server"
      find_xray || die "no Xray found for x-ui — set XRAY_BIN=/path/to/xray"
      ;;
    *) die "unknown panel: $PANEL (marzban, marzneshin, pasarguard, xui)" ;;
  esac
  if [[ $NO_XRAY -eq 1 ]]; then
    ok "Found $(panel_name "$PANEL") ${D}(no node on this server · keys made with openssl)${N}"; return 0
  fi
  local v; v="$(xr version 2>/dev/null | awk 'NR==1{print $2}')"
  [[ -n "$v" ]] || die "could not run the panel's Xray ($PANEL_XRAY)"
  ok "Found $(panel_name "$PANEL") ${D}(Xray $v${PANEL_CT:+ · container $PANEL_CT})${N}"
  if [[ "$LINK" != ikev2 ]] && ! ver_ge "$v" "$MIN_XRAY"; then
    local how="update the Xray core of your panel"
    [[ "$PANEL" == xui ]] && how="panel → Xray version → switch to the latest"
    die "your panel's Xray is $v — the tunnel needs $MIN_XRAY or newer.
      To fix it, $how — then run this again."
  fi
}

# ---------- keys / state ----------
b64url() { base64 -w0 | tr '+/' '-_' | tr -d '='; }
gen_uuid() { if [[ $NO_XRAY -eq 1 ]]; then cat /proc/sys/kernel/random/uuid; else xr uuid; fi; }
# sets VLESS_DEC / VLESS_ENC from `xray vlessenc` (first pair = X25519)
gen_vlessenc() {
  if [[ $NO_XRAY -eq 1 ]]; then   # same X25519 key format, made with openssl
    local k; k="$(openssl genpkey -algorithm X25519 2>/dev/null)" || die "openssl has no X25519 support"
    VLESS_DEC="mlkem768x25519plus.native.600s.$(openssl pkey -outform DER <<<"$k" | tail -c 32 | b64url)"
    VLESS_ENC="mlkem768x25519plus.native.0rtt.$(openssl pkey -pubout -outform DER <<<"$k" | tail -c 32 | b64url)"
    return 0
  fi
  local out; out="$(xr vlessenc)" || die "this Xray has no 'vlessenc' (too old) — update Xray"
  VLESS_DEC="$(grep -oE '"decryption": *"[^"]+"' <<<"$out" | head -1 | cut -d'"' -f4)"
  VLESS_ENC="$(grep -oE '"encryption": *"[^"]+"' <<<"$out" | head -1 | cut -d'"' -f4)"
  [[ -n "$VLESS_DEC" && -n "$VLESS_ENC" ]] || die "could not parse 'xray vlessenc' output"
}

save_state() {
  mkdir -p "$STATE_DIR"; chmod 700 "$STATE_DIR"
  local tmp k; tmp="$(mktemp)"
  {
    echo "# CoreX Tunnel state — contains secrets, keep private"
    for k in "$@"; do printf '%s=%q\n' "$k" "${!k}"; done
  } > "$tmp"
  install -m 600 "$tmp" "$STATE_FILE"; rm -f "$tmp"
}
load_state() {
  [[ -f "$STATE_FILE" ]] || die "CoreX Tunnel is not set up on this server yet"
  # shellcheck disable=SC1090
  TUNNEL_TRANSPORT=""; TUNNEL_PATH=""
  source "$STATE_FILE"
}

detect_ip() {
  local ip="" u
  for u in https://api.ipify.org https://ifconfig.me https://icanhazip.com; do
    ip="$(curl -4 -fsS --max-time 6 "$u" 2>/dev/null | tr -d '[:space:]' || true)"
    is_ipv4 "$ip" && { echo "$ip"; return 0; }
  done
  ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}'
}

# cx2 reverse: r|IRAN-IP|port|uuid|encryption|transport|path
# cx2 direct:  d|KHAREJ-IP|port|uuid|decryption|transport|path
# ikev2:   i|r-or-d|IRAN-IP|KHAREJ-IP|psk     (KHAREJ-IP empty when reverse)
make_token() {
  if [[ "${LINK:-xray}" == ikev2 ]]; then
    printf 'cx1:%s' "$(printf 'i|%s|%s|%s|%s' "${DIRECTION:0:1}" "$PUBLIC_IP" "$KHAREJ_IP" "$IKE_PSK" | base64 -w0)"
  elif [[ "${DIRECTION:-reverse}" == direct ]]; then
    require_new_transport
    printf 'cx2:%s' "$(printf 'd|%s|%s|%s|%s|%s|%s' "$KHAREJ_IP" "$TUNNEL_PORT" "$TUNNEL_UUID" "$TUNNEL_DEC" "$TUNNEL_TRANSPORT" "$TUNNEL_PATH" | base64 -w0)"
  else
    require_new_transport
    printf 'cx2:%s' "$(printf 'r|%s|%s|%s|%s|%s|%s' "$PUBLIC_IP" "$TUNNEL_PORT" "$TUNNEL_UUID" "$TUNNEL_ENC" "$TUNNEL_TRANSPORT" "$TUNNEL_PATH" | base64 -w0)"
  fi
}

# ---------- JSON builders ----------
require_new_transport() {
  case "$TUNNEL_TRANSPORT" in xhttp|grpc|mkcp) ;; *) die "legacy Raw TCP tunnel: uninstall and set up both servers again";; esac
  [[ "$TUNNEL_PATH" =~ ^[0-9a-f]{24}$ ]] || die "invalid tunnel path"
}
tunnel_stream_json() {
  require_new_transport
  case "$TUNNEL_TRANSPORT" in
    xhttp) printf '{"network":"xhttp","xhttpSettings":{"path":"/%s","mode":"auto"}}' "$TUNNEL_PATH" ;;
    grpc) printf '{"network":"grpc","grpcSettings":{"serviceName":"%s"}}' "$TUNNEL_PATH" ;;
    mkcp) printf '{"network":"kcp","kcpSettings":{}}' ;;
  esac
}

tunnel_inbound_json() {
  cat <<EOF
{
  "tag": "corex-in",
  "listen": "0.0.0.0",
  "port": $TUNNEL_PORT,
  "protocol": "vless",
  "settings": {
    "clients": [ { "id": "$TUNNEL_UUID", "email": "corex-bridge", "reverse": { "tag": "r-out" } } ],
    "decryption": "$TUNNEL_DEC"
  },
  "streamSettings": $(tunnel_stream_json)
}
EOF
}

# direct mode, Iran side: the tunnel is a plain outbound to Kharej
# ikev2: a freedom outbound that sends from the tunnel address (routed into corex0)
tunnel_outbound_json() {
  if [[ "${LINK:-xray}" == ikev2 ]]; then
    cat <<EOF
{
  "tag": "corex-out",
  "protocol": "freedom",
  "sendThrough": "$IKE_IRAN_ADDR",
  "settings": {
    "finalRules": [
      { "action": "block", "ip": ["0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16"] },
      { "action": "allow" }
    ]
  },
  "streamSettings": { "sockopt": { "domainStrategy": "UseIPv4" } }
}
EOF
    return 0
  fi
  cat <<EOF
{
  "tag": "corex-out",
  "protocol": "vless",
  "settings": {
    "address": "$KHAREJ_IP",
    "port": $TUNNEL_PORT,
    "id": "$TUNNEL_UUID",
    "encryption": "$TUNNEL_ENC"
  },
  "streamSettings": $(tunnel_stream_json)
}
EOF
}

# tag of the outbound that user traffic is sent to
tunnel_target() { [[ "${DIRECTION:-reverse}" == direct || "${LINK:-xray}" == ikev2 ]] && echo corex-out || echo r-out; }
# ikev2: Xray resolves names itself (1.1.1.1 through the tunnel), not with Iran's DNS
ike_dns_json() { printf '{ "servers": ["1.1.1.1", "8.8.8.8"], "queryStrategy": "UseIPv4", "tag": "corex-dns" }'; }
uses_outbound() { [[ "${DIRECTION:-reverse}" == direct || "${LINK:-xray}" == ikev2 ]]; }

write_kharej_config() {
  local f; f="$(mktemp --suffix=.json)"
  if [[ "$DIRECTION" == direct ]]; then
    cat > "$f" <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "tag": "corex-in",
      "listen": "0.0.0.0",
      "port": $TUNNEL_PORT,
      "protocol": "vless",
      "settings": {
        "clients": [ { "id": "$TUNNEL_UUID", "email": "corex-iran" } ],
        "decryption": "$TUNNEL_DEC"
      },
      "streamSettings": $(tunnel_stream_json)
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {
        "finalRules": [
          { "action": "block", "ip": ["geoip:private"] },
          { "action": "allow" }
        ]
      },
      "streamSettings": { "sockopt": { "domainStrategy": "UseIPv4" } }
    },
    { "tag": "block", "protocol": "blackhole" }
  ],
  "routing": {
    "rules": [
      { "type": "field", "inboundTag": ["corex-in"], "outboundTag": "direct" }
    ]
  }
}
EOF
    echo "$f"; return 0
  fi
  cat > "$f" <<EOF
{
  "log": { "loglevel": "warning" },
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {
        "finalRules": [
          { "action": "block", "ip": ["geoip:private"] },
          { "action": "allow" }
        ]
      },
      "streamSettings": { "sockopt": { "domainStrategy": "UseIPv4" } }
    },
    {
      "tag": "corex-out",
      "protocol": "vless",
      "settings": {
        "address": "$IRAN_IP",
        "port": $TUNNEL_PORT,
        "id": "$TUNNEL_UUID",
        "encryption": "$TUNNEL_ENC",
        "reverse": { "tag": "r-in" }
      },
      "streamSettings": $(tunnel_stream_json)
    },
    { "tag": "block", "protocol": "blackhole" }
  ],
  "routing": {
    "rules": [
      { "type": "field", "inboundTag": ["r-in"], "outboundTag": "direct" }
    ]
  }
}
EOF
  echo "$f"
}

print_kharej_cmd() {
  label "STEP 2 ${ARROW}${BOLD}${C} run this on your KHAREJ server:"
  printf '  %s%s kharej --token '\''%s'\''%s\n' "$Y" "$(remote_cmd)" "$(make_token)" "$N"
}
# ---------- commands ----------
cmd_iran() {
  need_root; validate_common
  if [[ -f "$STATE_FILE" ]]; then die "already set up. Use '$(self_cmd) status', or uninstall first to start over."; fi
  if [[ "$DIRECTION" == direct ]]; then
    is_ipv4 "$KHAREJ_IP" || die "direct mode needs the Kharej server's IP:  --kharej-ip 1.2.3.4"
  fi
  title "Setting up the IRAN server ${D}(panel · ${DIRECTION}$([[ "$LINK" == ikev2 ]] && echo " · IKEv2"))${N}"
  : >>"$LOG"
  [[ "$LINK" == ikev2 ]] && warn "$IKE_PERSONAL_NOTE"

  # pick free ports automatically unless the user chose them
  if [[ "$LINK" == xray && "$DIRECTION" == reverse ]] && tunnel_port_in_use "$TUNNEL_PORT"; then
    [[ $TUNNEL_PORT_SET -eq 0 ]] || die "port $TUNNEL_PORT is already in use"
    TUNNEL_PORT="$(next_free_tunnel_port "$TUNNEL_PORT")"
  fi
  validate_common
  detect_panel
  panel_locate
  install_deps
  [[ "$LINK" == ikev2 ]] && install_strongswan

  [[ -n "$PUBLIC_IP" ]] || PUBLIC_IP="$(detect_ip)"
  is_ipv4 "$PUBLIC_IP" || die "could not detect this server's public IPv4 — pass --public-ip"
  ok "Public IP ${D}$PUBLIC_IP${N}"

  ROLE=iran
  TUNNEL_UUID=""; TUNNEL_DEC=""; TUNNEL_ENC=""; IKE_PSK=""
  if [[ "$LINK" == ikev2 ]]; then IKE_PSK="$(openssl rand -hex 32)"
  else TUNNEL_UUID="$(gen_uuid)"; gen_vlessenc; TUNNEL_DEC="$VLESS_DEC"; TUNNEL_ENC="$VLESS_ENC"; TUNNEL_PATH="$(openssl rand -hex 12)"; fi
  save_state ROLE LINK DIRECTION KHAREJ_IP PANEL PUBLIC_IP TUNNEL_PORT TUNNEL_UUID TUNNEL_DEC TUNNEL_ENC TUNNEL_TRANSPORT TUNNEL_PATH IKE_PSK
  if [[ "$LINK" == ikev2 ]]; then ok "Generated fresh keys ${D}(IKEv2 pre-shared key)${N}"
  else ok "Generated fresh keys ${D}(VLESS + ML-KEM/X25519 encryption)${N}"; fi

  if [[ "$LINK" == ikev2 ]]; then
    ike_setup
    [[ "$DIRECTION" == reverse ]] && open_firewall_udp 500 4500
  fi
  if [[ "$LINK" == xray && "$DIRECTION" == reverse ]]; then open_tunnel_firewall "$TUNNEL_PORT"; fi
  tune_network
  install_self

  echo; hr
  if [[ "$LINK" == ikev2 && "$DIRECTION" == direct ]]; then
    printf '  %s %sIRAN tunnel settings prepared%s  %sIKEv2 → Kharej %s%s' "$TICK" "$BOLD$G" "$N" "$D" "$KHAREJ_IP" "$N"
  elif [[ "$LINK" == ikev2 ]]; then
    printf '  %s %sIRAN tunnel settings prepared%s  %sIKEv2 · waiting for Kharej on UDP 500/4500%s' "$TICK" "$BOLD$G" "$N" "$D" "$N"
  elif [[ "$DIRECTION" == direct ]]; then
    printf '  %s %sIRAN tunnel settings prepared%s  %stunnel → Kharej %s:%s%s' "$TICK" "$BOLD$G" "$N" "$D" "$KHAREJ_IP" "$TUNNEL_PORT" "$N"
  else
    printf '  %s %sIRAN tunnel settings prepared%s  %stunnel port %s%s' "$TICK" "$BOLD$G" "$N" "$D" "$TUNNEL_PORT" "$N"
  fi
  echo; hr
  print_panel_snippet
  print_kharej_cmd
  info "The existing panel attaches the tunnel and manages all users and routing."

}

print_panel_snippet() {
  local f="$STATE_DIR/panel-snippet.txt" where tags='"YOUR-PANEL-INBOUND-TAG"'
  case "$PANEL" in
    marzban)    where="Marzban dashboard → Core Settings" ;;
    marzneshin) where="Marzneshin → Nodes → this node → Xray config" ;;
    pasarguard) where="PasarGuard → Settings → Cores → your Xray core" ;;
    *)          where="x-ui → Xray Configs → Advanced Template" ;;
  esac
  {
    if uses_outbound; then
      echo "=== 1) Add this object to \"outbounds\" ==="
      tunnel_outbound_json
    else
      echo "=== 1) Add this object to \"inbounds\" ==="
      tunnel_inbound_json
    fi
    echo
    echo "=== 2) Configure routing in your panel using this example; choose existing inbound tags and priority ==="
    if [[ "$LINK" == ikev2 ]]; then
      echo "{ \"type\": \"field\", \"ruleTag\": \"corex\", \"inboundTag\": [$tags, \"corex-dns\"], \"outboundTag\": \"$(tunnel_target)\" }"
      echo
      echo "=== 3) Optional DNS example: merge into existing panel DNS settings only if appropriate; do not overwrite existing DNS ==="
      ike_dns_json; echo
    else
      echo "{ \"type\": \"field\", \"ruleTag\": \"corex\", \"inboundTag\": [$tags], \"outboundTag\": \"$(tunnel_target)\" }"
    fi
    if [[ "$LINK" == xray && "$DIRECTION" == reverse ]]; then
      case "$PANEL" in
        marzban)
          echo; echo "=== 3) Keep the tunnel out of user management: add this line to ${PANEL_ENV:-/opt/marzban/.env} ==="
          echo 'XRAY_EXCLUDE_INBOUND_TAGS = "corex-in"'
          echo "    Preserve existing excluded tags and apply via the panel management workflow." ;;
        pasarguard)
          echo; echo "=== 3) In the same core, put  corex-in  in \"Exclude inbound tags\" ==="
          echo "    The tunnel port opens on the node server. If the node is another server,"
          echo "    run this script there instead, or pass --public-ip NODE-IP." ;;
        marzneshin)
          echo; echo "=== 3) Do not add the 'corex-in' inbound to any service ===" ;;
        xui)
          echo; echo "=== 3) Keep corex-in in the core template, not as a user-managed inbound ===" ;;
      esac
    fi
  } > "$f"
  chmod 600 "$f"
  label "STEP 1 ${ARROW}${BOLD}${C} add this to your panel ${D}($where)${N}"
  sed 's/^/  /' "$f"
  printf '\n  %sSave and restart the core. Also saved to %s%s\n' "$D" "$f" "$N"
}

cmd_panel_snippet() {
  load_state
  [[ "$ROLE" == iran && -n "${PANEL:-}" ]] || die "panel-snippet is for Iran"
  [[ "${LINK:-xray}" == ikev2 ]] || require_new_transport
  print_panel_snippet
}

cmd_kharej() {
  need_root
  if [[ -f "$STATE_FILE" ]]; then die "already set up. Use '$(self_cmd) status', or uninstall first to start over."; fi
  TOKEN="$(printf '%s' "$TOKEN" | tr -d "[:space:]'\"")"
  [[ -n "$TOKEN" ]] || die "missing token — copy it from the Iran server's output"
  [[ "$TOKEN" == cx1:* || "$TOKEN" == cx2:* ]] || die "invalid CoreX token"
  local raw; raw="$(printf '%s' "${TOKEN#*:}" | base64 -d 2>/dev/null)" || die "token is damaged — copy the whole line again"
  IRAN_IP=""; TUNNEL_ENC=""; TUNNEL_DEC=""; IKE_PSK=""
  if [[ "$raw" == i\|* ]]; then
    local d; LINK=ikev2
    IFS='|' read -r _ d IRAN_IP KHAREJ_IP IKE_PSK <<<"$raw"
    [[ "$d" == d ]] && DIRECTION=direct || DIRECTION=reverse
    { is_ipv4 "$IRAN_IP" && [[ "$IKE_PSK" =~ ^[0-9a-f]{64}$ ]]; } || die "token is damaged — copy the whole line again"
    cmd_kharej_ikev2; return
  elif [[ "$TOKEN" == cx2:* && "$raw" == d\|* ]]; then
    DIRECTION=direct
    IFS='|' read -r _ KHAREJ_IP TUNNEL_PORT TUNNEL_UUID TUNNEL_DEC TUNNEL_TRANSPORT TUNNEL_PATH <<<"$raw"
    { is_ipv4 "$KHAREJ_IP" && is_port "$TUNNEL_PORT" && [[ -n "$TUNNEL_UUID" && -n "$TUNNEL_DEC" ]]; } \
      || die "token is damaged — copy the whole line again"
  elif [[ "$TOKEN" == cx2:* && "$raw" == r\|* ]]; then
    DIRECTION=reverse
    IFS='|' read -r _ IRAN_IP TUNNEL_PORT TUNNEL_UUID TUNNEL_ENC TUNNEL_TRANSPORT TUNNEL_PATH <<<"$raw"
    { is_ipv4 "$IRAN_IP" && is_port "$TUNNEL_PORT" && [[ -n "$TUNNEL_UUID" && -n "$TUNNEL_ENC" ]]; } \
      || die "token is damaged — copy the whole line again"
  else
    die "Legacy Raw TCP tokens are no longer supported. Reinstall both servers."
  fi
  require_new_transport
  [[ "$TUNNEL_UUID" =~ ^[0-9a-fA-F-]{36}$ && "${TUNNEL_DEC}${TUNNEL_ENC}" =~ ^[a-zA-Z0-9._-]+$ ]] || die "invalid tunnel credentials"

  if [[ "$DIRECTION" == direct ]]; then
    title "Setting up the KHAREJ server ${D}(direct · Iran connects to :$TUNNEL_PORT)${N}"
    tunnel_port_in_use "$TUNNEL_PORT" && die "port $TUNNEL_PORT is busy here. On the Iran server: uninstall, then set up again with another tunnel port."
  else
    title "Setting up the KHAREJ server ${D}(→ Iran $IRAN_IP:$TUNNEL_PORT)${N}"
  fi
  : >>"$LOG"
  install_deps
  install_exit_xray
  ROLE=kharej
  save_state ROLE LINK DIRECTION IRAN_IP KHAREJ_IP TUNNEL_PORT TUNNEL_UUID TUNNEL_ENC TUNNEL_DEC TUNNEL_TRANSPORT TUNNEL_PATH
  apply_exit_config "$(write_kharej_config)"
  [[ "$DIRECTION" == direct ]] && open_tunnel_firewall "$TUNNEL_PORT"
  tune_network
  install_self
  dry && return 0

  if tunnel_is_udp; then
    info "mKCP uses UDP; TCP connection checks are not applicable. Check forwarding with an existing client configured by your panel."
    return 0
  fi
  if [[ "$DIRECTION" == direct ]]; then
    local me; me="$(detect_ip || true)"
    if is_ipv4 "$me" && [[ "$me" != "$KHAREJ_IP" ]]; then
      warn "this server's IP looks like $me, but the token says $KHAREJ_IP — check the IP you gave the Iran server"
    fi
    echo; hr
    if wait_port "$TUNNEL_PORT" 5; then
      printf '  %s %sKHAREJ server is ready%s  %slistening on :%s for the Iran server%s
' "$TICK" "$BOLD$G" "$N" "$D" "$TUNNEL_PORT" "$N"
    else
      printf '  %s %sXray is not listening on :%s%s
' "$CROSS" "$BOLD$Y" "$TUNNEL_PORT" "$N"
    fi
    hr
    printf '
  %sNow run %s%s status%s%s on the Iran server to test the tunnel.%s
' "$W" "$C" "corex" "$N" "$W" "$N"
    printf '  %sPort %s must be open on this server (datacenter firewall too).%s

' "$D" "$TUNNEL_PORT" "$N"
    return 0
  fi

  local i connected=0 frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  for i in $(seq 1 100); do
    if ss -Htn state established "( dport = :$TUNNEL_PORT )" 2>/dev/null | awk '{print $NF}' | grep -qxF "$IRAN_IP:$TUNNEL_PORT"; then connected=1; break; fi
    [[ -t 1 ]] && printf '\r  %s%s%s Connecting to Iran %s:%s ...' "$C" "${frames[i % 10]}" "$N" "$IRAN_IP" "$TUNNEL_PORT"
    sleep 0.15
  done
  [[ -t 1 ]] && printf '\r\e[K'
  echo; hr
  if [[ $connected -eq 1 ]]; then
    printf '  %s %sTCP connection established%s  %sKharej ⇢ Iran %s:%s%s\n' "$TICK" "$BOLD$G" "$N" "$D" "$IRAN_IP" "$TUNNEL_PORT" "$N"
    hr
    printf '\n  %sAll done here. Your users connect to the Iran server.%s\n\n' "$W" "$N"
  else
    printf '  %s %sTunnel is not connected yet%s\n' "$CROSS" "$BOLD$Y" "$N"; hr
    printf '\n  Check that port %s%s%s is open on the Iran server (datacenter firewall too),\n' "$Y" "$TUNNEL_PORT" "$N"
    printf '  then run %s%s status%s here. Xray keeps retrying on its own.\n\n' "$C" "$(self_cmd)" "$N"
  fi
}

cmd_kharej_ikev2() {
  title "Setting up the KHAREJ server ${D}(IKEv2 · $([[ "$DIRECTION" == direct ]] && echo "Iran connects here" || echo "→ Iran $IRAN_IP"))${N}"
  warn "$IKE_PERSONAL_NOTE"
  : >>"$LOG"
  install_deps
  install_strongswan
  ROLE=kharej; TUNNEL_PORT=""
  save_state ROLE LINK DIRECTION IRAN_IP KHAREJ_IP IKE_PSK
  ike_setup
  [[ "$DIRECTION" == direct ]] && open_firewall_udp 500 4500
  tune_network
  install_self
  dry && return 0
  if tunnel_is_udp; then
    info "mKCP uses UDP; TCP connection checks are not applicable. Check forwarding with an existing client configured by your panel."
    return 0
  fi
  if [[ "$DIRECTION" == direct ]]; then
    local me; me="$(detect_ip || true)"
    if is_ipv4 "$me" && [[ -n "$KHAREJ_IP" && "$me" != "$KHAREJ_IP" ]]; then
      warn "this server's IP looks like $me, but the token says $KHAREJ_IP — check the IP you gave the Iran server"
    fi
  fi
  echo; hr
  if ike_wait 45; then
    printf '  %s %sTunnel is UP%s  %sIKEv2 · Iran %s%s\n' "$TICK" "$BOLD$G" "$N" "$D" "$IRAN_IP" "$N"
    hr
    printf '\n  %sAll done here. Your users connect to the Iran server.%s\n\n' "$W" "$N"
  else
    printf '  %s %sTunnel is not connected yet%s\n' "$CROSS" "$BOLD$Y" "$N"; hr
    if [[ "$DIRECTION" == direct ]]; then
      printf '\n  UDP %s500%s and %s4500%s must be open on this server (datacenter firewall too).\n' "$Y" "$N" "$Y" "$N"
      printf '  The Iran server keeps retrying. Check with %s%s status%s on either server.\n\n' "$C" "$(self_cmd)" "$N"
    else
      printf '\n  UDP %s500%s and %s4500%s must be open on the Iran server, and the route must allow IPsec.\n' "$Y" "$N" "$Y" "$N"
      printf '  This server keeps retrying. Check with %s%s status%s.\n\n' "$C" "$(self_cmd)" "$N"
    fi
  fi
}

cmd_status() {
  load_state
  LINK="${LINK:-xray}"
  title "CoreX Tunnel status ${D}· ${ROLE} · ${DIRECTION}$([[ "$LINK" == ikev2 ]] && echo " · IKEv2")${N}"
  dry && return 0
  if [[ "$ROLE" == kharej && "$LINK" == ikev2 ]]; then ike_status; echo; return 0; fi
  if [[ "$ROLE" == iran ]]; then info "Xray and user management belong to the existing panel"
  elif systemctl is-active --quiet corex-exit.service 2>/dev/null; then ok "CoreX exit service running"
  else warn "CoreX exit service is not running (journalctl -u corex-exit)"; fi

  if [[ "$ROLE" == iran && "$LINK" == ikev2 ]]; then
    ike_status
  elif tunnel_is_udp; then
    info "mKCP uses UDP. Socket presence alone does not establish tunnel health."
    if [[ ( "$ROLE" == iran && "$DIRECTION" == reverse ) || ( "$ROLE" == kharej && "$DIRECTION" == direct ) ]]; then
      if tunnel_port_in_use "$TUNNEL_PORT"; then ok "UDP listener present"; else warn "UDP listener missing"; fi
    fi
  elif [[ "$ROLE" == iran && "$DIRECTION" == direct ]]; then
    if timeout 5 bash -c "exec 3<>/dev/tcp/$KHAREJ_IP/$TUNNEL_PORT" 2>/dev/null; then
      ok "Kharej $KHAREJ_IP:$TUNNEL_PORT is reachable"
    else
      printf '  %s Cannot reach Kharej %s:%s  %s(firewall, or the route blocks Iran → abroad)%s\n' "$CROSS" "$KHAREJ_IP" "$TUNNEL_PORT" "$D" "$N"
    fi
  elif [[ "$ROLE" == iran ]]; then
    local n; n="$(ss -Htn state established "( sport = :$TUNNEL_PORT )" 2>/dev/null | wc -l)"
    if [[ "$n" -gt 0 ]]; then ok "Kharej connected on :$TUNNEL_PORT ${D}($n connection(s))${N}"
    else printf '  %s Kharej is NOT connected on :%s\n' "$CROSS" "$TUNNEL_PORT"; fi
  fi
  if [[ "$ROLE" == iran ]]; then
    info "Verify end-to-end traffic with a client from your existing panel. This check is transport-only."
  elif tunnel_is_udp; then
    :
  elif [[ "$DIRECTION" == direct ]]; then
    if port_in_use "$TUNNEL_PORT"; then
      local n; n="$(ss -Htn state established "( sport = :$TUNNEL_PORT )" 2>/dev/null | wc -l)"
      ok "Listening on :$TUNNEL_PORT ${D}($n connection(s) from Iran right now)${N}"
    else
      printf '  %s NOT listening on :%s\n' "$CROSS" "$TUNNEL_PORT"
    fi
  else
    if ss -Htn state established "( dport = :$TUNNEL_PORT )" 2>/dev/null | awk '{print $NF}' | grep -qxF "$IRAN_IP:$TUNNEL_PORT"; then
      ok "Connected to Iran $IRAN_IP:$TUNNEL_PORT"
    else
      printf '  %s NOT connected to Iran %s:%s\n' "$CROSS" "$IRAN_IP" "$TUNNEL_PORT"
    fi
  fi
  echo
}

cmd_token() {
  load_state
  [[ "$ROLE" == iran ]] || die "the token is shown on the Iran server"
  [[ "${LINK:-xray}" == ikev2 ]] || require_new_transport
  print_kharej_cmd; echo
}

cmd_uninstall() {
  need_root; load_state
  title "Removing CoreX Tunnel"
  LINK="${LINK:-xray}"
  # Old releases modified shared Xray configuration and/or installed user inbounds.
  [[ -z "${MODE+x}" ]] || die "legacy installation: use its original CoreX version to uninstall before migrating"
  if [[ "$ROLE" == iran ]]; then
    [[ $PANEL_DETACHED -eq 1 ]] || die "first remove ONLY CoreX tunnel objects, rule, and (if used) DNS tag from the existing panel, then run uninstall --panel-detached"
  fi
  if [[ "$LINK" == ikev2 ]]; then ike_remove; fi
  if [[ "$ROLE" == kharej && "$LINK" == xray ]] && ! dry; then
    systemctl disable --now corex-exit.service
    rm -f "$EXIT_UNIT"
    systemctl daemon-reload
  fi
  if ! dry; then rm -f "$SYSCTL_FILE" "$SELF_BIN"; fi
  rm -rf "$STATE_DIR"
  ok "CoreX Tunnel removed; panel and Xray package remain untouched"
}

# ---------- interactive menu ----------
have_tty() { { : </dev/tty; } 2>/dev/null; }
ask() {  # ask VAR "question" "default"
  local __ans
  if [[ -n "$3" ]]; then printf '  %s?%s %s %s[%s]%s ' "$M" "$N" "$2" "$D" "$3" "$N" >/dev/tty
  else printf '  %s?%s %s: ' "$M" "$N" "$2" >/dev/tty; fi
  IFS= read -r __ans </dev/tty || true
  printf -v "$1" '%s' "${__ans:-$3}"
}
# ( cmd ) || true would turn set -e off inside cmd; run it with errexit on instead
run_sub() {
  set +e; trap - ERR
  ( set -e; ERR_LEVEL=$BASH_SUBSHELL; trap "$ERR_TRAP" ERR; "$@" )
  set -e; trap "$ERR_TRAP" ERR
  return 0
}
wizard_reset() {
  DIRECTION=reverse; LINK=xray; TUNNEL_TRANSPORT=xhttp; TUNNEL_PATH=""; KHAREJ_IP=""; TOKEN=""; PANEL_DETACHED=0; PANEL=""
  TUNNEL_PORT=8443; TUNNEL_PORT_SET=0
}
pause() { printf '\n  %sPress Enter to return to the menu…%s' "$D" "$N" >/dev/tty; read -r _ </dev/tty || true; }

menu() {
  have_tty || { usage; exit 1; }
  while true; do
    banner
    local state="not set up" choice=""
    if [[ -f "$STATE_FILE" ]]; then
      # shellcheck disable=SC1090
      state="$(source "$STATE_FILE"; echo "${ROLE}${PANEL:+ · $PANEL}${LINK:+ · $LINK}")"
    fi
    printf '    %sThis server:%s %s\n\n' "$D" "$N" "$state"
    printf '    %s1)%s Set up %sIRAN%s server    %s(entry · run this first)%s\n' "$C" "$N" "$BOLD" "$N" "$D" "$N"
    printf '    %s2)%s Set up %sKHAREJ%s server  %s(exit · paste the token)%s\n' "$C" "$N" "$BOLD" "$N" "$D" "$N"
    printf '    %s3)%s Status\n' "$C" "$N"
    printf '    %s4)%s Show token / panel tunnel settings\n' "$C" "$N"
    printf '    %s5)%s Uninstall\n' "$C" "$N"
    printf '    %s0)%s Exit\n\n' "$C" "$N"
    ask choice "Choose" "1"
    wizard_reset
    case "$choice" in
      1) wizard_iran ;;
      2) wizard_kharej ;;
      3) run_sub cmd_status; pause ;;
      4) run_sub show_saved; pause ;;
      5) wizard_uninstall ;;
      0|q|Q) echo; exit 0 ;;
    esac
  done
}

wizard_iran() {
  [[ -f "$STATE_FILE" ]] && { warn "this server is already set up — see Status, or Uninstall first"; pause; return; }
  title "IRAN server"
  local adv
  info "An existing supported panel is required; CoreX does not manage users."
  ask PANEL "Panel (auto / marzban / marzneshin / pasarguard / xui)" "auto"
  printf '    %s1)%s Reverse  %s(recommended · Kharej connects to Iran)%s\n' "$C" "$N" "$D" "$N"
  printf '    %s2)%s Direct   %s(Iran connects to Kharej · only if your route allows it)%s\n\n' "$C" "$N" "$D" "$N"
  local d l
  ask d "Tunnel" "1"
  echo
  printf '    %s1)%s Xray   %s(select inter-server transport)%s\n' "$C" "$N" "$D" "$N"
  printf '    %s2)%s IKEv2  %s(kernel IPsec · fast · easy to detect · personal use only)%s\n\n' "$C" "$N" "$D" "$N"
  ask l "Tunnel type" "1"
  if [[ "$l" == 2 ]]; then LINK=ikev2; else
    echo; printf '    1) XHTTP (default)\n    2) gRPC (HTTP/2)\n    3) mKCP (UDP)\n'
    local tsel; ask tsel "Inter-server transport" "1"
    case "$tsel" in 2) TUNNEL_TRANSPORT=grpc;; 3) TUNNEL_TRANSPORT=mkcp;; *) TUNNEL_TRANSPORT=xhttp;; esac
  fi
  if [[ "$d" == 2 ]]; then
    DIRECTION=direct
    local t
    for t in 1 2 3; do is_ipv4 "$KHAREJ_IP" && break; ask KHAREJ_IP "Kharej server IP" ""; done
    is_ipv4 "$KHAREJ_IP" || { warn "that is not an IPv4 address"; pause; return; }
  fi
  ask adv "Use recommended settings?" "Y/n"
  if [[ "$adv" =~ ^[Nn] ]]; then
    if [[ "$LINK" == ikev2 ]]; then
      :   # IKEv2 always uses UDP 500 / 4500
    elif [[ "$DIRECTION" == direct ]]; then
      ask TUNNEL_PORT "Tunnel port (opened on Kharej)" "$TUNNEL_PORT"
    else
      ask TUNNEL_PORT "Tunnel port (Kharej connects here)" "$TUNNEL_PORT"
    fi
    TUNNEL_PORT_SET=1
  fi
  run_sub cmd_iran
  pause
}

wizard_kharej() {
  [[ -f "$STATE_FILE" ]] && { warn "this server is already set up — see Status, or Uninstall first"; pause; return; }
  title "KHAREJ server"
  printf '    %sPaste the token printed on the Iran server (starts with cx2: for Xray or cx1: for IKEv2)%s\n\n' "$D" "$N"
  ask TOKEN "Token" ""
  run_sub cmd_kharej
  pause
}

wizard_uninstall() {
  [[ -f "$STATE_FILE" ]] || { warn "CoreX Tunnel is not set up on this server"; pause; return; }
  local yn p
  ask yn "Remove CoreX Tunnel from this server?" "y/N"
  [[ "$yn" =~ ^[Yy]$ ]] || return
  if [[ "$(source "$STATE_FILE"; echo "$ROLE")" == iran ]]; then
    ask p "Have you removed ONLY the CoreX tunnel entries from your panel?" "y/N"
    [[ "$p" =~ ^[Yy]$ ]] || return
    PANEL_DETACHED=1
  fi
  run_sub cmd_uninstall
  pause
}

show_saved() {
  load_state
  if [[ "$ROLE" == iran ]]; then
    print_kharej_cmd
    print_panel_snippet
    echo
  else
    info "This is the Kharej server — the token and link live on the Iran server."
  fi
}

case "$CMD" in
  menu)      menu ;;
  iran)      cmd_iran ;;
  kharej)    cmd_kharej ;;
  status)    cmd_status ;;
  token)     cmd_token ;;
  uninstall) cmd_uninstall ;;
  panel-snippet|panel-sync) cmd_panel_snippet ;;
  help|-h|--help) usage ;;
  *) usage; exit 1 ;;
esac
