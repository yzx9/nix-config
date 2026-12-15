# WAN2 PPPoE rollout

Leave WAN1 on DHCP. Both uplinks run directly on the router. WAN2 uses PPPoE
on `end0`, with `192.168.2.2/24` for managing the bridged modem at `192.168.2.1`
(LAN DHCP and RA off). Management works without a PPP session. LAN forwarding
to the modem is blocked; access its web interface through an SSH tunnel:

```sh
ssh -N -L 127.0.0.1:8080:192.168.2.1:80 cvcd-router0
```

## Provisioning

1. On the router, check `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`
   against `system_cvcd-router0` in `secrets/agenix-rules.nix`. The matching
   private host key must be present on the board, including after a reflash.
2. In the repository root on a trusted workstation, run
   `just edit-secret secrets/pppoe-wan2.age`. Enter only these two pppd options
   in the editor, replacing the placeholders (escape `"` and `\` as needed):

   ```text
   user "ISP account"
   password "ISP password"
   ```

3. `git add secrets/pppoe-wan2.age` so the flake includes the ciphertext.
   Without it, the management link starts but dialing is skipped. Never put
   plaintext credentials in Nix or on the command line.
4. End any manual PPP session before deploying. Keep a LAN management session
   open and confirm WAN1's independent DHCP default is present first.

## Verify on the router

```sh
sudo journalctl -b -u pppd-wan2 --no-pager -n 30
ip -4 addr show dev end0
ip -4 addr show dev ppp-wan2
ip -4 route show table 10002
ip -4 route show default
ping -I ppp-wan2 -c 3 223.5.5.5
```

Expect `default dev ppp-wan2` in table 10002. In the main table, expect two
next hops of equal weight on metric 100, plus the independent WAN1 DHCP default.
Test a LAN client too. To revert to WAN1 only, stop `cm-ecmp.timer` first,
then `pppd-wan2.service`. This leaves the modem management link up. Start the
dialer and then the timer to resume. These stops are temporary.
