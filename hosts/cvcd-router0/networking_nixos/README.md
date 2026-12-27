# cvcd-router0

## Company gateways

Clients on `10.6.141.0/24` can select either `10.6.141.254` (LAN1) or
`10.6.141.253` (`company-usb`) as their IPv4 gateway. Both ports connect to
the same company switch; the router does not bridge them or serve company DHCP.
Both share the mobile ECMP route. The choice of gateway selects the company
cable, not a particular WAN. Neither gateway IP moves when its cable is lost.

LAN1 is the main route. USB client connections carry a conntrack mark so
replies use table 10153 and leave through USB. Traffic to other company subnets
is forwarded to `10.6.141.1` on the incoming port without NAT; `.1` can reply
directly to the client. SSH access stays on LAN1 and Tailscale.

## Access networks and discovery

Each modem port also serves a local access network. Wired devices on a switch
and wireless devices behind a bridged AP use the same DHCP, NAT and firewall
rules. The two /24s are separate; the router does not forward connections
between their clients.

Clients on `10.6.141.0/24` can initiate connections through either company
gateway to `192.168.1.2`–`192.168.1.253` and `192.168.2.2`–`192.168.2.253`.
Host firewalls still apply. Other company subnets can only reply. Connections
from either access network to `10.6.0.0/16` use masquerading so company devices
can reply without a return route.

Avahi reflects IPv4 mDNS across LAN1 and both access ports, filtering service
records for printing, AirPlay and Google Cast. Queries and host addresses can
cross between access networks even though client connections cannot. SMCRoute
routes SSDP (`239.255.255.250:1900/udp`) between LAN1 and each access network,
keeping the sender's address for unicast replies. Do not include `company-usb`
(same switch), PPP interfaces or Tailscale. Discovery requires LAN1 and
multicast delivery on the participating networks; it does not follow USB
failover.

For a company-side TV or printer that needs to reach devices on either access
network, route `192.168.1.0/24` and `192.168.2.0/24` via `10.6.141.254`. Set it
as the default gateway to also send Internet traffic through the mobile links.
Keep the device's own address, mask and DNS settings. Changing gateways alone
does not relay discovery.

After deployment, check `systemctl status avahi-daemon ssdp` and `ip maddr` on
LAN1 and both access ports. Compare device lists on the company LAN and each
access network, then test a print job or playback: discovery alone does not
verify the session.

## Dual PPPoE

Both modems bridge Internet service, with LAN DHCP and RA off. Each physical
port keeps a local management address, not an Internet gateway. Company clients
can ping and access the web interfaces of both modems, even without PPP.

| Peer | Ethernet | R6S / modem | Source table | Fallback metric |
| --- | --- | --- | --- | --- |
| `ppp-wan1` | `enP3p49s0` | `192.168.1.254` / `192.168.1.1` | 10001 | 501 |
| `ppp-wan2` | `end0` | `192.168.2.254` / `192.168.2.1` | 10002 | 502 |

The ISP can assign the same peer IP to both links. Routes use the device, not
that IP. Each session gets an independent default after IPCP. With both up,
`cm-ecmp.timer` adds an equal-weight default at metric 100 and pins local
sockets by source. Stopping the timer removes the overlay and source rules;
the remaining defaults prefer WAN1. Carrier loss triggers a redial. If a switch keeps
the Ethernet link up when a modem disconnects, PPP relies on LCP echoes to
detect the loss. This is not an Internet probe.

## Dual PPPoE IPv6 commissioning

Both peers negotiate IPv6CP and request DHCPv6-PD. By default the router does
not advertise anything on the company switch. Use a wired company SSH session;
changing a peer's options causes a redial. Check that **both** IPv4 defaults
and the ECMP route recover. The IPv6 main default should point to WAN1 only.
WAN2 learns its RA default in IPv6 table 10002, selected by sockets explicitly
bound to `ppp-wan2`; this is independent of the IPv4 table with the same ID.

