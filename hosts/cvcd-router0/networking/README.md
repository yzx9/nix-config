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

## Wi-Fi access and discovery

Any client on `10.6.141.0/24` routing through either gateway can initiate
connections to `192.168.1.2`–`192.168.1.253`. This includes clients with just
an explicit route, not only those selecting our default gateway. Station
firewalls still apply. Other company subnets can only reply. Wi-Fi connections
to `10.6.0.0/16` still use masquerading so devices using the company gateway
can reply. Modem management and router SSH restrictions are unchanged.

Avahi reflects IPv4 mDNS between LAN1 and the AP port, filtering service
records for printing, AirPlay and Google Cast. This is bidirectional, not a
privacy boundary: queries and host addresses can also cross. SMCRoute routes
SSDP (`239.255.255.250:1900/udp`) between the same links, keeping the sender's
address for unicast replies. Do not include `company-usb` (same switch), PPP
interfaces or Tailscale. Discovery requires LAN1 and multicast delivery between
the company AP and the wired LAN; neither follows USB failover.

For a company-side TV or printer that needs to reach Wi-Fi directly, route
`192.168.1.0/24` via `10.6.141.254`, or set that as its default gateway to
also send Internet traffic through the mobile links. Keep the device's own
address, mask and DNS settings. Changing gateways alone does not relay discovery.

After deployment, check `systemctl status avahi-daemon ssdp` and `ip maddr`
on both links. Compare device lists on the company LAN and Wi-Fi, then test a
print job or playback: discovery alone does not verify the session.

## Dual PPPoE

Both modems bridge Internet service, with LAN DHCP and RA off. Each physical
port keeps a local management address, not an Internet gateway. Company clients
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

## Wi-Fi

The R6S serves DHCPv4 on `10-mobile` only. Renew a Wi-Fi lease and check for
`192.168.1.100`–`192.168.1.200` with gateway `192.168.1.254` and DNS servers
`223.5.5.5` and `119.29.29.29`. Keep static addresses outside the pool and
leave DHCP disabled on the AP and modems.

The AP bridges stations, the R6S WAN1 port and modem 1. Only use trusted
stations: this segment has access to company resources. Do not bridge it to
a company port. Binding DHCP to WAN1 does not isolate broadcasts from the
bridged modem. The setup relies on upstream filtering; if local isolation
is required, separate the AP and modem at layer 2.
