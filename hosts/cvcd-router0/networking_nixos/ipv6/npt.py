"""Keep a stable /64 per downstream while the two PPP delegations change."""

import json
import os
import secrets
import signal
import subprocess
import sys
import time
from ipaddress import IPv6Network
from itertools import product
from pathlib import Path
from threading import Event

config = json.loads(Path(sys.argv[1]).read_text())
subnets = config["subnets"]
table = str(config["table"])
runtime = Path(os.environ["RUNTIME_DIRECTORY"])
stopping = Event()


def run(*args, data=None, check=True):
    return subprocess.run(
        args,
        input=data,
        text=True,
        stdout=subprocess.PIPE,
        stderr=None if check else subprocess.DEVNULL,
        check=check,
        timeout=10,
    )


def local_prefix():
    path = Path(os.environ["STATE_DIRECTORY"]) / "prefix"
    if not path.exists():
        # RFC 4193: locally assigned, random 40-bit Global ID, subnet zero.
        network = IPv6Network((0xFD << 120 | secrets.randbits(40) << 80, 64))
        tmp = path.with_suffix(".new")
        tmp.write_text(f"{network}\n")
        tmp.replace(path)
    network = IPv6Network(path.read_text().strip())
    if network.prefixlen != 64 or not network.subnet_of(IPv6Network("fd00::/8")):
        raise ValueError(f"Invalid LAN prefix in {path}")
    return network


def subnet(base, dev):
    return IPv6Network((base.network_address + (subnets[dev] << 64), 64))


def downstreams(base):
    # Wait for link-local DAD on each port independently. Never gate APs on LAN1.
    result = run("ip", "-j", "-6", "addr", "show", "scope", "link", "-tentative")
    return {
        link["ifname"]: subnet(base, link["ifname"])
        for link in json.loads(result.stdout)
        if link["ifname"] in subnets and "LOWER_UP" in link["flags"] and link["addr_info"]
    }


def upstreams(dev, route_table):
    if not Path(f"/sys/class/net/{dev}").exists():
        return
    status = run("networkctl", "--json=short", "status", dev, check=False)
    routes = run(
        "ip",
        "-6",
        "-j",
        "route",
        "show",
        "table",
        str(route_table),
        "default",
        "proto",
        "ra",
        check=False,
    )
    if status.returncode or routes.returncode:
        return
    link = json.loads(status.stdout)
    gateway = next(
        (
            r.get("gateway")
            for r in json.loads(routes.stdout)
            if r.get("dev") == dev and "linkdown" not in r["flags"]
        ),
        None,
    )
    if not gateway or link.get("CarrierState") != "carrier":
        return
    now = time.clock_gettime_ns(time.CLOCK_BOOTTIME) // 1000
    for pd in link.get("DHCPv6Client", {}).get("Prefixes", []):
        try:
            # networkd omits infinite USEC timestamps. Zero still means expired.
            if any(
                pd[key] <= now
                for key in ("PreferredLifetimeUSec", "ValidLifetimeUSec")
                if key in pd
            ):
                continue
            prefix = IPv6Network((pd["PrefixString"], pd["PrefixLength"]))
        except (KeyError, TypeError, ValueError) as exc:
            print(f"{dev}: ignoring invalid delegation: {exc}", file=sys.stderr)
            continue
        if prefix.prefixlen <= 64 and prefix.subnet_of(IPv6Network("2000::/3")):
            yield prefix, gateway, link["Index"]


def forwarding_plan(base, previous):
    inside = downstreams(base)
    choices = {}
    for dev, route_table in config["upstreams"].items():
        try:
            # Sorting makes equal scores independent of networkd's lease order.
            choices[dev] = [*sorted(set(upstreams(dev, route_table))), None]
        except (KeyError, TypeError, ValueError, AttributeError, subprocess.TimeoutExpired) as exc:
            print(f"{dev}: cannot read uplink state: {exc}", file=sys.stderr)

    # A WAN may have multiple preferred leases while renumbering. Consider both
    # peers together: the first usable PD may also be the other peer's only PD.
    best = ({}, {})
    score = (0, 0, 0)
    for selected in product(*choices.values()):
        links = {dev: link for dev, link in zip(choices, selected) if link}
        if not links:
            continue
        prefixes = [link[0] for link in links.values()]
        if len(prefixes) == 2 and prefixes[0].overlaps(prefixes[1]):
            continue
        covered = {
            lan: local
            for lan, local in inside.items()
            if all(subnet(pd, lan).subnet_of(pd) for pd in prefixes)
        }
        retained = sum(
            dev in previous and previous[dev][0] == link[0] for dev, link in links.items()
        )
        rank = (len(covered), len(links), retained)
        if covered and rank > score:
            best, score = (covered, links), rank
    return best


