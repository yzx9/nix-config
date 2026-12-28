{ agenix }:

let
  router = ../../hosts/cvcd-router0;
  network = router + "/networking_nixos";
  inherit (import (network + "/_topology.nix")) uplinks ipv6EcmpTable;
  secretDir = "/run/test-pppoe";
  delegated = "2001:db8:da00::";
  probePrefix = "2001:db8:db00::";
  renewedPrefix = "2001:db8:dc00::";
in
{
  name = "cvcd-router0-ecmp";

  nodes.router =
    { lib, pkgs, ... }:
    let
      files = (import ../../lib/feature-files.nix lib).discover router;
      # Exercise only the network stack, without the board's IRQ tuning.
      networkModules = builtins.filter (
        path: lib.path.hasPrefix network path && path != network + "/irq-affinity.nix"
      ) files.nixos;
    in
    {
      imports = [ agenix.nixosModules.default ] ++ networkModules;
      # Exercise agenix path resolution without decrypting production credentials.
      age.enable = false;
      age.secretsDir = secretDir;
      virtualisation.vlans = [ ];
      virtualisation.qemu.networkingOptions = lib.mkForce [ "-nic none" ];
      services.openssh.enable = true;
      systemd.network.wait-online.enable = false;
      environment.systemPackages = [
        pkgs.netcat-openbsd
        (pkgs.python3.withPackages (ps: [ ps.dnspython ]))
        (pkgs.writeShellScriptBin "host-dhcp" ''
          exec ${pkgs.busybox}/bin/busybox udhcpc -f -n -q -i eth0 -s /etc/host-lease
        '')
      ];
      environment.etc."replies.py".source = ./cvcd-router0-replies.py;
      environment.etc."discovery.py".source = ./cvcd-router0-discovery.py;
      environment.etc."host-lease".source = pkgs.writeShellScript "host-lease" ''
        set -eu
        [ "$1" = bound ] || exit 0
        test -n "$dns"
        ${pkgs.iproute2}/bin/ip addr add "$ip/$mask" dev "$interface"
        ${pkgs.iproute2}/bin/ip route add default via "$router"
      '';

      # The two access concentrators use the same peer address and public IPs,
      # but separate CHAP credentials, disjoint client pools and no IPv4 LAN route.
      environment.etc."ppp/chap-secrets" = {
        mode = "0600";
        text = ''
          subscriber1 ac1 test-password1 *
          subscriber2 ac2 test-password2 *
        '';
      };
      environment.etc."ppp/ac-options".text = ''
        require-chap
        +ipv6
        ipv6-up-script /etc/ppp/ac-ipv6-up
        lcp-echo-interval 2
        lcp-echo-failure 3
        mtu 1492
        mru 1492
      '';
      # IPv6CP, not service startup or IPCP, makes the PPP link-local usable.
      environment.etc."ppp/ac-ipv6-up".source = pkgs.writeShellScript "ac-ipv6-up" ''
        case "$1" in
          ac1) prefix=${delegated} ;;
          ac2)
            prefix=${probePrefix}
            if test -e /run/renumber-wan2; then prefix=${renewedPrefix}; fi
            ;;
          *) exit 1 ;;
        esac
        n="''${1#ac}"
        ${pkgs.iproute2}/bin/ip -6 route replace "$prefix/60" dev "$1"
        ${pkgs.iproute2}/bin/ip -6 route replace "2001:db8:$n::2/128" dev "$1"
        ${pkgs.python3}/bin/python ${./cvcd-router0-isp.py} "$1" "$prefix" "2001:db8:$n::2" >"/run/cpe$n/isp.log" 2>&1 &
      '';
      systemd.services.test-links = {
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-networkd.service" ];
        before = [
          "pppd-wan1.service"
          "pppd-wan2.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        path = with pkgs; [
          iproute2
          nftables
          python3
        ];
        script = ''
          endpoint() {
            ip netns add "$1"
            ip link add "$2" type veth peer name eth0 netns "$1"
            ip -n "$1" link set lo up
            ip -n "$1" link set eth0 up
            ip -n "$1" addr add "$3" dev eth0
          }
          cpe() {
            endpoint "$1" "$2" "$3"
            ip -n "$1" route add local 198.51.100.0/24 dev lo
            mkdir -p /run/"$1"
            printf '%s\n' "$1" > /run/"$1"/who
            ip netns exec "$1" python -m http.server 8080 --bind 0.0.0.0 --directory /run/"$1" &
          }
          # Each switch connects a client, a modem and the corresponding router port.
          access_switch() {
            local switch="switch$1" host="host$1"
            cpe "cpe$1" modem "192.168.$1.1/24"
            ip netns add "$switch"
            ip netns add "$host"
            ip link set modem netns "$switch"
            ip link add "$2" type veth peer name router netns "$switch"
            ip -n "$switch" link add host type veth peer name eth0 netns "$host"
            ip -n "$host" link set lo up
            ip netns exec "$host" ${pkgs.procps}/bin/sysctl -qw net.ipv6.conf.eth0.router_solicitations=0
            ip -n "$host" link set eth0 up
            # Count arrivals even if a reply would be blocked on the way back.
            ip netns exec "$host" nft -f - <<'EOF'
          table ip probes {
            chain incoming {
              type filter hook prerouting priority raw; policy accept;
              icmp type echo-request counter
            }
          }
          EOF
            ip -n "$switch" link add br0 type bridge
            ip -n "$switch" link set br0 up
            for port in modem router host; do
              ip -n "$switch" link set "$port" master br0
              ip -n "$switch" link set "$port" up
            done
          }
          access_switch 1 ${uplinks.wan1.device}
          access_switch 2 ${uplinks.wan2.device}
          mkdir -p ${secretDir}
          concentrator() {
            # Only TCP reachability is tested on the HTTPS port.
            for port in 80 443; do
              ip netns exec "cpe$1" python -m http.server "$port" --bind "192.168.$1.1" --directory "/run/cpe$1" &
            done
            # Reject accidental plain Ethernet routing through either modem.
            ip netns exec "cpe$1" nft -f - <<'EOF'
          table ip check {
            chain input {
              type filter hook input priority filter; policy accept;
              iifname "eth0" ip daddr 198.51.100.0/24 drop
            }
          }
          EOF
            ip -n "cpe$1" -6 addr add 2001:db8:ffff::1/128 dev lo
            ip -n "cpe$1" -6 route add local 2001:db8:ffff::/64 dev lo
            ip netns exec "cpe$1" python -m http.server 8082 --bind :: \
              --directory "/run/cpe$1" 2>"/run/cpe$1/http6.log" &
            printf 'file /etc/ppp/ac-options\nname ac%s\nifname ac%s\n' "$1" "$1" > "/run/ac$1"
            printf 'user subscriber%s\npassword test-password%s\n' "$1" "$1" > "${secretDir}/pppoe-wan$1"
            ip netns exec "cpe$1" ${pkgs.rp-pppoe}/bin/pppoe-server -F -I eth0 \
              -k -g ${pkgs.ppp}/lib/pppd/${pkgs.ppp.version}/pppoe.so \
              -O "/run/ac$1" -L 192.0.2.1 -R "$2" -N 32 &
          }
          concentrator 1 192.0.2.2
          concentrator 2 192.0.2.130
          # Both R6S ports and both clients share the same company switch.
          ip netns add company
          ip -n company link set lo up
          ip -n company link add br0 type bridge
          ip -n company addr add 10.6.141.1/24 dev br0
          ip -n company addr add 10.6.18.165/32 dev lo
          ip -n company link set br0 up
          ip link add enP4p65s0 type veth peer name lan1 netns company
          ip link add company-usb type veth peer name usb netns company
          client() {
            ip netns add "$1"
            ip -n company link add "$1" type veth peer name eth0 netns "$1"
            ip -n "$1" link set lo up
            # Passive clients: wait for an unsolicited multicast advertisement.
            ip netns exec "$1" ${pkgs.procps}/bin/sysctl -qw net.ipv6.conf.eth0.router_solicitations=0
            ip -n "$1" link set eth0 up
            ip -n "$1" addr add "10.6.141.$2/24" dev eth0
            ip -n "$1" route add default via "10.6.141.$3"
          }
          client client 10 254
          client client2 11 253
          ip netns exec client python -m http.server 8081 --bind :: --directory /run/cpe1 &
          for port in lan1 usb client client2; do
            ip -n company link set "$port" master br0
            ip -n company link set "$port" up
          done
          # A shared switch otherwise hides asymmetric paths. Drop replies and
          # company-bound requests if the router forwarded them on the wrong wire.
          ip netns exec company nft -f - <<'EOF'
          table bridge paths {
            chain check {
              type filter hook prerouting priority filter; policy accept;
              icmpv6 type nd-router-advert ip6 daddr != ff02::1 drop
              iifname "usb" icmpv6 type nd-router-advert counter
              iifname "usb" ip daddr 10.6.141.10 drop
              iifname "lan1" ip daddr 10.6.141.11 drop
              iifname "usb" ip saddr 10.6.141.10 ip daddr 10.6.18.165 drop
              iifname "lan1" ip saddr 10.6.141.11 ip daddr 10.6.18.165 drop
            }
          }
          EOF
        '';
      };
    };

  testScript = ''
    from datetime import timedelta
    from functools import partial
    from ipaddress import IPv6Interface, IPv6Network

    wait = partial(router.wait_until_succeeds, timeout=timedelta(minutes=1))
    tables = {1: ${toString uplinks.wan1.table}, 2: ${toString uplinks.wan2.table}}
    default = "ip -4 -o route show default"
    managed = default + " | grep -w nexthop"
    both = managed + " | grep -Fw 'nexthop dev ppp-wan1 weight 1' | grep -Fw 'nexthop dev ppp-wan2 weight 1'"

    def wait_for_cleanup():
        wait("! " + managed)
        for table in tables.values():
            wait(f"! ip -4 rule show table {table} | grep -q .")

    def interface_ip(device):
        return router.succeed(f"ip -o -4 addr show dev {device}").split()[3].split('/')[0]

    def fetch(origin, host, options=""):
        prefix = "" if origin == "router" else f"ip netns exec {origin} "
        return f"{prefix}curl -4fsS --noproxy '*' --max-time 4 {options} http://198.51.100.{host}:8080/who"

    def modem_url(n):
        return f"curl -4fsS --noproxy '*' --max-time 3 http://192.168.{n}.1/who"

    def only_path(cpe):
        for origin in ("client", "client2", "router"):
            assert router.succeed(fetch(origin, 42)).strip() == cpe

    router.start()
    router.wait_for_unit("multi-user.target")
    router.wait_for_unit("test-links.service")
    router.wait_for_unit("pppd-wan1.service", timeout=timedelta(seconds=35))
    router.wait_for_unit("pppd-wan2.service", timeout=timedelta(seconds=35))

    with subtest("two PPPoE sessions share a peer but have independent defaults and source rules"):
        router.succeed("systemctl is-active cm-ecmp.timer")
        for device in ("${uplinks.wan1.device}", "${uplinks.wan2.device}"):
            wait(f"ip -4 -o addr show dev {device} | grep -w inet")
            wait(f"ip -6 -o addr show dev {device} scope link -tentative | grep -w inet6")
        wait(both)
        router.fail(default + " | grep -F 'via 192.168.1.1'")
        for n, table in tables.items():
            dev = f"ppp-wan{n}"
            router.succeed(f"ip -4 route show table {table} default | grep -F 'dev {dev}'",
                           default + f" | grep -F 'default dev {dev}'")
            addr = router.succeed(f"ip -o -4 addr show dev {dev}")
            assert "peer 192.0.2.1" in addr, addr
            src = addr.split()[3].split('/')[0]
            router.succeed(f"ip -4 route get 198.51.100.42 from {src} | grep -F 'dev {dev}' | grep -w 'table {table}'")

    with subtest("WAN2 acquires its own PD and supports bound probes without changing the IPv6 default"):
        probe = "curl -g6fsS --noproxy '*' --max-time 3 'http://[2001:db8:ffff::1]:8082/who'"
        wait("ip -6 route show default proto ra | grep -w 'dev ppp-wan1'")
        wait(f"ip -6 route show table {tables[2]} default proto ra | grep -w 'dev ppp-wan2'")
        wait("journalctl -b -u systemd-networkd --no-pager -o cat | grep -F 'ppp-wan2: DHCP: received delegated prefix ${probePrefix}/60'")
        router.fail("ip -6 route show default | grep -w ppp-wan2")
        wait(probe + " --interface ppp-wan2 | grep -Fx cpe2")
        wait(probe + " | grep -Fx cpe1")

    with subtest("Passive SLAAC clients learn distinct /64s and only their own gateway"):
        v6_default = "ip -6 -o route show table ${toString ipv6EcmpTable} default proto 196"
        dual6 = v6_default + " | grep -w ppp-wan1 | grep -w ppp-wan2"
        wait(dual6)
        clients6 = {}
        for ns, dev in (("client", "enP4p65s0"), ("host1", "${uplinks.wan1.device}"), ("host2", "${uplinks.wan2.device}")):
            addr = f"ip -n {ns} -6 -o addr show dev eth0 scope global dynamic -tentative"
            wait(addr + " | grep -w inet6")
            addresses = router.succeed(addr).splitlines()
            assert len(addresses) == 1, addresses
            address = IPv6Interface(addresses[0].split()[3])
            assert address.network.subnet_of(IPv6Network("fd00::/8")) and address.network.prefixlen == 64
            clients6[ns] = address
            gateway = router.succeed(f"ip -6 -o addr show dev {dev} scope link -tentative").split()[3].split('/')[0]
            wait(f"ip -n {ns} -6 route show default proto ra | grep -Fw 'via {gateway} dev eth0'")
        assert len({addr.network for addr in clients6.values()}) == 3, clients6
        client = clients6["client"]
        router.succeed("ip netns exec company nft list chain bridge paths check | grep -w 'counter packets 0'")

    def fetch6(host, origin="client"):
        return (f"ip netns exec {origin} curl -g6fsS --noproxy '*' --max-time 3 --interface {clients6[origin].ip} "
                f"'http://[2001:db8:ffff::{host}]:8082/who'")

    with subtest("Both ACs see their own translated source, not the ULA, and cannot initiate TCP"):
        seen = {}
        for host in range(2, 50):
            cpe = router.succeed(fetch6(host)).strip()
            assert cpe in {"cpe1", "cpe2"}, cpe
            if cpe not in seen:
                seen[cpe] = host
                assert router.succeed(fetch6(host)).strip() == cpe
            if len(seen) == 2:
                break
        assert len(seen) == 2, seen
        router.succeed(f"ip netns exec client2 nc -6 -z -w 2 {client.ip} 8081")
        public_addresses = {}
        for cpe, pd in (("cpe1", "${delegated}"), ("cpe2", "${probePrefix}")):
            public = router.succeed(f"grep 'GET /who' /run/{cpe}/http6.log | tail -1").split()[0]
            assert IPv6Interface(public).ip in IPv6Network(pd + "/64"), public
            public_addresses[cpe] = public
            router.fail(f"ip netns exec {cpe} nc -6 -z -w 2 -s 2001:db8:ffff::1 {public} 8081")

    with subtest("UDP replies must arrive through the public mapping the client used"):
        router.succeed(f"python3 /etc/replies.py {client.ip} {public_addresses['cpe1']} {public_addresses['cpe2']}")

    with subtest("APs reach both PPPs with their own translated subnet, not other LANs"):
        for n in tables:
            ns = f"host{n}"
            paths = set()
            for host in range(2, 50):
                cpe = router.succeed(fetch6(host, ns)).strip()
                assert cpe in public_addresses, cpe
                if cpe not in paths:
                    public = router.succeed(f"grep 'GET /who' /run/{cpe}/http6.log | tail -1").split()[0]
                    base = IPv6Interface(public_addresses[cpe] + "/64").network.network_address
                    subnet_id = int(clients6[ns].network.network_address) - int(client.network.network_address)
                    assert IPv6Interface(public).ip in IPv6Network((base + subnet_id, 64)), public
                    paths.add(cpe)
                if len(paths) == 2:
                    break
            assert len(paths) == 2, (ns, paths)
        for origin, source in clients6.items():
            for target, dest in clients6.items():
                if origin != target:
                    router.fail(f"ip netns exec {origin} ping -6 -I {source.ip} -c 1 -W 1 {dest.ip}")

    with subtest("An address from the wrong downstream cannot reach either ISP"):
        # Check arrival, not just ping failure: replies would route to the other LAN.
        target = "2001:db8:ffff::abcd"
        for cpe in public_addresses:
            router.succeed(f"ip netns exec {cpe} nft 'add table ip6 check6; "
                           "add chain ip6 check6 input { type filter hook input priority filter; }; "
                           f"add rule ip6 check6 input ip6 daddr {target} icmpv6 type echo-request counter'")
        wrong = client.network.network_address + 42
        router.succeed(f"ip -n host1 -6 addr add {wrong}/128 dev eth0 nodad")
        router.fail(f"ip netns exec host1 ping -6 -I {wrong} -c 1 -W 1 {target}")
        router.succeed(f"ip -n host1 -6 addr del {wrong}/128 dev eth0")
        for cpe in public_addresses:
            router.succeed(f"ip netns exec {cpe} nft list chain ip6 check6 input | grep -w 'counter packets 0'")

    with subtest("An explicitly admitted inbound flow returns on its original WAN, not the ECMP choice"):
        router.succeed(f"nft add rule ip6 npt6 forward ip6 daddr {client.ip} tcp dport 8081 accept")
        for cpe, public in public_addresses.items():
            other = "cpe2" if cpe == "cpe1" else "cpe1"
            # Use the exact address pair that would otherwise pick the other ISP.
            src = f"2001:db8:ffff::{seen[other]}"
            router.succeed(f"ip -n {cpe} -6 addr add {src}/128 dev lo")
            router.succeed(f"ip netns exec {cpe} curl -g6fsS --noproxy '*' --max-time 4 "
                           f"--interface {src} 'http://[{public}]:8081/who' | grep -Fx cpe1")
        router.succeed("systemctl reload nftables.service")
        wait(fetch6(2))

    with subtest("Missing ECMP hops or translation rules are repaired without restarting NPT"):
        npt_invocation = "systemctl show -p InvocationID --value cm-npt6"
        npt_session = router.succeed(npt_invocation)
        router.succeed("ip -6 route replace table ${toString ipv6EcmpTable} default dev ppp-wan1 proto 196")
        wait(dual6)
        wait(fetch6(seen["cpe2"]) + " | grep -Fx cpe2")
        # Keep active and every translation intact, remove only one client pair.
        host1_net = clients6["host1"].network
        router.succeed(f"nft 'delete element ip6 npt6 inside {{ ${uplinks.wan1.device} . {host1_net} }}'")
        wait(fetch6(2, "host1"))
        router.succeed("nft 'add element ip6 npt6 active { bogus }'")
        wait("! nft list set ip6 npt6 active | grep -q bogus")
        router.succeed("nft flush chain ip6 mangle CM_DNPT", "nft flush chain ip6 mangle cm_out")
        wait(fetch6(seen["cpe1"]) + " | grep -Fx cpe1")
        assert router.succeed(npt_invocation) == npt_session

    host_ips = {}
    with subtest("hosts on both access networks get DHCP leases and reach company networks without return routes"):
        for n in tables:
            prefix = f"ip netns exec host{n} "
            router.succeed(prefix + "host-dhcp")
            host_ips[n] = router.succeed(f"ip -n host{n} -o -4 addr show dev eth0").split()[3].split('/')[0]
            router.succeed(prefix + "ping -c 1 -W 2 10.6.141.10", prefix + "ping -c 1 -W 2 10.6.18.165")
            gateway = router.succeed(f"ip -n host{n} route show default").split()[2]
            router.fail(prefix + f"nc -z -w 2 {gateway} 22")

    with subtest("both company gateways reach access hosts, but the two access networks stay isolated"):
        for n, host_ip in host_ips.items():
            for origin in ("client", "client2"):
                router.succeed(f"ip netns exec {origin} ping -c 1 -W 2 {host_ip}")
            router.fail(f"ip netns exec host{3-n} ping -c 1 -W 2 {host_ip}")
            # Other company subnets may reply to access hosts but not initiate connections.
            router.succeed(f"ip -n company route add 192.168.{n}.0/24 via 10.6.141.254")
            router.fail(f"ip netns exec company ping -I 10.6.18.165 -c 1 -W 2 {host_ip}")
            # Only the two successful company probes should have reached this host.
            router.succeed(f"ip netns exec host{n} nft list chain ip probes incoming | grep -w 'counter packets 2'")

    with subtest("hosts on both access networks discover company services via mDNS and SSDP but not WS-Discovery"):
        router.wait_for_unit("avahi-daemon.service")
        router.wait_for_unit("ssdp.service")
        router.succeed("python3 /etc/discovery.py host1 _ipp._tcp", "python3 /etc/discovery.py host2 _ipps._tcp")

    with subtest("company traffic goes to .1 via each client's chosen gateway port"):
        wait("ip -4 route get 10.6.18.165 from 10.6.141.11 iif company-usb | grep -F 'via 10.6.141.1 dev company-usb'")
        router.succeed("ip -4 route get 10.6.18.165 from 10.6.141.10 iif enP4p65s0 | grep -F 'via 10.6.141.1 dev enP4p65s0'")
        for origin in ("client", "client2"):
            router.succeed(f"ip netns exec {origin} ping -c 1 -W 2 10.6.18.165")

    with subtest("hosts reach their local modem directly through the switch"):
        for n in tables:
            assert router.succeed(f"ip netns exec host{n} " + modem_url(n)).strip() == f"cpe{n}"

    with subtest("routed modem access from the company LAN and the other access network is limited to web and ping"):
        for n in tables:
            addr = f"192.168.{n}.1"
            router.succeed(f"nc -z -w 2 {addr} 8080")
            for origin in ("client", "client2", f"host{3-n}"):
                prefix = f"ip netns exec {origin} "
                assert router.succeed(prefix + modem_url(n)).strip() == f"cpe{n}"
                router.succeed(prefix + f"ping -c 1 -W 2 {addr}", prefix + f"nc -z -w 2 {addr} 443")
                router.fail(prefix + f"nc -z -w 2 {addr} 8080")

    with subtest("missing either credential leaves the other WAN and modem access working"):
        for n, other in ((1, "cpe2"), (2, "cpe1")):
            secret = f"${secretDir}/pppoe-wan{n}"
            router.succeed(f"mv {secret} /run/test-credentials", f"systemctl restart pppd-wan{n}.service")
            wait("! " + managed)
            wait(f"! ip -4 rule show table {tables[n]} | grep -q .")
            router.fail(f"systemctl is-active pppd-wan{n}.service",
                        f"ip -4 route show table {tables[n]} default 2>/dev/null | grep -q .")
            only_path(other)
            for ns in clients6:
                wait(fetch6(seen[f"cpe{n}"], ns) + f" | grep -Fx {other}")
            if n == 1:
                # No WAN1 fallback in main: traffic requires the repaired table.
                wait(v6_default + " | grep -w ppp-wan2 | grep -v ppp-wan1")
                router.succeed("ip -6 route flush table ${toString ipv6EcmpTable} proto 196")
                wait(fetch6(2) + " | grep -Fx cpe2")
                assert router.succeed(npt_invocation) == npt_session
            for origin in ("host1", "host2"):
                assert router.succeed(fetch(origin, 42)).strip() == other
            assert router.succeed("ip netns exec client2 " + modem_url(n)).strip() == f"cpe{n}"
            router.succeed(f"mv /run/test-credentials {secret}", f"systemctl start pppd-wan{n}.service")
            wait(both)
            wait(dual6)

    with subtest("Delayed IPCP does not tear down IPv6CP or require another PPP session"):
        # Block only IPCP (0x8021 after the six-byte PPPoE header), not LCP,
        # IPv6CP or IPv6. Release it within pppd's normal retry budget.
        block_ipcp = ("ip netns exec switch2 nft 'add table bridge delay; "
                      "add chain bridge delay ipc { type filter hook forward priority filter; }; "
                      "add rule bridge delay ipc ether type 0x8864 @nh,48,16 0x8021 counter drop'")
        router.succeed(block_ipcp, "systemctl restart pppd-wan2")
        invocation = "systemctl show -p InvocationID --value pppd-wan2"
        session = router.succeed(invocation)
        wait(probe + " --interface ppp-wan2 | grep -Fx cpe2")
        start = float(router.succeed("cut -d' ' -f1 /proc/uptime"))
        wait(f"awk '$1 > {start + 11} {{ ok=1 }} END {{ exit !ok }}' /proc/uptime")
        router.fail("ip -4 -o addr show dev ppp-wan2 | grep -w inet")
        router.succeed(probe + " --interface ppp-wan2 | grep -Fx cpe2",
                       "ip netns exec switch2 nft delete table bridge delay")
        wait(both)
        assert router.succeed(invocation) == session

    with subtest("Both missing IPv4 defaults are repaired even if the ip-up hook failed"):
        fallback = "default dev ppp-wan2 metric ${toString uplinks.wan2.metric}"
        router.succeed("ip -4 route del " + fallback)
        wait(default + " | grep -F 'dev ppp-wan2 scope link metric ${toString uplinks.wan2.metric}'")
        router.succeed(f"ip -4 route del table {tables[2]} default dev ppp-wan2")
        wait(f"ip -4 route show table {tables[2]} default | grep -w ppp-wan2")
        wait(both)
        assert router.succeed(invocation) == session

    with subtest("Exhausted IPCP retries redial only the affected peer"):
        wan1 = invocation.replace("wan2", "wan1")
        healthy = router.succeed(wan1)
        router.succeed(block_ipcp, "systemctl restart pppd-wan2")
        stalled = router.succeed(invocation).strip()
        wait(probe + " --interface ppp-wan2 | grep -Fx cpe2")
        wait("journalctl -b -u cm-ecmp -o cat | grep -F 'ppp-wan2: no IPv4 after IPCP retry window'")
        router.succeed("ip netns exec switch2 nft delete table bridge delay")
        wait(both)
        wait(dual6)
        assert router.succeed(invocation).strip() != stalled
        assert router.succeed(wan1) == healthy

    with subtest("WAN2 redial changes its public mapping without changing the LAN address"):
        router.succeed("touch /run/renumber-wan2", "systemctl restart pppd-wan2")
        wait("nft list chain ip6 mangle CM_DNPT | grep -F '${renewedPrefix}/64'")
        router.fail("nft list chain ip6 mangle CM_DNPT | grep -F '${probePrefix}/64'")
        wait(dual6)
        wait(fetch6(seen["cpe2"]) + " | grep -Fx cpe2")
        public = router.succeed("grep 'GET /who' /run/cpe2/http6.log | tail -1").split()[0]
        assert IPv6Interface(public).ip in IPv6Network("${renewedPrefix}/64"), public
        wait(both)

    with subtest("Loss of both upstreams withdraws the router, not the client's ULA"):
        router.succeed("systemctl stop pppd-wan1 pppd-wan2")
        for ns in clients6:
            wait(f"! ip -n {ns} -6 route show default proto ra | grep -q .")
        wait("! " + v6_default + " | grep -q .")
        router.succeed(f"ip -n client -6 addr show dev eth0 | grep -F '{client.ip}/64'",
                       "systemctl restart cm-npt6", "systemctl start pppd-wan1 pppd-wan2")
        wait(dual6)
        wait(both)
        wait(fetch6(2))

    with subtest("temporary WAN2 priority overrides but does not destroy ECMP"):
        router.succeed("ip route add default dev ppp-wan2 metric 50", "systemctl start cm-ecmp.service")
        router.succeed(both)
        only_path("cpe2")
        router.succeed("ip route del default dev ppp-wan2 metric 50", both)

    with subtest("pausing ECMP restores WAN1 before the targeted WAN2 test"):
        router.succeed("systemctl stop cm-ecmp.timer")
        wait_for_cleanup()
        only_path("cpe1")

    with subtest("Repeated IPv4 up events restore both defaults without the ECMP timer"):
        session = router.succeed(invocation)
        hook = router.succeed("awk '$1 == \"ip-up-script\" { print $2 }' /etc/ppp/peers/wan2").strip()
        router.succeed(f"ip -4 route del table {tables[2]} default dev ppp-wan2",
                       "ip -4 route del " + fallback,
                       f"{hook} ppp-wan2", f"{hook} ppp-wan2",
                       f"ip -4 route show table {tables[2]} default | grep -w ppp-wan2",
                       default + " | grep -F 'dev ppp-wan2 scope link metric ${toString uplinks.wan2.metric}'")
        assert router.succeed(invocation) == session

    with subtest("canary rule steers only one LAN pair and survives a WAN2 service restart"):
        canary = f"pref 18090 iif enP4p65s0 from 10.6.141.10/32 to 198.51.100.42/32 table {tables[2]}"
        router.succeed("ip -4 rule add " + canary)
        assert router.succeed(fetch("client", 42)).strip() == "cpe2"
        assert router.succeed(fetch("client", 43)).strip() == "cpe1"
        assert router.succeed(fetch("router", 42)).strip() == "cpe1"
        router.succeed("systemctl restart pppd-wan2.service")
        wait("ip -4 -o addr show dev ${uplinks.wan2.device} | grep -w inet")
        wait(fetch("client", 42) + " | grep -Fx cpe2")
        router.succeed("ip -4 rule del " + canary)
        only_path("cpe1")

    with subtest("resuming ECMP restores equal weights without changing the fallback"):
        router.succeed("systemctl start cm-ecmp.timer")
        wait(both)
        router.succeed(default + " | grep -F 'default dev ppp-wan1'")

    with subtest("real LAN and router TCP flows traverse both WANs and stay on one path per L3 pair"):
        for origin in ("client", "client2", "host1", "host2", "router"):
            seen = {}
            for host in range(1, 65):
                cpe = router.succeed(fetch(origin, host)).strip()
                assert cpe in {"cpe1", "cpe2"}, cpe
                seen[cpe] = host
                if len(seen) == 2:
                    break
            assert len(seen) == 2, (origin, seen)
            for cpe, host in seen.items():
                # Disjoint source ports avoid bind collisions with sockets in TIME_WAIT.
                for port in range(24000 + 8 * host, 24008 + 8 * host):
                    assert router.succeed(fetch(origin, host, f"--local-port {port}")).strip() == cpe

    with subtest("management port is reachable from LAN, not from either modem"):
        router.wait_for_unit("sshd.service")
        router.succeed("ip netns exec client nc -z -w 2 10.6.141.254 22")
        ppp_ip = interface_ip("ppp-wan2")
        router.succeed(f"ip -4 route get 198.51.100.42 from {ppp_ip} | grep -w 'table {tables[2]}'")
        router.fail(f"ip netns exec cpe1 nc -z -w 2 {interface_ip('${uplinks.wan1.device}')} 22",
                    f"ip netns exec cpe2 nc -z -w 2 {interface_ip('${uplinks.wan2.device}')} 22",
                    f"ip netns exec cpe2 nc -z -w 2 {ppp_ip} 22",
                    "ip netns exec company nc -z -w 2 10.6.141.253 22")

    with subtest("PPP exit with carrier still up falls back to WAN1 and redials"):
        router.succeed("systemctl kill -s SIGTERM pppd-wan2.service")
        wait("! " + managed)
        assert router.succeed(modem_url(2)).strip() == "cpe2"
        wait(both)

    with subtest("WAN2 carrier loss leaves only the WAN1 PPP default; recovery restores ECMP"):
        router.succeed("ip -n switch2 link set router down")
        wait("! " + managed)
        router.succeed(default + " | grep -F 'default dev ppp-wan1'")
        only_path("cpe1")
        assert router.succeed(fetch("host1", 42)).strip() == "cpe1"
        router.wait_until_succeeds(f"! ip -4 route show table {tables[2]} default 2>/dev/null | grep -q .",
                                   timeout=timedelta(seconds=10))
        router.succeed("ip -n switch2 link set router up")
        wait(both)
        wait(fetch("host2", 42))

    with subtest("WAN1 carrier loss leaves WAN2 for LAN and router traffic, never for company"):
        router.succeed("ip -n switch1 link set router down")
        wait("! " + managed)
        wait("! ip link show dev ppp-wan1")
        router.succeed(default + " | grep -F 'default dev ppp-wan2'")
        only_path("cpe2")
        assert router.succeed(fetch("host2", 42)).strip() == "cpe2"
        router.succeed("ping -c 1 -W 2 10.6.18.165")
        router.succeed("ip -n company link set lan1 down")
        wait("ip route get 10.6.18.165 | grep -w company-usb")
        wait(f"! ip -6 route show exact {client.network} proto 196 | grep -q .")
        wait(fetch6(2, "host2") + " | grep -Fx cpe2")
        assert router.succeed(fetch("client2", 42)).strip() == "cpe2"
        router.succeed("ip -n company link set usb down")
        wait("! ip route get 10.6.18.165")
        assert router.succeed(fetch("router", 42)).strip() == "cpe2"
        router.succeed("ip -n company link set lan1 up")
        wait("ip route get 10.6.18.165 | grep -w enP4p65s0")
        assert router.succeed(fetch("client", 42)).strip() == "cpe2"
        router.succeed("ip -n company link set usb up", "ip -n switch1 link set router up")
        wait(both)
        wait(fetch("client2", 42))
        wait(fetch("host1", 42))

    with subtest("Stopping NPT withdraws the default and restores direct PD probes on both peers"):
        wait(dual6)
        wait(fetch6(2))
        router.succeed("systemctl stop cm-npt6")
        for ns in clients6:
            wait(f"! ip -n {ns} -6 route show default proto ra | grep -q .")
        router.fail("nft list chain ip6 mangle CM_DNPT", "nft list chain ip6 mangle CM_SNPT")
        for n, pd in ((1, "${delegated}"), (2, "${renewedPrefix}")):
            dev = f"ppp-wan{n}"
            src = pd + "abcd"
            router.succeed(f"ip -6 addr add {src}/128 dev {dev} noprefixroute valid_lft 60 preferred_lft 0",
                           f"ping -6 -I {dev} -I {src} -c 2 -W 2 2001:db8:ffff::1",
                           f"ip -6 addr del {src}/128 dev {dev}")

    with subtest("A hung RA daemon cannot leave the gateway forwarding after shutdown"):
        router.succeed("systemctl start cm-npt6")
        wait(dual6)
        wait(fetch6(2))
        # Signal the supervisor directly: systemctl stop also sends SIGCONT.
        router.succeed("kill -STOP $(cat /run/cm-npt6/radvd-enP4p65s0.pid)",
                       "kill -TERM $(systemctl show -p MainPID --value cm-npt6)")
        wait("! nft list set ip6 npt6 active | grep -q ppp-wan")
        wait("systemctl show cm-npt6 -p ActiveState --value | grep -x inactive")
        router.succeed("journalctl -b -u cm-npt6 -o cat | grep -F 'radvd did not stop'")
        router.fail(v6_default + " | grep -q .", "nft list chain ip6 mangle CM_DNPT",
                    "nft list chain ip6 mangle CM_SNPT",
                    f"ip -6 route show exact {client.network} proto 196 | grep -q .")

    with subtest("Removing the IPv6 forwarding unit leaves host mode before filter removal"):
        router.succeed("systemctl stop cm-ipv6-forwarding.service", "nft list chain ip6 npt6 forward")
        for dev in ("all", "default", "enP4p65s0", "ppp-wan1", "ppp-wan2"):
            router.succeed(f"grep -x 0 /proc/sys/net/ipv6/conf/{dev}/forwarding")

    with subtest("stopping the rollout restores the standalone WAN1 default"):
        router.succeed("systemctl stop cm-ecmp.timer")
        # systemctl returns when the timer stops; its PartOf cleanup can still be running.
        wait_for_cleanup()
        only_path("cpe1")
  '';
}
