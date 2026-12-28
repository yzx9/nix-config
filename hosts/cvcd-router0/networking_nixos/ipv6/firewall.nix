let
  inherit (import ../_topology.nix) uplinks;
  wan1 = uplinks.wan1.interface;
  wan2 = uplinks.wan2.interface;
  wans = ''{ "${wan1}", "${wan2}" }'';
in
{
  networking.nftables.tables.npt6 = {
    family = "ip6";
    content = ''
      # A client may use only the ULA assigned to its own Ethernet segment.
      set inside { type ifname . ipv6_addr; flags interval; }
      set active { type ifname; }
      chain before_dnpt {
        type filter hook prerouting priority raw - 1; policy accept;
        iifname ${wans} ip6 daddr fc00::/7 drop
      }
      chain return_path {
        type filter hook prerouting priority mangle; policy accept;
        # Replies to explicitly admitted inbound flows must use the same PD.
        iifname "${wan1}" ip6 daddr fc00::/7 ct direction original ct state new ct mark set ct mark | 0x200
        iifname "${wan2}" ip6 daddr fc00::/7 ct direction original ct state new ct mark set ct mark | 0x400
        iifname . ip6 saddr @inside ct direction reply ct mark & 0x600 == 0x200 meta mark set meta mark | 0x200
        iifname . ip6 saddr @inside ct direction reply ct mark & 0x600 == 0x400 meta mark set meta mark | 0x400
      }
      chain forward {
        type filter hook forward priority filter; policy drop;
        ct state invalid drop
        oifname @active tcp flags & syn == syn tcp option maxseg size > 1432 tcp option maxseg size set 1432
        iifname @active tcp flags & syn == syn tcp option maxseg size > 1432 tcp option maxseg size set 1432
        meta mark & 0x600 == 0x200 oifname != "${wan1}" drop
        meta mark & 0x600 == 0x400 oifname != "${wan2}" drop
        # DNPT maps both public destinations to one conntrack tuple. Record the
        # actual egress before SNPT and check it on replies after DNPT. Do not
        # overwrite the ingress mark on explicitly admitted inbound connections.
        iifname . ip6 saddr @inside oifname "${wan1}" ct direction original ct mark set (ct mark & 0xfffff9ff) | 0x200
        iifname . ip6 saddr @inside oifname "${wan2}" ct direction original ct mark set (ct mark & 0xfffff9ff) | 0x400
        iifname . ip6 saddr @inside oifname @active ip6 daddr 2000::/3 accept
        iifname "${wan1}" ct mark & 0x600 != 0x200 drop
        iifname "${wan2}" ct mark & 0x600 != 0x400 drop
        iifname @active oifname . ip6 daddr @inside ct state established,related accept
      }
      chain after_snpt {
        type filter hook postrouting priority filter; policy accept;
        # Never leak an untranslated ULA, even during a partial ruleset reload.
        oifname ${wans} ip6 saddr fc00::/7 drop
      }
    '';
  };
}
