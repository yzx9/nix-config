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

  system_sirocco = recipient "system/sirocco";
  system_yzx9-mbp = recipient "system/yzx9-mbp";
  system_yzx9-r6s = recipient "system/yzx9-r6s";
  system_yzx9-rpi5 = recipient "system/yzx9-rpi5";
  system_yzx9-ws = recipient "system/yzx9-ws";
  systems = [
    system_sirocco
    system_yzx9-mbp
    system_yzx9-ws
    system_yzx9-r6s
    system_yzx9-rpi5
  ];

  user_sirocco = recipient "user/sirocco";
  user_yzx9-mbp = recipient "user/yzx9-mbp";
  user_yzx9-r6s = recipient "user/yzx9-r6s";
  user_yzx9-rpi5 = recipient "user/yzx9-rpi5";
  user_yzx9-ws = recipient "user/yzx9-ws";
  users = [
    user_sirocco
    user_yzx9-ws
    user_yzx9-mbp
    user_yzx9-r6s
    user_yzx9-rpi5
  ];

  rescue = recipient "rescue";

  trusted = [
    user_yzx9-mbp
    user_yzx9-ws
    rescue
  ];
in
genPublicKeysWithTrusted [
  "atuin-sync-address.age"
  "atuin-session.age"
  "atuin-key.age"
  "ssh-config.age"
  "xray.json.age"
  "xray_darwin.json.age"
  "xray_linux.json.age"
] (systems ++ users)
//
  genPublicKeysWithTrusted
    [ "llm-api-keys.age" ]
    [
      user_yzx9-mbp
      user_yzx9-ws
      system_yzx9-rpi5
    ]
# mbp only
// genPublicKeysWithTrusted [ "id-builder.age" ] [ system_yzx9-mbp ]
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
// genPublicKeysWithTrusted [ "dot-oauth.age" ] [ system_yzx9-r6s ]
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
