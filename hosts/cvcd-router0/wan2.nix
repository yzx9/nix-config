{ pkgs, ... }:

let
  ns = "cm-wan2";
  clients = "10.6.141.0/24";
  campus = "10.6.0.0/16";
  root = "172.31.255.253";
  peer = "172.31.255.254";

  rules = pkgs.writeText "cm-wan2.nft" ''
    table ip wan2 {
      set sources {
        type ipv4_addr; flags interval;
        elements = { ${clients}, ${root} }
      }
      chain input {
        type filter hook input priority filter; policy drop;
        iifname "lo" accept
        ct state established,related accept
        iifname "end0" udp sport 67 udp dport 68 accept
        iifname "to-root" ip saddr ${root} ip daddr ${peer} icmp type echo-request accept
      }
      chain forward {
        type filter hook forward priority filter; policy drop;
        ct state invalid drop
        iifname "to-root" oifname "end0" ip saddr @sources ip daddr != ${campus} accept
        iifname "end0" oifname "to-root" ip daddr @sources ct state established,related accept
      }
      chain output {
        type filter hook output priority filter; policy accept;
        oifname "end0" ip daddr ${campus} drop
      }
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        iifname "to-root" oifname "end0" ip saddr @sources masquerade
      }
    }
  '';

  dhcpConfig = pkgs.writeText "cm-wan2-dhcpcd.conf" ''
    script ${pkgs.coreutils}/bin/true
    nodev
    nosyslog
    noipv4ll
    timeout 0
    nooption static_routes, classless_static_routes, ms_classless_static_routes
  '';
  dhcp = pkgs.writeShellScript "cm-wan2-dhcp" ''
    set -eu
    # ip netns exec gives us a separate mount namespace with slave mounts.
    # Hide host PID/control sockets and leases, including the global DUID.
    mount -n -t tmpfs -o mode=755 tmpfs /run
    mount -n -t tmpfs -o mode=755 tmpfs /var/lib
    mkdir -p /run/dhcpcd /var/lib/dhcpcd
    exec ${pkgs.dhcpcd}/bin/dhcpcd -4 -B -f ${dhcpConfig} end0
  '';

  cleanup = pkgs.writeShellScript "cm-wan2-cleanup" ''
    set -eu
    if [ -e /run/netns/${ns} ]; then
      if ip -n ${ns} link show dev end0 >/dev/null 2>&1; then
        ip -n ${ns} link set dev end0 down
        ip -n ${ns} -4 addr flush dev end0
        ip -n ${ns} link set dev end0 netns 1 name end0
      fi
      # Fail closed if the physical device cannot be accounted for. Implicit
      # repatriation on namespace deletion can give it a different name.
      ip link show dev end0 >/dev/null
      if ip -n ${ns} link show dev to-root >/dev/null 2>&1; then
        ip -n ${ns} link del dev to-root
      fi
      ip netns del ${ns}
    fi
  '';
in
{
  systemd.services.cm-wan2 = {
    description = "Isolated China Mobile WAN2 uplink";
    wantedBy = [ "multi-user.target" ];
    # Do not bind to the end0 .device unit: moving it out of root removes it.
    after = [ "systemd-networkd.service" ];
    path = with pkgs; [
      iproute2
      nftables
      procps
      util-linux
      coreutils
    ];
    startLimitIntervalSec = 0;

    preStart = ''
      ${cleanup}
      ip link show dev end0 >/dev/null
      ip netns add ${ns}
      ip link set dev end0 down
      ip link set dev end0 netns ${ns}
      ip link add to-wan2 type veth peer name to-root netns ${ns}

      ip netns exec ${ns} sysctl -qw net.ipv4.ip_forward=1 \
        net.ipv6.conf.default.disable_ipv6=1 net.ipv6.conf.all.disable_ipv6=1
      ip netns exec ${ns} nft -f ${rules}
      ip -n ${ns} link set lo up
      ip addr add ${root}/30 dev to-wan2
      ip -n ${ns} addr add ${peer}/30 dev to-root
      ip link set to-wan2 up
      ip -n ${ns} link set to-root up
      ip -n ${ns} route add ${clients} via ${root} dev to-root
      ip route add table 10002 default via ${peer} dev to-wan2
      ip -n ${ns} link set end0 up
    '';
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.iproute2}/bin/ip netns exec ${ns} ${dhcp}";
      ExecStopPost = cleanup;
      Restart = "always";
      RestartSec = "5s";
    };
  };
}
