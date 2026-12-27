let
  inherit (import ../_topology.nix) company uplinks;
in
{
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    # Same-port forwarding must not redirect clients away from their gateway.
    "net.ipv4.conf.all.send_redirects" = 0;
    # Hash the L3 address pair, not the TCP/UDP ports.
    "net.ipv4.fib_multipath_hash_policy" = 0;
  };

  # Never fall back to an Internet default when a local link goes down.
  systemd.network.networks."10-cm-guard" = {
    matchConfig.Name = "lo";
    linkConfig.RequiredForOnline = false;
    networkConfig.ConfigureWithoutCarrier = true;
    # For local sockets, prefer specific routes including company before using
    # the selected source's WAN table. Tailscale's rules retain precedence.
    routingPolicyRules = [
      {
        Family = "ipv4";
        IncomingInterface = "lo";
        Table = 254;
        SuppressPrefixLength = 0;
        Priority = 18100;
      }
    ];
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
