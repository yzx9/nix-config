{ pkgs, ... }:

let
  reconcile = "${pkgs.python3}/bin/python3 -I ${./ecmp.py}";
in
{
  # The oneshot owns only its tagged route/rule, not networkd's DHCP default.
  systemd.network.config.networkConfig = {
    ManageForeignRoutes = false;
    ManageForeignRoutingPolicyRules = false;
  };
  systemd.network.networks."10-cm-guard".routingPolicyRules = [
    # For local sockets, prefer specific routes including campus before using
    # the selected source's WAN table. Tailscale's rules retain precedence.
    {
      Family = "ipv4";
      IncomingInterface = "lo";
      Table = 254;
      SuppressPrefixLength = 0;
      Priority = 18100;
    }
    {
      From = "172.31.255.253/32";
      IncomingInterface = "lo";
      Table = 10002;
      Priority = 18101;
    }
  ];

  # Stopping the timer also undoes its routing changes, including on rollback.
  systemd.services.cm-ecmp-lifetime = {
    description = "Own the lifetime of the managed mobile default route";
    partOf = [ "cm-ecmp.timer" ];
    path = [ pkgs.iproute2 ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.coreutils}/bin/true";
      ExecStop = "${reconcile} reset";
    };
  };

  systemd.services.cm-ecmp = {
    description = "Reconcile the equal-weight mobile IPv4 default route";
    partOf = [ "cm-ecmp.timer" ];
    after = [
      "cm-ecmp-lifetime.service"
      "systemd-networkd.service"
    ];
    path = [ pkgs.iproute2 ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = reconcile;
    };
  };

  systemd.timers.cm-ecmp = {
    description = "Track DHCP/carrier changes on both mobile uplinks";
    wantedBy = [ "timers.target" ];
    # Do not order the timer after a normal service: timers.target precedes
    # basic.target. The triggered service itself waits for the lifetime unit.
    requires = [ "cm-ecmp-lifetime.service" ];
    timerConfig = {
      OnActiveSec = "1s";
      OnUnitInactiveSec = "5s";
      AccuracySec = "1s";
    };
  };
}
