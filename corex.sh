#!/usr/bin/env bash
# CoreX — panel-independent tunnel orchestrator. MIT.
set -Eeuo pipefail
umask 077
VERSION=3.1.0
STATE=/etc/corex
BIN_DIR=/usr/local/lib/corex
UNIT=/etc/systemd/system/corex-tunnel.service
ENGINE=""
TRANSPORT=""
LAYOUT=kharej
DIRECTION=reverse
PUBLIC_IP=""
KHAREJ_IP=""
PORTS=""
TARGET=127.0.0.1
TUNNEL_PORT=""
SOURCE=10.203.254.1/32
SOURCE_IF=""
DOCKER_NETWORK=""
OPEN_FW=0
TOKEN=""
DRY=""
OFFLINE=""
ALLOW_UNVERIFIED=0
CMD=${1:-menu}
[[ $# -eq 0 ]] || shift
die(){ printf 'CoreX: %s\n' "$*" >&2; exit 1; }
info(){ printf '  %s\n' "$*"; }
usage(){
 cat <<EOF
CoreX $VERSION — panel-independent tunnel orchestrator

  egress           Iran: create a local SOCKS5 endpoint with an exit on Kharej
  kharej           Kharej: paste the pairing token when prompted
  endpoint | check Iran: show SOCKS5 settings or test the public exit IP

  Advanced:
  iran --layout kharej --engine frp --transport websocket --ports 443,9443=443,udp:5353
  iran --layout kharej --engine backhaul --transport wssmux --ports 443,20000-20020 --allow-unverified-peer
  iran --layout kharej --engine chisel --ports 443,udp:5353
  iran --layout iran --engine wireguard [--source-cidr 172.20.0.0/24 --source-interface br-...]
  kharej --token CX3_TOKEN
  token | status | ports | uninstall

  --layout kharej  panel on Kharej; generic TCP/UDP port forwarding
  --layout iran    panel on Iran; WireGuard source-policy egress
  --engine frp|backhaul|chisel|wireguard
  --transport tcp|websocket|kcp|quic   FRP (TLS, pinned CA)
  --transport wss|wssmux               Backhaul (peer verification warning)
  --ports SPEC     comma-separated ports, ranges or LOCAL=REMOTE; tcp:/udp:/both: prefixes
  --target-ip IP   existing service address on Kharej (default 127.0.0.1)
  --tunnel-port N  link receiver port (egress: 24461; advanced: 8443)
  --public-ip IP   reachable IPv4 of Iran
  --direct --kharej-ip IP   WireGuard only: Iran initiates
  --source-cidr CIDR --source-interface IF   WireGuard: explicit forwarded panel subnet/interface
  --docker-network NAME     WireGuard: detect the chosen local Docker bridge and IPv4 subnet
  --open-firewall           opt in to adding required ports in active UFW/firewalld
  --allow-unverified-peer    required for Backhaul WSS due to upstream certificate verification behavior
  --archive FILE   local pinned upstream archive instead of downloading
  --dry-run DIR     generate files; no service, firewall, package or network changes
EOF
}
while (($#)); do
 case "$1" in
  --engine) ENGINE=${2:?}; shift 2;;
  --transport) TRANSPORT=${2:?}; shift 2;;
  --layout) LAYOUT=${2:?}; shift 2;;
  --direction) DIRECTION=${2:?}; shift 2;;
  --direct) DIRECTION=direct; shift;;
  --public-ip) PUBLIC_IP=${2:?}; shift 2;;
  --kharej-ip) KHAREJ_IP=${2:?}; shift 2;;
  --ports) PORTS=${2:?}; shift 2;;
  --target-ip) TARGET=${2:?}; shift 2;;
  --tunnel-port) TUNNEL_PORT=${2:?}; shift 2;;
  --source-cidr) SOURCE=${2:?}; shift 2;;
  --source-interface) SOURCE_IF=${2:?}; shift 2;;
  --docker-network) DOCKER_NETWORK=${2:?}; shift 2;;
  --open-firewall) OPEN_FW=1; shift;;
  --token) TOKEN=${2:?}; shift 2;;
  --archive) OFFLINE=${2:?}; shift 2;;
  --allow-unverified-peer) ALLOW_UNVERIFIED=1; shift;;
  --dry-run) DRY=${2:?}; shift 2;;
  --help|-h) usage; exit;;
  *) die "unknown option: $1";;
 esac
