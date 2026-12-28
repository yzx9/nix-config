{
  lib,
  writeShellScript,
  writeText,
  jq,
  envoy,
  cacert,
  lua51Packages,
  servers,
  port,
}:

let
  oauth = lib.filterAttrs (_: s: (s.oauth or null) != null) servers;
  # The parser and HTTP buffer must both fit routing fields after large image arguments.
  maxBody = 10 * 1024 * 1024;
  lua =
    script: options:
    httpFilter "lua" "Lua" {
      default_source_code.inline_string = ''
        local json = dofile("${lua51Packages.dkjson}/share/lua/5.1/dkjson.lua")
        ${options}
        ${builtins.readFile script}
      '';
    };
  typed = name: type: settings: {
    name = "envoy.${name}";
    typed_config = {
      "@type" = "type.googleapis.com/envoy.extensions.${type}";
    }
    // settings;
  };
  httpFilter = name: type: typed "filters.http.${name}" "filters.http.${name}.v3.${type}";
  parse =
    url:
    assert lib.assertMsg (
      builtins.match "(https://[a-zA-Z0-9.-]+|http://127[.]0[.]0[.]1)(:[0-9]+)?/[^?#[:space:]]*" url
      != null
    ) "Expected an HTTPS or loopback HTTP endpoint with a path";
    let
      parts = builtins.match "(https?)://([^/:]+)(:([0-9]+))?(/.*)" url;
      tls = builtins.elemAt parts 0 == "https";
      host = builtins.elemAt parts 1;
      suffix = builtins.elemAt parts 2;
    in
    {
      inherit tls host;
      authority = host + lib.optionalString (suffix != null) suffix;
      port =
        if suffix != null then
          lib.toInt (builtins.elemAt parts 3)
        else if tls then
          443
        else
          80;
      path = builtins.elemAt parts 4;
    };
  cluster = name: address: {
    inherit name;
    connect_timeout = "10s";
    load_assignment = {
      cluster_name = name;
      endpoints = [ { lb_endpoints = [ { endpoint = { inherit address; }; } ]; } ];
    };
  };
  upstream =
    name: url:
    let
      u = parse url;
    in
    cluster name {
      socket_address = {
        address = u.host;
        port_value = u.port;
      };
    }
    // {
      type = "STRICT_DNS";
      dns_lookup_family = "V4_PREFERRED";
    }
    // lib.optionalAttrs u.tls {
      transport_socket = typed "transport_sockets.tls" "transport_sockets.tls.v3.UpstreamTlsContext" {
        sni = u.host;
        auto_sni_san_validation = true;
        common_tls_context.validation_context.trusted_ca.filename = "${cacert}/etc/ssl/certs/ca-bundle.crt";
      };
    };
  listener = name: address: route: filters: {
    inherit name address;
    per_connection_buffer_limit_bytes = maxBody;
    filter_chains = [
      {
        filters = [
          (typed "filters.network.http_connection_manager"
            "filters.network.http_connection_manager.v3.HttpConnectionManager"
            {
              stat_prefix = name;
              route_config.virtual_hosts = [
                {
                  inherit name;
                  domains = [ "*" ];
                  routes = [ ({ match.path = "/mcp"; } // route) ];
                }
              ];
              http_filters = filters;
            }
          )
        ];
      }
    ];
  };

  # Check the socket peer, not X-Forwarded-For. Reject browser requests and
  # other paths here since the terminal MCP router does its own dispatch.
  access = httpFilter "rbac" "RBAC" {
    rules = {
      action = "ALLOW";
      policies.workstation = {
        principals = [
          {
            direct_remote_ip = {
              address_prefix = "@peer@";
              prefix_len = 32;
            };
          }
        ];
        permissions = [
          {
            and_rules.rules = [
              {
                header = {
                  name = ":path";
                  string_match.exact = "/mcp";
                };
              }
              {
                header = {
                  name = ":method";
                  string_match.safe_regex.regex = "POST|GET|DELETE";
                };
              }
              {
                not_rule.header = {
                  name = "origin";
                  present_match = true;
                };
              }
            ];
          }
        ];
      };
    };
  };
  router = httpFilter "mcp_router" "McpRouter" {
    servers = lib.mapAttrsToList (name: _: {
      inherit name;
      header_forwarding.allowed_headers.patterns = [ { exact = "mcp-protocol-version"; } ];
      mcp_cluster = {
        cluster = "backend-${name}";
        path = "/mcp";
        # This is independent of the inner HTTP route timeout (default: 5s).
        timeout = "120s";
      };
    }) servers;
  };
  hub =
    listener "hub"
      {
        socket_address = {
          address = "@local@";
          port_value = port;
        };
      }
      { non_forwarding_action = { }; }
      [
        access
        (httpFilter "buffer" "Buffer" { max_request_bytes = maxBody; })
        (lua ./_client.lua "local multiplex = ${lib.boolToString (lib.length (lib.attrNames servers) > 1)}")
        (httpFilter "mcp" "Mcp" { max_request_body_size = maxBody; })
        router
      ];

  # Inject tokens only *after* MCP fan-out, on a private listener per backend.
  # A shared downstream credential filter would mix credentials between servers.
  socket = name: { pipe.path = "./${name}.sock"; };

  # Validate and redact the grant before the injector can cache or log it.
  tokenListener =
    name: s:
    let
      u = parse s.oauth.tokenEndpoint;
    in
    listener "grant-${name}" (socket "${name}.token")
      {
        match.path = u.path;
        route = {
          cluster = "token-${name}";
          host_rewrite_literal = u.authority;
        };
      }
      [
        (lua ./_oauth.lua "local basic = ${lib.boolToString (s.oauth.clientSecretBasic or false)}")
        (httpFilter "router" "Router" { })
      ];

  backendListener =
    name: s:
    let
      u = parse s.url;
    in
    listener "backend-${name}" (socket name)
      {
        route = {
          cluster = "server-${name}";
          host_rewrite_literal = u.authority;
          prefix_rewrite = u.path;
          timeout = "0s"; # Streamable HTTP / SSE
        };
      }
      (
        [ (lua ./_backend.lua ''local backend = "backend-${name}"'') ]
        ++ lib.optional (oauth ? ${name}) (
          httpFilter "credential_injector" "CredentialInjector" {
            overwrite = true;
            credential = typed "http.injected_credentials.oauth2" "http.injected_credentials.oauth2.v3.OAuth2" {
              token_endpoint = {
                cluster = "grant-${name}";
                uri = s.oauth.tokenEndpoint;
                timeout = "15s";
              };
              token_fetch_retry_interval = s.oauth.tokenFetchRetryInterval or "2s";
              client_credentials = {
                client_id = name; # replaced at startup
                client_secret.name = name;
                auth_type = "URL_ENCODED_BODY";
              };
              inherit (s.oauth) scopes;
              endpoint_params = [
                {
                  name = "resource";
                  value = s.url;
                }
              ];
            };
          }
        )
        ++ [ (httpFilter "router" "Router" { }) ]
      );
in
# Names are also used as credential identifiers, file names and shell arguments.
assert lib.assertMsg (lib.all (n: builtins.match "[a-zA-Z][a-zA-Z0-9-]{0,47}" n != null) (
  lib.attrNames servers
)) "Invalid MCP server name";
{
  settings = {
    # nixpkgs builds Envoy with a release tag instead of a hexadecimal git SHA.
    stats_server_version_override = 1;
    static_resources = {
      listeners = [
        hub
      ]
      ++ lib.mapAttrsToList tokenListener oauth
      ++ lib.mapAttrsToList backendListener servers;
      clusters =
        lib.mapAttrsToList (name: s: upstream "server-${name}" s.url) servers
        ++ lib.mapAttrsToList (name: s: upstream "token-${name}" s.oauth.tokenEndpoint) oauth
        ++ lib.mapAttrsToList (name: _: cluster "grant-${name}" (socket "${name}.token")) oauth
        ++ lib.mapAttrsToList (name: _: cluster "backend-${name}" (socket name)) servers;
      secrets = lib.mapAttrsToList (name: _: {
        inherit name;
        generic_secret.secret.filename = "./${name}.secret";
      }) oauth;
    };
  };

  credentials = lib.mapAttrsToList (name: s: "${name}:${s.oauth.credentialsFile}") oauth;
  command = "${lib.getExe envoy} --disable-hot-restart --concurrency 1 --config-path envoy.json";
  render =
    settings:
    let
      bootstrap = writeText "envoy-template.json" (builtins.toJSON settings);
    in
    writeShellScript "render-envoy" ''
      set -eu
      umask 077
      cd "$RUNTIME_DIRECTORY"
      # Never pass secrets in argv or inline them in Envoy's bootstrap/error logs.
      ${lib.concatMapStringsSep "\n" (name: ''
        ${lib.getExe jq} -erj '.client_secret | select(type == "string" and length > 0)' \
          "$CREDENTIALS_DIRECTORY/${name}" > ${name}.secret
      '') (lib.attrNames oauth)}
      ${lib.getExe jq} -e --arg local "$1" --arg peer "$2" \
        ${
          lib.concatMapStringsSep " " (name: ''--slurpfile oauth-${name} "$CREDENTIALS_DIRECTORY/${name}"'') (
            lib.attrNames oauth
          )
        } \
        'walk(
          if . == "@local@" then $local
          elif . == "@peer@" then $peer
          elif type == "object" and has("client_credentials") then
            $ARGS.named["oauth-" + .client_credentials.client_id][0] as $c |
            if ($c.client_id | type != "string" or length == 0) then error("Missing OAuth client ID") else
              .client_credentials.client_id = $c.client_id |
              if $c.scope != null then .scopes = ($c.scope | split(" ")) else . end
            end
          else . end
        )' ${bootstrap} > envoy.json
    '';
}
