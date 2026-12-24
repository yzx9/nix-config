{ pkgs, ... }:

let
  inherit (import ./topology.nix) lan1 uplinks ssdpGroup;
  wifi = uplinks.wan1.device;
  # LAN1 and company-usb share a switch. Use only one copy of each group.
  routes = pkgs.writeText "ssdp.conf" ''
    phyint ${lan1} enable
    phyint ${wifi} enable
    mgroup from ${lan1} group ${ssdpGroup}
    mgroup from ${wifi} group ${ssdpGroup}
    mroute from ${lan1} group ${ssdpGroup} to ${wifi}
    mroute from ${wifi} group ${ssdpGroup} to ${lan1}
  '';
in
{
  services.avahi = {
    enable = true;
    openFirewall = false;
    settings = {
      server = {
        allow-interfaces = [
          lan1
          wifi
        ];
        use-ipv6 = false;
      };
      reflector = {
        enable-reflector = true;
        reflect-filters = [
          "_ipp._tcp"
          "_ipps._tcp"
          "_printer._tcp"
          "_pdl-datastream._tcp"
          "_airplay._tcp"
          "_raop._tcp"
          "_googlecast._tcp"
        ];
      };
    };
  };

  # Preserve the searcher's IP/port for unicast SSDP replies. The forward
  # chain limits the group to UDP/1900; -N keeps all other interfaces out.
  systemd.services.ssdp = {
    description = "Route SSDP between company LAN and Wi-Fi";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network.target"
      "nftables.service"
    ];
    serviceConfig = {
      ExecStart = "${pkgs.smcroute}/bin/smcrouted -n -N -f ${routes}";
      Restart = "on-failure";
    };
  };
}