done
if [[ -n "$DRY" ]]; then STATE="$(realpath -m "$DRY")"; [[ "$STATE" != / ]] || die "unsafe dry-run directory"; fi
dry(){ [[ -n "$DRY" ]]; }
root(){ dry || [[ $EUID -eq 0 ]] || die "run as root"; }
pkg(){
 if command -v apt-get >/dev/null; then DEBIAN_FRONTEND=noninteractive apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
 elif command -v dnf >/dev/null; then dnf install -y "$@"
 else die "install dependencies manually (apt/dnf supported)"; fi
}
deps(){
 local b missing=0
 for b in python3 openssl ssh-keygen curl tar gzip sha256sum; do command -v "$b" >/dev/null || missing=1; done
 if ((missing)); then
  dry && die "dry-run requires Python3, OpenSSL, ssh-keygen, curl, tar and sha256sum"
  if command -v apt-get >/dev/null; then pkg python3 openssl openssh-client curl tar gzip coreutils
  else pkg python3 openssl openssh-clients curl tar gzip coreutils; fi
 fi
 if ! dry; then
  command -v systemctl >/dev/null || die "systemd required"
  if ! command -v ss >/dev/null; then if command -v apt-get >/dev/null; then pkg iproute2; else pkg iproute; fi; fi
 fi
}
setup_dir(){
 [[ ! -e "$STATE/state.json" && ! -e "$STATE/corex.env" ]] || die "already installed or legacy state present; uninstall using the original version before migration"
 [[ ! -L "$STATE" ]] || die "state directory may not be a symlink"
 if [[ -d "$STATE" && -n "$(ls -A "$STATE")" ]]; then die "state directory is not empty; choose a fresh directory or uninstall previous CoreX"; fi
 mkdir -p "$STATE"; chmod 700 "$STATE"
}
getip(){ if [[ -z "$PUBLIC_IP" ]]; then dry && die "give --public-ip for dry-run"; PUBLIC_IP="$(curl -4fsS --max-time 8 https://api.ipify.org)" || die "could not detect IPv4; pass --public-ip"; fi; }
# Python handles strict token/port validation and emits files; never source a token as shell code.
generate(){
 python3 - "$@" <<'PY'
import os, sys, json, base64, ipaddress, re, secrets, subprocess, pathlib, hashlib, shlex
action, directory, *arg = sys.argv[1:]
p=pathlib.Path(directory)
def require(cond,msg):
    if not cond: raise ValueError(msg)
def ip(s):
    v=ipaddress.IPv4Address(s)
    require(not (v.is_unspecified or v.is_multicast or v.is_link_local), "invalid unicast IPv4")
    return str(v)
def port(v):
    require(str(v).isdigit() and 1 <= int(v) <= 65535,"invalid port")
    return int(v)
def b64(b): return base64.urlsafe_b64encode(b).decode().rstrip('=')
def unb64(s): return base64.b64decode(s+'='*(-len(s)%4),altchars=b'-_',validate=True)
def write(name,data,mode=0o600):
    f=p/name; f.write_text(data); f.chmod(mode)
def run(*a,stdin=None): return subprocess.check_output(a,input=stdin,stderr=subprocess.DEVNULL)
def keypair():
    k=run('openssl','genpkey','-algorithm','X25519')
    prv=run('openssl','pkey','-outform','DER',stdin=k)[-32:]
    pub=run('openssl','pkey','-pubout','-outform','DER',stdin=k)[-32:]
    return base64.b64encode(prv).decode(),base64.b64encode(pub).decode()
def pubkey(s):
    require(len(base64.b64decode(s,validate=True))==32,"invalid WG key")
    return s
def tls_cert(host):
    key=p/'tls.key'; crt=p/'tls.crt'
    run('openssl','req','-x509','-newkey','rsa:2048','-nodes','-days','825','-subj','/CN=CoreX',
        '-addext','subjectAltName=IP:'+host,'-keyout',str(key),'-out',str(crt))
    key.chmod(0o600); crt.chmod(0o600)
    return crt.read_text()
def parse_ports(spec):
    require(len(spec)<=4096 and spec,"provide service ports, e.g. 443,20000-20010,udp:5353")
    result=[]
    for raw in spec.split(','):
        m=re.fullmatch(r'(?:(tcp|udp|both):)?(\d+)(?:-(\d+))?(?:=(\d+))?',raw.strip())
        require(m is not None,'invalid mapping: '+raw)
        proto,start,end,dest=m.groups()
        a=port(start); b=port(end or start); target=port(dest or start)
        require(b>=a and b-a<256,'range too large')
        for n in range(a,b+1):
            for proto2 in (['tcp','udp'] if proto=='both' else [proto or 'tcp']):
                result.append({'protocol':proto2,'entry':n,'target':port(target+n-a)})
                require(len(result)<=256,'maximum 256 individual mappings')
    return result
def state(s):
    write('state.json',json.dumps(s,indent=2)+'\n')
def certificate_ok(s,host):
    require(isinstance(s,str) and len(s)<6000 and s.startswith('-----BEGIN CERTIFICATE-----'), 'invalid certificate')
    run('openssl','x509','-noout','-checkip',host,stdin=s.encode())
def validate(s):
    require(isinstance(s,dict) and s.get('version')==3,'incompatible token')
    engine=s['engine']; layout=s['layout']; tr=s['transport']; dr=s['direction']
    require((layout=='kharej' and engine in ('frp','backhaul','chisel')) or (layout=='iran' and engine=='wireguard') or (layout=='egress' and engine=='frp' and tr=='websocket'),'incompatible layout/engine')
    require(dr in ('reverse','direct') and (dr=='reverse' or engine=='wireguard'),'direct supported only by WireGuard')
    allowed={'frp':('tcp','websocket','kcp','quic'),'backhaul':('wss','wssmux'),'chisel':('ssh-http',),'wireguard':('udp',)}
    require(tr in allowed[engine],'invalid link transport')
    host=ip(s['iran_ip'])
    if dr=='direct': ip(s['kharej_ip'])
    tp=port(s['tunnel_port'])
    require(re.fullmatch(r'[0-9a-f]{64}',s['secret']) is not None,'invalid auth token')
    if engine=='wireguard':
        src=ipaddress.IPv4Network(s['source'],strict=True); iface=s['source_interface']
        require(src==ipaddress.IPv4Network('10.203.254.1/32') or (iface and any(src.subnet_of(ipaddress.IPv4Network(n)) for n in ('10.0.0.0/8','172.16.0.0/12','192.168.0.0/16')) and src.prefixlen>=16 and not src.overlaps(ipaddress.IPv4Network('10.203.254.0/30'))),'use dedicated WireGuard source or private panel subnet /16 or smaller')
        require(not iface or re.fullmatch(r'[A-Za-z0-9_.-]{1,15}',iface),'invalid source interface')
        require(src!=ipaddress.IPv4Network('10.203.254.1/32') or not iface,'dedicated address needs no interface')
        pubkey(s['iran_public']); pubkey(s['kharej_public']); pubkey(s['kharej_private'])
    else:
        ip(s['target_ip'])
        maps=s['ports']; require(isinstance(maps,list) and 1<=len(maps)<=256,'invalid mappings')
        seen=set()
        for m in maps:
            proto=m['protocol']; e=port(m['entry']); port(m['target'])
            require(proto in ('tcp','udp') and (proto,e) not in seen and e!=tp,'duplicate or tunnel-port collision')
            require(e>=1024 or e in (80,443),'privileged ports allowed: 80 and 443 only')
            seen.add((proto,e))
        if layout=='egress':
            require(s['target_ip']=='127.0.0.1' and len(maps)==1 and
                    maps[0]['protocol']=='tcp' and maps[0]['entry']==maps[0]['target'] and
                    port(maps[0]['entry'])>=1024,'egress needs one unprivileged TCP port')
            require(re.fullmatch(r'[0-9a-f]{48}',s['socks_password']) is not None,'invalid SOCKS5 password')
        if engine=='backhaul': require(all(x['protocol']=='tcp' for x in maps) and s.get('allow_unverified') is True,'Backhaul WSS is TCP-only here and requires explicit acceptance of missing certificate verification')
        if engine in ('frp','backhaul'): certificate_ok(s['cert'],host)
        if engine=='chisel': require(re.fullmatch(r'[A-Za-z0-9+/]{43}=',s['fingerprint']) is not None,'invalid chisel fingerprint')
def generate_iran():
    engine,tr,layout,dr,host,kh,tp,spec,target,src,iface,unverified=arg
    tr=tr or {'frp':'websocket','backhaul':'wssmux','chisel':'ssh-http','wireguard':'udp'}.get(engine,'')
    s={'version':3,'engine':engine,'transport':tr,'layout':layout,'direction':dr,'iran_ip':ip(host),
       'kharej_ip':ip(kh) if dr=='direct' else '', 'tunnel_port':port(tp),'secret':secrets.token_hex(32)}
    if engine=='wireguard':
        a,ap=keypair(); b,bp=keypair()
        s.update(source=src,source_interface=iface,iran_public=ap,kharej_public=bp,kharej_private=b)
        write('wg.private',a+'\n')
    else:
        s.update(ports=parse_ports(spec),target_ip=ip(target),allow_unverified=unverified=='1')
        if layout=='egress':
            s['socks_password']=secrets.token_hex(24)
        if engine in ('frp','backhaul'): s['cert']=tls_cert(s['iran_ip'])
        elif engine=='chisel':
            key=p/'chisel.key'
            run('openssl','ecparam','-name','prime256v1','-genkey','-noout','-out',str(key))
            key.chmod(0o600)
            public=run('ssh-keygen','-y','-f',str(key)).decode().split()[1]
            s['fingerprint']=base64.b64encode(hashlib.sha256(base64.b64decode(public)).digest()).decode()
    validate(s)
    return s
def quote(v): return json.dumps(v)
def configs(s,role):
    engine=s['engine']; tr=s['transport']; host=s['iran_ip']; tp=s['tunnel_port']; secret=s['secret']; iran=role=='iran'
    maps=s.get('ports',[]); target=s.get('target_ip','127.0.0.1')
    if engine=='frp':
        egress=s['layout']=='egress'
        if iran:
            d={'bindAddr':'0.0.0.0','bindPort':tp,'proxyBindAddr':('127.0.0.1' if egress else '0.0.0.0'),'auth':{'method':'token','token':secret},
               'transport':{'tls':{'force':True,'certFile':str(p/'tls.crt'),'keyFile':str(p/'tls.key')}},
               'allowPorts':[{'single':n} for n in sorted({m['entry'] for m in maps})]}
            if tr=='quic': d['quicBindPort']=tp
            if tr=='kcp': d['kcpBindPort']=tp
        else:
            write('tls.crt',s['cert'])
            d={'serverAddr':host,'serverPort':tp,'auth':{'method':'token','token':secret},
               'transport':{'protocol':tr,'tls':{'enable':True,'trustedCaFile':str(p/'tls.crt'),'serverName':host}},
               'proxies':[{'name':f"corex-{m['protocol']}-{m['entry']}",'type':m['protocol'],'localIP':target,
                           'localPort':m['target'],'remotePort':m['entry']} for m in maps]}
            if egress:
                d['loginFailExit']=False
                d['proxies']=[{'name':'corex-egress','type':'tcp','remotePort':maps[0]['entry'],
                               'plugin':{'type':'socks5','username':'corex','password':s['socks_password']}}]
        write('engine.json',json.dumps(d,indent=2)+'\n')
    elif engine=='backhaul':
        if iran:
            entries=[f"0.0.0.0:{m['entry']}={target}:{m['target']}" for m in maps]
            lines=['[server]',f'bind_addr = "0.0.0.0:{tp}"',f'transport = {quote(tr)}',f'token = {quote(secret)}',
                   'web_port = 0','sniffer = false','skip_optz = true',f'tls_cert = {quote(str(p/"tls.crt"))}',
                   f'tls_key = {quote(str(p/"tls.key"))}',f'ports = {quote(entries)}']
        else:
            lines=['[client]',f'remote_addr = "{host}:{tp}"',f'transport = {quote(tr)}',f'token = {quote(secret)}',
                   'web_port = 0','sniffer = false','skip_optz = true','connection_pool = 8']
        write('engine.toml','\n'.join(lines)+'\n')
    elif engine=='chisel':
        if iran:
            patterns=[r'^R:0\.0\.0\.0:'+str(n)+'$' for n in sorted({m['entry'] for m in maps})]
            write('auth.json',json.dumps({'corex:'+secret:patterns}))
            argv=['chisel','server','--host','0.0.0.0','--port',str(tp),'--keyfile',str(p/'chisel.key'),'--authfile',str(p/'auth.json'),'--reverse']
        else:
            write('auth.env','AUTH=corex:'+secret+'\n')
            argv=['chisel','client','--fingerprint',s['fingerprint'],f'http://{host}:{tp}']+[f"R:0.0.0.0:{m['entry']}:{target}:{m['target']}/{m['protocol']}" for m in maps]
        write('launch.sh','#!/bin/sh\nexec /usr/local/lib/corex/'+shlex.join(argv)+'\n',0o700)
    elif engine=='wireguard':
        initiator= (iran and s['direction']=='direct') or (not iran and s['direction']=='reverse')
        local='10.203.254.1' if iran else '10.203.254.2'; remote='10.203.254.2' if iran else '10.203.254.1'
        private=(p/'wg.private').read_text().strip() if iran else s['kharej_private']
        allowed='0.0.0.0/0' if iran else ', '.join(dict.fromkeys([remote+'/32',s['source']]))
        lines=['[Interface]',f'Address = {local}/30',f'PrivateKey = {private}','Table = off']
        if not initiator: lines.append(f'ListenPort = {tp}')
        lines.extend([f'PostUp = {p}/wg-hook.sh up',f'PreDown = {p}/wg-hook.sh down','[Peer]',f'PublicKey = {s["kharej_public" if iran else "iran_public"]}',f'AllowedIPs = {allowed}'])
        if initiator: lines.extend([f'Endpoint = {s["kharej_ip"] if iran else host}:{tp}','PersistentKeepalive = 25'])
        write('corex-wg.conf','\n'.join(lines)+'\n')
        src=s['source']; iface=s['source_interface']
        # Dedicated table, no default route replacement. A forwarded interface selector
        # prevents matching host-originated SSH/management traffic in Docker mode.
        up=["sysctl -qw net.ipv4.conf.corex-wg.rp_filter=2"];down=[]
        def pair(a,b): up.append(a); down.insert(0,b)
        if iran:
            selector='from '+src+(' iif '+iface if iface else '')
            pair('ip -4 route add default dev corex-wg table 51888','ip -4 route del default dev corex-wg table 51888')
            pair('ip -4 rule add pref 31888 '+selector+' lookup 51888','ip -4 rule del pref 31888 '+selector+' lookup 51888')
            if iface:
                up.append('sysctl -qw net.ipv4.ip_forward=1')
                for rule in [f'-i {iface} -o corex-wg -s {src} -j ACCEPT',f'-i corex-wg -o {iface} -d {src} -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT']:
                    pair('iptables -I FORWARD '+rule,'iptables -D FORWARD '+rule)
        else:
            up.append('sysctl -qw net.ipv4.ip_forward=1')
            # MASQUERADE and forward only for this tunnel and exact permitted CIDRs.
            up.append("WAN=$(ip -4 route show default | awk 'NR==1 {for(i=1;i<NF;i++) if($i==\"dev\"){print $(i+1);exit}}'); test -n \"$WAN\"; printf '%s\\n' \"$WAN\" > "+shlex.quote(str(p/'wan')))
            down.insert(0,'WAN=$(cat '+shlex.quote(str(p/'wan'))+' 2>/dev/null || true); test -n "$WAN" || exit 0')
            for net in dict.fromkeys(['10.203.254.1/32',src]):
                if net!='10.203.254.1/32':
                    pair(f'ip -4 route add {net} dev corex-wg',f'ip -4 route del {net} dev corex-wg')
                for rule in [f'-i corex-wg -o "$WAN" -s {net} -j ACCEPT',f'-i "$WAN" -o corex-wg -d {net} -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT']:
                    pair('iptables -I FORWARD '+rule,'iptables -D FORWARD '+rule)
                pair(f'iptables -t nat -A POSTROUTING -o "$WAN" -s {net} -j MASQUERADE',f'iptables -t nat -D POSTROUTING -o "$WAN" -s {net} -j MASQUERADE')
            # Read the saved egress interface before deleting rules.
            down=[x for x in down if not x.startswith('WAN=')]
            down.insert(0,'WAN=$(cat '+shlex.quote(str(p/'wan'))+' 2>/dev/null || true); test -n "$WAN" || exit 0')
        hook='#!/bin/sh\ncase "$1" in\nup)\nset -e\ntrap \'rc=$?; if [ "$rc" -ne 0 ]; then "$0" down || true; fi\' EXIT\n'+'\n'.join(up)+'\ntrap - EXIT\n;;\ndown)\n'+'\n'.join(x+' 2>/dev/null || true' if not x.startswith("WAN=") else x for x in down)+'\n;;\nesac\n'
        write('wg-hook.sh',hook,0o700)
    firewall=[]
    if engine=='wireguard':
        if (iran and s['direction']=='reverse') or (not iran and s['direction']=='direct'): firewall.append((tp,'udp'))
    elif iran:
        firewall.append((tp,'udp' if engine=='frp' and tr in ('quic','kcp') else 'tcp'))
        if s['layout']!='egress': firewall.extend((m['entry'],m['protocol']) for m in maps)
    write('firewall.tsv',''.join(f'{port} {proto}\n' for port,proto in firewall))
try:
    if action=='iran':
        s=generate_iran(); configs(s,'iran'); state(dict(s,role='iran'))
        write('token','cx3:'+b64(json.dumps(s,separators=(',',':')).encode())+'\n')
    elif action=='kharej':
        with os.fdopen(3) as token_file: token=token_file.read(100001).strip()
        require(token.startswith('cx3:') and len(token)<100000,'invalid token')
        s=json.loads(unb64(token[4:])); validate(s); configs(s,'kharej'); state(dict(s,role='kharej'))
    elif action=='get':
        s=json.loads((p/'state.json').read_text()); print(s[arg[0]])
    elif action=='ports':
        s=json.loads((p/'state.json').read_text())
        if s['layout']=='egress': print(f"SOCKS5 on Iran: 127.0.0.1:{s['ports'][0]['entry']}")
        elif s['engine']=='wireguard': print('Policy source:',s['source'],'interface:',s['source_interface'] or 'host binding')
        else:
            for m in s['ports']: print(f"{m['protocol']} {m['entry']} -> {s['target_ip']}:{m['target']}")
    else: raise ValueError('unknown action')
except (ValueError, KeyError, TypeError, subprocess.CalledProcessError, OSError) as exc:
    if action in ('iran','kharej'):
        for name in ('state.json','token','tls.crt','tls.key','chisel.key','wg.private','engine.json','engine.toml','auth.json','auth.env','launch.sh','corex-wg.conf','wg-hook.sh','firewall.tsv'):
            (p/name).unlink(missing_ok=True)
    print('CoreX: '+str(exc),file=sys.stderr); sys.exit(1)
PY
}
get(){ generate get "$STATE" "$1"; }

