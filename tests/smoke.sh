#!/usr/bin/env bash
# Offline-only smoke test: no installation, real network, systemd or panel writes.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/mock-xray" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
 uuid) cat /proc/sys/kernel/random/uuid;;
 vlessenc) printf '{"decryption":"mlkem768x25519plus.native.600s.abc","encryption":"mlkem768x25519plus.native.0rtt.def"}\n';;
 run) python3 -m json.tool "${@: -1}" >/dev/null;;
 *) echo "Xray mock";;
esac
MOCK
chmod +x "$TMP/mock-xray"
export XRAY_BIN="$TMP/mock-xray"
bash -n "$ROOT/corex.sh"
for panel in marzban marzneshin pasarguard xui; do
  for transport in xhttp grpc mkcp; do
    for direction in reverse direct; do
      d="$TMP/$panel-$transport-$direction"; opts=()
      if [[ "$direction" == direct ]]; then opts+=(--direct --kharej-ip 198.51.100.2); fi
      bash "$ROOT/corex.sh" iran --panel "$panel" --public-ip 192.0.2.1 "${opts[@]}" --tunnel-transport "$transport" --dry-run "$d/iran" > "$TMP/output"
      token=$(grep -oE 'cx2:[A-Za-z0-9+/=]+' "$TMP/output" | head -1)
      [[ -n "$token" ]]
      bash "$ROOT/corex.sh" kharej --token "$token" --dry-run "$d/kharej" >/dev/null
      python3 - "$transport" "$direction" "$d" <<'PY'
import json, sys, pathlib
t,d,p=sys.argv[1:]; p=pathlib.Path(p)
i=(p/'iran/panel-snippet.txt').read_text()
assert not (p/'iran/exit.json').exists()
assert not (p/'iran/config.json').exists()
assert 'USER_' not in (p/'iran/corex.env').read_text()
assert 'user-in' not in i and 'test-socks' not in i and 'vless://' not in i
a=json.JSONDecoder().raw_decode(i[i.index('{'):])[0]
k=json.loads((p/'kharej/exit.json').read_text())
b=next(x for x in k['outbounds' if d=='reverse' else 'inbounds'] if x['tag']==('corex-out' if d=='reverse' else 'corex-in'))
assert a['streamSettings']==b['streamSettings']
assert a['streamSettings']['network']=={'mkcp':'kcp'}.get(t,t)
print(p.name, 'OK')
PY
      bash "$ROOT/corex.sh" panel-snippet --dry-run "$d/iran" >/dev/null
    done
  done
done
for direction in reverse direct; do
  d="$TMP/ikev2-$direction"; opts=()
  if [[ "$direction" == direct ]]; then opts+=(--direct --kharej-ip 198.51.100.2); fi
  bash "$ROOT/corex.sh" iran --panel xui --public-ip 192.0.2.1 "${opts[@]}" --ikev2 --dry-run "$d/iran" > "$TMP/output"
  token=$(grep -oE 'cx1:[A-Za-z0-9+/=]+' "$TMP/output" | head -1)
  [[ -n "$token" ]]
  bash "$ROOT/corex.sh" kharej --token "$token" --dry-run "$d/kharej" >/dev/null
  [[ ! -e "$d/iran/exit.json" && ! -e "$d/kharej/exit.json" ]]
  echo "IKEv2 $direction OK"
done
! bash "$ROOT/corex.sh" iran --mode standalone --dry-run "$TMP/rejected" >/dev/null 2>&1 || exit 1
! bash "$ROOT/corex.sh" link >/dev/null 2>&1 || exit 1
! bash "$ROOT/corex.sh" uninstall --dry-run "$TMP/xui-xhttp-reverse/iran" >/dev/null 2>&1 || exit 1
bash "$ROOT/corex.sh" uninstall --panel-detached --dry-run "$TMP/xui-xhttp-reverse/iran" >/dev/null
[[ ! -d "$TMP/xui-xhttp-reverse/iran" ]]
echo "Panel-only smoke tests passed"
