#!/usr/bin/env python3
"""Rebuild the original Schwarzschild optical lookup used by the black hole shader.

With c=1 and lengths expressed in units of Rs (so GM=1/2), the null orbit obeys
u'' = 3*u*u/2 - u, where u=Rs/r. Trace from infinity at phi=0,
with initial slope 1/b for impact parameter b in units of Rs.
The RGB PNG stores u in two 8-bit channels; B is reserved.
The table is rendering-only and not used by the sandbox integrator.
"""
from math import pi, sqrt
from pathlib import Path
from struct import pack
import zlib
import argparse

W, H = 448, 768
TURN = 2 * pi
CRITICAL = 1.5 * sqrt(3)
DST = Path(__file__).resolve().parents[1] / 'assets' / 'black_hole_light_lut.png'


def impact(x):
    # Oversample the region around the critical ray (b / b_critical = 1).
    return 0.04 + 2.52*x if x <= 0.5 else 1.30 + 11.40*(x-0.5)


def trace(b):
    u, slope = 0.0, 1/(b*CRITICAL)
    yield u
    d = TURN/(H-1)
    def acc(s):
        return 1.5*s*s-s
    terminated = False
    for _ in range(1, H):
        if not terminated:
            k1u, k1v = slope, acc(u)
            k2u, k2v = slope+k1v*d/2, acc(u+k1u*d/2)
            k3u, k3v = slope+k2v*d/2, acc(u+k2u*d/2)
            k4u, k4v = slope+k3v*d, acc(u+k3u*d)
            u += d*(k1u+2*k2u+2*k3u+k4u)/6
            slope += d*(k1v+2*k2v+2*k3v+k4v)/6
            if u < 0.0 or u >= 1.0:
                u = 0.0 if u < 0.0 else 1.0
                terminated = True
        yield u


def render():
    # Test captured rays, escaping rays and relative deflection near the critical ray.
    assert trace(0.8).__next__() == 0
    assert list(trace(0.8))[-1] == 1
    assert list(trace(1.25))[-1] == 0
    assert max(trace(1.0)) > max(trace(1.1)) > max(trace(2.0))
    pixels = bytearray(W*H*3)
    for x in range(W):
        for y,u in enumerate(trace(impact(x/(W-1)))):
            n = round(u*65535)
            offset = 3*(y*W+x)
            pixels[offset] = n >> 8
            pixels[offset+1] = n & 255
    stride = W*3
    body = bytearray()
    for y in range(H):
        body.append(2)  # PNG Up filter: adjacent angles are strongly correlated.
        a = y*stride
        if y == 0:
            body.extend(pixels[a:a+stride])
        else:
            body.extend((pixels[i]-pixels[i-stride]) & 255 for i in range(a,a+stride))
    def chunk(tag, data):
        return pack('!I',len(data)) + tag + data + pack('!I',zlib.crc32(tag+data))
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR',pack('!IIBBBBB',W,H,8,2,0,0,0)) + chunk(b'IDAT',zlib.compress(body,9)) + chunk(b'IEND',b'')


if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--check',action='store_true')
    args=p.parse_args()
    data=render()
    if args.check:
        if data!=DST.read_bytes():
            raise SystemExit('stored light lookup does not match regeneration')
    else:
        DST.write_bytes(data)
    print(f'{W}x{H}: {len(data)} bytes; Schwarzschild optical lookup verified')
