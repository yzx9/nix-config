def unique_value:
  if length == 1 then .[0] else error("Missing or ambiguous Tailscale identity/address") end;
def ipv4:
  [.TailscaleIPs[] | select(contains(":") | not)] | unique_value;

select(.BackendState == "Running") |
[ (.Self | ipv4), ([.Peer[] | select(.ID == $peer)] | unique_value | ipv4) ] |
@tsv
