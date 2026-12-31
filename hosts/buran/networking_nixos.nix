{ lib, ... }:

let
  inherit (import ../_shared.nix) mkNetworkingLab;
  labSegment = "10.6.141.0/24";
  publishedLabPort = 15290;
in
{
  networking = lib.mkMerge [
    (mkNetworkingLab {
      interface = "enp2s0";
      address = "10.6.141.235";
    })

    {
      firewall = {
        extraInputRules = ''
          ip saddr ${labSegment} tcp dport { ${toString publishedLabPort}, 15932, 30202 } accept
        '';

        # Let Docker filter bridge traffic without turning buran into a router
        # between unrelated interfaces. NixOS already accepts DNAT and replies.
        filterForward = true;
        extraForwardRules = ''
          iifname "docker0" accept
          iifname "br-*" accept
        '';
      };

      # Check the published host port before Docker rewrites it to the container
      # port. This also protects the IPv6 userland proxy (which goes via INPUT).
      nftables.tables.lab-published = {
        family = "inet";
        content = ''
          chain prerouting {
            type filter hook prerouting priority dstnat - 1; policy accept;
            iifname != "lo" fib daddr type local tcp dport ${toString publishedLabPort} jump lab_only
          }
          chain lab_only {
            ip saddr ${labSegment} return
            drop
          }
        '';
      };
    }
  ];
}
