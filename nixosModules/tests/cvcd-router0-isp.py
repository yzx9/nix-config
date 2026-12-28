"""Single-subscriber DHCPv6 and default-router fixture for each PPP link."""

import socket
import sys
from ipaddress import IPv6Address
from struct import pack, unpack_from

interface, prefix, wan_address = sys.argv[1:]
index = socket.if_nametoindex(interface)


def option(code, data):
    return pack("!HH", code, len(data)) + data


def reply(packet):
    # Solicit -> Advertise, Request/Renew/Rebind -> Reply. Echo each IAID.
    options = {}
    data = packet[4:]
    while data:
        code, size = unpack_from("!HH", data)
        options[code] = data[4 : 4 + size]
        data = data[4 + size :]
    response = bytes([2 if packet[0] == 1 else 7]) + packet[1:4]
    response += option(1, options[1]) + option(2, bytes.fromhex("00030001020000000001"))
    timers = pack("!II", 900, 1440)
    lifetimes = pack("!II", 1800, 3600)
    if 3 in options:  # IA_NA, distinct from both the PD and the HTTP endpoint
        address = IPv6Address(wan_address).packed
        response += option(3, options[3][:4] + timers + option(5, address + lifetimes))
    if 25 in options:  # IA_PD with one /60
        # An infinite valid lifetime can be omitted from networkd's JSON.
        valid = 0xFFFFFFFF if interface == "ac2" else 3600
        delegated = pack("!IIB", 1800, valid, 60) + IPv6Address(prefix).packed
        # Renumbering can leave a smaller, still-preferred prefix first in
        # the same IA_PD. It must not displace the /60 covering all three LANs.
        smaller = pack("!IIB", 1800, valid, 64) + IPv6Address("2001:db8:ab00::").packed
        old = option(26, smaller) if interface == "ac2" else b""
        response += option(25, options[25][:4] + timers + old + option(26, delegated))
    return response


# The modem's eth0 shares this namespace. Neither socket may use that wire.
dhcp = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
ra = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_ICMPV6)
for sock in (dhcp, ra):
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, interface.encode())
dhcp.bind(("::", 547))
group = IPv6Address("ff02::1:2").packed + pack("@I", index)
dhcp.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_JOIN_GROUP, group)
ra.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_HOPS, 255)
# Managed flag, 1800s router lifetime, no prefix: only DHCPv6 can supply a PD.
advertisement = pack("!BBHBBHII", 134, 0, 0, 64, 0x80, 1800, 0, 0)

# Withhold RA until the client solicits on its own. Exit when this session ends.
dhcp.settimeout(3)
solicited = False
while (index, interface) in socket.if_nameindex():
    try:
        packet, peer = dhcp.recvfrom(4096)
    except TimeoutError:
        pass
    else:
        if packet[0] not in (1, 3, 5, 6):
            continue
        solicited |= packet[0] == 1
        dhcp.sendto(reply(packet), peer)
    if solicited:
        ra.sendto(advertisement, ("ff02::1", 0, 0, index))
