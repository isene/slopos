# flood.py MYPORT QEMUPORT: the network on the other end of SlopOS's card, by QEMU's
# dgram netdev. It answers DHCP (SlopOS gets 10.0.9.15), then sends 20 SYNs to port 9
# from made-up addresses that never answer, as a flood of forged SYNs does. It prints
# "flood: sent 20" when done, or ends with an error after 20 s with no DHCP ask.
import random
import socket
import struct
import sys

GUEST = bytes.fromhex("525400123456")
US = bytes.fromhex("5254000a0901")
GW = socket.inet_aton("10.0.9.1")
ME = socket.inet_aton("10.0.9.15")
ALL = b"\xff" * 4


def csum(b: bytes) -> int:
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack("!%dH" % (len(b) // 2), b))
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return ~s & 0xFFFF


def ip4(src: bytes, dst: bytes, proto: int, payload: bytes) -> bytes:
    h = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(payload), 0, 0x4000, 64, proto, 0, src, dst)
    return h[:10] + struct.pack("!H", csum(h)) + h[12:] + payload


def l4(src: bytes, dst: bytes, proto: int, seg: bytes, at: int) -> bytes:
    c = csum(src + dst + struct.pack("!BBH", 0, proto, len(seg)) + seg) or 0xFFFF
    return seg[:at] + struct.pack("!H", c) + seg[at + 2 :]


def eth(dst: bytes, payload: bytes) -> bytes:
    return dst + US + b"\x08\x00" + payload


def dhcp(ask: bytes, kind: int) -> bytes:
    b = bytes([2, 1, 6, 0]) + ask[46:50] + bytes(8) + ME + GW + bytes(4) + ask[70:86] + bytes(192)
    b += bytes([0x63, 0x82, 0x53, 0x63, 53, 1, kind, 54, 4]) + GW + bytes([1, 4, 255, 255, 255, 0, 3, 4]) + GW
    b += bytes([6, 4]) + GW + bytes([51, 4]) + struct.pack("!I", 3600) + bytes([255])
    b += bytes(max(0, 300 - len(b)))
    u = struct.pack("!HHHH", 67, 68, 8 + len(b), 0) + b
    return eth(GUEST, ip4(GW, ALL, 17, l4(GW, ALL, 17, u, 6)))


def kind_of(f: bytes) -> int:
    o = 282
    while o + 2 <= len(f) and f[o] != 255:
        if f[o] == 0:
            o += 1
            continue
        if f[o] == 53:
            return f[o + 2]
        o += 2 + f[o + 1]
    return 0


def main() -> None:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", int(sys.argv[1])))
    s.settimeout(20)
    to = ("127.0.0.1", int(sys.argv[2]))
    while True:
        f = s.recv(2048)
        if len(f) < 282 or f[12:14] != b"\x08\x00" or f[23] != 17 or f[36:38] != b"\x00\x43":
            continue
        k = kind_of(f)
        if k == 1:
            s.sendto(dhcp(f, 2), to)
        elif k == 3:
            s.sendto(dhcp(f, 5), to)
            break
    for i in range(20):
        src = socket.inet_aton("10.0.9.%d" % (100 + i))
        t = struct.pack("!HHIIBBHHH", random.randint(1024, 65535), 9, random.getrandbits(32), 0, 0x50, 2, 65535, 0, 0)
        s.sendto(eth(GUEST, ip4(src, ME, 6, l4(src, ME, 6, t, 16))), to)
    print("flood: sent 20")


main()
