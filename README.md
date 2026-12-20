# CoreX Tunnel 3.1

Keep your app or panel on Iran and send selected TCP traffic out through Kharej. CoreX uses FRP to create an authenticated SOCKS5 endpoint on the Iran host.

## Start here

1. Download the same `corex.sh` on both Linux hosts. Run `sudo bash corex.sh` on Iran and choose **App on Iran**. Allow **TCP 24461** from Kharej in Iran's firewall.
2. Run `sudo bash corex.sh` on Kharej. Choose **Join from Kharej** and paste the pairing token. Keep the token private.
3. On Iran, run `sudo corex check` to see the public exit IPv4. Run `sudo corex endpoint` for the SOCKS5 address, username and password. Add those settings to the app's outbound proxy and route the traffic you want through it.

The SOCKS5 listener binds only to `127.0.0.1:11080`. An app on the Iran host can use it directly. Apps in a separate network namespace cannot reach the host loopback through their own loopback. This mode forwards TCP and resolves proxied domain names at the exit when the app sends a domain name to SOCKS5. The built-in check tests the SOCKS5 path. Verify app routing separately with a real client.

CoreX does not change panel configuration, client credentials or subscriptions. For an existing 3X-UI inbound, add a SOCKS outbound in the panel's Xray configuration and route the existing inbound tag to it.

For unattended installs, the Iran command is `sudo bash corex.sh egress` (optional `--public-ip`, `--tunnel-port`, `--ports`, `--open-firewall` and `--archive`). On Kharej, `sudo bash corex.sh kharej` prompts privately for the token. Use the same CoreX version on both ends for the new mode.

## App on Kharej: forward public ports from Iran

1. On Iran, run `sudo bash corex.sh` and choose **App on Kharej**. Pick FRP, Chisel or Backhaul and enter the service ports, for example `8080`. CoreX uses port **24461/TCP** for the link and targets the same service port on Kharej's loopback by default.
2. On Kharej, run the same script, choose **Join from Kharej**, and paste the token. Allow the link port and selected service ports in Iran's firewall.
3. Test by connecting to the public service port on Iran using your normal client.

For the command line, use `sudo bash corex.sh forward --engine frp --ports 8080` on Iran. Replace `frp` with `chisel` or `backhaul` as needed. Backhaul accepts TCP only and prompts for acknowledgment of its certificate-verification limitation.

## Available engines

| Engine | Link transports | Panel location | Traffic |
| --- | --- | --- | --- |
| FRP 0.72.1 | WebSocket (default), TCP+TLS, KCP+TLS, QUIC+TLS | Iran or Kharej | TCP SOCKS5 egress or TCP/UDP port forwarding |
| Backhaul 0.7.2 | WSS, WSSMux | Kharej | TCP forwarding |
| Chisel 1.12.0 | SSH-encrypted link over HTTP/WebSocket | Kharej | TCP and UDP port forwarding |

FRP uses a generated self-signed certificate trusted explicitly by the other endpoint and a random auth token. Chisel uses an SSH public-key fingerprint and an allowlist of reverse listener ports. Backhaul's upstream WSS implementation does not verify the peer certificate; it is **not the default** and requires explicit acceptance with `--allow-unverified-peer`. Plain unencrypted Backhaul modes are deliberately not exposed. No domain/CDN is required for these configurations. Transport choice is not a guarantee of filtering resistance.

Third-party binaries are downloaded from pinned official release URLs and verified against hardcoded publisher release SHA-256 digests before extraction. No engine source or binary is redistributed in this repository; upstream licenses apply to the corresponding engines.

## Advanced port forwarding

Choose **Advanced port forwarding** on Iran if you need to change the link transport, link port, service destination or local firewall settings. CoreX supports Linux on amd64 and arm64 with systemd. The `iran` CLI keeps its original default link port of 8443.

Keep pairing tokens private: they contain credentials. Transfer them over a trusted channel. The token can be pasted through the interactive menu instead of putting it into shell history.

Local UFW/firewalld modifications are optional (`--open-firewall`); confirm only the appropriate public service ports are exposed. Datacenter/cloud firewall rules may still require an administrator to open the listed ports. Never map a panel admin port unless you intentionally want it reachable.

### Port mapping examples

```bash
sudo corex iran --engine frp --transport websocket --ports '443,20000-20020' --open-firewall
```

A single port forwards to the same port on Kharej. A range prepares a set of ports for future panel inbounds without rerunning CoreX. Additional syntax:

- `8443=443`: forward Iran 8443 to Kharej 443 (choose another control port if necessary).
- `udp:5353`: UDP forwarding (FRP/Chisel).
- `both:20000-20005`: forward TCP and UDP for each selected port (FRP/Chisel).
- `--target-ip 172.20.0.5`: address reachable from the Kharej host, for example a dedicated service/container.

Maximum 256 individual protocol/port mappings. Control and public listener ports cannot overlap. Mapping changes require reconfiguring both endpoints; a predetermined range simplifies adding users/configs later. Existing listeners on the Iran entry host are checked before deployment.

```bash
sudo corex iran --engine frp --transport quic --ports '443,udp:5353'
sudo corex iran --engine frp --transport kcp --ports '443'
sudo corex iran --engine backhaul --transport wssmux --ports '443' --allow-unverified-peer
sudo corex iran --engine chisel --ports '443,udp:5353'
```

Only one CoreX installation per machine is currently supported. The examples are alternative installs, not concurrent instances.

## Management

```bash
sudo corex status
sudo corex check     # Iran-side SOCKS5 exit test
sudo corex endpoint  # private SOCKS5 credentials
sudo corex ports
sudo corex token
sudo corex uninstall
```

CoreX owns its own engine user/service, configuration and narrowly scoped firewall rules. Uninstall removes only resources owned by CoreX, preserving panel services and installed engine packages/binaries. The status command checks the systemd service; it is not proof of working client traffic. Test with your panel-created client.

If GitHub downloads are unavailable, copy the exact pinned release archive to the server and use `--archive FILE` on that host. Its checksum is still verified.

## Migration

For a WireGuard installation from CoreX 3.0, use its original `corex uninstall` on both hosts before switching to SOCKS5 egress.

### CoreX 1.x/2.x

Use the original release's uninstall procedure on each host first. CoreX 3 refuses to overwrite a legacy installation. Its new `cx3:` tokens are incompatible with previous releases. The old Xray-specific XHTTP/gRPC/mKCP and panel-coupled IKEv2 paths are replaced by the independent engines above. CoreX remains one Bash deployment script, with embedded Python for strict config and token parsing.

## Offline validation

Run `bash tests/smoke.sh` (Python 3.11+, OpenSSL, ssh-keygen, standard Linux tools). It validates the SOCKS5 egress configuration, seven reverse-forwarding configurations, port and token rejection, and dry-run cleanup. It does not download engines, run systemd, configure real firewall rules, or demonstrate production throughput.

## License

MIT for this script; see the upstream engine projects for their respective licenses.
