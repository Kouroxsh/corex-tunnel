#!/usr/bin/env bash
# Offline-only tests: no network or services. Python 3.11+ for TOML parsing.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
corex(){ bash "$ROOT/corex.sh" "$@"; }
bash -n "$ROOT/corex.sh"
for t in websocket tcp kcp quic; do
 d="$TMP/frp-$t"
 corex iran --engine frp --transport "$t" --ports '443,20000-20002,udp:5353' --public-ip 192.0.2.1 --dry-run "$d/iran" >/dev/null
 corex kharej --token "$(cat "$d/iran/token")" --dry-run "$d/kharej" >/dev/null
 python3 - "$d" "$t" <<'PY'
import json,sys,pathlib
p=pathlib.Path(sys.argv[1]);s=json.loads((p/'iran/engine.json').read_text());c=json.loads((p/'kharej/engine.json').read_text())
assert s['transport']['tls']['force'] and c['transport']['tls']['enable']
assert c['transport']['protocol']==sys.argv[2]
assert s['auth']==c['auth']
assert len(c['proxies'])==5
assert (p/'kharej/tls.crt').read_bytes()==(p/'iran/tls.crt').read_bytes()
assert '"xray"' not in (p/'iran/state.json').read_text()
assert s['allowPorts']==[{'single':n} for n in (443,5353,20000,20001,20002)]
assert ('8443 udp' if sys.argv[2] in ('kcp','quic') else '8443 tcp') in (p/'iran/firewall.tsv').read_text()
print(p.name,'OK')
PY
done
for t in wss wssmux; do
 d="$TMP/backhaul-$t"
 corex iran --engine backhaul --transport "$t" --allow-unverified-peer --ports '443,20000=8443' --public-ip 192.0.2.1 --dry-run "$d/iran" >/dev/null
 corex kharej --token "$(cat "$d/iran/token")" --dry-run "$d/kharej" >/dev/null
 python3 - "$d" <<'PY'
import sys,pathlib,tomllib
p=pathlib.Path(sys.argv[1]);s=tomllib.loads((p/'iran/engine.toml').read_text())['server'];c=tomllib.loads((p/'kharej/engine.toml').read_text())['client']
assert s['token']==c['token'] and s['transport']==c['transport']
assert s['ports']==['0.0.0.0:443=127.0.0.1:443','0.0.0.0:20000=127.0.0.1:8443']
assert s['web_port']==0 and c['web_port']==0
print(p.name,'OK')
PY
done
d="$TMP/egress"
corex egress --public-ip 192.0.2.1 --dry-run "$d/iran" >/dev/null
corex kharej --token "$(cat "$d/iran/token")" --dry-run "$d/kharej" >/dev/null
python3 - "$d" <<'PYTEST'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
server = json.loads((p / 'iran/engine.json').read_text())
client = json.loads((p / 'kharej/engine.json').read_text())
state = json.loads((p / 'iran/state.json').read_text())
assert server['proxyBindAddr'] == '127.0.0.1'
assert server['bindPort'] == client['serverPort'] == 24461
assert server['allowPorts'] == [{'single': 11080}]
assert client['loginFailExit'] is False
assert client['proxies'] == [{
    'name': 'corex-egress', 'type': 'tcp', 'remotePort': 11080,
    'plugin': {'type': 'socks5', 'username': 'corex', 'password': state['socks_password']},
}]
assert (p / 'iran/firewall.tsv').read_text() == '24461 tcp\n'
assert (p / 'kharej/firewall.tsv').read_text() == ''
print('egress OK')
PYTEST
d="$TMP/chisel"
corex iran --engine chisel --ports '443,udp:5353' --public-ip 192.0.2.1 --dry-run "$d/iran" >/dev/null
corex kharej --token "$(cat "$d/iran/token")" --dry-run "$d/kharej" >/dev/null
bash -n "$d/iran/launch.sh"; bash -n "$d/kharej/launch.sh"
python3 - "$d" <<'PY'
import json,pathlib,sys,subprocess,hashlib,base64
p=pathlib.Path(sys.argv[1]);s=json.loads((p/'iran/state.json').read_text())
pk=subprocess.check_output(['ssh-keygen','-y','-f',str(p/'iran/chisel.key')]).decode().split()[1]
assert s['fingerprint']==base64.b64encode(hashlib.sha256(base64.b64decode(pk)).digest()).decode()
assert s['fingerprint'] in (p/'kharej/launch.sh').read_text()
assert 'R:0.0.0.0:5353:127.0.0.1:5353/udp' in (p/'kharej/launch.sh').read_text()
assert len(json.loads((p/'iran/auth.json').read_text()))==1
print('chisel OK')
PY
for direction in reverse direct; do
 for mode in host docker; do
  d="$TMP/wg-$direction-$mode"; opts=()
  [[ "$direction" != direct ]] || opts+=(--direct --kharej-ip 198.51.100.2)
  [[ "$mode" != docker ]] || opts+=(--source-cidr 172.20.0.0/24 --source-interface br-example)
  corex iran --layout iran --engine wireguard --public-ip 192.0.2.1 "${opts[@]}" --dry-run "$d/iran" >/dev/null
  corex kharej --token "$(cat "$d/iran/token")" --dry-run "$d/kharej" >/dev/null
  bash -n "$d/iran/wg-hook.sh"; bash -n "$d/kharej/wg-hook.sh"
  python3 - "$d" "$direction" "$mode" <<'PY'
import pathlib,sys
p=pathlib.Path(sys.argv[1]);i=(p/'iran/corex-wg.conf').read_text();k=(p/'kharej/corex-wg.conf').read_text();hook=(p/'iran/wg-hook.sh').read_text()
assert 'Table = off' in i and 'Table = off' in k
assert ('Endpoint = ' in i)==(sys.argv[2]=='direct')
assert ('Endpoint = ' in k)==(sys.argv[2]=='reverse')
assert 'table 51888' in hook
assert ('iif br-example' in hook)==(sys.argv[3]=='docker')
assert 'ip -4 route add default dev corex-wg table 51888' in hook
print(p.name,'OK')
PY
 done
done
fail(){ if corex "$@" >/dev/null 2>&1; then echo "expected rejection" >&2; exit 1; fi; }
fail iran --engine backhaul --ports 443 --public-ip 192.0.2.1 --dry-run "$TMP/unsafe"
fail iran --engine frp --ports 8443 --public-ip 192.0.2.1 --dry-run "$TMP/collision"
fail iran --engine frp --ports '443,443' --public-ip 192.0.2.1 --dry-run "$TMP/duplicate"
fail iran --layout iran --engine wireguard --source-cidr 0.0.0.0/0 --source-interface br-example --public-ip 192.0.2.1 --dry-run "$TMP/unsafe-wg"
fail kharej --token cx3:broken --dry-run "$TMP/invalid"
fail iran --engine xray --ports 443 --public-ip 192.0.2.1 --dry-run "$TMP/xray"
corex uninstall --dry-run "$TMP/frp-tcp/iran" >/dev/null
[[ ! -e "$TMP/frp-tcp/iran/state.json" ]]
echo "All offline CoreX smoke tests passed"
