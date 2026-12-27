{ lib, ... }:

let
  inherit (import ./_topology.nix) lan1;
in
{
  networking.useNetworkd = true;
  networking.useDHCP = false;
  networking.nftables.enable = true;

  # Both ECMP services install routes outside networkd.
  systemd.network.config.networkConfig = {
    ManageForeignRoutes = false;
    ManageForeignRoutingPolicyRules = false;
  };

  services.openssh.openFirewall = lib.mkForce false;
  networking.firewall.interfaces = lib.genAttrs [ lan1 "tailscale0" ] (_: {
    allowedTCPPorts = [ 22 ];
  });
}