install_engine(){
 local engine=$1 arch url hash file tmp
 case "$(uname -m)" in x86_64) arch=amd64;; aarch64|arm64) arch=arm64;; *) die "supported binary architectures: amd64, arm64";; esac
 case "$engine:$arch" in
 frp:amd64) hash=2cd1ea94ad059d457d52a74a5346fa7807ed196187405e834f5547df20ee4394;;
 frp:arm64) hash=3e871c34999cc25a20078fe3ccd3e58c6bdd339abe7a07320c5431cb08f0ce2d;;
 backhaul:amd64) hash=57bf95c2eabeddb1152d2e94ac42f4310883ce0fb909ee2a57bd53503b2dabbc;;
 backhaul:arm64) hash=9a424c97ff16fc3f682e8314c418790d2b5bf3136e008edbb6cd402ea00999f6;;
 chisel:amd64) hash=f3f180f1d93aa72cce4e6386f98cc06569a0146fbd65eb4423cf83e6434bcfe6;;
 chisel:arm64) hash=2ec6152cd2c74fe0146d4d79e4e7aa174521368c56e433d55e023a92ea404ec3;;
 *) die "unsupported engine";;
 esac
 case "$engine" in
 frp) file="frp_0.72.1_linux_$arch.tar.gz"; url="https://github.com/fatedier/frp/releases/download/v0.72.1/$file";;
 backhaul) file="backhaul_linux_$arch.tar.gz"; url="https://github.com/Musixal/Backhaul/releases/download/v0.7.2/$file";;
 chisel) file="chisel_1.12.0_linux_$arch.gz"; url="https://github.com/jpillora/chisel/releases/download/v1.12.0/$file";;
 esac
 tmp="$(mktemp -d)"
 if [[ -n "$OFFLINE" ]]; then cp -- "$OFFLINE" "$tmp/archive"; else
  info "Downloading pinned $engine release"
  curl -fL --retry 2 --max-time 180 "$url" -o "$tmp/archive" || { rm -rf "$tmp"; die "download failed; use --archive FILE with the official pinned release"; }
 fi
 if ! printf '%s  %s\n' "$hash" "$tmp/archive" | sha256sum -c --status; then rm -rf "$tmp"; die "archive checksum mismatch"; fi
 mkdir -p "$BIN_DIR"; chmod 755 "$BIN_DIR"
 # Only extract known executable basenames; never unpack archive paths as root.
 if [[ "$engine" == chisel ]]; then
  gzip -dc "$tmp/archive" > "$tmp/chisel"; install -m 755 "$tmp/chisel" "$BIN_DIR/chisel"
 else
  local exe member
  for exe in $(if [[ "$engine" == frp ]]; then printf 'frps frpc'; else printf 'backhaul'; fi); do
   member="$(tar -tzf "$tmp/archive" | awk -F/ -v b="$exe" '$NF==b && !found {print; found=1}')"
   [[ -n "$member" ]] || { rm -rf "$tmp"; die "missing binary $exe"; }
   tar -xOzf "$tmp/archive" "$member" > "$tmp/$exe"
   install -m 755 "$tmp/$exe" "$BIN_DIR/$exe"
  done
 fi
 rm -rf "$tmp"
}
install_wg(){
 if ! command -v wg-quick >/dev/null || ! command -v iptables >/dev/null || ! command -v ip >/dev/null; then
  if command -v apt-get >/dev/null; then pkg wireguard-tools iproute2 iptables; else pkg wireguard-tools iproute iptables; fi
 fi
}
preflight(){
 local role engine tr dr tp iface src
 role="$(get role)"; engine="$(get engine)"; tr="$(get transport)"; dr="$(get direction)"; tp="$(get tunnel_port)"
 if [[ "$engine" == wireguard ]]; then
  ! ip link show corex-wg >/dev/null 2>&1 || die "corex-wg interface already exists"
  ip -j -4 route show table main | python3 -c 'import json,sys,ipaddress; net=ipaddress.ip_network("10.203.254.0/30"); conflicts=[r["dst"] for r in json.load(sys.stdin) if r.get("dst","default")!="default" and net.overlaps(ipaddress.ip_network(r["dst"],strict=False))]; sys.exit("CoreX tunnel subnet overlaps existing routes: "+", ".join(conflicts) if conflicts else 0)'
  [[ ! -e /etc/wireguard/corex-wg.conf ]] || die "existing WireGuard config would be overwritten"
  if [[ "$role" == iran ]]; then
   iface="$(get source_interface)"
   [[ -z "$iface" ]] || ip link show "$iface" >/dev/null || die "panel source interface not found"
   [[ -z "$(ip -4 rule show | grep '^31888:' || true)" && -z "$(ip -4 route show table 51888 2>/dev/null || true)" ]] || die "policy routing table or priority already in use"
  else
   src="$(get source)"
   if [[ "$src" != 10.203.254.1/32 ]]; then
    ip -j -4 route show table main | python3 -c 'import json,sys,ipaddress; net=ipaddress.ip_network(sys.argv[1]); routes=json.load(sys.stdin); conflicts=[r["dst"] for r in routes if r.get("dst","default")!="default" and net.overlaps(ipaddress.ip_network(r["dst"],strict=False))]; sys.exit("Panel CIDR overlaps existing Kharej routes: "+", ".join(conflicts) if conflicts else 0)' "$src"
   fi
  fi
 fi
 if [[ "$role" == iran && "$engine" != wireguard ]]; then
   generate ports "$STATE" | while read -r proto entry _; do
     if [[ "$proto" == tcp ]]; then
       [[ -z "$(ss -Hltn "sport = :$entry")" ]] || die "entry TCP port $entry is already in use on Iran"
     else
       [[ -z "$(ss -Hlun "sport = :$entry")" ]] || die "entry UDP port $entry is already in use on Iran"
     fi
   done
 fi
 if [[ ( "$role" == iran && "$dr" == reverse ) || ( "$role" == kharej && "$dr" == direct ) ]]; then
   [[ -z "$(ss -Hltn "sport = :$tp")" && -z "$(ss -Hlun "sport = :$tp")" ]] || die "tunnel port $tp already in use"
 fi
}
select_docker_source(){
 [[ -n "$DOCKER_NETWORK" ]] || return 0
 [[ "$ENGINE" == wireguard && "$LAYOUT" == iran ]] || die "--docker-network requires Iran-panel WireGuard mode"
 command -v docker >/dev/null || die "Docker is unavailable"
 local selection
 selection="$(docker network inspect "$DOCKER_NETWORK" | python3 -c 'import json,sys,ipaddress; a=json.load(sys.stdin)[0]; assert a["Driver"]=="bridge", "select a local Docker bridge network"; nets=[str(ipaddress.IPv4Network(x["Subnet"])) for x in a["IPAM"]["Config"] if ":" not in x.get("Subnet","")]; assert len(nets)==1, "network must have exactly one IPv4 subnet"; print(nets[0]); print(a.get("Options",{}).get("com.docker.network.bridge.name") or ("docker0" if a["Name"]=="bridge" else "br-"+a["Id"][:12]))')" || die "could not resolve Docker bridge"
 SOURCE="$(sed -n '1p' <<<"$selection")"; SOURCE_IF="$(sed -n '2p' <<<"$selection")"
 info "Selected Docker network $DOCKER_NETWORK: $SOURCE via $SOURCE_IF (all containers on this network)"
}
firewall_add(){
 [[ $OPEN_FW == 1 ]] || return 0
 dry && { info "Dry-run: firewall requirements recorded in firewall.tsv"; return 0; }
 local n proto tag
 tag="corex-$(get secret | cut -c1-12)"
 : > "$STATE/firewall-owned.tsv"
 if command -v ufw >/dev/null && LC_ALL=C ufw status | grep -q '^Status: active'; then
  while read -r n proto; do
   if LC_ALL=C ufw status | grep -Eq "^$n/$proto([[:space:]]|$)"; then
    info "Preserving existing UFW rule for $n/$proto; verify that it permits your traffic"; continue
   fi
   ufw allow "$n/$proto" comment "$tag"
   printf 'ufw %s %s %s\n' "$n" "$proto" "$tag" >> "$STATE/firewall-owned.tsv"
  done < "$STATE/firewall.tsv"
 elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
  while read -r n proto; do
   if firewall-cmd --query-port="$n/$proto" >/dev/null 2>&1 || firewall-cmd --permanent --query-port="$n/$proto" >/dev/null 2>&1; then
    info "Preserving existing firewalld setting for $n/$proto"; continue
   fi
   firewall-cmd --permanent --add-port="$n/$proto"
   printf 'firewalld %s %s -\n' "$n" "$proto" >> "$STATE/firewall-owned.tsv"
   firewall-cmd --add-port="$n/$proto"
  done < "$STATE/firewall.tsv"
 else info "No active UFW/firewalld detected; local firewall unchanged."
 fi
}
firewall_remove(){
 dry && return 0
 [[ -f "$STATE/firewall-owned.tsv" ]] || return 0
 local backend n proto tag
 while read -r backend n proto tag; do
  if [[ "$backend" == ufw ]] && command -v ufw >/dev/null; then
   # Only remove a UFW rule still marked with our unique installation tag.
   if LC_ALL=C ufw status | grep -E "^$n/$proto([[:space:]]|$)" | grep -Fq "$tag"; then ufw --force delete allow "$n/$proto" || true; fi
  elif [[ "$backend" == firewalld ]] && command -v firewall-cmd >/dev/null; then
   firewall-cmd --permanent --remove-port="$n/$proto" || true
   firewall-cmd --remove-port="$n/$proto" || true
  fi
 done < "$STATE/firewall-owned.tsv"
}
deploy(){
 local engine role exec_line env_line=''
 engine="$(get engine)"; role="$(get role)"
 dry && { info "Dry-run: generated tunnel-only files under $STATE"; return; }
 command -v ss >/dev/null || die "iproute2/iproute is required"
 if [[ "$engine" == wireguard ]]; then
  install_wg
  preflight
  mkdir -p /etc/wireguard; chmod 700 /etc/wireguard
  install -m 600 "$STATE/corex-wg.conf" /etc/wireguard/corex-wg.conf
  printf "wireguard\n" > "$STATE/owned-service"
  systemctl enable --now wg-quick@corex-wg.service
  systemctl is-active --quiet wg-quick@corex-wg.service || die "WireGuard service failed; inspect journalctl -u wg-quick@corex-wg"
  return
 fi
 [[ ! -e "$UNIT" ]] || die "CoreX systemd unit already exists"
 preflight
 install_engine "$engine"
 # The service sees only its own config/key files, not root-owned token/state.
 if ! id corex-tunnel >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin corex-tunnel
 fi
 chgrp corex-tunnel "$STATE"; chmod 750 "$STATE"
 local f
 for f in tls.crt tls.key engine.json engine.toml chisel.key auth.json auth.env launch.sh; do
  [[ ! -f "$STATE/$f" ]] || { chgrp corex-tunnel "$STATE/$f"; chmod g+r "$STATE/$f"; }
 done
 if [[ "$engine" == frp ]]; then
  if [[ "$role" == iran ]]; then exec_line="$BIN_DIR/frps"; else exec_line="$BIN_DIR/frpc"; fi
  "$exec_line" verify -c "$STATE/engine.json" || die "FRP rejected generated config"
  exec_line+=" -c $STATE/engine.json"
 elif [[ "$engine" == backhaul ]]; then exec_line="$BIN_DIR/backhaul -c $STATE/engine.toml"
 else chmod 750 "$STATE/launch.sh"; exec_line="$STATE/launch.sh"; [[ ! -f "$STATE/auth.env" ]] || env_line="EnvironmentFile=$STATE/auth.env"
 fi
 cat > "$UNIT" <<EOF
[Unit]
Description=CoreX panel-independent tunnel
Wants=network-online.target
After=network-online.target
[Service]
Type=simple
User=corex-tunnel
Group=corex-tunnel
$env_line
ExecStart=$exec_line
Restart=always
RestartSec=3
NoNewPrivileges=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
[Install]
WantedBy=multi-user.target
EOF
 printf "systemd\n" > "$STATE/owned-service"
 systemctl daemon-reload
 systemctl enable --now corex-tunnel.service
 sleep 2
 systemctl is-active --quiet corex-tunnel.service || die "service failed; inspect journalctl -u corex-tunnel"
}
print_token(){
 [[ -f "$STATE/token" ]] || die "token available on Iran only"
 printf '\nRun the same CoreX version on Kharej and paste this token (keep private):\n'
 cat "$STATE/token"
 printf '\n'
}
instructions(){
 local role engine dr tp tr
 role="$(get role)"; engine="$(get engine)"; dr="$(get direction)"; tp="$(get tunnel_port)"; tr="$(get transport)"
 if [[ "$(get layout)" == egress ]]; then
  if [[ "$role" == iran ]]; then
   info "Allow TCP $tp on Iran for the link from Kharej."
   info "After pairing, run sudo corex check and sudo corex endpoint on Iran."
  else
   info "Run sudo corex check on Iran to confirm traffic exits here."
  fi
  return 0
 fi
 if [[ "$engine" == wireguard ]]; then
  if [[ "$role" == iran ]]; then
   info "Panel stays on Iran. Source policy: $(get source), interface: $(get source_interface)"
   if [[ -z "$(get source_interface)" ]]; then info "Bind the panel/service's outgoing connections to 10.203.254.1. No global default route change."; fi
   if [[ -n "$(get source_interface)" ]]; then info "Only forwarded traffic entering the selected panel interface and source CIDR uses the tunnel."; fi
  fi
  [[ ( "$role" == iran && "$dr" == reverse ) || ( "$role" == kharej && "$dr" == direct ) ]] && info "Allow UDP $tp at the receiver's local/datacenter firewall."
 else
  if [[ "$role" == iran ]]; then
   info "Panel stays on Kharej. Use Iran's public IP in the panel's advertised client addresses."
   generate ports "$STATE"
   if [[ "$engine" == frp && ( "$tr" == quic || "$tr" == kcp ) ]]; then info "Allow UDP $tp (and TCP $tp if the engine listens on it)."; else info "Allow TCP $tp on Iran."; fi
   info "Allow the selected public entry ports/protocols in the local/datacenter firewall; do not expose panel admin ports."
  else
   info "The existing panel/service must listen on the mapped target ports. No panel restart or configuration edits."
   generate ports "$STATE"
  fi
 fi
 info "Service status is not proof of working forwarding; test traffic through a panel-created client."
}
install_self(){
 dry && return 0
 if [[ -f "${BASH_SOURCE[0]}" && "${BASH_SOURCE[0]}" != /dev/* && "${BASH_SOURCE[0]}" != /proc/* ]]; then
  [[ "$(realpath "${BASH_SOURCE[0]}")" == /usr/local/bin/corex ]] || install -m 755 "${BASH_SOURCE[0]}" /usr/local/bin/corex
 else
  info "For persistent CLI access, save this version as /usr/local/bin/corex (do not mix branches)."
 fi
}
iran(){
 root; deps
 if [[ -z "$ENGINE" ]]; then if [[ "$LAYOUT" == iran ]]; then ENGINE=wireguard; else ENGINE=frp; fi; fi
 TUNNEL_PORT=${TUNNEL_PORT:-8443}
 select_docker_source; getip; setup_dir
 generate iran "$STATE" "$ENGINE" "$TRANSPORT" "$LAYOUT" "$DIRECTION" "$PUBLIC_IP" "$KHAREJ_IP" "$TUNNEL_PORT" "$PORTS" "$TARGET" "$SOURCE" "$SOURCE_IF" "$ALLOW_UNVERIFIED"
 deploy; firewall_add; install_self; instructions; print_token
}
egress(){
 LAYOUT=egress
 ENGINE=frp
 TRANSPORT=websocket
 PORTS=${PORTS:-11080}
 TUNNEL_PORT=${TUNNEL_PORT:-24461}
 iran
}
kharej(){
 root; deps; setup_dir
 if [[ -z "$TOKEN" ]]; then [[ -t 0 ]] || die "provide --token"; read -rsp 'Paste Iran token: ' TOKEN; echo; fi
 generate kharej "$STATE" 3<<<"$TOKEN"
 unset TOKEN
 deploy; firewall_add; install_self; instructions
}
require_egress_iran(){
 root
 [[ -f "$STATE/state.json" ]] || die "CoreX not installed"
 [[ "$(get role)" == iran && "$(get layout)" == egress ]] || die "run this on the Iran host in egress mode"
}
endpoint(){
 require_egress_iran
 generate ports "$STATE"
 info "Username: corex"
 info "Password: $(get socks_password)"
}
check(){
 require_egress_iran
 dry && die "the exit check requires a live connection"
 systemctl is-active --quiet corex-tunnel.service || die "CoreX service stopped; run sudo corex status"
 local port exit_ip
 port=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ports"][0]["entry"])' "$STATE/state.json")
 [[ -n "$(ss -Hltn "src 127.0.0.1 and sport = :$port")" ]] || die "Kharej is not connected; check CoreX on Kharej and TCP $(get tunnel_port) on Iran"
 exit_ip=$(printf 'proxy = "socks5h://127.0.0.1:%s"\nproxy-user = "corex:%s"\n' "$port" "$(get socks_password)" |
  curl -q --config - --noproxy '' --proto '=https' --fail --silent --show-error --max-time 10 https://api.ipify.org) ||
  die "SOCKS5 is listening, but the public exit IP could not be verified"
 python3 -c 'import ipaddress,sys; print("Public exit IP:", ipaddress.IPv4Address(sys.argv[1]))' "$exit_ip"
}
status(){
 [[ -f "$STATE/state.json" ]] || die "CoreX not installed"
 info "CoreX $(get role): $(get engine) / $(get transport) / $(get layout)"
 generate ports "$STATE"
 dry && return 0
 if [[ "$(get engine)" == wireguard ]]; then wg show corex-wg
 else systemctl --no-pager --full status corex-tunnel.service || true; fi
}
uninstall(){
 root; [[ -f "$STATE/state.json" ]] || die "No CoreX 3 state; use original installer for legacy versions"
 local engine; engine="$(get engine)"
 if ! dry && [[ -f "$STATE/owned-service" ]]; then
  if [[ "$(cat "$STATE/owned-service")" == wireguard ]]; then
   systemctl disable --now wg-quick@corex-wg.service
   rm -f /etc/wireguard/corex-wg.conf
  elif [[ "$(cat "$STATE/owned-service")" == systemd ]]; then
   systemctl disable --now corex-tunnel.service
   rm -f "$UNIT"; systemctl daemon-reload
  fi
 fi
 firewall_remove
 # Remove only files created by CoreX, never wipe a caller-supplied directory.
 local f
 for f in state.json token engine.json engine.toml tls.crt tls.key chisel.key auth.json auth.env launch.sh wg.private corex-wg.conf wg-hook.sh wan firewall.tsv firewall-owned.tsv owned-service; do rm -f "$STATE/$f"; done
 rmdir "$STATE" 2>/dev/null || true
 info "Removed CoreX tunnel configuration; panel and installed shared packages untouched."
}
ask(){ local var="$1" prompt="$2" default="$3" ans; read -rp "$prompt [$default]: " ans; printf -v "$var" '%s' "${ans:-$default}"; }
advanced_menu(){
 [[ -t 0 ]] || { usage; exit 1; }
 local choice
 echo "CoreX $VERSION | 1) Iran  2) Kharej  3) Status  4) Token  5) Uninstall"
 ask choice 'Select' 1
 case "$choice" in
  1)
   ask LAYOUT 'Panel location: kharej / iran' kharej
   if [[ "$LAYOUT" == kharej ]]; then
    ask ENGINE 'Engine: frp / backhaul / chisel' frp
    case "$ENGINE" in
      frp) ask TRANSPORT 'Transport: websocket / tcp / kcp / quic' websocket;;
      backhaul) ask TRANSPORT 'Transport: wss / wssmux' wssmux
        info "Warning: upstream Backhaul WSS skips peer certificate verification."
        local confirm; ask confirm 'Accept this limitation? y/N' N; [[ "$confirm" == y ]] || die "choose FRP or Chisel instead"; ALLOW_UNVERIFIED=1;;
      chisel) TRANSPORT=ssh-http;;
      *) die "unknown engine";;
    esac
    ask PORTS 'Service ports (comma-separated, ranges, UDP prefix)' 443
    ask TARGET 'Service IP on Kharej' 127.0.0.1
   elif [[ "$LAYOUT" == iran ]]; then
    ENGINE=wireguard; TRANSPORT=udp
    if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
     docker network ls --filter driver=bridge --format '{{.Name}}'
     ask DOCKER_NETWORK 'Dedicated panel Docker bridge name (blank: manual source binding)' ""
    fi
    if [[ -z "$DOCKER_NETWORK" ]]; then
     ask SOURCE 'Panel source CIDR (default: bind panel egress to dedicated WG address)' 10.203.254.1/32
     if [[ "$SOURCE" != 10.203.254.1/32 ]]; then ask SOURCE_IF 'Dedicated panel bridge/interface' ""; fi
    fi
    ask DIRECTION 'Direction: reverse / direct' reverse
    if [[ "$DIRECTION" == direct ]]; then ask KHAREJ_IP 'Kharej public IP' ""; fi
   else die "invalid panel location"; fi
   ask TUNNEL_PORT 'Tunnel receiver port' 8443
   local fw; ask fw 'Open selected ports in active local firewall? y/N' N; [[ "$fw" != y ]] || OPEN_FW=1
   iran;;
  2) local fw; ask fw "Open required ports in active local firewall? y/N" N; [[ "$fw" != y ]] || OPEN_FW=1; kharej;;
  3) status;;
  4) print_token;;
  5) local yes; ask yes 'Remove only CoreX tunnel? y/N' N; [[ "$yes" == y ]] && uninstall;;
  *) usage;;
 esac
}
menu(){
 [[ -t 0 ]] || { usage; exit 1; }
 local choice
 if [[ -f "$STATE/state.json" ]]; then
  echo "CoreX $VERSION | 1) Status  2) Test exit  3) SOCKS5 settings  4) Pairing token  5) Uninstall"
  ask choice 'Select' 1
  case "$choice" in
   1) status;; 2) check;; 3) endpoint;; 4) print_token;;
   5) ask choice 'Remove CoreX tunnel? y/N' N; [[ "$choice" != y ]] || uninstall;;
   *) die "unknown option";;
  esac
 else
  echo "CoreX $VERSION"
  echo "1) Start on Iran — keep the app here, send its traffic out through Kharej"
  echo "2) Join from Kharej — paste the pairing token"
  echo "3) Advanced setup — public port forwarding or WireGuard"
  ask choice 'Select' 1
  case "$choice" in
   1) egress;; 2) kharej;; 3) advanced_menu;; *) die "unknown option";;
  esac
 fi
}
case "$CMD" in egress) egress;; endpoint) endpoint;; check) check;; iran) iran;; kharej) kharej;; status) status;; token) print_token;; ports) generate ports "$STATE";; uninstall) uninstall;; menu) menu;; help|-h|--help) usage;; *) die "unknown command: $CMD";; esac
