"""Exercise discovery between the company LAN and an access network."""

import os
import socket
import sys
from time import monotonic

import dns.flags
import dns.message
import dns.rrset

namespace, service = sys.argv[1:]
MDNS = ("224.0.0.251", 5353)
SSDP = ("239.255.255.250", 1900)
WSD = (SSDP[0], 3702)


def listener(namespace, endpoint, ttl):
    # Each socket stays attached to the namespace in which it was opened.
    with open(f"/run/netns/{namespace}") as ns:
        os.setns(ns.fileno(), os.CLONE_NEWNET)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("", endpoint[1]))
    group = socket.inet_aton(endpoint[0]) + socket.inet_aton("0.0.0.0")
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, group)
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, ttl)
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 0)
    sock.settimeout(2)
    return sock


def mdns_messages(sock):
    # Unrelated multicast traffic must not restart the timeout.
    deadline = monotonic() + 2
    while (remaining := deadline - monotonic()) > 0:
        sock.settimeout(remaining)
        try:
            packet = sock.recv(65535)
        except TimeoutError:
            return
        yield dns.message.from_wire(packet)


company = listener("client", SSDP, 1)
host = listener(namespace, SSDP, 1)
host.sendto(b"search", SSDP)
packet, sender = company.recvfrom(4096)
assert packet == b"search", (packet, sender)
company.sendto(b"reply", sender)
assert host.recvfrom(4096)[0] == b"reply"
company.sendto(b"announce", SSDP)
assert host.recvfrom(4096)[0] == b"announce"

# Same group but a different port and enough TTL to cross a router.
blocked = listener("client", WSD, 2)
listener(namespace, WSD, 2).sendto(b"not-ssdp", WSD)
try:
    raise AssertionError(blocked.recvfrom(4096))
except TimeoutError:
    pass

company = listener("client", MDNS, 255)
host = listener(namespace, MDNS, 255)
query = dns.message.make_query(f"{service}.local.", "PTR", id=0, flags=0)
host.sendto(query.to_wire(), MDNS)
assert any(
    not (msg.flags & dns.flags.QR) and query.question[0] in msg.question
    for msg in mdns_messages(company)
), f"missing reflected query for {service} from {namespace}"
answer = dns.message.make_response(query)
answer.flags |= dns.flags.AA
answer.question.clear()
printer = dns.rrset.from_text(
    f"{service}.local.", 120, "IN", "PTR", f"Printer.{service}.local."
)
other = dns.rrset.from_text(
    "_ssh._tcp.local.", 120, "IN", "PTR", "Host._ssh._tcp.local."
)
answer.answer.extend([printer, other])
company.sendto(answer.to_wire(), MDNS)
# Check the full window: the forbidden record could arrive separately.
found = False
for msg in mdns_messages(host):
    if not (msg.flags & dns.flags.QR):
        continue
    for rrset in msg.answer + msg.authority + msg.additional:
        assert not (rrset.name == other.name and other[0] in rrset), rrset
    if any(rr.name == printer.name and printer[0] in rr for rr in msg.answer):
        found = True
assert found, f"missing reflected printer on {namespace}"
