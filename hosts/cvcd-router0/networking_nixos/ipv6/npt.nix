{ pkgs, ... }:

let
  inherit (import ../_topology.nix) ipv6Subnets uplinks ipv6EcmpTable;
  links = pkgs.writeText "npt6.json" (
    builtins.toJSON {
      subnets = ipv6Subnets;
      table = ipv6EcmpTable;
      upstreams = {
        ${uplinks.wan1.interface} = 254;
        ${uplinks.wan2.interface} = uplinks.wan2.table;
      };
    }
  );
  # Preserve the store name so moving the script doesn't restart LAN advertisements.
  script = builtins.path {
    path = ./npt.py;
    name = "npt6.py";
  };
in
{
  systemd.services.cm-npt6 = {
    description = "Track PPP delegations and advertise stable IPv6 prefixes on LAN1 and both access networks";
    wantedBy = [ "multi-user.target" ];
    after = [
      "systemd-networkd.service"
      "cm-ipv6-forwarding.service"
    ];
    requires = [ "cm-ipv6-forwarding.service" ];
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
      ExecStart = "${pkgs.python3}/bin/python3 -I ${script} ${links}";
      Restart = "on-failure";
      RestartSec = 5;
      KillMode = "mixed";
    };
  };
}
