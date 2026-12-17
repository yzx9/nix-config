# cvcd-router0

## Campus gateways

Clients on `10.6.141.0/24` can select either `10.6.141.254` (LAN1) or
`10.6.141.253` (`campus-usb`) as their IPv4 gateway. Both ports connect to
the same campus switch; the router does not bridge them or serve campus DHCP.
Both share the mobile ECMP route. The choice of gateway selects the campus
cable, not a particular WAN. Neither gateway IP moves when its cable is lost.

LAN1 is the main route. USB client connections carry a conntrack mark so
replies use table 10153 and leave through USB. Traffic to other campus subnets
is forwarded to `10.6.141.1` on the incoming port without NAT; `.1` can reply
directly to the client. SSH access stays on LAN1 and Tailscale.

## Dual PPPoE

Both modems bridge Internet service, with LAN DHCP and RA off. Each physical
port keeps a local management address, not an Internet gateway. Campus clients
can ping and access the web interfaces of both modems, even without PPP.

| Peer | Ethernet | R6S / modem | Source table | Fallback metric |
| --- | --- | --- | --- | --- |
| `ppp-wan1` | `enP3p49s0` via AP | `192.168.1.254` / `192.168.1.1` | 10001 | 501 |
| `ppp-wan2` | `end0` | `192.168.2.2` / `192.168.2.1` | 10002 | 502 |

The ISP can assign the same peer IP to both links. Routes use the device, not
that IP. Each session gets an independent default after IPCP. With both up,
`cm-ecmp.timer` adds an equal-weight default at metric 100 and pins local
sockets by source. Stopping the timer removes the overlay and source rules;
the remaining defaults prefer WAN1. Carrier loss triggers a redial. A lost
PPP session behind the AP relies on LCP echoes; this is not an Internet probe.

## Provisioning and migration

1. Check `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the board against
   `system_cvcd-router0` in `secrets/agenix-rules.nix`. Preserve the matching
   private host key across reflashes.
2. On a trusted workstation, run `just edit-secret secrets/pppoe-wan1.age` for
   WAN1 (use `pppoe-wan2.age` for WAN2). Enter only the corresponding peer's
   options, replacing the placeholders and escaping `"` and `\` as needed:

   ```text
   user "ISP account"
   password "ISP password"
   ```

3. `git add secrets/pppoe-wan1.age` so the flake includes the ciphertext.
   A missing credential skips only that peer. Never put plaintext credentials
   in Nix or on the command line.
4. Use a wired LAN management session; switching can restart both peers.
   Before deploying, stop the temporary foreground WAN1 dialer with Ctrl+C.
   The test host route leaves with its device. Leave any temporary WAN2
   metric-50 override in place for the switch. Run `just deploy cvcd-router0`.

## Verify on the router

```sh
sudo journalctl -b -u pppd-wan1 -u pppd-wan2 --no-pager -n 40
ip -4 route show table 10001
ip -4 route show table 10002
ip -4 route show default
ping -I ppp-wan1 -c 3 180.76.76.76
ping -I ppp-wan2 -c 3 223.5.5.5
```

Check for both PPP defaults and both metric-100 next hops. If the temporary
`default dev ppp-wan2 metric 50` still exists, remove only that override with
`sudo ip -4 route del default dev ppp-wan2 metric 50`. Otherwise it overrides
ECMP. Test a LAN client too. To isolate a failed new line, stop only its
`pppd-wan1.service`; the other PPP default remains independent.

## Wi-Fi

The AP bridges stations, the R6S WAN1 port and modem 1. Only use trusted
stations: this segment has access to campus resources. Do not bridge it to
a campus port. A successful PPP session does **not** confirm isolation of
ordinary Ethernet traffic from the ISP. Verify that non-PPPoE traffic cannot
cross the modem bridge or separate the networks before enabling DHCP.

Until then, use a free static `192.168.1.x/24` address with gateway
`192.168.1.254`. Once isolated, check `.100`–`.200` for conflicting leases,
confirm the AP and modem serve no DHCP, set `DHCPServer = true` on `10-mobile`
in `networking.nix` and redeploy. Renew clients' leases: expect `.100`–`.200`,
gateway `.254`, DNS `223.5.5.5` and `119.29.29.29`.
