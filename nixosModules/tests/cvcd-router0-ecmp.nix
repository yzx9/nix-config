{ agenix }:

let
  router = ../../hosts/cvcd-router0;
  network = router + "/networking_nixos";
  inherit (import (network + "/_topology.nix")) uplinks;
  secretDir = "/run/test-pppoe";
in
{
  name = "cvcd-router0-ecmp";

  nodes.router =
    { lib, pkgs, ... }:
    let
      files = (import ../../lib/feature-files.nix lib).discover router;
      # Exercise only the network stack, without the board's IRQ tuning.
      networkModules = builtins.filter (
        path: builtins.dirOf path == network && path != network + "/irq-affinity.nix"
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
      environment.etc."discovery.py".source = ./cvcd-router0-discovery.py;
      environment.etc."host-lease".source = pkgs.writeShellScript "host-lease" ''
        set -eu
        [ "$1" = bound ] || exit 0
        test -n "$dns"
        ${pkgs.iproute2}/bin/ip addr add "$ip/$mask" dev "$interface"
        ${pkgs.iproute2}/bin/ip route add default via "$router"
      '';

      # The two access concentrators use the same peer address and public IPs,
      # but separate CHAP credentials, disjoint client pools and no LAN route.
      environment.etc."ppp/chap-secrets" = {
        mode = "0600";
        text = ''
          subscriber1 ac1 test-password1 *
          subscriber2 ac2 test-password2 *
        '';
      };
      environment.etc."ppp/ac-options".text = ''
        require-chap
        noipv6
        lcp-echo-interval 2
        lcp-echo-failure 3
        mtu 1492
        mru 1492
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
            ip -n "$1" link set eth0 up
            ip -n "$1" addr add "10.6.141.$2/24" dev eth0
            ip -n "$1" route add default via "10.6.141.$3"
          }
          client client 10 254
          client client2 11 253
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
            assert not router.succeed(f"ip -6 -o addr show dev {device} scope link").strip()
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
            for origin in ("host1", "host2"):
                assert router.succeed(fetch(origin, 42)).strip() == other
            assert router.succeed("ip netns exec client2 " + modem_url(n)).strip() == f"cpe{n}"
            router.succeed(f"mv /run/test-credentials {secret}", f"systemctl start pppd-wan{n}.service")
            wait(both)

    with subtest("temporary WAN2 priority overrides but does not destroy ECMP"):
        router.succeed("ip route add default dev ppp-wan2 metric 50", "systemctl start cm-ecmp.service")
        router.succeed(both)
        only_path("cpe2")
        router.succeed("ip route del default dev ppp-wan2 metric 50", both)

    with subtest("pausing ECMP restores WAN1 before the targeted WAN2 test"):
        router.succeed("systemctl stop cm-ecmp.timer")
        wait_for_cleanup()
        only_path("cpe1")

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

    with subtest("stopping the rollout restores the standalone WAN1 default"):
        router.succeed("systemctl stop cm-ecmp.timer")
        # systemctl returns when the timer stops; its PartOf cleanup can still be running.
        wait_for_cleanup()
        only_path("cpe1")
  '';
}