```sh
ip -4 route show default
ip -6 route show default
ip -6 route show table 10002 default
ip -6 rule show
sudo journalctl -b -u systemd-networkd --no-pager -g 'ppp-wan[12].*delegated prefix'
for dev in ppp-wan1 ppp-wan2; do
  ip -6 addr show dev "$dev"
  ip -6 route get 2606:4700:4700::1111 oif "$dev"
  ping -6 -I "$dev" -c 3 2606:4700:4700::1111
done
```

Check link-local addresses, default routes, actual delegated prefixes and
outbound reachability independently. Compare the latest PD for each peer,
not the prefixes of their WAN addresses. A PD can appear as an `unreachable`
aggregate while unused, but this route is not required for a valid PD.
If inconclusive, capture on the PPP interface (not its Ethernet device):

```sh
nix-shell -p tcpdump --run 'sudo "$(command -v tcpdump)" -ni ppp-wan2 -s0 -vvv "udp port 546 or udp port 547"'
```

In a second session, run `sudo networkctl renew ppp-wan2`. Look for an IA_PD
prefix of length 64 or shorter with a positive valid lifetime in a DHCPv6
**Reply**. Neither IPv6CP nor a WAN address is proof of delegation. A PPP
link with only a link-local address can still route a delegated prefix.

Only after checking the uplink and authorizing multicast RA on the company
switch, set `host.services.cvcd-router.advertiseIPv6 = true;` alongside
`config.host` in `hosts/cvcd-router0/default.nix` and rebuild. LAN1 advertises
one dynamic /64 to the entire link, including clients that do not use either
R6S IPv4 gateway. Verify a LAN client's address, default via LAN1's link-local
address and a real IPv6 request. Only WAN1 supplies the LAN prefix. WAN2 is
for explicit probes, not automatic IPv6 failover or load balancing.

## R6S interrupt affinity

`router-irq-affinity.timer` pins WAN1, LAN1, WAN2 and the `company-usb` host
controller to CPUs 4, 5, 6 and 7 respectively. CPU7 handles **all devices on
that xHCI controller**, not just the NIC. Its interrupt may be named after
another root hub on the same controller. IRQ and USB bus numbers can change
at boot. A oneshot checks every 30 seconds for new IRQs or a moved/missing
USB adapter. This does not affect PPP or routing.

```sh
journalctl -b -u router-irq-affinity --no-pager -n 20
for file in /sys/kernel/irq/*/actions; do
  irq=${file%/actions}; irq=${irq##*/}
  case $(cat "$file") in
    enP3p49s0|enP4p65s0|end0|xhci-hcd:*)
      paste "$file" /proc/irq/"$irq"/effective_affinity_list ;;
  esac
done
```

Stopping `router-irq-affinity.timer` restores the previous allowed CPU lists
for IRQs still owned by the service. Start the timer to reapply the policy.

## Provisioning and migration

1. Compare `sudo age-keygen -y /etc/agenix/identity.txt` on the board with
   `secrets/keys/system/cvcd-router0.pub`. Preserve that private age identity
   across reflashes. The router is a recipient of the two PPPoE files only.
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

## Connecting client devices

On either link, connect the modem, its corresponding R6S port and wired
clients to the same Ethernet switch. A bridged Wi-Fi AP can join that switch
or provide the switch ports itself. Keep each modem on the port matching its
management subnet and PPPoE account. Do not bridge the two access networks
together or to a company port. Disable DHCP on APs and modems. Only connect
trusted devices: both networks have access to company resources.

The R6S serves DHCPv4 on both ports. After moving a device to the other
network, renew its lease: expect `.100`–`.200` and gateway `.254` in the new
subnet, with DNS servers `223.5.5.5` and `119.29.29.29`. Keep static addresses
outside the pool and update them when moving between subnets. WAN2's router
address changed from `192.168.2.2` to `192.168.2.254`.

Routed modem access is limited to ping and TCP 80/443. Clients reach their
local modem directly at layer 2. Binding DHCP to each port does not isolate
broadcasts from its bridged modem. Both links rely on upstream filtering; if
local isolation is required, separate the clients and modem at layer 2.
