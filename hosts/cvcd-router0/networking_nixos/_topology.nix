# Shared by networkd, the firewall, pppd and the ECMP reconciler.
let
  # Each modem shares its Ethernet segment with clients on a separate /24.
  mkUplink =
    name: link:
    link
    // {
      interface = "ppp-${name}";
      subnet = "${link.prefix}.0/24";
      modem = "${link.prefix}.1";
      clientRange = "${link.prefix}.2-${link.prefix}.253";
      gateway = "${link.prefix}.254";
    };
  uplinks = builtins.mapAttrs mkUplink {
    wan1 = {
      device = "enP3p49s0";
      prefix = "192.168.1";
      table = 10001;
      metric = 501;
      priority = 18102;
    };
    wan2 = {
      device = "end0";
      prefix = "192.168.2";
      table = 10002;
      metric = 502;
      priority = 18103;
    };
  };
  lan1 = "enP4p65s0";
in
{
  inherit lan1;
  # Use the same subnet ID in the persistent ULA and each delegated prefix.
  ipv6Subnets = {
    ${lan1} = 0;
    ${uplinks.wan1.device} = 1;
    ${uplinks.wan2.device} = 2;
  };
  lan2 = "company-usb";
  lanAddress = "10.6.141.254";
  usbAddress = "10.6.141.253";
  usbMark = "256"; # One bit outside Tailscale's 0xff0000 mask.
  usbTable = 10153;
  ipv6EcmpTable = 10060;
  clients = "10.6.141.0/24";
  company = "10.6.0.0/16";
  ssdpGroup = "239.255.255.250";

  inherit uplinks;
  accessPorts = map (link: link.device) (builtins.attrValues uplinks);
}
