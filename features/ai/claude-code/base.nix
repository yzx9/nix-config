{
  config,
  pkgs,
  lib,
  ...
}:

let
  enableSearch = false;

  hasProxy = config.features.proxy.httpPublic != null;

  providerSettings = pkgs.writeText "claude-code-settings.json" (
    builtins.toJSON {
      env = {
        # All model traffic goes through the local claude-code-proxy
        ANTHROPIC_BASE_URL = "http://127.0.0.1:${lib.toString config.programs.claude-code-proxy.settings.port}";
        ANTHROPIC_AUTH_TOKEN = "unused"; # loopback proxy needs no credential
      };
    }
  );
  providerSettingsFile = "claude-code/provider-settings.json";

  # Claude Code wrapper: runs with the HM-managed settings below (the local
  # claude-code-proxy, which needs no client credential — hence the literal
  # `ANTHROPIC_AUTH_TOKEN=unused` there). `with-secrets` only exposes
  # non-Anthropic secrets (MCP tokens) to the process. The upstream binary is
  # invoked by absolute path to avoid recursing into this wrapper, and any
  # extra args from the caller (historically `--plugin-dir` from the HM
  # module) are carried through untouched via `"$@"`.
  claude-code' = pkgs.writeShellApplication {
    name = "claude";
    passthru.version = pkgs.claude-code.version;

    runtimeInputs = lib.optional config.host.traits.personal pkgs.yzx9.with-secrets;

    runtimeEnv = lib.optionalAttrs hasProxy {
      HTTPS_PROXY = config.features.proxy.httpPublic;
    };

    text =
      lib.optionalString config.host.traits.personal ''
        exec with-secrets "${config.age.secrets."llm-api-keys".path}" \
          --allow TAVILY_API_KEY \
          --allow ZOTERO_API_KEY \
          --allow ZOTERO_LIBRARY_ID \
          -- \
      ''
      + ''
        "${lib.getExe pkgs.claude-code}" "$@" \
          --settings ${lib.escapeShellArg "${config.xdg.configHome}/${providerSettingsFile}"}
      '';
  };

  defaultModel = "gpt-6.3-astra[1m]";
  attributions = [
    "GPT-6.3"
    "GLM-5.4"
  ];
  baseModels = [
    {
      codexFast = true;
      model = "gpt-6.3-astra";
      label = "astra";
      effortLevel = "high"; # low, medium, high, xhigh, max
      autoCompactWindow = 400000;
      behavesAs = "fable";
    }

    {
      codexFast = true;
      model = "gpt-6.2-sol";
      label = "sol";
      effortLevel = "high";
      autoCompactWindow = 400000;
      behavesAs = "opus";
    }

    {
      model = "glm-5.4";
      label = "glm";
      effortLevel = "high"; # low, medium, high, max
      autoCompactWindow = 400000;
      behavesAs = "sonnet";
    }

    {
      model = "glm-5.3-flash";
      label = "glm-flash";
      effortLevel = "high";
      autoCompactWindow = 400000;
      behavesAs = "haiku";
    }
  ];

  # The proxy selects Codex priority via the model suffix, not Claude's /fast.
  # Keep the family defaults on the standard tier.
  models = lib.concatMap (
    m:
    [ m ]
    ++ lib.optional (m.codexFast or false) (
      m
      // {
        model = "${m.model}-fast";
        label = "${m.label}-fast";
      }
    )
  ) baseModels;
in
{
  home.shellAliases = lib.optionalAttrs config.programs.claude-code.enable {
    _claude = "${lib.getExe pkgs.claude-code}";
  };

  # A daemon may reuse --settings after its original store path has been collected.
  xdg.configFile.${providerSettingsFile} = lib.mkIf config.programs.claude-code.enable {
    source = providerSettings;
  };

  programs.claude-code = {
    enable = config.host.traits.dev.ai.enable;
    package = claude-code';

    # See: https://code.claude.com/docs/en/settings
    settings = {
      env = {
        ## Enable tool search for all tools
        ENABLE_TOOL_SEARCH = if enableSearch then "yes" else "false";
        # Custom API endpoint
        API_TIMEOUT_MS = "3000000";
        # Disable non-essential traffic for privacy
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = 1;
        # Upstream recommendation: never replay a broken stream as one shot — it can duplicate tool calls.
        CLAUDE_CODE_DISABLE_NONSTREAMING_FALLBACK = 1;
        # https://code.claude.com/docs/zh-CN/auto-mode-classifier-billing
        CLAUDE_CODE_AUTO_MODE_SERVER = 0;
      }
      // (lib.genAttrs' baseModels (
        m: lib.nameValuePair "ANTHROPIC_DEFAULT_${lib.toUpper m.behavesAs}_MODEL" m.model
      ));

      theme = "dark";
      editorMode = "vim";
      tui = "fullscreen";
      disableDeepLinkRegistration = "disable"; # claude-cli:// and Claude Code URL Handler.app
      useAutoModeDuringPlan = true;
      skipAutoPermissionPrompt = true;

      model = defaultModel;
      fastMode = false;
      modelSettings = lib.genAttrs' models (
        m: lib.nameValuePair m.model { inherit (m) effortLevel autoCompactWindow; }
      );
      modelPicker = {
        replaceBuiltInOptions = true;
        options = lib.map (item: {
          model = item.model + "[1m]";
          inherit (item) label behavesAs;
        }) models;
      };

      attribution = {
        pr = ""; # To hide attribution, set to empty strings.
        commit = lib.join "\n" (lib.map (item: "Assisted-by: Claude-Code:${item}") attributions);
      };

      sandbox.network = lib.optionalAttrs hasProxy {
        httpProxyPort = config.features.proxy.httpPublicPort;
      };
    };

    context = ''
      ## General
      - You are living in a nix-managed environment with declarative configuration. Don't install packages imperatively. Instead, use `nix-shell` to use packages and utilities
      - The user often use voice input, which may occasionally lead to transcription errors. If a word or phrase doesn’t seem to make sense, please first consider possible phonetic alternatives
      - Don't push or open PRs without asking — even in background sessions; publishing stays under my manual control

      ## Tool Usage
      - For GitHub-related tasks, use the `gh` CLI
      - Search the web with `tavily`
    ''
    + lib.optionalString enableSearch ''
      - Some tools may be available through tool search, including GitHub, vision and web search tools. Search when needed; do not assume exact tool names

      ### Understanding tool_reference Response Type
      When ToolSearch returns a response containing: {"type": "tool_reference", "tool_name": "Workflow"}. This means the tool is now available. Call it directly: Workflow({script: "...", title: "..."})
    '';
  };
}
