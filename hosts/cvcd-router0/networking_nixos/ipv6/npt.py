"""Keep a stable /64 per downstream while the two PPP delegations change."""

import json
import os
import secrets
import signal
import subprocess
import sys
import time
from ipaddress import IPv6Network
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


def upstream(dev, route_table):
    if not Path(f"/sys/class/net/{dev}").exists():
        return None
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
        return None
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
        return None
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
            return prefix, gateway, link["Index"]
    return None


def forwarding_plan(base):
    inside = downstreams(base)
    links = {}
    covered = set()
    for dev, route_table in config["upstreams"].items():
        try:
            link = upstream(dev, route_table)
        except (KeyError, TypeError, ValueError, AttributeError, subprocess.TimeoutExpired) as exc:
            print(f"{dev}: cannot read uplink state: {exc}", file=sys.stderr)
            continue
        if not link:
            continue
        # All ECMP paths must cover every advertised subnet. If a lease shrinks,
        # prefer the wider coverage, retaining subnet zero even with only a /64.
        eligible = {lan for lan in inside if subnet(link[0], lan).subnet_of(link[0])}
        if eligible > covered:
            covered = eligible
            links.clear()
        if not eligible or eligible != covered:
            continue
        # The ISP has previously returned the same prefix on both sessions.
        if not any(link[0].overlaps(other[0]) for other in links.values()):
            links[dev] = link
    return {lan: prefix for lan, prefix in inside.items() if lan in covered}, links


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


def apply(inside, links):
    print(f"{inside} via {links}", flush=True)
    run("nft", "-f", "-", data="flush set ip6 npt6 active\nflush set ip6 npt6 inside\n")
    translations(inside, links)
    if not links:
        run("ip", "-6", "route", "flush", "table", table, "proto", "196", check=False)
        return
    hops = []
    for dev, (_, gateway, _) in links.items():
        hops.extend(["nexthop", "via", gateway, "dev", dev, "weight", "1"])
    run("ip", "-6", "route", "replace", "table", table, "default", "proto", "196", *hops)
    devices = ", ".join(f'"{dev}"' for dev in links)
    clients = ", ".join(f'"{dev}" . {prefix}' for dev, prefix in inside.items())
    run(
        "nft",
        "-f",
        "-",
        data=f"""
add element ip6 npt6 inside {{ {clients} }}
add element ip6 npt6 active {{ {devices} }}
""",
    )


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
        return None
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


def ready(links, installed):
    # A live nftables reload recreates the empty forwarding sets.
    devices = ", ".join(f'"{dev}"' for dev in links)
    query = f"get element ip6 npt6 active {{ {devices} }}"
    return (
        run("nft", query, check=False).returncode == 0
        and default_ready(links)
        and installed == translation_state()
    )


def main():
    signal.signal(signal.SIGTERM, lambda *_: stopping.set())
    base = local_prefix()
    previous = installed = None
    advertisers = {}
    try:
        while not stopping.is_set():
            inside, links = forwarding_plan(base)
            lan_routes(base, inside)
            if previous != (inside, links) or (links and not ready(links, installed)):
                apply(inside, links)
                installed = translation_state() if links else None
                if links and not installed:
                    raise RuntimeError("NPT chains missing after installation")
                previous = inside, links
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
