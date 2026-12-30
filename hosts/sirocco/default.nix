inputs:

let
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLab;
in
inputs.self.lib.mkNixosConfiguration {
  dir = ./.;

  config.host = {
    hostname = "sirocco";
    system = "x86_64-linux";
    user = user_yzx9;

    # Enable personal services only after provisioning the user's age identity.
    traits.personal = false;
  };

  host =
    { lib, ... }:
    {
      networking = mkNetworkingLab {
        interface = "enp2s0";
        address = "10.6.141.237";
      };

      # Set a local sudo password with passwd in the installer before rebooting.
      users.users.${user_yzx9.name}.initialPassword = lib.mkForce null;

      zramSwap = {
        enable = true;
        algorithm = "zstd";
        memoryPercent = 50;
        priority = 100;
      };
      boot.kernel.sysctl."vm.swappiness" = 100;
    };
}
