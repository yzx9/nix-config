# Exercise the effective system and Home Manager policy on both R6S roles.
systems:
let
  matches =
    hostname: personal:
    let
      c = systems.${hostname}.config;
      hm = c.home-manager.users.${c.my.user.name};
    in
    assert c.my.host.personal == personal && hm.my.host.personal == personal;
    assert (c.nix.registry ? yzx9) == personal;
    assert (hm.programs.git.settings ? user.email) == personal;
    assert (hm.home.file ? ".ssh/id_auth.pub") == personal;
    assert (hm.home.file ? ".ssh/id_auth_legacy.pub") == personal;
    assert (hm.home.file ? ".ssh/id_git.pub") == personal;
    assert (hm.programs.ssh.settings ? yzx9-r6s) == personal;
    assert builtins.all (s: (hm.age.secrets.${s}.enable or false) == personal) [
      "ssh-config"
      "atuin-sync-address"
      "atuin-session"
      "atuin-key"
    ];
    assert hm.programs.git.enable && hm.programs.ssh.enable && hm.programs.zsh.enable;
    assert
      c.services.openssh.enable && c.users.users.${c.my.user.name}.openssh.authorizedKeys.keyFiles != [ ];
    true;
  # Non-personal hosts may use daily tools, but cannot be trusted.
  router = systems.cvcd-router0;
  user = router.config.my.user.name;
  routerHome =
    host:
    (router.extendModules {
      modules = [ { home-manager.users.${user}.my.host = host; } ];
    }).config.home-manager.users.${user};
  shared = routerHome {
    daily = true;
    dev.ai.enable = true;
  };
  invalid = routerHome { trusted = true; };
in
assert matches "cvcd-router0" false && matches "yzx9-r6s" true;
assert builtins.any (
  a: !a.assertion && a.message == "my.host.trusted requires my.host.personal to be true."
) invalid.assertions;
assert builtins.all (key: !(shared.age.secrets.${key}.enable or false)) [
  "id-auth"
  "id-auth-legacy"
  "id-github"
  "id-git"
  "llm-api-keys"
];
assert !shared.programs.atuin.enable;
assert
  shared.programs.codex.enable
  && shared.programs.claude-code.enable
  && shared.programs.claude-code-proxy.enable;
builtins.seq shared.home.activationPackage.drvPath true
