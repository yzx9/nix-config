"""Both isolated ISPs host the same UDP endpoint. Only the selected mapping may reply."""

import os
import socket
import sys
from select import select


def endpoint(namespace, address, port):
    with open(f"/run/netns/{namespace}") as ns:
        os.setns(ns.fileno(), os.CLONE_NEWNET)
    sock = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    sock.bind((address, port))
    sock.settimeout(3)
    return sock


local, wan1, wan2 = sys.argv[1:]
remote = ("2001:db8:ffff::1", 9000)
peers = {endpoint(f"cpe{n}", *remote): addr for n, addr in enumerate((wan1, wan2), 1)}
client = endpoint("client", local, 0)
client.sendto(b"query", remote)
[selected] = select(list(peers), [], [], 3)[0]
query, (source, port, *_) = selected.recvfrom(64)
assert query == b"query" and source == peers[selected]
other = next(peer for peer in peers if peer != selected)
other.sendto(b"wrong WAN", (peers[other], port))
assert not select([client], [], [], 1)[0], (
    "a response to the unused public mapping reached the client"
)
selected.sendto(b"reply", (source, port))
assert client.recv(64) == b"reply"
