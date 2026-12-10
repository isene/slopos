# wififrames.py HARNESS: lend the wifi brick frames to send and hand it packets as the
# card gives them (test/wififrames.asm), on a network with keys and on an open one, and
# check each frame it puts on the ring and each frame it passes to the linux brick.
import hashlib, os, struct, subprocess, sys

FRAME, SENT = 17, 19
DEC, MIC, REPLAY, DUP = 1 << 11, 1 << 6, 1 << 7, 1 << 22
mac, bssid, other = bytes([2]) + os.urandom(5), os.urandom(6), bytes([6]) + os.urandom(5)
peer = bytes([2]) + os.urandom(5)
ALL = b'\xff' * 6
LLC = bytes([0xaa, 0xaa, 3, 0, 0, 0])

def rec(kind, b): return struct.pack('<BH', kind, len(b)) + b
def eth(dst, kind, data, src=None): return dst + (src or mac) + struct.pack('>H', kind) + data

def pkt(to, data, kind=0x0800, pn=None, qos=True, pad=False, status=DEC | MIC, mic=8,
        frm=None, src=None, flags2=0, tid=0, llc=LLC, ds=2, sub=0, htc=False):
    """A frame from the network as the card hands it over: a descriptor, then the frame."""
    fc0 = 0x08 | (0x80 if qos else 0) | sub
    fc1 = ds | (0x40 if pn is not None else 0) | (0x80 if htc else 0)
    h = bytes([fc0, fc1, 0, 0]) + to + (frm or bssid) + (src or peer) + b'\x10\x00'
    if qos: h += bytes([tid, 0])
    if htc: h += b'\0' * 4
    if pn is not None:
        p = struct.pack('<Q', pn)[:6]
        h += bytes([p[0], p[1], 0, 0x20]) + p[2:6]
    if pad: h += b'\0\0'; flags2 |= 0x20
    f = h + llc + struct.pack('>H', kind) + data + os.urandom(mic)
    d = bytearray(72)
    d[0:4] = struct.pack('<I', 68 + len(f)); d[4] = 0xC1
    d[8:10] = struct.pack('<H', len(f)); d[10] = (mic // 2) << 4; d[11] = flags2
    d[20:24] = struct.pack('<I', status)
    return rec(2, bytes(d) + f)

def txdone(ssn):
    d = bytearray(64); d[4] = 0x1C; d[48] = 1; d[52:54] = struct.pack('<H', ssn)
    return rec(2, bytes(d))

def run(rsn, recs):
    p = subprocess.run([sys.argv[1]], input=mac + bssid + bytes([rsn]) + b''.join(recs), capture_output=True)
    o, out = p.stdout, []
    while o:
        t, n = struct.unpack('<BH', o[:3]); o = o[3:]
        if t == 0xFE: out.append(('tx', o[:32 + n])); o = o[32 + n:]
        elif t == FRAME: out.append(('frame', o[:n])); o = o[n:]
        elif t == 0xFB: out.append(('pmk', o[0], o[1], o[2:34])); o = o[34:]
        else: out.append((t, n, o[:8])); o = o[8:]
    return out

fails = []
def need(c, what):
    if not c: fails.append(what)

def txcheck(e, n, dst, kind, data, rsn):
    if e[0] != 'tx': need(False, 'frame %d went on the ring' % n); return
    b = e[1]; f = b[32:]
    need(b[0] == 0x1C and b[2] == n and b[3] == 3, 'TX command head %d' % n)
    need(struct.unpack('<HH', b[4:8]) == (len(f), 1 if rsn else 3), 'TX length and flags %d' % n)
    need(struct.unpack('<I', b[20:24])[0] == 0x4104, 'TX rate %d' % n)
    need(f[:2] == bytes([8, 0x41 if rsn else 1]) and f[4:10] == bssid and f[10:16] == mac and f[16:22] == dst, 'head %d' % n)
    f = f[24:]      # no packet number here: the firmware puts it in
    need(f[:8] == LLC + struct.pack('>H', kind) and f[8:] == data, 'LLC and data %d' % n)

big, small = os.urandom(1500), os.urandom(28)
for rsn in (1, 0):
    r = run(rsn, [rec(1, eth(ALL, 0x0806, small)), rec(1, eth(peer, 0x0800, big)),
                  rec(1, eth(peer, 0x0800, big + b'x')), rec(1, b'short'),
                  txdone(1), txdone(2), rec(4, bytes([27])), rec(1, eth(peer, 0x0800, small))])
    need(r[0] == (SENT, 64, mac + b'\0\0'), 'on the network: SENT with the address')
    txcheck(r[1], 0, ALL, 0x0806, small, rsn)
    txcheck(r[2], 1, peer, 0x0800, big, rsn)
    need([e[:2] for e in r[3:]] == [(SENT, 1)] * 5, 'too long, too short, two sent, one off the network: SENT 1 each (%r)' % (r[3:],))

u = lambda **k: pkt(mac, small, **k)
cases = [  # on a network with keys: the packet, and whether it passes
    (u(pn=5), 1), (u(pn=5), 0), (u(pn=4), 0), (u(pn=6, pad=True), 1), (u(pn=7, qos=False), 1),
    (u(pn=3, tid=5), 1), (u(pn=3, tid=5), 0), (u(pn=9, tid=9), 0),
    (u(pn=20, status=MIC), 0), (u(pn=21, status=DEC), 0), (u(pn=22, status=DEC | MIC | REPLAY), 0),
    (u(pn=23, status=DEC | MIC | DUP), 0), (u(), 0), (u(pn=24, frm=other), 0),
    (u(pn=25, flags2=0x40), 0), (u(pn=26, ds=1), 0), (u(pn=27, sub=0x40), 0),
    (u(pn=28, llc=bytes([0xaa, 0xaa, 3, 0, 0, 1])), 0), (u(pn=29, htc=True), 1),
    (pkt(ALL, small, pn=2, kind=0x0806), 1), (pkt(ALL, small, pn=2, kind=0x0806), 0),
    (pkt(ALL, small, pn=3, src=mac), 0), (pkt(other, small, pn=30), 0),
    (pkt(mac, big, pn=31), 1), (pkt(mac, big + b'x', pn=32), 0), (pkt(mac, b'', pn=33), 1),
]
r = run(1, [c[0] for c in cases])[1:]
want = [c for c in cases if c[1]]
need(len(r) == len(want), 'with keys %d frames pass, not %d' % (len(want), len(r)))
exp = [eth(mac, 0x0800, small, peer)] * 5 + [eth(ALL, 0x0806, small, peer), eth(mac, 0x0800, big, peer), eth(mac, 0x0800, b'', peer)]
for i, e in enumerate(r):
    need(i < len(exp) and e == ('frame', exp[i]), 'frame in %d is as on a cable' % i)
r = run(0, [u(), u(pn=1), u(qos=False, pad=True)])[1:]
need(r == [('frame', eth(mac, 0x0800, small, peer))] * 2, 'open network: plain frames pass, ciphered ones do not')

# a burst: the card puts several packets in one buffer, each on a 64-byte step, then its
# end mark; what lies after the mark is left from an earlier use and must not pass
one = lambda d: pkt(mac, d, qos=False)[3:]
step = lambda b: b + b'\0' * (-len(b) % 64)
a3 = [os.urandom(40), os.urandom(700), os.urandom(9)]
buf = b''.join(step(one(d)) for d in a3) + struct.pack('<I', 0x55550000) + b'\0' * 60 + step(one(small))
r = run(0, [rec(8, buf)])[1:]
need(r == [('frame', eth(mac, 0x0800, d, peer)) for d in a3], 'three packets in one buffer all pass, and none after the end mark (%d did)' % len(r))

# /etc/wifi with several networks: which names it knows, and the PMK of the one picked
cfg = b'name=Alpha\npassword=alphapass1\nname=Open net\nname=Beta\r\npassword=betapassword\r\n\nname=Short\npassword=1234567\nname=Alph\n'
names = [(b'Alpha', 1), (b'Alph', 1), (b'Alp', 0), (b'Beta', 1), (b'Open net', 1), (b'Gamma', 0), (b'A' * 33, 0),
         (b'', 0), (b'Alpha\npassword', 0), (b'Short', 1)]
r = run(1, [rec(5, cfg)] + [rec(6, n) for n, _ in names])[1:]
need([e[:2] for e in r] == [(0xFD, k) for _, k in names], 'the names /etc/wifi knows (%r)' % ([e[1] for e in r],))
for name, pw in ((b'Alpha', b'alphapass1'), (b'Beta', b'betapassword'), (b'Open net', None), (b'Short', None), (b'Alph', None)):
    r = run(1, [rec(5, cfg), rec(7, name)])[1:]
    ok = len(r) == 1 and r[0][0] == 'pmk' and r[0][2] == 0 and r[0][1] == (1 if pw else 0)
    if ok and pw: ok = r[0][3] == hashlib.pbkdf2_hmac('sha1', pw, name, 4096, 32)
    need(ok, 'the PMK for %s, and the file wiped' % name.decode())
for f in fails: print('wrong:', f)
print('frames right' if not fails else '%d wrong' % len(fails))
