"""Overlay a two-way default on the PPP peers' independent fallback routes."""

import json
import subprocess
import sys
import time
from pathlib import Path

# PPP device, Ethernet carrier, source table, rule priority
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
    return read("route", "show", "table", table, "exact", "0.0.0.0/0", optional=table != "main")


def redial(name):
    subprocess.run(["systemctl", "kill", "-s", "SIGHUP", f"pppd-{name}.service"], check=False)


def restore_defaults(link):
    # The ip-up hook is asynchronous. Repair either missing route on the next
    # poll, without overwriting a different route that owns the same metric.
    dev = link["interface"]
    for table, metric in ((link["table"], 0), ("main", link["metric"])):
        if any(r.get("dev") == dev and r.get("metric", 0) == metric for r in defaults(table)):
            continue
        try:
            write("route", "add", "table", table, "default", "dev", dev, "metric", metric)
        except subprocess.CalledProcessError:
            return False  # Concurrent ip-up or redial; recheck on the next tick.
    return True


def ppp_address(name, link):
    dev = link["interface"]
    pending = Path("/run/cm-ecmp") / name
    # `ip -4 addr` can omit an interface entirely before IPCP succeeds.
    session = read("link", "show", "dev", dev, optional=True)
    if not session:
        pending.unlink(missing_ok=True)
        return None
    physical = read("link", "show", "dev", link["device"], optional=True)
    if not physical or "LOWER_UP" not in physical[0]["flags"]:
        # Don't reuse a stale session if carrier returns before LCP times out.
        redial(name)
        return None
    for current in read("addr", "show", "dev", dev, optional=True):
        for addr in current["addr_info"]:
            if str(addr["scope"]) == "0" and "LOWER_UP" in current["flags"]:
                pending.unlink(missing_ok=True)
                return addr["local"] if restore_defaults(link) else None

    # IPv6CP can keep pppd alive indefinitely after IPCP's 10 x 3s retries.
    # Count only consecutive missing-address polls on this PPP instance.
    index = session[0]["ifindex"]
    now = time.monotonic()
    if pending.exists():
        previous, start = json.loads(pending.read_text())
        if previous == index:
            if now - start < 45:
                return None
            print(f"{dev}: no IPv4 after IPCP retry window, redialing", file=sys.stderr)
            redial(name)
    pending.write_text(json.dumps([index, now]))
    return None


def own_route(devices):
    current = [r for r in defaults() if r.get("metric") == METRIC]
    if any(str(r.get("protocol")) != PROTO for r in current):
        raise RuntimeError("metric 100 already belongs to another default route")
    route = ["default", "metric", METRIC, "proto", PROTO]
    if len(devices) < 2:
        if current:
            write("route", "del", *route)
        return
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
    with open(sys.argv[1], encoding="utf-8") as f:
        links = json.load(f)
    reset = sys.argv[2:] == ["reset"]
    active = []
    for name, link in links.items():
        local = None if reset else ppp_address(name, link)
        source_rule(link["priority"], link["table"], local)
        if local:
            active.append(link["interface"])
    own_route(active)


if __name__ == "__main__":
    main()
