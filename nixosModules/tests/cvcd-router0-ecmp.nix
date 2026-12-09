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

      # Each CPE offers the same single lease and serves the SAME public IPs,
      # but returns its own name. Neither has a route back to the campus LAN
      # or transit subnet, so a successful TCP exchange also exercises NAT.
      systemd.services.test-links = {
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-networkd.service" ];
        before = [ "cm-wan2.service" ];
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
            endpoint "$1" "$2" 192.168.1.1/24
            ip -n "$1" route add local 198.51.100.0/24 dev lo
            ip netns exec "$1" dnsmasq --port=0 --interface=eth0 --bind-interfaces \
              --dhcp-authoritative --no-ping --dhcp-range=192.168.1.3,192.168.1.3,1h \
              --dhcp-leasefile=/run/"$1".leases --pid-file=/run/"$1".pid
            mkdir -p /run/"$1"
            printf '%s\n' "$1" > /run/"$1"/who
            ip netns exec "$1" python -m http.server 8080 --bind 0.0.0.0 --directory /run/"$1" &
          }
          cpe cpe1 enP3p49s0
          cpe cpe2 end0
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
    wan2 = "via 172.31.255.254 dev to-wan2"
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
    router.wait_for_unit("cm-wan2.service")

    with subtest("ECMP starts at boot with identical DHCP leases in separate routing domains"):
        router.succeed("systemctl is-active cm-ecmp.timer")
        router.fail("ip link show dev end0")
        wait("ip -4 -o addr show dev enP3p49s0 | grep -F '192.168.1.3/24'")
        wait("ip -n cm-wan2 -4 -o addr show dev end0 | grep -F '192.168.1.3/24'")
        wait(default + f" | grep -F '{wan1}' | grep -w dhcp")
        wait("ip -n cm-wan2 route show default | grep -F 'via 192.168.1.1 dev end0'")
        router.succeed("ip -4 -o addr show dev to-wan2 | grep -F '172.31.255.253/30'",
                       "ip -n cm-wan2 -4 -o addr show dev to-root | grep -F '172.31.255.254/30'")
        wait(both)

    with subtest("pausing ECMP restores WAN1 before the targeted WAN2 test"):
        router.succeed("systemctl stop cm-ecmp.timer")
        wait("! " + managed)
        wait("! ip -4 rule show pref 18102 | grep -q .")
        only_path("cpe1")

    with subtest("canary rule steers only one LAN pair and survives a WAN2 service restart"):
        canary = "pref 18090 iif enP4p65s0 from 10.6.141.10/32 to 198.51.100.42/32 table 10002"
        router.succeed("ip -4 rule add " + canary)
        assert router.succeed(fetch("client", 42)).strip() == "cpe2"
        assert router.succeed(fetch("client", 43)).strip() == "cpe1"
        assert router.succeed(fetch("router", 42)).strip() == "cpe1"
        router.succeed("systemctl restart cm-wan2.service")
        router.fail("ip link show dev end0")
        wait("ip -n cm-wan2 -4 -o addr show dev end0 | grep -F '192.168.1.3/24'")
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
        router.fail("ip netns exec cpe1 nc -z -w 2 192.168.1.3 22",
                    "ip netns exec cm-wan2 nc -z -w 2 172.31.255.253 22",
                    "ip netns exec campus nc -z -w 2 10.6.141.253 22")
        # Target the root listener through WAN2, not the namespace's empty port 22.
        router.succeed("ip -n cpe2 route add 172.31.255.253/32 via 192.168.1.3")
        router.fail("ip netns exec cpe2 nc -z -w 2 172.31.255.253 22")
        router.succeed("ip -n cpe2 route del 172.31.255.253/32")

    with subtest("WAN2 carrier loss leaves only the ordinary WAN1 DHCP default; recovery restores ECMP"):
        router.succeed("ip -n cpe2 link set eth0 down")
        wait("! " + managed)
        router.succeed(default + f" | grep -F '{wan1}' | grep -w dhcp")
        only_path("cpe1")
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
        only_path("cpe1")
  '';
}
