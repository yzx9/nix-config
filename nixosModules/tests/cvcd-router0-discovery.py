"""Exercise discovery across the simulated company switch and Wi-Fi AP."""

import os
import socket

import dns.message
import dns.rrset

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


client = listener("client", SSDP, 1)
station = listener("wifi", SSDP, 1)
station.sendto(b"search", SSDP)
packet, sender = client.recvfrom(4096)
assert packet == b"search", (packet, sender)
client.sendto(b"reply", sender)
assert station.recvfrom(4096)[0] == b"reply"
client.sendto(b"announce", SSDP)
assert station.recvfrom(4096)[0] == b"announce"

# Same group but a different port and enough TTL to cross a router.
blocked = listener("client", WSD, 2)
listener("wifi", WSD, 2).sendto(b"not-ssdp", WSD)
try:
    raise AssertionError(blocked.recvfrom(4096))
except TimeoutError:
    pass

client = listener("client", MDNS, 255)
station = listener("wifi", MDNS, 255)
query = dns.message.make_query("_ipp._tcp.local.", "PTR", id=0, flags=0)
station.sendto(query.to_wire(), MDNS)
assert query.question == dns.message.from_wire(client.recv(4096)).question
answer = dns.message.make_response(query)
answer.flags |= dns.flags.AA
answer.question.clear()
printer = dns.rrset.from_text(
    "_ipp._tcp.local.", 120, "IN", "PTR", "Printer._ipp._tcp.local."
)
other = dns.rrset.from_text(
    "_ssh._tcp.local.", 120, "IN", "PTR", "Host._ssh._tcp.local."
)
answer.answer.extend([printer, other])
client.sendto(answer.to_wire(), MDNS)
assert dns.message.from_wire(station.recv(4096)).answer == [printer]
