inputs:

{
  default.imports = [
    ./frpc.nix
    ./signoz.nix
    ./xray.nix
  ];

  frpc.imports = [ ./frpc.nix ];

  signoz.imports = [ ./signoz.nix ];

  xray.imports = [ ./xray.nix ];
}
