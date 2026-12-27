{ lib, pkgs, ... }:

let
  inherit (import ./_topology.nix) lan1 accessPorts ssdpGroup;
  # LAN1 and company-usb share a switch. Use only one copy of each group.
  interfaces = [ lan1 ] ++ accessPorts;
  routes = pkgs.writeText "ssdp.conf" ''
    ${lib.concatMapStringsSep "\n" (dev: ''
      phyint ${dev} enable
      mgroup from ${dev} group ${ssdpGroup}
    '') interfaces}
    mroute from ${lan1} group ${ssdpGroup} to ${lib.concatStringsSep " " accessPorts}
    ${lib.concatMapStringsSep "\n" (
      dev: "mroute from ${dev} group ${ssdpGroup} to ${lan1}"
    ) accessPorts}
  '';
in
{
  services.avahi = {
    enable = true;
    openFirewall = false;
    settings = {
      server = {
        allow-interfaces = interfaces;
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
    description = "Route SSDP between the company LAN and both access networks";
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
