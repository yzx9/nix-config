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

The proposed Wi-Fi gateway `192.168.1.254` is **not active**. Check that it is
unused and reserve it on modem 1 before migrating WAN1 from DHCP. Do not start
a second DHCP server on that segment while modem 1 still serves leases.

## WAN2 PPPoE rollout

Leave WAN1 on DHCP. Both uplinks run directly on the router. WAN2 uses PPPoE
on `end0`, with `192.168.2.2/24` for managing the bridged modem at `192.168.2.1`
(LAN DHCP and RA off). Clients on `10.6.141.0/24` using this router can reach
`192.168.1.1` (WAN1) and `192.168.2.1` (WAN2) directly. WAN2 management allows
HTTP, HTTPS and ping via `end0` even without a PPP session. Masquerading lets
the modem reply without a route to the LAN.

## Provisioning

1. On the router, check `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`
   against `system_cvcd-router0` in `secrets/agenix-rules.nix`. The matching
   private host key must be present on the board, including after a reflash.
2. In the repository root on a trusted workstation, run
   `just edit-secret secrets/pppoe-wan2.age`. Enter only these two pppd options
   in the editor, replacing the placeholders (escape `"` and `\` as needed):

   ```text
   user "ISP account"
   password "ISP password"
   ```

3. `git add secrets/pppoe-wan2.age` so the flake includes the ciphertext.
   Without it, the management link starts but dialing is skipped. Never put
   plaintext credentials in Nix or on the command line.
4. End any manual PPP session before deploying. Keep a LAN management session
   open and confirm WAN1's independent DHCP default is present first.

## Verify on the router

```sh
sudo journalctl -b -u pppd-wan2 --no-pager -n 30
ip -4 addr show dev end0
ip -4 addr show dev ppp-wan2
ip -4 route show table 10002
ip -4 route show default
ping -I ppp-wan2 -c 3 223.5.5.5
```

Expect `default dev ppp-wan2` in table 10002. In the main table, expect two
next hops of equal weight on metric 100, plus the independent WAN1 DHCP default.
Test a LAN client too. To revert to WAN1 only, stop `cm-ecmp.timer` first,
then `pppd-wan2.service`. This leaves the modem management link up. Start the
dialer and then the timer to resume. These stops are temporary.
