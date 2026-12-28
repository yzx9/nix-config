# cvcd-router0

## Network modules

`_topology.nix` defines the links, subnets and routing table IDs. Shared
networkd, nftables and SSH settings live in `default.nix`. `company.nix` and
`mobile.nix` configure the physical ports; `pppoe.nix` owns both PPP sessions
and installs their IPv4 fallback routes after IPCP.

| Responsibility | IPv4 | IPv6 |
| --- | --- | --- |
| Forwarding, hashing and policy routing | `ipv4/routing.nix` | `ipv6/routing.nix` |
| Packet filtering | `ipv4/firewall.nix` | `ipv6/firewall.nix` |
| Dynamic routes | `ipv4/ecmp.nix` + `ipv4/ecmp.py` | `ipv6/npt.nix` + `ipv6/npt.py` |

IPv4 masquerading lives in the firewall. The IPv6 service manages prefix
translation and LAN advertisements together with the ECMP route.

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
that IP. On each successful IPCP negotiation, the PPP `ip-up` hook installs a
main-table fallback and a source-table default. `cm-ecmp.timer` repairs either
route if missing, pins local sockets by source and adds an equal-weight default
at metric 100 when both peers are ready. Stopping the timer pauses these checks
and removes the ECMP route and source rules. The hook still runs and the
remaining defaults prefer WAN1.

IPv6CP can keep a session alive after IPCP gives up. If the timer observes the
same PPP interface without IPv4 for at least 45 seconds, it requests a redial
of that peer only. Carrier loss triggers a redial without this delay. If a
switch keeps Ethernet up when a modem disconnects, PPP relies on LCP echoes to
detect the loss. This is not an Internet probe.

## Dual PPPoE IPv6 commissioning

**Deployment advertises an IPv6 default router on the company LAN and both
modem-side access networks** when the delegation covers their subnet IDs.
The modems share these Ethernet segments, so they can also receive the RAs.
Obtain authorization before switching; low preference does not exclude clients
using another IPv4 gateway. To keep only
router-side IPv6, rename `ipv6/npt.nix` to `ipv6/_npt.nix` before deployment.
Discovery skips private modules; the IPv6 firewall continues to deny forwarding
with no active uplinks in its set.

Both peers negotiate IPv6CP and request DHCPv6-PD. Use a wired company SSH
session; changing a peer's options causes a redial. Check that **both** IPv4
defaults and the ECMP route recover. The router's IPv6 main default uses WAN1.
IPv6 table 10002 is for WAN2 probes and return traffic; all three downstream
networks use ECMP table 10060. These are independent of the IPv4 tables.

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

Before rollout test an unused address in subnet zero of each current PD, not
just the PPP host address. On the existing probe-only generation, run this on
the router as root, substituting an actual unused address for each placeholder.
The interface and source are both pinned; no route or LAN advertisement is added.

```sh
probe_pd() (
  set -eu
  dev=$1
  addr=$2
  ip -6 addr add "$addr/128" dev "$dev" noprefixroute valid_lft 60 preferred_lft 0
  trap 'ip -6 addr del "$addr/128" dev "$dev"' EXIT
  ip -6 route get 2606:4700:4700::1111 from "$addr" oif "$dev"
  ping -6 -I "$dev" -I "$addr" -c 3 -W 3 2606:4700:4700::1111
)
probe_pd ppp-wan1 '<address-in-WAN1-PD>'
probe_pd ppp-wan2 '<address-in-WAN2-PD>'
```

## Downstream IPv6 and NPTv6

`cm-npt6` keeps the existing LAN1 /64 in `/var/lib/cm-npt6/prefix`. Preserve
this file across reflashes. The other /64s use the same random ULA Global ID.
Each interface advertises only its own /64, with a low-preference default and
no DNS options. USB never advertises. The physical modem ports send RA but do
not accept upstream RA or request DHCPv6; those are tasks for the PPP links.

| Network | Interface | Subnet ID in ULA and each PD |
| --- | --- | --- |
| Company LAN1 | `enP4p65s0` | 0 |
| Access 192.168.1.0/24 | `enP3p49s0` | 1 |
| Access 192.168.2.0/24 | `end0` | 2 |

A /60 covers all three IDs. During renumbering, `cm-npt6` considers all
preferred delegations on both peers. It chooses non-overlapping prefixes that
cover the most live downstreams, then the most WANs, keeping current mappings
on ties. With only a /64, LAN1 keeps subnet zero and the APs receive no default.

Every five seconds the service checks PPP carrier, RA defaults and networkd
leases. It repairs missing ECMP hops, changes to its translation chains and
missing or extra members of the `inside` and `active` firewall sets. Adding or
removing an AP leaves unchanged paths open. If a link disappears during a route
update, the service samples the links again before withdrawing advertisements.
It does not replace a missing upstream RA or probe the Internet. Losing both
paths withdraws the default router.

Linux SNPT/DNPT maps each ULA /64 to its matching public /64. Checksum
adjustment can change part of the host ID. ECMP hashes the internal source and
destination, not ports or flow labels. Renumbering or changing the set of
available paths can break established connections.

`cm-ipv6-forwarding` checks for the nftables forward chain before enabling
kernel forwarding and resets forwarding to zero on stop. The firewall pairs
each ULA prefix with its ingress interface and blocks inter-LAN forwarding and
new inbound connections. Replies must arrive on the WAN used for the outbound
flow. Any future inbound exception must match the translated internal address
and service; return marks select the ingress WAN.

On each network, verify a client has a ULA and a default via the local R6S
link-local address. Make IPv6 requests to multiple destinations and check the
per-subnet counters on both WANs:

```sh
systemctl status cm-npt6
ip -6 route show table main proto 196
ip -6 route show table 10060
for dev in enP4p65s0 enP3p49s0 end0; do
  grep -H Icmp6OutRouterAdvertisements /proc/net/dev_snmp6/"$dev"
done
sudo nft list table ip6 npt6
sudo nft list chain ip6 mangle CM_SNPT
sudo nft list chain ip6 mangle CM_DNPT
```

`sudo systemctl stop cm-npt6` closes forwarding first, then asks radvd to
withdraw the default. If radvd hangs, clients may retain the default until
its 90-second lifetime expires. The service starts again on the next boot.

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
