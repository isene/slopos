# wifikeys.py HARNESS: play the network's side of WPA2's four key messages against the
# wifi brick's own code (test/wifikeys.asm), 40 times right and 20 times wrong.
import hashlib, hmac, os, struct, subprocess, sys
from cryptography.hazmat.primitives.keywrap import aes_key_wrap

def prf(pmk, a1, a2, n1, n2):
    b = min(a1, a2) + max(a1, a2) + min(n1, n2) + max(n1, n2)
    return b''.join(hmac.new(pmk, b'Pairwise key expansion\x00' + b + bytes([i]), 'sha1').digest() for i in range(3))[:48]

def eapol(info, rc, nonce, data, mic_key=None, rsc=b'\0' * 8, keylen=16):
    body = struct.pack('>BHH', 2, info, keylen) + rc + nonce + b'\0' * 16 + rsc + b'\0' * 8 + b'\0' * 16 + struct.pack('>H', len(data)) + data
    f = bytearray(struct.pack('>BBH', 2, 3, len(body)) + body)
    if mic_key:
        f[81:97] = hmac.new(mic_key, bytes(f), 'sha1').digest()[:16]
    return bytes(f)

def mic_ok(kck, f):
    g = bytearray(f); m = bytes(g[81:97]); g[81:97] = b'\0' * 16
    return hmac.new(kck, bytes(g), 'sha1').digest()[:16] == m

def run(case):
    mac, bssid, pmk, sn, an = os.urandom(6), os.urandom(6), os.urandom(32), os.urandom(32), os.urandom(32)
    apgc = bytes([0, 0x0f, 0xac, 4])
    ptk = prf(pmk, bssid, mac, an, sn); kck, kek, tk = ptk[:16], ptk[16:32], ptk[32:48]
    gtk, gid = os.urandom(16), 1 + (case % 3)
    rc1 = struct.pack('>Q', 1); rc3 = struct.pack('>Q', 2)
    m1 = eapol(0x008A, rc1, an, b'')
    rsn_ap = bytes([48, 20, 1, 0, 0, 0x0f, 0xac, 4, 1, 0, 0, 0x0f, 0xac, 4, 1, 0, 0, 0x0f, 0xac, 2, 0, 0])
    kd = rsn_ap + bytes([0xdd, 22, 0, 0x0f, 0xac, 1, gid, 0]) + gtk
    if len(kd) % 8: kd += b'\xdd' + b'\0' * (7 - len(kd) % 8)
    wkey = kek if case != 2 else os.urandom(16)
    m3 = eapol(0x13CA, rc3, an, aes_key_wrap(wkey, kd), kck if case != 1 else os.urandom(16), rsc=os.urandom(6) + b'\0\0')
    inp = mac + bssid + apgc + pmk + sn + struct.pack('<H', len(m1)) + m1 + struct.pack('<H', len(m3)) + m3
    p = subprocess.run([sys.argv[1]], input=inp, capture_output=True)
    o = p.stdout; err = p.stderr.decode()
    n2 = struct.unpack('<H', o[:2])[0]; m2f = o[2:2 + n2]; st1 = o[2 + n2]; o = o[3 + n2:]
    n4 = struct.unpack('<H', o[:2])[0]; m4f = o[2:2 + n4]; st3 = o[2 + n4]; o = o[3 + n4:]
    ptkx, gtkx = o[:80], o[80:160]
    fails = []
    def need(c, what):
        if not c: fails.append(what)
    need(st1 == 25, 'state after message 1 is %d' % st1)
    need(m2f[:2] == b'\x08\x01' and m2f[4:10] == bssid and m2f[10:16] == mac and m2f[16:22] == bssid, 'message 2 head')
    need(m2f[24:32] == bytes([0xaa, 0xaa, 3, 0, 0, 0, 0x88, 0x8e]), 'message 2 LLC')
    e2 = m2f[32:]
    need(e2[1] == 3 and struct.unpack('>H', e2[2:4])[0] == len(e2) - 4, 'message 2 length')
    need(struct.unpack('>H', e2[5:7])[0] == 0x010A and e2[9:17] == rc1 and e2[17:49] == sn, 'message 2 fields')
    need(e2[99:] == bytes([48, 20, 1, 0]) + apgc + rsn_ap[8:20] + b'\0\0', 'message 2 RSN element')
    need(mic_ok(kck, e2), 'message 2 MIC')
    if case == 0:
        need(st3 == 26, 'state after message 3 is %d' % st3)
        e4 = m4f[32:]
        need(len(e4) == 99 and struct.unpack('>H', e4[5:7])[0] == 0x030A and e4[9:17] == rc3, 'message 4 fields')
        need(e4[17:49] == b'\0' * 32 and mic_ok(kck, e4), 'message 4 nonce and MIC')
        need(ptkx[:16] == struct.pack('<IIII', 1, 1, 0, 2) and ptkx[16:32] == tk and ptkx[32:] == b'\0' * 48, 'pair key command')
        need(gtkx[:16] == struct.pack('<IIII', 1, 1, gid, 0x42) and gtkx[16:32] == gtk and gtkx[32:] == b'\0' * 48, 'group key command')
    else:
        need(st3 == 28 and n4 == 0, 'bad message 3 stops (state %d, frame %d)' % (st3, n4))
        need(('MIC' if case == 1 else 'unwrap') in err, 'bad message 3 says why: ' + err.strip())
    return fails

bad = 0
for i in range(60):
    case = 0 if i < 40 else (1 if i < 50 else 2)
    f = run(case)
    if f: bad += 1; print('case', case, f)
print(60 - bad, 'of 60 runs right')
