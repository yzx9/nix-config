{ config, pkgs, ... }:

{
  # The case's User button reports BTN_1, not KEY_POWER. Listen only to the
  # onboard GPIO input device; the event number can change between boots.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="input", KERNEL=="event[0-9]*", ATTRS{name}=="gpio-keys", ATTRS{id/bustype}=="0019", TAG+="systemd", ENV{SYSTEMD_WANTS}+="r6s-user-button@%k.service"
  '';

  systemd.services."r6s-user-button@" = {
    description = "Power off on NanoPi R6S User button press (%i)";
    bindsTo = [ "dev-input-%i.device" ];
    after = [ "dev-input-%i.device" ];
    serviceConfig = {
      ExecStart =
        let
          triggers = pkgs.writeText "r6s-user-button.conf" ''
            BTN_1 1 ${config.systemd.package}/bin/systemctl poweroff
          '';
        in
        "${pkgs.triggerhappy}/bin/thd --triggers ${triggers} /dev/input/%i";
      Restart = "on-failure";
    };
  };
}