def translations(inside, links):
    # ip6t_NPT is restricted to the mangle table. Replace only our chains;
    # do not flush other users' iptables-nft rules (notably Tailscale).
    lines = ["*mangle", ":CM_DNPT - [0:0]", ":CM_SNPT - [0:0]", "-F CM_DNPT", "-F CM_SNPT"]
    for dev, (pd, _, _) in links.items():
        for lan, local in inside.items():
            outside = subnet(pd, lan)
            lines.extend(
                [
                    f"-A CM_DNPT -i {dev} -d {outside} -j DNPT --src-pfx {outside} --dst-pfx {local}",
                    f"-A CM_SNPT -o {dev} -s {local} -j SNPT --src-pfx {local} --dst-pfx {outside}",
                ]
            )
    run("ip6tables-nft-restore", "--noflush", data="\n".join([*lines, "COMMIT", ""]))
    # Translate before conntrack on ingress and after forwarding on egress.
    # Both directions then have the same internal tuple for stateful filtering.
    run(
        "nft",
        "-f",
        "-",
        data="""
add chain ip6 mangle cm_in { type filter hook prerouting priority raw; policy accept; }
flush chain ip6 mangle cm_in
add rule ip6 mangle cm_in jump CM_DNPT
add chain ip6 mangle cm_out { type filter hook postrouting priority mangle; policy accept; }
flush chain ip6 mangle cm_out
add rule ip6 mangle cm_out jump CM_SNPT
""",
    )


def set_forwarding(inside, links):
    # One nft transaction: other LANs never observe an empty intermediate set.
    commands = ["flush set ip6 npt6 active", "flush set ip6 npt6 inside"]
    if inside and links:
        devices = ", ".join(f'"{dev}"' for dev in links)
        clients = ", ".join(f'"{dev}" . {prefix}' for dev, prefix in inside.items())
        commands += [
            f"add element ip6 npt6 inside {{ {clients} }}",
            f"add element ip6 npt6 active {{ {devices} }}",
        ]
    run("nft", "-f", "-", data="\n".join(commands) + "\n")


def apply(inside, links, previous):
    print(f"{inside} via {links}", flush=True)
    # Deny departed paths before replacing translations. Admit new paths only
    # after routes and translations are installed. Unchanged paths stay live.
    old_inside, old_links = previous
    kept = {lan: p for lan, p in inside.items() if old_inside.get(lan) == p}
    stable = {dev: link for dev, link in links.items() if old_links.get(dev) == link}
    if kept != old_inside or stable != old_links or not links:
        set_forwarding(kept, stable)
    translations(inside, links)
    if not links:
        run("ip", "-6", "route", "flush", "table", table, "proto", "196", check=False)
        return
    if not default_ready(links):
        hops = []
        for dev, (_, gateway, _) in links.items():
            hops.extend(["nexthop", "via", gateway, "dev", dev, "weight", "1"])
        run("ip", "-6", "route", "replace", "table", table, "default", "proto", "196", *hops)
    set_forwarding(inside, links)


def advertise(lan, inside):
    # Separate lifetimes: unplugging one AP must not withdraw the other defaults.
    conf = runtime / f"radvd-{lan}.conf"
    pid = runtime / f"radvd-{lan}.pid"
    conf.write_text(f"""interface {lan} {{
    AdvSendAdvert on;
    AdvDefaultPreference low;
    MinRtrAdvInterval 10;
    MaxRtrAdvInterval 30;
    AdvDefaultLifetime 90;
    RemoveAdvOnExit on;
    prefix {inside} {{ AdvOnLink on; AdvAutonomous on; }};
}};
""")
    return subprocess.Popen(["radvd", "-n", "-m", "stderr", "-C", conf, "-p", pid])


def withdraw(ra):
    if ra is not None and ra.poll() is None:
        ra.terminate()  # radvd sends a final zero-router-lifetime RA on SIGTERM.
        try:
            ra.wait(timeout=10)
        except subprocess.TimeoutExpired:
            print("radvd did not stop; killing it", file=sys.stderr)
            ra.kill()
            ra.wait(timeout=5)


def default_ready(links):
    result = run(
        "ip", "-j", "-6", "route", "show", "table", table, "default", "proto", "196", check=False
    )
    routes = [] if result.returncode else json.loads(result.stdout)
    if len(routes) != 1:
        return False
    # iproute2 reports a single remaining hop directly on the route.
    hops = routes[0].get("nexthops", routes)
    return len(hops) == len(links) and {
        (hop.get("dev"), hop.get("gateway"), hop.get("weight", 1)) for hop in hops
    } == {(dev, gateway, 1) for dev, (_, gateway, _) in links.items()}


