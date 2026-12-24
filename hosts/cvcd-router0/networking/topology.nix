# Shared by networkd, the firewall, pppd and the ECMP reconciler.
{
  lan1 = "enP4p65s0";
  lan2 = "company-usb";
  lanAddress = "10.6.141.254";
  usbAddress = "10.6.141.253";
  usbMark = "256"; # One bit outside Tailscale's 0xff0000 mask.
  clients = "10.6.141.0/24";
  company = "10.6.0.0/16";
  ssdpGroup = "239.255.255.250";

  uplinks = builtins.mapAttrs (name: link: link // { interface = "ppp-${name}"; }) {
    wan1 = {
      device = "enP3p49s0"; # Shared with the Wi-Fi AP.
      modem = "192.168.1.1";
      subnet = "192.168.1.0/24";
      table = 10001;
      metric = 501;
      priority = 18102;
    };
    wan2 = {
      device = "end0";
      modem = "192.168.2.1";
      subnet = "192.168.2.0/24";
      table = 10002;
      metric = 502;
      priority = 18103;
    };
  };
}
