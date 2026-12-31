let
  # agenix imports this file directly, outside the flake. Never skip a missing
  # recipient or fall back to SSH when encrypting a new ciphertext.
  recipient =
    name:
    let
      path = ./keys + "/${name}.pub";
      match = builtins.match "(age1pq1[0-9a-z]+)\n?" (builtins.readFile path);
    in
    if match == null then
      throw "Expected one native age PQ public key in secrets/keys/${name}.pub"
    else
      builtins.head match;

  unique = xs: builtins.attrNames (builtins.groupBy (x: x) xs);

  genPublicKeysWithTrusted =
    names: consumers:
    let
      value.publicKeys = unique (trusted ++ consumers);
    in
    builtins.listToAttrs (map (name: { inherit name value; }) names);

  system_celeste = recipient "celeste_system";
  user_celeste = recipient "celeste_user";

  system_yzx9-ws = recipient "yzx9-ws_system";
  user_yzx9-ws = recipient "yzx9-ws_user";
  system_sirocco = recipient "sirocco_system";
  user_sirocco = recipient "sirocco_user";

  system_yzx9-rpi5 = recipient "yzx9-rpi5_system";
  user_yzx9-rpi5 = recipient "yzx9-rpi5_user";
  system_stratus = recipient "stratus_system";
  user_stratus = recipient "stratus_user";

  rescue = recipient "rescue";

  trusted = [
    user_celeste
    user_yzx9-ws
    rescue
  ];
in
genPublicKeysWithTrusted
  [
    "atuin-sync-address.age"
    "atuin-session.age"
    "atuin-key.age"
    "ssh-config.age"
    "xray.json.age"
    "xray_darwin.json.age"
    "xray_linux.json.age"
  ]
  [
    system_celeste
    user_celeste

    system_yzx9-ws
    user_yzx9-ws
    system_sirocco
    user_sirocco

    system_yzx9-rpi5
    user_yzx9-rpi5
    system_stratus
    user_stratus
  ]
//
  genPublicKeysWithTrusted
    [
      "atuin-sync-address.age"
      "atuin-session.age"
      "atuin-key.age"
      "ssh-config.age"
      "xray.json.age"
      "xray_darwin.json.age"
      "xray_linux.json.age"
    ]
    [
      system_celeste
      user_celeste

      system_yzx9-ws
      user_yzx9-ws
      system_sirocco
      user_sirocco

      system_yzx9-rpi5
      user_yzx9-rpi5
      system_stratus
      user_stratus
    ]
//
  genPublicKeysWithTrusted
    [ "llm-api-keys.age" ]
    [
      user_celeste
      user_yzx9-ws
      system_yzx9-rpi5
    ]
# celeste only
// genPublicKeysWithTrusted [ "id-builder.age" ] [ system_celeste ]
# rpi5 only
//
  genPublicKeysWithTrusted
    [
      "backup-passphrase.age"
      "freshrss-pwd.age"
      "frpc.toml.age"
      "lab-account.age"
      "radicale-auth.age"
      "readeck-env.age"
    ]
    [ system_yzx9-rpi5 ]
# r6s only
// genPublicKeysWithTrusted [ "dot-oauth.age" ] [ system_stratus ]
# cvcd-router0 only
//
  genPublicKeysWithTrusted
    [
      "pppoe-wan1.age"
      "pppoe-wan2.age"
    ]
    [ (recipient "system/cvcd-router0") ]
# trusted only
//
  genPublicKeysWithTrusted
    [
      "id-git.age"
      "id-github.age"
      "id-auth.age"
      "id-auth-legacy.age"
    ]
    [ ]
