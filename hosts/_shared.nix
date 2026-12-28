let
  git = {
    name = "Zexin Yuan";
    email = "git@yzx9.xyz";
  };

  nameservers = [
    "223.5.5.5"
    "1.1.1.1"
    "8.8.8.8"
  ];

  mkNetworkingLab = interface: address: {
    inherit nameservers;

    useDHCP = false;

    interfaces.${interface} = {
      useDHCP = false;

      ipv4.addresses = [
        {
          inherit address;
          prefixLength = 24;
        }
      ];

      # Send company traffic directly to its gateway instead of hairpinning through LAN1.
      ipv4.routes = [
        {
          address = "10.6.0.0";
          prefixLength = 16;
          via = "10.6.141.1";
        }
      ];
    };

    defaultGateway = {
      inherit interface;
      address = "10.6.141.254";
    };
  };
in
{
  user_yzx9 = {
    inherit git;
    name = "yzx9";
  };

  user_yzx = {
    inherit git;
    name = "yzx";
  };

  # networking
  inherit mkNetworkingLab;

  mkNetworkingLabWireless =
    interface: address:
    (mkNetworkingLab interface address)
    // {
      wireless = {
        enable = true;

        interfaces = [
          interface
        ];

        networks.WYMLAB = {
          priority = 1;
          # Generate pskRaw: wpa_passphrase ESSID PSK
          pskRaw = "ff87ebdbb598401ce215e01c1c6017f83a8f2d418fbe0f91778c6de4501dbdfd";
        };
      };
    };
}
