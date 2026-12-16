"""Reconcile our metric-100 IPv4 default and local WAN source rules."""

import json
import subprocess
import sys

WAN1, WAN2, CARRIER = "enP3p49s0", "ppp-wan2", "end0"
PROTO, METRIC = "196", 100  # private to this host
WAN1_TABLE, WAN2_TABLE = 10001, 10002


def read(*args, optional=False):
    cmd = ["ip", "-j", "-N", "-details", "-4", *args]
    p = subprocess.run(cmd, check=False, capture_output=True, text=True)
    # A PPP device or its routing table can vanish during redial.
    if optional and p.returncode:
        return []
    p.check_returncode()
    return json.loads(p.stdout)


def write(*args):
    subprocess.run(["ip", "-4", *map(str, args)], check=True)


def address(dev):
    links = read("addr", "show", "dev", dev, optional=True)
    if not links or "LOWER_UP" not in links[0]["flags"]:
        return None
    for addr in links[0]["addr_info"]:
        if str(addr["scope"]) == "0":
            return addr["local"]
    return None


def defaults(table="main"):
    return read(
        "route",
        "show",
        "table",
        str(table),
        "exact",
        "0.0.0.0/0",
        optional=table != "main",
    )


def modem_uplink():
    local = address(WAN1)
    if local:
        # Table 10001 contains only networkd's modem route, never our ECMP route.
        for r in defaults(WAN1_TABLE):
            if r.get("dev") == WAN1 and r.get("gateway") and r.get("prefsrc") == local:
                return r["gateway"], local
    return None


def ppp_address():
    carrier = read("link", "show", "dev", CARRIER, optional=True)
    if not carrier or "LOWER_UP" not in carrier[0]["flags"]:
        # Don't reuse an old session if carrier returns before LCP times out.
        if read("link", "show", "dev", WAN2, optional=True):
            subprocess.run(
                ["systemctl", "kill", "-s", "SIGHUP", "pppd-wan2.service"],
                check=False,  # pppd may already have exited
            )
        return None
    local = address(WAN2)
    if local and any(r.get("dev") == WAN2 for r in defaults(WAN2_TABLE)):
        return local
    return None


def own_route(hops):
    current = [r for r in defaults() if r.get("metric") == METRIC]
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
            args.append("nexthop")
        if gw:
            args += ["via", gw]
        args += ["dev", dev]
        if len(hops) > 1:
            args += ["weight", weight]
    write(*args)


def source_rule(priority, table, local):
    # Pin local sockets to the WAN whose source address they selected.
    existing = False
    for r in read("rule", "show"):
        if r.get("priority") != priority:
            continue
        if str(r.get("protocol")) != PROTO or str(r.get("table")) != str(table):
            raise RuntimeError(f"source-rule priority {priority} already in use")
        if r["src"].removesuffix("/32") == local:
            existing = True
        else:
            write(
                "rule",
                "del",
                "pref",
                priority,
                "iif",
                "lo",
                "from",
                r["src"],
                "table",
                table,
                "protocol",
                PROTO,
            )
    if local and not existing:
        write(
            "rule",
            "add",
            "pref",
            priority,
            "iif",
            "lo",
            "from",
            local,
            "table",
            table,
            "protocol",
            PROTO,
        )


def main():
    if sys.argv[1:] == ["reset"]:
        own_route([])
        source_rule(18102, WAN1_TABLE, None)
        source_rule(18103, WAN2_TABLE, None)
        return
    primary, secondary = modem_uplink(), ppp_address()
    source_rule(18102, WAN1_TABLE, primary[1] if primary else None)
    source_rule(18103, WAN2_TABLE, secondary)
    # WAN1 retains its independent static fallback. PPP has no Ethernet gateway.
    hops = []
    if secondary:
        if primary:
            hops.append((primary[0], WAN1, 1))
        hops.append((None, WAN2, 1))
    own_route(hops)


if __name__ == "__main__":
    main()
