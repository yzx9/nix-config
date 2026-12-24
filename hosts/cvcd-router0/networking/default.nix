let
  inherit (import ./topology.nix) company uplinks;
in
{
  imports = [
    ./company.nix
    ./mobile.nix
    ./firewall.nix
    ./discovery.nix
    ./pppoe.nix
    ./ecmp.nix
  ];

  networking.useNetworkd = true;
  networking.useDHCP = false;
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    # Same-port forwarding must not redirect clients away from their gateway.
    "net.ipv4.conf.all.send_redirects" = 0;
  };

  # Never fall back to an Internet default when a local link goes down.
  systemd.network.networks."10-cm-guard" = {
    matchConfig.Name = "lo";
    linkConfig.RequiredForOnline = false;
    networkConfig.ConfigureWithoutCarrier = true;
    routes =
      map
        (subnet: {
          Destination = subnet;
          Type = "unreachable";
          Metric = 32760;
        })
        [
          company
          uplinks.wan1.subnet
          uplinks.wan2.subnet
        ];
  };
}
