"""Reconcile only our metric-100 IPv4 default and WAN1 source rule."""

import json
import subprocess
import sys

WAN1, VETH, PEER = "enP3p49s0", "to-wan2", "172.31.255.254"
NS, WAN2 = "cm-wan2", "end0"
PROTO, METRIC = "196", 100  # private to this host
RULE, WAN1_TABLE = 18102, 10001


def read(*args, ns=None, optional=False):
    cmd = ["ip", "-j", "-N", "-details", "-4"] + (["-n", ns] if ns else []) + list(args)
    p = subprocess.run(cmd, capture_output=True, text=True)
    # A device/namespace can disappear during reconfiguration.
    if optional and p.returncode:
        return []
    p.check_returncode()
    return json.loads(p.stdout)


def write(*args):
    subprocess.run(["ip", "-4", *map(str, args)], check=True)


def uplink(dev, ns=None):
    # Check the physical device, not the veth, and require a current lease route.
    links = read("addr", "show", "dev", dev, ns=ns, optional=True)
    if not links or "LOWER_UP" not in links[0]["flags"]:
        return None
    addresses = [a["local"] for a in links[0]["addr_info"] if str(a["scope"]) == "0"]
    for r in read(
        "route", "show", "table", "main", "exact", "0.0.0.0/0", ns=ns, optional=True
    ):
        if r.get("dev") != dev or not addresses or not r.get("gateway"):
            continue
        if ns is None and str(r.get("protocol")) != "16":  # RTPROT_DHCP
            continue
        return (r["gateway"], r.get("prefsrc") or addresses[0])
    return None


def own_route(hops):
    defaults = read("route", "show", "table", "main", "exact", "0.0.0.0/0")
    current = [r for r in defaults if r.get("metric") == METRIC]
    if any(str(r.get("protocol")) != PROTO for r in current):
        raise RuntimeError("metric 100 already belongs to another default route")
    if not hops:
        if current:
            write("route", "del", "default", "metric", METRIC, "proto", PROTO)
        return
    if current:
        entries = current[0].get("nexthops", current)
        if [
            (n.get("gateway"), n.get("dev"), n.get("weight", 1)) for n in entries
        ] == hops:
            return
    args = ["route", "replace", "default", "metric", METRIC, "proto", PROTO]
    for gw, dev, weight in hops:
        if len(hops) > 1:
            args += ["nexthop", "via", gw, "dev", dev, "weight", weight]
        else:
            args += ["via", gw, "dev", dev]
    write(*args)


def source_rule(address):
    # Local sockets that already selected WAN1's lease address must not send
    # it over the veth: that same address belongs to end0 inside the namespace.
    existing = False
    for r in read("rule", "show"):
        if r.get("priority") != RULE:
            continue
        if str(r.get("protocol")) != PROTO or str(r.get("table")) != str(WAN1_TABLE):
            raise RuntimeError("WAN1 source-rule priority already in use")
        if r["src"].removesuffix("/32") == address:
            existing = True
        else:
            write(
                "rule",
                "del",
                "pref",
                RULE,
                "iif",
                "lo",
                "from",
                r["src"],
                "table",
                WAN1_TABLE,
                "protocol",
                PROTO,
            )
    if address and not existing:
        write(
            "rule",
            "add",
            "pref",
            RULE,
            "iif",
            "lo",
            "from",
            address,
            "table",
            WAN1_TABLE,
            "protocol",
            PROTO,
        )


def main():
    if sys.argv[1:] == ["reset"]:
        own_route([])
        source_rule(None)
        return
    primary, secondary = uplink(WAN1), uplink(WAN2, NS)
    source_rule(primary[1] if primary else None)
    # WAN1's independent DHCP default remains intact in every state. Install
    # a preferred default only if WAN2 can actually be used.
    hops = []
    if secondary:
        if primary:
            hops.append((primary[0], WAN1, 1))
        hops.append((PEER, VETH, 1))
    own_route(hops)


if __name__ == "__main__":
    main()
