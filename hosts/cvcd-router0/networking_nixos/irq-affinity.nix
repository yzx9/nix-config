{ pkgs, ... }:

let
  inherit (import ./_topology.nix) lan1 lan2 uplinks;
  # One Cortex-A76 per port. The USB NIC shares its host controller's IRQ.
  policy = pkgs.writeText "router-irq-affinity.json" (
    builtins.toJSON {
      ethernet = {
        ${uplinks.wan1.device} = 4;
        ${lan1} = 5;
        ${uplinks.wan2.device} = 6;
      };
      usb = {
        device = lan2;
        cpu = 7;
      };
    }
  );
  reconcile = "${pkgs.python3}/bin/python3 -I ${./irq-affinity.py} ${policy}";
in
{
  # Drivers can allocate new IRQs when a link is reopened. Keep this independent
  # of PPP and routing: a missing adapter must not hold up network startup.
  systemd.timers.router-irq-affinity = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnActiveSec = "2s";
      OnUnitInactiveSec = "30s";
      AccuracySec = "1s";
    };
  };

  systemd.services.router-irq-affinity = {
    description = "Pin R6S network interrupts to the performance cores";
    partOf = [ "router-irq-affinity.timer" ];
    requires = [ "router-irq-lifetime.service" ];
    after = [
      "router-irq-lifetime.service"
      "systemd-networkd.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = reconcile;
    };
  };

  # Restore the previous masks on stop or rollback, including the shared xHCI IRQ.
  systemd.services.router-irq-lifetime = {
    description = "Track original R6S network IRQ affinities";
    partOf = [ "router-irq-affinity.timer" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "router-irq-affinity";
      ExecStart = "${pkgs.coreutils}/bin/true";
      ExecStop = "${reconcile} reset";
    };
  };
}
