"""Keep a stable LAN /64 while the two PPP delegations change independently."""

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
lan = config["lan1"]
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
    return str(network)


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
        if min(pd["PreferredLifetimeUSec"], pd["ValidLifetimeUSec"]) <= now:
            continue
        prefix = IPv6Network((pd["PrefixString"], pd["PrefixLength"]))
        if prefix.prefixlen <= 64 and prefix.subnet_of(IPv6Network("2000::/3")):
            # Map just subnet zero; never claim the rest of a delegated /60.
            return str(IPv6Network((prefix.network_address, 64))), gateway, link["Index"]
    return None


def usable_links():
    links = {}
    for dev, route_table in config["upstreams"].items():
        link = upstream(dev, route_table)
        # The ISP has previously returned the same prefix on both sessions.
        if link and all(link[0] != other[0] for other in links.values()):
            links[dev] = link
    return links


def translations(inside, links):
    # ip6t_NPT is restricted to the mangle table. Replace only our chains;
    # do not flush other users' iptables-nft rules (notably Tailscale).
    lines = ["*mangle", ":CM_DNPT - [0:0]", ":CM_SNPT - [0:0]", "-F CM_DNPT", "-F CM_SNPT"]
    for dev, (outside, _, _) in links.items():
        lines.extend(
            [
                f"-A CM_DNPT -i {dev} -d {outside} -j DNPT --src-pfx {outside} --dst-pfx {inside}",
                f"-A CM_SNPT -o {dev} -s {inside} -j SNPT --src-pfx {inside} --dst-pfx {outside}",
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
    run("nft", "flush", "set", "ip6", "npt6", "active")
    translations(inside, links)
    if not links:
        run("ip", "-6", "route", "flush", "table", table, "proto", "196", check=False)
        return
    hops = []
    for dev, (_, gateway, _) in links.items():
        hops.extend(["nexthop", "via", gateway, "dev", dev, "weight", "1"])
    run("ip", "-6", "route", "replace", "table", table, "default", "proto", "196", *hops)
    devices = ", ".join(f'"{dev}"' for dev in links)
    run(
        "nft",
        "-f",
        "-",
        data=f"""
flush set ip6 npt6 inside
add element ip6 npt6 inside {{ {inside} }}
add element ip6 npt6 active {{ {devices} }}
""",
    )


def advertise(inside):
    conf = runtime / "radvd.conf"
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
    return subprocess.Popen(
        ["radvd", "-n", "-m", "stderr", "-C", conf, "-p", runtime / "radvd.pid"]
    )


def withdraw(ra):
    if ra is not None and ra.poll() is None:
        ra.terminate()  # radvd sends a final zero-router-lifetime RA on SIGTERM.
        ra.wait(timeout=10)


def ready(inside, links):
    # A short LAN carrier flap can drop its route between polls. A live
    # nftables reload also recreates the empty forwarding sets.
    routes = run("ip", "-6", "route", "show", "exact", inside, "dev", lan, "proto", "196")
    if not routes.stdout.strip():
        return False
    devices = ", ".join(f'"{dev}"' for dev in links)
    query = f"get element ip6 npt6 active {{ {devices} }}"
    return run("nft", query, check=False).returncode == 0


def main():
    signal.signal(signal.SIGTERM, lambda *_: stopping.set())
    inside = local_prefix()
    previous = ra = None
    try:
        while not stopping.is_set():
            if ra is not None and ra.poll() is not None:
                raise RuntimeError("radvd exited unexpectedly")
            carrier = Path(f"/sys/class/net/{lan}/operstate")
            links = (
                usable_links() if carrier.exists() and carrier.read_text().strip() == "up" else {}
            )
            if not links:
                withdraw(ra)
                ra = None
            if previous != links or (links and not ready(inside, links)):
                if links:
                    run("ip", "-6", "route", "replace", inside, "dev", lan, "proto", "196")
                apply(inside, links)
                previous = links
            if links and ra is None:
                ra = advertise(inside)
            stopping.wait(5)
    finally:
        withdraw(ra)
        run("nft", "flush", "set", "ip6", "npt6", "active", check=False)
        run("ip", "-6", "route", "flush", "table", table, "proto", "196", check=False)
        run("ip", "-6", "route", "del", inside, "dev", lan, "proto", "196", check=False)
        run(
            "nft",
            "-f",
            "-",
            data="""
flush chain ip6 mangle cm_in
flush chain ip6 mangle cm_out
delete chain ip6 mangle cm_in
delete chain ip6 mangle cm_out
delete chain ip6 mangle CM_DNPT
delete chain ip6 mangle CM_SNPT
""",
            check=False,
        )


if __name__ == "__main__":
    main()