def translation_state():
    # Compare only the four chains we own. Include handles to detect replacement
    # of opaque xt targets, but omit packet counters that change on every flow.
    result = run("nft", "-j", "-s", "list", "table", "ip6", "mangle", check=False)
    if result.returncode:
        return
    owned = {"cm_in", "cm_out", "CM_DNPT", "CM_SNPT"}
    return [
        item
        for item in json.loads(result.stdout)["nftables"]
        if item.get("chain", {}).get("name") in owned or item.get("rule", {}).get("chain") in owned
    ]


def lan_routes(base, inside):
    # Recheck after short carrier flaps even if the advertised set did not change.
    routes = run("ip", "-j", "-6", "route", "show", "table", "main", "proto", "196")
    current = {(r.get("dev"), r["dst"]) for r in json.loads(routes.stdout)}
    for lan in subnets:
        prefix = str(subnet(base, lan))
        if (lan, prefix) in current:
            if lan not in inside:
                run("ip", "-6", "route", "del", prefix, "dev", lan, "proto", "196", check=False)
        elif lan in inside:
            run("ip", "-6", "route", "replace", prefix, "dev", lan, "proto", "196")


def sets_ready(inside, links):
    result = run("nft", "-j", "-s", "list", "table", "ip6", "npt6", check=False)
    if result.returncode:
        return False
    sets = {
        entry["set"]["name"]: entry["set"].get("elem", [])
        for entry in json.loads(result.stdout)["nftables"]
        if "set" in entry
    }
    # Compare both membership and cardinality: extra pairs would also grant access.
    expected = [
        {"concat": [lan, {"prefix": {"addr": str(p.network_address), "len": 64}}]}
        for lan, p in inside.items()
    ]
    return (
        len(sets.get("active", [])) == len(links)
        and all(dev in sets["active"] for dev in links)
        and len(sets.get("inside", [])) == len(expected)
        and all(pair in sets["inside"] for pair in expected)
    )


def reconcile(base, previous, installed):
    # A link can disappear between networkctl and route replacement. Resample
    # immediately, without withdrawing healthy advertisements on the first miss.
    old = previous or ({}, {})
    for attempt in range(3):
        inside, links = forwarding_plan(base, old[1])
        try:
            lan_routes(base, inside)
            if (
                attempt
                or previous != (inside, links)
                or (links and (not default_ready(links) or installed != translation_state()))
            ):
                apply(inside, links, old)
                installed = translation_state() if links else None
                if links and not installed:
                    raise RuntimeError("NPT chains missing after installation")
            elif not sets_ready(inside, links):
                set_forwarding(inside, links)
            return (inside, links), installed
        except subprocess.CalledProcessError as exc:
            if exc.cmd[0] != "ip" or attempt == 2:
                raise
            print(f"route changed during reconciliation: {exc}; resampling", file=sys.stderr)
            stopping.wait(0.2)


def main():
    signal.signal(signal.SIGTERM, lambda *_: stopping.set())
    base = local_prefix()
    previous = installed = None
    advertisers = {}
    try:
        while not stopping.is_set():
            previous, installed = reconcile(base, previous, installed)
            inside, _ = previous
            for lan in advertisers.keys() - inside.keys():
                withdraw(advertisers.pop(lan))
            for lan, prefix in inside.items():
                if lan not in advertisers or advertisers[lan].poll() is not None:
                    advertisers[lan] = advertise(lan, prefix)
            stopping.wait(5)
    finally:
        # Close forwarding before waiting on radvd. A stalled child must not
        # prevent routing or translation cleanup, even after a partial reload.
        try:
            run("nft", "flush", "set", "ip6", "npt6", "active", check=False)
            for ra in advertisers.values():
                withdraw(ra)
        finally:
            run("ip", "-6", "route", "flush", "table", table, "proto", "196", check=False)
            for lan in subnets:
                run(
                    "ip",
                    "-6",
                    "route",
                    "del",
                    str(subnet(base, lan)),
                    "dev",
                    lan,
                    "proto",
                    "196",
                    check=False,
                )
            run(
                "nft",
                "-f",
                "-",
                data="""
destroy chain ip6 mangle cm_in
destroy chain ip6 mangle cm_out
destroy chain ip6 mangle CM_DNPT
destroy chain ip6 mangle CM_SNPT
""",
                check=False,
            )


if __name__ == "__main__":
    main()
