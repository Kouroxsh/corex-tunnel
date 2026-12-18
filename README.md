# CoreX Tunnel

CoreX is a Bash tunnel manager for a server in Iran and a server abroad (Kharej). It is **not a proxy panel, client configuration generator, or user manager**. An existing panel on the Iran server is required.

```
Client -> existing panel/Xray (Iran) -> CoreX tunnel -> Kharej -> internet
                                  Kharej initiates the connection in reverse mode
```

All subscriptions, users, traffic limits, inbound protocols, ports, routing policy and client links are managed by the server owner's panel. CoreX never creates a user-facing inbound, client link, user UUID, subscription, QR code or local test proxy. CoreX also does not edit panel configuration files, upgrade the panel core, modify its database, or restart its services. The owner adds only the tunnel attachment and chooses which existing inbound traffic to route through it.

## Tunnel options

| Link | Transport | Direction |
| --- | --- | --- |
| Xray VLESS Encryption | XHTTP (default) | Reverse / direct |
| Xray VLESS Encryption | gRPC (HTTP/2) | Reverse / direct |
| Xray VLESS Encryption | mKCP (UDP) | Reverse / direct |
| strongSwan IKEv2/IPsec | ESP encapsulated in UDP | Reverse / direct |

Bare Raw TCP is not a selectable inter-server transport. XHTTP and gRPC still use TCP underneath. These choices do not change the client protocol in the panel. No CDN, domain or TLS certificate is required for the provided modes. VLESS Encryption protects the link but is not TLS camouflage; none of these methods guarantees resistance to filtering. IKEv2 and mKCP require a usable UDP route.

Reverse: the foreign endpoint initiates the inter-server link. Direct: Iran initiates the link. Neither works during a full shutdown of the relevant route.

## Install

Requirements: Linux, root, systemd (with LoadCredential support on the foreign Xray host), and an installed supported panel with a compatible Xray on the Iran server. For Xray links, the panel core needs Xray 25.10.15 or newer. The panel owner upgrades it if necessary; CoreX does not perform that upgrade.

On Iran:

```bash
bash <(curl -Ls https://raw.githubusercontent.com/kouroxsh/corex-tunnel/main/corex.sh)
```

Select Iran, then the existing panel, direction and tunnel transport. CoreX prepares tunnel credentials and prints:

1. The tunnel-only configuration fragment for your existing panel, including an example routing rule. Merge the fragment into the panel's own core settings; do not replace the full configuration or publish the tunnel endpoint to clients.
2. A token command for the foreign server.

On Kharej, run the printed command using the same CoreX version. A separate `corex-exit.service` is used for the Xray tunnel endpoint and its config is stored in `/etc/corex/exit.json`. Existing Xray installations are reused where possible, not overwritten; if an Xray binary is unavailable, the official XTLS installer is used on Kharej only. IKEv2 uses strongSwan instead.

### Integrate with your panel

All integrations are explicit, with no automatic panel writes or service restarts.

- **Marzban:** merge the snippet into Core Settings. For reverse Xray, add `corex-in` to the existing `XRAY_EXCLUDE_INBOUND_TAGS` list (preserve other tags).
- **Marzneshin:** merge the snippet into the node's Xray settings; never attach the tunnel inbound to a user-facing service.
- **PasarGuard:** merge the snippet into the relevant core and exclude the reverse tunnel inbound from user links. The tunnel must listen on the actual node.
- **3x-ui / x-ui:** use the Advanced Template to attach the tunnel; do not create a user-managed inbound for the tunnel endpoint.

Select the existing inbound tags and routing priority yourself, maintaining any local-network, API or other routing rules. For IKEv2, the snippet includes a DNS example; merge it only if appropriate for the panel's DNS policy.

The snippet is stored in `/etc/corex/panel-snippet.txt`. It includes tunnel secrets. Keep it private, as well as the token and `/etc/corex/corex.env`.

## CLI

```bash
# Iran (existing panel auto-detected if --panel omitted)
corex iran --panel marzban --tunnel-transport xhttp
corex iran --panel xui --tunnel-transport grpc --direct --kharej-ip <KHAREJ-IP>
corex iran --panel pasarguard --tunnel-transport mkcp
corex iran --panel marzneshin --ikev2

# Kharej — paste the token printed by Iran
corex kharej --token 'cx2:...'

# Both
corex status

# Iran
corex token
corex panel-snippet
# Remove only CoreX objects from the panel first, then:
corex uninstall --panel-detached

# Kharej
corex uninstall
```

Xray links use `cx2:` tokens; IKEv2 uses `cx1:`. These are Base64-encoded, not encrypted.

| Option | Details |
| --- | --- |
| `--panel NAME` | `marzban`, `marzneshin`, `pasarguard`, `xui`, or auto-detect |
| `--tunnel-transport` | `xhttp`, `grpc`, `mkcp` |
| `--direct --kharej-ip IP` | Iran initiates the tunnel |
| `--ikev2` | IPsec link; replaces Xray on Kharej only |
| `--tunnel-port N` | Default 8443 (UDP for mKCP; TCP otherwise) |
| `--public-ip IP` | Override detected Iran public IPv4 |
| `--tune` | Optional host-wide network tuning, off by default |
| `--xray-zip FILE` | Local Xray installer archive for Kharej |
| `--dry-run DIR` | Generate tunnel files only; specify a panel and an Xray binary for offline tests |

UDP 500/4500 must be reachable for IKEv2. For reverse Xray, open the selected port on Iran; for direct Xray, open it on Kharej. Account for datacenter firewalls.

## Health and migration

`corex status` checks the tunnel transport, not a customer's end-to-end traffic. Use a client from your existing panel to test actual forwarding and exit IP. CoreX does not create a diagnostic user or SOCKS proxy. UDP socket presence alone is not proof of a functioning tunnel.

**Breaking changes in 2.0:** standalone mode, user flags, client-link commands and the purge option are removed. `panel-sync` is a compatibility alias that only shows the panel snippet and does not change routing. Uninstall legacy 1.x installations using their original version first, particularly those that modified a shared Xray service or panel files. Then install 2.0 on both ends. The new uninstall refuses to automatically restore legacy shared configuration, never removes the Xray package, and requires explicit confirmation that the Iran panel attachment has been removed.

## Validation

Run `bash tests/smoke.sh` (requires Python 3, OpenSSL and standard Linux command-line tools) for offline Bash/configuration smoke tests. Live Xray transport interoperability, systemd service deployment, panel integrations and real-network performance/filtering behavior must be tested before production use.

## License

MIT
