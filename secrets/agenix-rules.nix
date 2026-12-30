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

  system_yzx9-mbp = recipient "system/yzx9-mbp";
  system_yzx9-r6s = recipient "system/yzx9-r6s";
  system_yzx9-rpi5 = recipient "system/yzx9-rpi5";
  system_yzx9-ws = recipient "system/yzx9-ws";
  # Dedicated recipient: do not include the shared router in all_keys.
  system_cvcd-router0 = recipient "system/cvcd-router0";
  systems_personal = [
    system_yzx9-mbp
    system_yzx9-ws
    system_yzx9-r6s
    system_yzx9-rpi5
  ];

  user_yzx9-mbp = recipient "user/yzx9-mbp";
  user_yzx9-r6s = recipient "user/yzx9-r6s";
  user_yzx9-rpi5 = recipient "user/yzx9-rpi5";
  user_yzx9-ws = recipient "user/yzx9-ws";
  users_personal = [
    user_yzx9-ws
    user_yzx9-mbp
    user_yzx9-r6s
    user_yzx9-rpi5
  ];

  rescue = recipient "rescue";

  personal = systems_personal ++ users_personal ++ [ rescue ];

  trusted = [
    user_yzx9-mbp
    user_yzx9-ws
    rescue
  ];
in
{
  "atuin-sync-address.age".publicKeys = personal;
  "atuin-session.age".publicKeys = personal;
  "atuin-key.age".publicKeys = personal;
  "dot-oauth.age".publicKeys = [
    system_yzx9-r6s
    rescue
  ];
  "llm-api-keys.age".publicKeys = personal;
  "ssh-config.age".publicKeys = personal;
  "xray.json.age".publicKeys = personal;
  "xray_darwin.json.age".publicKeys = personal;
  "xray_linux.json.age".publicKeys = personal;

  # mbp only
  "id-builder.age".publicKeys = trusted ++ [ system_yzx9-mbp ];

  # rpi5 only
  "backup-passphrase.age".publicKeys = trusted ++ [ system_yzx9-rpi5 ];
  "freshrss-pwd.age".publicKeys = trusted ++ [ system_yzx9-rpi5 ];
  "frpc.toml.age".publicKeys = trusted ++ [ system_yzx9-rpi5 ];
  "lab-account.age".publicKeys = trusted ++ [ system_yzx9-rpi5 ];
  "radicale-auth.age".publicKeys = trusted ++ [ system_yzx9-rpi5 ];
  "readeck-env.age".publicKeys = trusted ++ [ system_yzx9-rpi5 ];

  # cvcd-router0 only
  "pppoe-wan1.age".publicKeys = trusted ++ [ system_cvcd-router0 ];
  "pppoe-wan2.age".publicKeys = trusted ++ [ system_cvcd-router0 ];

  # trusted only
  "id-git.age".publicKeys = trusted;
  "id-github.age".publicKeys = trusted;
  "id-auth.age".publicKeys = trusted;
  "id-auth-legacy.age".publicKeys = trusted;
}
