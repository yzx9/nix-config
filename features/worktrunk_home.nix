# Worktrunk (git worktree management)
{
  config,
  pkgs,
  lib,
  ...
}:

let
  # Propagate direnv-allow from the primary worktree to a newly-created one.
  # Run as a worktrunk `post-start` user hook (background, no approval needed).
  # Args: <worktree-path> <primary-worktree-path>
  propagateDirenv = pkgs.writeShellScript "wt-direnv-propagate" ''
    worktree="''${1:?}"; primary="''${2:?}"
    # No .envrc in the primary → direnv isn't relevant here; stay silent.
    [ -f "$primary/.envrc" ] || exit 0
    command -v direnv >/dev/null 2>&1 || exit 0
    if (cd "$primary" && direnv status --json | ${lib.getExe pkgs.jq} -e --arg p "$(pwd -P)/.envrc" \
        '.state.foundRC.path == $p and .state.foundRC.allowed == 0') >/dev/null 2>&1; then
      echo "wt: primary direnv is allowed — propagating to $worktree" >&2
      direnv allow "$worktree"
      direnv export bash >/dev/null # evaluate the new .envrc in the new worktree
    else
      echo "wt: primary direnv present but not allowed — skipping" >&2
    fi
  '';
in
{
  programs.worktrunk = {
    enable = config.host.traits.dev.enable;

    claudeCodeIntegration = {
      enable = true;
      switchCreateSkill = false;
    };

    settings = {
      aliases = {
        co = "wt switch {{ args }}";
        rm = "wt remove {{ args }}";
        ls = "wt list {{ args }}";
      };

      merge.squash = false;

      # LLM-generated commit messages (https://worktrunk.dev/llm-commits/).
      commit.generation.command = "MAX_THINKING_TOKENS=0 claude -p --no-session-persistence --model=haiku --tools='' --disable-slash-commands --setting-sources='' --system-prompt=''";

      # On worktree creation: if the primary repo's direnv is allowed, allow the new worktree.
      pre-start.direnv = "${propagateDirenv} {{ worktree_path }} {{ primary_worktree_path }}";

      # On worktree creation: if a .worktreeinclude file exists, copy ignored files to the new worktree.
      post-start.copy = "wt step copy-ignored --require-include";

      projects."github.com/yzx9/*"."post-start" = {
        install-pnpm = ''
          if [ -f {{ worktree_path }}/pnpm-lock.yaml ]; then
            pnpm install --dir {{ worktree_path }}
          fi
        '';

        install-npm = ''
          if [ -f {{ worktree_path }}/package-lock.json ]; then
            if [ -d {{ primary_worktree_path }}/node_modules ] &&
               [ ! -e {{ worktree_path }}/node_modules ]; then
              cp -aT --reflink=always \
                {{ primary_worktree_path }}/node_modules \
                {{ worktree_path }}/node_modules \
                || true
            fi

            npm install --prefix {{ worktree_path }}
          fi
        '';

        copy-rust-target = ''
          if [ -d {{ primary_worktree_path }}/target ] &&
             [ ! -e {{ worktree_path }}/target ]; then
            cp -aT --reflink=always \
              {{ primary_worktree_path }}/target \
              {{ worktree_path }}/target \
              || true
          fi
        '';
      };
    };
  };
}
