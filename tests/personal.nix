# Exercise the effective system and Home Manager policy on both R6S roles.
systems:
let
  matches =
    hostname: personal:
    let
      c = systems.${hostname}.config;
      hm = c.home-manager.users.${c.my.user.name};
      has = builtins.hasAttr;
    in
    assert c.my.host.personal == personal && hm.my.host.personal == personal;
    assert (c.nix.registry ? yzx9) == personal;
    assert (hm.programs.git.settings ? user.email) == personal;
    assert (hm.home.file ? ".ssh/id_git.pub") == personal;
    assert (hm.programs.ssh.settings ? yzx9-r6s) == personal;
    assert builtins.all (s: has s hm.age.secrets == personal) [
      "ssh-config"
      "atuin-sync-address"
      "atuin-session"
      "atuin-key"
    ];
    assert hm.programs.git.enable && hm.programs.ssh.enable && hm.programs.zsh.enable;
    assert
      c.services.openssh.enable && c.users.users.${c.my.user.name}.openssh.authorizedKeys.keyFiles != [ ];
    true;
  # A non-personal host may still enable trusted/daily tools without our accounts.
  router = systems.cvcd-router0;
  user = router.config.my.user.name;
  shared =
    (router.extendModules {
      modules = [
        {
          home-manager.users.${user}.my.host = {
            trusted = true;
            daily = true;
            dev.ai.enable = true;
          };
        }
      ];
    }).config.home-manager.users.${user};
in
assert matches "cvcd-router0" false && matches "yzx9-r6s" true;
assert builtins.all (key: !(builtins.hasAttr key shared.age.secrets)) [
  "id-auth"
  "id-github"
  "id-git"
  "llm-api-keys"
];
assert shared.programs.atuin.enable && !shared.programs.atuin.settings.auto_sync;
assert
  shared.programs.codex.enable
  && shared.programs.claude-code.enable
  && shared.programs.claude-code-proxy.enable;
builtins.seq shared.home.activationPackage.drvPath true
