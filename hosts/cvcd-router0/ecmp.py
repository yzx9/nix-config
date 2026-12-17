"""Overlay a two-way default on the PPP peers' independent fallback routes."""

import json
import subprocess
import sys

# PPP device, Ethernet carrier, source table, rule priority
LINKS = (
    ("ppp-wan1", "enP3p49s0", 10001, 18102),
    ("ppp-wan2", "end0", 10002, 18103),
)
PROTO, METRIC = "196", 100  # private to this host


def read(*args, optional=False):
    cmd = ["ip", "-j", "-N", "-details", "-4", *map(str, args)]
    p = subprocess.run(cmd, check=False, capture_output=True, text=True)
    # A PPP device or its routing table can vanish during redial.
    if optional and p.returncode:
        return []
    p.check_returncode()
    return json.loads(p.stdout)


def write(*args):
    subprocess.run(["ip", "-4", *map(str, args)], check=True)


def defaults(table="main"):
    return read(
        "route", "show", "table", table, "exact", "0.0.0.0/0", optional=table != "main"
    )


def ppp_address(dev, carrier, table):
    links = read("addr", "show", "dev", dev, optional=True)
    if not links:
        return None
    physical = read("link", "show", "dev", carrier, optional=True)
    if not physical or "LOWER_UP" not in physical[0]["flags"]:
        # Don't reuse a stale session if carrier returns before LCP times out.
        subprocess.run(
            [
                "systemctl",
                "kill",
                "-s",
                "SIGHUP",
                f"pppd-{dev.removeprefix('ppp-')}.service",
            ],
            check=False,  # pppd may already have exited
        )
        return None
    if "LOWER_UP" in links[0]["flags"] and any(
        r.get("dev") == dev for r in defaults(table)
    ):
        for addr in links[0]["addr_info"]:
            if str(addr["scope"]) == "0":
                return addr["local"]
    return None


def own_route(both_up):
    current = [r for r in defaults() if r.get("metric") == METRIC]
    if any(str(r.get("protocol")) != PROTO for r in current):
        raise RuntimeError("metric 100 already belongs to another default route")
    route = ["default", "metric", METRIC, "proto", PROTO]
    if not both_up:
        if current:
            write("route", "del", *route)
        return
    devices = [link[0] for link in LINKS]
    if current:
        hops = current[0].get("nexthops", [])
        if [n["dev"] for n in hops] == devices and all(
            not n.get("gateway") and n.get("weight", 1) == 1 for n in hops
        ):
            return
    for dev in devices:
        route += ["nexthop", "dev", dev, "weight", 1]
    write("route", "replace", *route)


def source_rule(priority, table, local):
    # Pin local sockets to the WAN whose source address they selected.
    def change(action, src):
        write(
            "rule",
            action,
            "pref",
            priority,
            "iif",
            "lo",
            "from",
            src,
            "table",
            table,
            "protocol",
            PROTO,
        )

    existing = False
    for r in read("rule", "show"):
        if r.get("priority") != priority:
            continue
        if str(r.get("protocol")) != PROTO or str(r.get("table")) != str(table):
            raise RuntimeError(f"source-rule priority {priority} already in use")
        if r["src"].removesuffix("/32") == local:
            existing = True
        else:
            change("del", r["src"])
    if local and not existing:
        change("add", local)


def main():
    reset = sys.argv[1:] == ["reset"]
    active = []
    for dev, carrier, table, priority in LINKS:
        local = None if reset else ppp_address(dev, carrier, table)
        source_rule(priority, table, local)
        active.append(local)
    own_route(all(active))


if __name__ == "__main__":
    main()
