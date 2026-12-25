{ config, lib, ... }:

let
  inherit (config.host.user) git;

  ssh = "${config.home.homeDirectory}/.ssh/";
in
lib.mkMerge [
  {
    programs.git = {
      enable = true;
      lfs.enable = config.host.traits.daily;

      # includes = [
      #   {
      #     # use different email & name for work
      #     path = "~/work/.gitconfig";
      #     condition = "gitdir:~/work/";
      #   }
      # ];

      settings = {
        init.defaultBranch = "main";
        push.autoSetupRemote = true;
        pull.rebase = true;
        submodule.fetchJobs = 4;

        alias = {
          # common aliases
          br = "branch";
          co = "checkout";
          st = "status";
          ls = "log --pretty=format:\"%C(yellow)%h%Cred%d\\\\ %Creset%s%Cblue\\\\ [%cn]\" --decorate";
          ll = "log --pretty=format:\"%C(yellow)%h%Cred%d\\\\ %Creset%s%Cblue\\\\ [%cn]\" --decorate --numstat";
          cm = "commit -m";
          ca = "commit -am";
          dc = "diff --cached";
          amend = "commit --amend -m";

          # aliases for submodule
          update = "submodule update --init --recursive";
          foreach = "submodule foreach";
        };
      };
    };
  }

  (lib.mkIf config.host.traits.personal {
    home.file.".ssh/id_git.pub".source = ../secrets/id-git.pub;
    programs.git = {
      settings.user = { inherit (git) name email; };
      signing = {
        signByDefault = true;
        key = "~/.ssh/id_git.pub";
        format = "ssh";
      };
    };
  })

  (lib.mkIf (config.host.traits.personal && config.host.traits.trusted) {
    age.secrets = {
      id-git = {
        file = ../secrets/id-git.age;
        path = "${ssh}id_git";
        mode = "400";
      };

      id-github = {
        file = ../secrets/id-github.age;
        path = "${ssh}id_github";
        mode = "400";
      };
    };

    home.file.".ssh/id_github.pub".source = ../secrets/id-github.pub;

    programs.ssh.settings."github.com".identityFile = config.age.secrets.id-github.path;
  })
]
