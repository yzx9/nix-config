{
  config,
  pkgs,
  lib,
  ...
}:

let
  genAttrsWithConstValue = keys: value: lib.genAttrs keys (lib.const value);

  mkCommandHook = command: {
    type = "command";
    inherit command;
  };

  mkNotifyCmd =
    msg:
    if pkgs.stdenvNoCC.hostPlatform.isDarwin then
      "${pkgs.terminal-notifier}/bin/terminal-notifier -title 'Claude Code' -message '${msg}' -activate 'net.kovidgoyal.kitty'"
    else
      "${lib.getBin pkgs.libnotify}/notify-send 'Claude Code' '${msg}'";
in
{
  # See: https://code.claude.com/docs/en/settings
  programs.claude-code = {
    settings = {
      hooks = {
        # https://github.com/direnv/direnv/wiki/Claude-Code
        SessionStart = [ { hooks = [ (mkCommandHook "${pkgs.runtimeShell} ${./direnvHook.sh}") ]; } ];

        # Stop: when Claude is ready for more input
        # Notification: when Claude requests permissions or noop for 60s
        Notification = lib.optionals config.host.traits.gui [
          {
            matcher = "*";
            hooks = [ (mkCommandHook (mkNotifyCmd "Claude Code is ready for more action!")) ];
          }
        ];
      };

      skillOverrides =
        genAttrsWithConstValue [
          # gstack
          "codex"
          "gstack"
          "office-hours"
          "plan-ceo-review"
          "plan-design-review"
          "plan-devex-review"
          "plan-eng-review"
          "plan-tune"
          "review"

          # mattpocock/skills: /grill-me launches /grilling by name, so keep
          # grilling's name visible to the model but hide its description (no
          # trigger context → it won't auto-fire). NOT user-invocable-only —
          # that hides grilling entirely and breaks grill-me's call to it.
          "grilling"
        ] "name-only"
        // genAttrsWithConstValue [
          # gstack
          "autoplan"
          "browse"
          "context-restore"
          "context-save"
          "cso"
          "design-consultation"
          "design-html"
          "design-review"
          "design-shotgun"
          "devex-review"
          "diagram"
          "document-generate"
          "document-release"
          "investigate"
          "land-and-deploy"
          "landing-report"
          "qa"
          "qa-only"
          "retro"
          "ship"
          "spec"
          "make-pdf"
        ] "user-invocable-only"
        // genAttrsWithConstValue [
          # gstack - sprint
          "pair-agent"
          # gstack - power tools
          "careful"
          "canary"
          "freeze"
          "unfreeze"
          "gstack-upgrade"
          "guard"
          "setup-browser-cookies"
          "setup-deploy"
          "setup-gbrain"
          "sync-gbrain"
          "ios-clean"
          "ios-design-review"
          "ios-fix"
          "ios-qa"
          "ios-sync"
          # gstack - misc
          "benchmark-models"
          "connect-chrome"
          "health"
          "open-gstack-browser"
          "scrape"
          "skillify"
        ] "off";
    };

    skills = import ../_skills.nix { inherit pkgs; };

    lspServers = {
      go = {
        command = lib.getExe pkgs.gopls;
        args = [ "serve" ];
        extensionToLanguage.".go" = "go";
      };

      pyright = {
        command = lib.getExe pkgs.pyright;
        args = [ "--stdio" ];
        extensionToLanguage = genAttrsWithConstValue [ ".py" ".pyi" ] "python";
      };

      rust-analyzer = {
        command = lib.getExe pkgs.rust-analyzer;
        extensionToLanguage.".rs" = "rust";
      };

      typescript = {
        command = lib.getExe pkgs.typescript-language-server;
        args = [ "--stdio" ];
        extensionToLanguage =
          genAttrsWithConstValue [ ".js" ".mjs" ".cjs" ] "javascript"
          // genAttrsWithConstValue [ ".ts" ".tsx" ".mts" ".cts" ] "typescript"
          // {
            ".tsx" = "typescriptreact";
            ".jsx" = "javascriptreact";
          };
      };

      vue = {
        command = lib.getExe pkgs.vue-language-server;
        args = [ "--stdio" ];
        extensionToLanguage.".vue" = "vue";
      };
    };

    mcpServers = {
      tavily = {
        type = "stdio";
        command = lib.getExe pkgs.yzx9.tavily-mcp;
        env = {
          TAVILY_API_KEY = "\${TAVILY_API_KEY}";
        }
        # axios 1.16 mishandles HTTP proxies for HTTPS targets (plain HTTP -> 443).
        # Tavily is reachable directly, so bypass the local proxy.
        // lib.genAttrs [ "NO_PROXY" "no_proxy" ] (name: "\${name} = \"\${\${name}},api.tavily.com\";");
      };
    };
  };
}
