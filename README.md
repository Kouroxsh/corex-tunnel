# CoreX Tunnel

CoreX Tunnel is a bash script that sets up an Xray VLESS tunnel between a server in Iran and a server abroad ("Kharej"). The default is a reverse tunnel. A direct tunnel is also available (see [Direct mode](#direct-mode)), and so is an IKEv2/IPsec tunnel for personal use (see [IKEv2 tunnel](#ikev2-tunnel)).

On many Iranian networks, a connection that starts in Iran and goes to a foreign IP gets cut or throttled after the handshake, upload especially. A connection that starts abroad and comes into Iran usually doesn't. So here the Kharej server dials into the Iran server and keeps that connection open. User traffic that reaches the Iran server goes back through it and exits abroad.

```
client ──> Iran :2083 ──┐
                        │ tunnel :8443, opened by the Kharej server
           Kharej <─────┘
             │
             └──> internet
```

No domain, CDN or TLS certificate is needed. Traffic between the two servers is encrypted with VLESS encryption (`mlkem768x25519plus`), and the keys are generated on the Iran server.

## Inter-server transports (1.6)

The Xray link no longer uses bare Raw TCP. Select a transport independently of the client transport:

| Transport | Network | Notes |
|---|---|---|
| `xhttp` (default) | TCP / HTTP | Xray XHTTP framing |
| `grpc` | TCP / HTTP/2 | Alternative HTTP/2 transport |
| `mkcp` | UDP | Alternative for routes where TCP performance is poor; UDP must be allowed |
| IKEv2 | UDP / IPsec | Existing personal-use option (`--ikev2`) |

Use `corex iran --tunnel-transport xhttp`, `grpc`, or `mkcp` (or choose it in the menu). The generated `cx2:` token communicates the transport to Kharej. Both servers must run the same new version; old Xray `cx1:` tokens are rejected. IKEv2 still uses `cx1:`. Existing installations must be uninstalled and reconfigured to change the inter-server transport. This is a deliberate breaking change; your user-side transport remains independent and TCP remains available to users.

Transport diversity gives you alternatives to test, not automatic failover or guaranteed filtering resistance. HTTP framing without TLS is not equivalent to HTTPS camouflage, and UDP can be blocked. For mKCP, the tunnel receiver uses UDP on the chosen tunnel port; use the Iran standalone end-to-end status test rather than TCP socket checks. In panel mode test using a real client.


## Install

On the Iran server:

```bash
bash <(curl -Ls https://raw.githubusercontent.com/kouroxsh/corex-tunnel/main/corex.sh)
```

Pick `1` and press Enter through the prompts. At the end it prints two things:

- a command with a token, to run on the Kharej server
- a `vless://` client link, with a QR code

Run that command on the Kharej server. You can also run the install command there, pick `2`, and paste the token. Once the Kharej side connects, the client link works. The client app has to support VLESS encryption, so use a recent v2rayNG, v2rayN or Hiddify.

After install, `corex` is available on both servers and opens the same menu.

Requirements:

- Two Linux servers with root and systemd. Tested on Ubuntu 24.04. Debian and dnf/yum distros should work.
- The script installs Xray with the official XTLS installer. If GitHub is blocked on the Iran server, download `Xray-linux-64.zip` elsewhere, copy it over, and pass `--xray-zip`.
- If the default ports (`8443` for the tunnel, `2083` for users) are taken, the next free port is used.

## Test the route first

This only works if connections from Kharej into Iran are open on your route. Check with iperf3:

```bash
# Iran
iperf3 -s -p 5201 -1
# Kharej: send to Iran, then receive from Iran
iperf3 -c <IRAN-IP> -p 5201 -t 5
iperf3 -c <IRAN-IP> -p 5201 -t 5 -R
```

Good results are a useful baseline, not a guarantee of application throughput. Test UDP separately for mKCP and IKEv2.

## Direct mode

In direct mode the Iran server connects to the Kharej server, like a normal outbound. Use it when your route from Iran to abroad is not cut, or when the Iran server can't accept incoming connections.

The Iran server still generates the keys. You give it the Kharej IP, and the token tells the Kharej server which port to listen on:

```bash
# Iran (or pick 2 at the "Tunnel" prompt in the menu)
corex iran --direct --kharej-ip <KHAREJ-IP>
# Kharej
corex kharej --token 'cx2:...'
# Iran
corex status
```

Differences from reverse mode:

- The tunnel port (`8443` by default) is opened on the Kharej server, not on the Iran server.
- On Iran, `status` checks that the Kharej port is reachable, then sends a test request through the tunnel.
- In panel mode, the script adds an outbound named `corex-out` instead of the `corex-in` inbound, so nothing needs to be hidden from user links.

To test the route, run the iperf3 check below with the roles swapped: server on Kharej, client on Iran.

## IKEv2 tunnel

> **For personal use only.** IKE and ESP packets are easy for filtering systems to recognize and can't be disguised. Don't use this mode for a service with many users.

In this mode the link between the two servers is an IKEv2/IPsec tunnel run by strongSwan in the Linux kernel instead of Xray. It is fast and uses little CPU. Users still connect to Xray on the Iran server as before; only the link to Kharej changes. The Kharej server doesn't need Xray at all.

It works in both directions:

```bash
# reverse: Kharej connects to Iran (or pick "IKEv2" at the "Tunnel type" prompt in the menu)
corex iran --ikev2
# direct: Iran connects to Kharej
corex iran --ikev2 --direct --kharej-ip <KHAREJ-IP>
# Kharej, in both cases
corex kharej --token 'cx1:...'
```

How it works:

- Both servers get a `corex0` interface. Iran's Xray sends user traffic from `10.88.0.1`, a routing rule puts it into `corex0`, and the kernel encrypts it to Kharej. Kharej NATs it out to the internet.
- Xray on Iran resolves domain names with 1.1.1.1 and 8.8.8.8 through the tunnel, so Iran's DNS is never used.
- UDP `500` and `4500` must be open on the server that receives the connection: Iran in reverse mode, Kharej in direct mode. ESP always goes inside UDP 4500.
- The server that connects checks the tunnel every 20 seconds and reconnects if it is down. You can set up the two servers in either order.
- If the server already runs strongSwan, the tunnel goes in its own file, `corex.conf`, next to your existing config. Uninstall removes only that file; strongSwan stays installed.
- With a panel, the script prints the outbound, routing rule and `dns` block to paste. It doesn't edit the panel by itself in this mode.

Before using it, test that IPsec passes on your route. If `corex status` shows the tunnel down while UDP 500/4500 is open, the route is blocking it; use the Xray tunnel instead.

## With a panel

If the Iran server runs a panel, pick `1` and then Panel mode. The script detects the panel itself. After that, traffic from all user inbounds goes through the tunnel, and you keep managing users in the panel as before.

- **Marzban and Marzneshin** are set up automatically:
  - The script adds the tunnel inbound and a routing rule to the panel's Xray config, then restarts the panel.
  - On Marzban, the tunnel inbound is put in `XRAY_EXCLUDE_INBOUND_TAGS`, so it doesn't show up in user links. On Marzneshin, don't add it to any service.
- **PasarGuard and 3x-ui / x-ui** keep their config where the script can't edit it. The script prints JSON to paste into the panel:
  - PasarGuard: Settings → Cores
  - x-ui: Xray Configs → Advanced Template

Notes for Marzban and Marzneshin:

- Their default images ship Xray 24.12 and 25.2. The reverse tunnel needs 25.10.15 or newer. The script puts a current Xray in the panel's data folder and points `XRAY_EXECUTABLE_PATH` at it, the same thing `marzban core-update` does.
- Files are backed up to `/etc/corex/` before any change, and the new config is tested with the panel's own Xray. If the panel doesn't come back up with the tunnel after the restart, the changes are rolled back.
- After adding inbounds later, run `corex panel-sync`.
- Marzban and PasarGuard push the same config to their nodes. In reverse mode, users connected to a node don't go through this tunnel, because the Kharej server only connects to the main server. In direct mode, nodes also connect to the Kharej server.

## Without the menu

```bash
corex iran                          # standalone
corex iran --mode panel             # use the panel on this server
corex iran --transport xhttp --user-port 443
corex iran --direct --kharej-ip 1.2.3.4   # Iran connects to Kharej
corex iran --ikev2                  # IKEv2 tunnel instead of Xray (personal use)
corex kharej --token 'cx2:...'
corex status                        # on Iran, also sends a test request through the tunnel
corex token | link                  # print the Kharej command / client link again
corex panel-sync
corex uninstall [--purge]           # --purge also removes Xray
```

| Option | Description |
|---|---|
| `--panel marzban\|marzneshin\|pasarguard\|xui` | pick the panel instead of auto-detecting it |
| `--direct --kharej-ip IP` | direct tunnel, Iran connects to Kharej |
| `--ikev2` | IKEv2/IPsec tunnel between the servers instead of Xray (personal use) |
| `--tunnel-port`, `--user-port` | default `8443` and `2083` |
| `--tunnel-transport xhttp\|grpc\|mkcp` | inter-server transport (default XHTTP) |
| `--transport ws\|xhttp\|tcp` | user transport, default `ws` |
| `--public-ip` | Iran IP put in the token, detected by default |
| `--no-tune` | skip BBR and TCP buffer tuning |
| `--xray-zip FILE` | install Xray from a local zip |
| `--dry-run DIR` | only write the config to DIR, change nothing |

## Troubleshooting

- **`status` says Kharej is not connected:** the tunnel port has to be open on the Iran server, including in the datacenter's firewall. On the Kharej server, check `journalctl -u xray -n 50`.
- **Direct mode, `Cannot reach Kharej`:** the port has to be open on the Kharej server. If it is and the test still fails, the route from Iran is being filtered. Use reverse mode.
- **IKEv2 tunnel is down:** UDP 500 and 4500 have to be open on the server that receives the connection, including in the datacenter's firewall. Check `journalctl -u strongswan -n 50` on both servers. If you see no packets arriving at all, the route is blocking IPsec.
- **`generated Xray config is invalid`:** the Xray on that server is too old.
- **The client app won't connect:** update it (it needs VLESS encryption support), or try `--transport tcp`.
- **`blocked by a finalrule` in the Kharej log:** the config was edited by hand. The `freedom` outbound needs `{"action":"allow"}` in `finalRules`.

The install log is at `/var/log/corex.log`.

## Limitations

- In a full internet shutdown, this tunnel stops working, like any other.
- If filtering starts blocking connections from abroad into Iran too, this approach stops working.
- The Xray reverse link can share underlying connections; packet loss or congestion may affect multiple users. mKCP uses UDP but does not guarantee better performance.
- The token and `/etc/corex/corex.env` contain the tunnel keys. Don't share them.

## License

MIT
