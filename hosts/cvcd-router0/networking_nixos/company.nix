{ lib, ... }:

let
  inherit (import ./_topology.nix)
    lan1
    lan2
    lanAddress
    usbAddress
    usbMark
    company
    clients
    ;
  gateway = "10.6.141.1";
  usbTable = 10153;
in
{
  # Both company NICs share one broadcast domain: answer ARP only for the
  # receiving NIC's own address, and don't announce .254 on the USB NIC.
  boot.kernel.sysctl = lib.mergeAttrsList (
    map
      (nic: {
        "net.ipv4.conf.${nic}.arp_ignore" = 1;
        "net.ipv4.conf.${nic}.arp_announce" = 2;
        "net.ipv4.conf.${nic}.rp_filter" = 2;
        "net.ipv4.conf.${nic}.send_redirects" = 0;
      })
      [
        lan1
        lan2
      ]
  );

  systemd.network.links."10-company-usb" = {
    matchConfig.MACAddress = "9c:69:d3:e2:c6:12";
    linkConfig.Name = lan2;
  };

  systemd.network.networks = {
    "10-company" = {
      matchConfig.Name = lan1;
      address = [ "${lanAddress}/24" ];
      routes = [
        {
          Destination = company;
          Gateway = gateway;
          Metric = 200;
        }
      ];
    };

    "10-company-usb" = {
      matchConfig.Name = lan2;
      linkConfig.RequiredForOnline = false;
      networkConfig.IgnoreCarrierLoss = false;
      addresses = [
        {
          Address = "${usbAddress}/32";
          DuplicateAddressDetection = "ipv4";
        }
      ];
      # Only company destinations use these routes. Both gateways still use
      # the same WAN ECMP default for Internet traffic.
      routes =
        let
          direct = {
            Destination = clients;
            Scope = "link";
            PreferredSource = usbAddress;
          };
          upstream = {
            Destination = company;
            Gateway = gateway;
            GatewayOnLink = true;
            PreferredSource = usbAddress;
          };
        in
        [
          (direct // { Table = usbTable; })
          (upstream // { Table = usbTable; })
          # Keep the main table usable if the .254 link is unplugged.
          (direct // { Metric = 300; })
          (upstream // { Metric = 300; })
        ];
      routingPolicyRules = [
        {
          IncomingInterface = lan2;
          To = company;
          Table = usbTable;
          Priority = 18050;
        }
        {
          FirewallMark = "${usbMark}/${usbMark}";
          To = clients;
          Table = usbTable;
          Priority = 18051;
        }
        {
          From = "${usbAddress}/32";
          To = company;
          Table = usbTable;
          Priority = 18052;
        }
      ];
    };
  };
}
