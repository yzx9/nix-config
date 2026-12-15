{
  name = "cvcd-router0-ecmp";

  nodes.router =
    { lib, pkgs, ... }:
    {
      imports = [ ../../hosts/cvcd-router0/networking.nix ];
      virtualisation.vlans = [ ];
      virtualisation.qemu.networkingOptions = lib.mkForce [ "-nic none" ];
      services.openssh.enable = true;
      systemd.network.wait-online.enable = false;
      environment.systemPackages = [ pkgs.netcat-openbsd ];

      # WAN1 provides DHCP, WAN2 a real PPPoE concentrator with test-only CHAP.
      # Both serve the same public IPs, without a return route to the LAN.
      environment.etc."ppp/chap-secrets" = {
        mode = "0600";
        text = "subscriber ac test-password *\n";
      };
      environment.etc."ppp/ac-options".text = ''
        name ac
        require-chap
        noipv6
        mtu 1492
        mru 1492
      '';
      systemd.services.test-links = {
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-networkd.service" ];
        before = [ "pppd-wan2.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        path = with pkgs; [
          iproute2
          dnsmasq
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
          cpe cpe1 enP3p49s0 192.168.1.1/24
          ip netns exec cpe1 dnsmasq --port=0 --interface=eth0 --bind-interfaces \
            --dhcp-authoritative --no-ping --dhcp-range=192.168.1.3,192.168.1.3,1h \
            --dhcp-leasefile=/run/cpe1.leases --pid-file=/run/cpe1.pid
          cpe cpe2 end0 192.168.2.1/24
          ip netns exec cpe1 python -m http.server 80 --bind 192.168.1.1 --directory /run/cpe1 &
          ip netns exec cpe2 python -m http.server 80 --bind 192.168.2.1 --directory /run/cpe2 &
          # Only TCP reachability is tested on the HTTPS port.
          ip netns exec cpe2 python -m http.server 443 --bind 192.168.2.1 --directory /run/cpe2 &
          ip netns exec cpe2 ${pkgs.rp-pppoe}/bin/pppoe-server -F -I eth0 \
            -k -g ${pkgs.ppp}/lib/pppd/${pkgs.ppp.version}/pppoe.so \
            -O /etc/ppp/ac-options -L 192.0.2.1 -R 192.0.2.2 &
          mkdir -p /run/agenix
          printf 'user subscriber\npassword test-password\n' > /run/agenix/pppoe-wan2
          endpoint client enP4p65s0 10.6.141.10/24
          ip -n client route add default via 10.6.141.254
          endpoint campus campus-usb 10.6.141.1/24
          ip -n campus addr add 10.6.18.165/32 dev lo
        '';
      };
    };

  testScript = ''
    from datetime import timedelta
    from functools import partial

    wait = partial(router.wait_until_succeeds, timeout=timedelta(minutes=1))
    wan1 = "via 192.168.1.1 dev enP3p49s0"
    wan2 = "dev ppp-wan2"
    default = "ip -4 -o route show default"
    managed = default + " | grep -w 'metric 100'"
    both = managed + f" | grep -Fw 'nexthop {wan1} weight 1' | grep -Fw 'nexthop {wan2} weight 1'"

    def fetch(origin, host, options=""):
        prefix = "ip netns exec client " if origin == "client" else ""
        return f"{prefix}curl -4fsS --noproxy '*' --max-time 4 {options} http://198.51.100.{host}:8080/who"

    def only_path(cpe):
        for origin in ("client", "router"):
            assert router.succeed(fetch(origin, 42)).strip() == cpe

    router.start()
    router.wait_for_unit("multi-user.target")
    router.wait_for_unit("test-links.service")
    router.wait_for_unit("pppd-wan2.service")

    with subtest("ECMP starts with WAN1 DHCP and WAN2 PPPoE"):
        router.succeed("systemctl is-active cm-ecmp.timer")
        router.succeed("ip link show dev end0")
        wait("ip -4 -o addr show dev enP3p49s0 | grep -F '192.168.1.3/24'")
        wait("ip -4 -o addr show dev end0 | grep -F '192.168.2.2/24'")
        wait(default + f" | grep -F '{wan1}' | grep -w dhcp")
        wait("ip -4 route show table 10002 default | grep -F 'dev ppp-wan2'")
        router.succeed("ip link show ppp-wan2 | grep -F 'mtu 1492'")
        router.fail("ip link show dev to-wan2", "ip netns list | grep -w cm-wan2")
        wait(both)
        wait("ip -4 rule show pref 18103 | grep -w 10002")
        router.succeed("ip -4 route get 198.51.100.42 from 192.168.1.3 | grep -w enP3p49s0")

    with subtest("LAN reaches both modems, but only management ports and ping on WAN2"):
        modem = "curl -4fsS --noproxy '*' --max-time 3 http://192.168.2.1/who"
        client = "ip netns exec client "
        assert router.succeed(client + modem.replace("192.168.2.1", "192.168.1.1")).strip() == "cpe1"
        assert router.succeed(client + modem).strip() == "cpe2"
        router.succeed(client + "ping -c 1 -W 2 192.168.2.1",
                       client + "nc -z -w 2 192.168.2.1 443",
                       "nc -z -w 2 192.168.2.1 8080")
        router.fail(client + "nc -z -w 2 192.168.2.1 8080")

    with subtest("no credentials: WAN1 only, WAN2 modem still reachable from LAN"):
        router.succeed("mv /run/agenix/pppoe-wan2 /run/test-credentials",
                       "systemctl restart pppd-wan2.service")
        wait("! " + managed)
        router.fail("systemctl is-active pppd-wan2.service")
        router.fail("ip -4 route show table 10002 default 2>/dev/null | grep -q .")
        only_path("cpe1")
        assert router.succeed(modem).strip() == "cpe2"
        assert router.succeed(client + modem).strip() == "cpe2"
        router.succeed("mv /run/test-credentials /run/agenix/pppoe-wan2",
                       "systemctl start pppd-wan2.service")
        wait(both)

    with subtest("pausing ECMP restores WAN1 before the targeted WAN2 test"):
        router.succeed("systemctl stop cm-ecmp.timer")
        wait("! " + managed)
        wait("! ip -4 rule show pref 18102 | grep -q .")
        wait("! ip -4 rule show pref 18103 | grep -q .")
        only_path("cpe1")

    with subtest("canary rule steers only one LAN pair and survives a WAN2 service restart"):
        canary = "pref 18090 iif enP4p65s0 from 10.6.141.10/32 to 198.51.100.42/32 table 10002"
        router.succeed("ip -4 rule add " + canary)
        assert router.succeed(fetch("client", 42)).strip() == "cpe2"
        assert router.succeed(fetch("client", 43)).strip() == "cpe1"
        assert router.succeed(fetch("router", 42)).strip() == "cpe1"
        router.succeed("systemctl restart pppd-wan2.service")
        router.succeed("ip link show dev end0")
        wait("ip -4 -o addr show dev end0 | grep -F '192.168.2.2/24'")
        wait(fetch("client", 42) + " | grep -Fx cpe2")
        router.succeed("ip -4 rule del " + canary)
        only_path("cpe1")

    with subtest("resuming ECMP restores equal weights and WAN1 DHCP renews under ECMP"):
        router.succeed("systemctl start cm-ecmp.timer")
        wait(both)
        acks = "journalctl -b --no-pager -qo cat _PID=$(cat /run/cpe1.pid) | grep -cF 'DHCPACK(eth0) 192.168.1.3'"
        before = int(router.succeed(acks))
        router.succeed("networkctl renew enP3p49s0")
        wait(f'test "$({acks})" -gt {before}')
        wait(both)

    with subtest("real LAN and router TCP flows traverse both WANs and stay on one path per L3 pair"):
        for origin in ("client", "router"):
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
        ppp_ip = router.succeed("ip -o -4 addr show dev ppp-wan2").split()[3].split('/')[0]
        router.succeed(f"ip -4 route get 198.51.100.42 from {ppp_ip} | grep -w 'table 10002'")
        router.fail("ip netns exec cpe1 nc -z -w 2 192.168.1.3 22",
                    "ip netns exec cpe2 nc -z -w 2 192.168.2.2 22",
                    f"ip netns exec cpe2 nc -z -w 2 {ppp_ip} 22",
                    "ip netns exec campus nc -z -w 2 10.6.141.253 22")

    with subtest("PPP exit with carrier still up falls back to WAN1 and redials"):
        router.succeed("systemctl kill -s SIGTERM pppd-wan2.service")
        wait("! " + managed)
        assert router.succeed(modem).strip() == "cpe2"
        wait(both)

    with subtest("WAN2 carrier loss leaves only the ordinary WAN1 DHCP default; recovery restores ECMP"):
        router.succeed("ip -n cpe2 link set eth0 down")
        wait("! " + managed)
        router.succeed(default + f" | grep -F '{wan1}' | grep -w dhcp")
        only_path("cpe1")
        router.wait_until_succeeds("! ip -4 route show table 10002 default 2>/dev/null | grep -q .",
                                   timeout=timedelta(seconds=10))
        router.succeed("ip -n cpe2 link set eth0 up")
        wait(both)

    with subtest("WAN1 carrier loss leaves WAN2 for LAN and router traffic, never for campus"):
        router.succeed("ip -n cpe1 link set eth0 down")
        wait(managed + f" | grep -F 'default {wan2}'")
        only_path("cpe2")
        router.succeed("ping -c 1 -W 2 10.6.18.165")
        router.succeed("ip -n campus link set eth0 down", "ip -n client link set eth0 down")
        wait("! ip route get 10.6.18.165")
        assert router.succeed(fetch("router", 42)).strip() == "cpe2"
        router.succeed("ip -n campus link set eth0 up", "ip -n client link set eth0 up",
                       # Linux removes the simulated client's static default on admin-down.
                       "ip -n client route replace default via 10.6.141.254", "ip -n cpe1 link set eth0 up")
        wait(both)
        wait(fetch("client", 42))

    with subtest("stopping the rollout restores DHCP without taking WAN1 offline"):
        router.succeed("systemctl stop cm-ecmp.timer")
        # systemctl returns when the timer stops; its PartOf cleanup can still be running.
        wait("! " + managed)
        wait("! ip -4 rule show pref 18102 | grep -q .")
        wait("! ip -4 rule show pref 18103 | grep -q .")
        only_path("cpe1")
  '';
}
