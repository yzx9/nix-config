{ inputs, ... }:

{
  imports = [
    inputs.self.nixosModules.default
    inputs.agenix.nixosModules.default
    inputs.home-manager.nixosModules.home-manager
  ];
}
