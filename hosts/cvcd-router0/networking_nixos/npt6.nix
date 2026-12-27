{ pkgs, ... }:

let
  inherit (import ./_topology.nix) lan1 uplinks;
  wan1 = uplinks.wan1.interface;
  wan2 = uplinks.wan2.interface;
  wans = ''{ "${wan1}", "${wan2}" }'';
  table = 10060;
  links = pkgs.writeText "npt6.json" (
    builtins.toJSON {
      inherit lan1 table;
      upstreams = {
        ${wan1} = 254;
        ${wan2} = uplinks.wan2.table;
      };
    }
  );
  rule = priority: tableId: {
    Family = "ipv6";
    IncomingInterface = lan1;
    To = "2000::/3";
    Priority = priority;
    Table = tableId;
  };
in
{
  systemd.network.config.networkConfig.IPv6Forwarding = true;

  # Unlike IPv4, IPv6 policy 0 also hashes the per-flow label. Hash only
  # source and destination addresses so reconnects retain the same public IP.
  boot.kernel.sysctl = {
    "net.ipv6.fib_multipath_hash_policy" = 3;
    "net.ipv6.fib_multipath_hash_fields" = 3;
  };
  systemd.network.networks."10-company" = {
    networkConfig.IPv6AcceptRA = false;
    # Keep the router's own traffic and the APs out of the ECMP table.
    routingPolicyRules = [
      ((rule 18110 254) // { FirewallMark = "512/1536"; })
      ((rule 18111 uplinks.wan2.table) // { FirewallMark = "1024/1536"; })
      (rule 18112 table)
    ];
  };

  networking.nftables.tables.npt6 = {
    family = "ip6";
    content = ''
      set inside { type ipv6_addr; flags interval; }
      set active { type ifname; }
      chain before_dnpt {
        type filter hook prerouting priority raw - 1; policy accept;
        iifname ${wans} ip6 daddr fc00::/7 drop
      }
      chain return_path {
        type filter hook prerouting priority mangle; policy accept;
        # Replies to explicitly admitted inbound flows must use the same PD.
        iifname "${wan1}" ip6 daddr @inside ct direction original ct state new ct mark set ct mark | 0x200
        iifname "${wan2}" ip6 daddr @inside ct direction original ct state new ct mark set ct mark | 0x400
        iifname "${lan1}" ct direction reply ct mark & 0x600 == 0x200 meta mark set meta mark | 0x200
        iifname "${lan1}" ct direction reply ct mark & 0x600 == 0x400 meta mark set meta mark | 0x400
      }
      chain forward {
        type filter hook forward priority filter; policy drop;
        ct state invalid drop
        oifname @active tcp flags & syn == syn tcp option maxseg size > 1432 tcp option maxseg size set 1432
        iifname @active tcp flags & syn == syn tcp option maxseg size > 1432 tcp option maxseg size set 1432
        meta mark & 0x600 == 0x200 oifname != "${wan1}" drop
        meta mark & 0x600 == 0x400 oifname != "${wan2}" drop
        iifname "${lan1}" oifname @active ip6 saddr @inside ip6 daddr 2000::/3 accept
        iifname @active oifname "${lan1}" ip6 daddr @inside ct state established,related accept
      }
      chain after_snpt {
        type filter hook postrouting priority filter; policy accept;
        # Never leak an untranslated ULA, even during a partial ruleset reload.
        oifname ${wans} ip6 saddr fc00::/7 drop
      }
    '';
  };

  systemd.services.cm-npt6 = {
    description = "Track usable PPP delegations and advertise one stable LAN prefix";
    wantedBy = [ "multi-user.target" ];
    after = [
      "systemd-networkd.service"
      "nftables.service"
    ];
    requires = [ "nftables.service" ];
    partOf = [ "nftables.service" ];
    path = with pkgs; [
      iproute2
      iptables
      nftables
      radvd
      systemd
    ];
    serviceConfig = {
      StateDirectory = "cm-npt6";
      RuntimeDirectory = "cm-npt6";
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./npt6.py} ${links}";
      Restart = "on-failure";
      RestartSec = 5;
      KillMode = "mixed";
    };
  };
}
