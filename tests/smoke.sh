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
for engine in frp chisel backhaul; do
 d="$TMP/forward-$engine"
 opts=()
 [[ "$engine" != backhaul ]] || opts+=(--allow-unverified-peer)
 corex forward --engine "$engine" --ports '8080,9443=443' --public-ip 192.0.2.1 "${opts[@]}" --dry-run "$d/iran" >/dev/null
 corex kharej --token "$(cat "$d/iran/token")" --dry-run "$d/kharej" >/dev/null
 python3 - "$d" "$engine" <<'PYTEST'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
state = json.loads((p / 'iran/state.json').read_text())
joined = json.loads((p / 'kharej/state.json').read_text())
assert state['engine'] == sys.argv[2]
assert state['transport'] == {'frp': 'websocket', 'chisel': 'ssh-http', 'backhaul': 'wssmux'}[sys.argv[2]]
assert state['layout'] == 'kharej'
assert state['tunnel_port'] == 24461
assert state['target_ip'] == '127.0.0.1'
assert state['ports'] == [
    {'protocol': 'tcp', 'entry': 8080, 'target': 8080},
    {'protocol': 'tcp', 'entry': 9443, 'target': 443},
]
assert joined == dict(state, role='kharej')
print(p.name, 'OK')
PYTEST
done
fail(){ if corex "$@" >/dev/null 2>&1; then echo "expected rejection" >&2; exit 1; fi; }
fail iran --engine backhaul --ports 443 --public-ip 192.0.2.1 --dry-run "$TMP/unsafe"
fail iran --engine frp --ports 8443 --public-ip 192.0.2.1 --dry-run "$TMP/collision"
fail iran --engine frp --ports '443,443' --public-ip 192.0.2.1 --dry-run "$TMP/duplicate"
fail forward --engine backhaul --ports 8080 --public-ip 192.0.2.1 --dry-run "$TMP/forward-backhaul-no-consent"
fail forward --engine backhaul --ports udp:5353 --allow-unverified-peer --public-ip 192.0.2.1 --dry-run "$TMP/forward-backhaul-udp"
fail iran --engine wireguard --public-ip 192.0.2.1 --dry-run "$TMP/removed-engine"
fail kharej --token cx3:broken --dry-run "$TMP/invalid"
fail iran --engine xray --ports 443 --public-ip 192.0.2.1 --dry-run "$TMP/xray"
corex uninstall --dry-run "$TMP/frp-tcp/iran" >/dev/null
[[ ! -e "$TMP/frp-tcp/iran/state.json" ]]
echo "All offline CoreX smoke tests passed"
