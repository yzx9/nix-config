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

## WAN1 and Wi-Fi handover

Keep modem 1 in **router mode** at `192.168.1.1` (PPPoE and NAT on).
The AP bridges the modem, the R6S WAN1 port and wireless stations. Use this
only for trusted devices: the entire segment shares access to campus resources.
Reserve `192.168.1.254` for the R6S outside the modem's DHCP pool. The AP can
use `192.168.1.2` if free. Do not bridge this segment to a campus port.

1. Deploy with `DHCPServer = false` in `networking.nix`. Keep the modem's DHCP
   on and use a campus management connection. Verify `ip -4 addr show enP3p49s0`,
   `ip -4 route show default` and `ping -I enP3p49s0 -c 3 223.5.5.5` on the R6S.
   Test a Wi-Fi station with its current IP and gateway set to `192.168.1.254`.
2. Check for conflicting static addresses and old leases in `.100`–`.200`.
   Disable LAN DHCPv4, DHCPv6 and RA on the modem and ensure the AP serves none.
   Keep the modem's WAN connection up. Set `DHCPServer = true` on `10-mobile`
   and redeploy. The R6S serves IPv4 leases only on `enP3p49s0`.
3. Renew the clients' leases. Expect `192.168.1.100`–`192.168.1.200`, gateway
   `192.168.1.254`, DNS `223.5.5.5` and `119.29.29.29`. Test Internet, campus
   addresses and modem 2. To undo the handover, disable the R6S DHCP server
   before restoring the modem's DHCP service and renewing client leases.

WAN1 link detection observes the AP-facing cable. If only the modem or its
upstream fails while that link stays up, ECMP does not detect the outage.

## WAN2 PPPoE rollout

Both uplinks run directly on the router. WAN2 uses PPPoE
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
   open and confirm WAN1's independent static default is present first.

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
next hops of equal weight on metric 100, plus the independent WAN1 static default.
Test a LAN client too. To revert to WAN1 only, stop `cm-ecmp.timer` first,
then `pppd-wan2.service`. This leaves the modem management link up. Start the
dialer and then the timer to resume. These stops are temporary.
