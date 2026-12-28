{ pkgs }:
let
  hub =
    servers:
    let
      mcp = pkgs.callPackage ../_mcp.nix {
        port = 18900;
        inherit servers;
      };
    in
    pkgs.writeShellScript "test-envoy" ''
      set -e
      ${mcp.render mcp.settings} "$@"
      exec ${mcp.command}
    '';
  private = {
    url = "http://127.0.0.1:18901/private";
    oauth = {
      tokenEndpoint = "http://127.0.0.1:18901/token";
      scopes = [ "read" ];
    };
  };
  basic = private // {
    oauth = private.oauth // {
      clientSecretBasic = true;
      tokenEndpoint = "http://127.0.0.1:18901/token/basic";
      tokenFetchRetryInterval = "1s";
      # The read-only test credential must override this broader request.
      scopes = [
        "read"
        "write"
      ];
    };
  };
  public.url = "http://127.0.0.1:18901/public";
in
pkgs.runCommand "mcp-hub-test" { } ''
  # A reused name is not an identity. Missing/ambiguous nodes must stop startup.
  select_peer() {
    ${pkgs.jq}/bin/jq -er --arg peer expected -f ${../_addresses.jq}
  }
  status='{"BackendState":"Running","Self":{"TailscaleIPs":["100.64.0.1"]},"Peer":{"a":{"ID":"expected","TailscaleIPs":["100.64.0.2","fd00::2"]},"b":{"ID":"other","HostName":"workstation","TailscaleIPs":["100.64.0.3"]}}}'
  test "$(select_peer <<< "$status")" = $'100.64.0.1\t100.64.0.2'
  for mutation in 'del(.Peer.a)' '.Peer.b.ID="expected"' '.Peer.a.TailscaleIPs=[]' '.BackendState="Stopped"'; do
    if ${pkgs.jq}/bin/jq "$mutation" <<< "$status" | select_peer; then
      exit 1
    fi
  done
  export RUNTIME_DIRECTORY="$PWD" CREDENTIALS_DIRECTORY="$PWD"
  ${pkgs.python3}/bin/python -I ${./mcp-hub.py} \
    ${hub { inherit private; }} \
    ${hub { private = basic; }} \
    ${hub {
      private = basic;
      inherit public;
    }}
  touch "$out"
''
