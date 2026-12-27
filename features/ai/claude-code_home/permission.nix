{
  config,
  pkgs,
  lib,
  ...
}:

{
  # See: https://code.claude.com/docs/en/settings
  programs.claude-code.settings = {
    permissions =
      let
        mkBashCmds = lib.map (cmd: "Bash(${cmd} *)");
        mkBashSubCmds = cmd: lib.map (subcmd: "Bash(${cmd} ${subcmd} *)");
        mkHmMcps = lib.map (mcp: "mcp__plugin_hm_${mcp}");
        mkHmMcpCmds = mcp: lib.map (cmd: "mcp__plugin_hm_${mcp}__${cmd}");
      in
      {
        # Default permission mode
        defaultMode = "auto";

        # Deny > Ask > Allow
        deny = mkHmMcpCmds "tavily" [ "tavily_research" ]; # Too expensive

        ask =
          (mkBashSubCmds "git" [
            "push"
          ])
          ++ (mkBashSubCmds "gh pr" [
            "close"
            "create"
          ])
          ++ (mkBashSubCmds "gh issue" [
            "close"
            "delete"
          ]);

        allow = [
          "Read(**/*)" # allow reading all files, but deny specific sensitive files below
          "Read(~/.cargo/registry/*)"
          "Read(/nix/store/*)"
          "Agent(isolation:worktree)"

          "EnterWorktree"
          "Search"
          "WebFetch" # allow any fetches
          "WebSearch" # allow any searches
        ]
        ++ (mkBashCmds [
          "curl"
          "rg"
          "mvn"
          "nix-instantiate"
          "nix-prefetch-url"
        ])
        ++ (mkBashSubCmds "git" [
          "add"
          "commit"
          "diff"
          "fetch"
          "log"
          "pull"
          "rebase"
          "stash"
          "status"
        ])
        ++ (mkBashSubCmds "gh" [
          "run"
          "workflow"
        ])
        ++ (mkBashSubCmds "cargo" [
          "build"
          "check"
          "clippy"
          "fmt"
          "test"
        ])
        ++ (mkBashSubCmds "nix" [
          "build"
          "eval"
          "hash"
          "log"
          "why-depends"
        ])
        ++ (mkHmMcps [
          "tavily"
        ]);

        # Additional working directories Claude can access
        # additionalDirectories = [ ];
      };

    autoMode = {
      environment = [
        "$defaults"

        "yzx9-ws is my personal development workstation. cvcd-gpu0 and cvcd-gpu1 are shared, non-production research \
and GPU computing servers. These three named SSH destinations are trusted for task-related development, research, \
experimentation, and troubleshooting under my authorized user account. Trust applies to these specific SSH \
destinations and does not extend to other hosts reachable through them, other users' accounts, or shared workloads."
      ];

      allow = [
        "$defaults"

        "Allow bidirectional transfer of task-related files and data between the machine running Claude Code and the \
three trusted SSH hosts, as well as between those hosts, using SSH, SCP, SFTP, or rsync. This exception does not \
override protections for credentials, secrets, or destructive operations."
        #         "Allow routine SSH operations on yzx9-ws, cvcd-gpu0, and cvcd-gpu1, including inspecting system status, \
        # reading and editing project files, building software, running tests, and launching or stopping task-owned experiments \
        # within my authorized workspace. Allow bidirectional transfer of task-related source code, datasets, build artifacts, \
        # logs, and experiment results between localhost and these three hosts using SSH, SCP, SFTP, or rsync, provided the \
        # data is authorized for the destination. These exceptions do not override protections against destructive operations, \
        # credential access, privilege escalation, production access, unauthorized data disclosure, or modifications to shared \
        # infrastructure and other users' workloads."
      ];
    };

    settings.skillOverrides.auto-mode-setup = "off";

    sandbox = {
      enabled = true;
      autoAllowBashIfSandboxed = true;
      failIfUnavailable = true;

      excludedCommands = [
        "codex *"
        "docker *"
        "gh *"
        "mvn *"
        "nix *"
        "cargo build *"
        "cargo check *"
        "cargo clippy *"
        "cargo test *"
        "ssh *"
      ];

      # Default read behavior: read access to the entire computer
      filesystem = {
        allowRead = lib.optionals config.age.secrets.id-auth-legacy.enable [
          config.age.secrets.id-auth-legacy.path
        ];

        # Keep the base paths before additions from integrations such as gstack.
        allowWrite = lib.mkBefore (
          [
            "~/.cache/"
            "~/.cargo" # rust dependencies and cache
            "~/.codex" # codex state and cache
            "~/.gradle" # gradle dependencies and cache
            "~/.m2/" # maven dependencies
            "~/.matplotlib/" # python plotting
            "~/.npm/" # npm packages and cache
            "~/.local/share/direnv" # direnv config
            "~/.local/state/pnpm" # pnpm state
            "~/go/pkg" # go dependencies and cache
          ]
          ++ lib.optionals pkgs.stdenvNoCC.hostPlatform.isLinux [
            "~/.local/share/pnpm" # pnpm store
          ]
          ++ lib.optionals pkgs.stdenvNoCC.hostPlatform.isDarwin [
            "~/Library/Caches"
            "~/Library/pnpm" # pnpm v11 global store location, otherwise pnpm falls back to <project>/.pnpm-store
          ]
        );
      };

      network = {
        allowedDomains = [
          "registry.yarnpkg.com"
          "raw.githubusercontent.com"
          "files.pythonhosted.org"
          "*.crates.io"
          "*.github.com"
          "*.npmjs.org"
          "*.pypi.org"

          # codex
          "api.openai.com"
          "chatgpt.com"
        ];
        allowAllUnixSockets = true;
        allowLocalBinding = true;
      };
    };
  };
}
