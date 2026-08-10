"""Derive the monochrome menu bar frames from the color robot frames.

Template images keep only the alpha channel, so the eyes have to become holes
or the robot flattens into a featureless blob. Writes robot_mono_frame_*.png
and prints the base64 strings to paste into RobotIcon.monoFrames.
"""

import base64, zlib, struct, os

SRC = os.path.dirname(os.path.abspath(__file__))
OUT = SRC

EYE = {(28, 16, 10, 255), (82, 52, 42, 255)}   # eye pixels -> punched out as holes


def read_png(path):
    d = open(path, 'rb').read()
    w, h = struct.unpack(">II", d[16:24])
    bitdepth, colortype = d[24], d[25]
    assert (bitdepth, colortype) == (8, 6), (bitdepth, colortype)
    pos = 8
    idat = b""
    while pos < len(d):
        ln = struct.unpack(">I", d[pos:pos + 4])[0]
        typ = d[pos + 4:pos + 8]
        if typ == b'IDAT':
            idat += d[pos + 8:pos + 8 + ln]
        pos += 12 + ln
    raw = zlib.decompress(idat)
    bpp = 4
    stride = w * bpp
    rows = []
    prev = bytearray(stride)
    i = 0
    for _ in range(h):
        f = raw[i]
        i += 1
        line = bytearray(raw[i:i + stride])
        i += stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        rows.append(bytes(line))
        prev = line
    return w, h, rows


def write_png(path, w, h, rows):
    raw = b"".join(b"\x00" + r for r in rows)

    def chunk(t, data):
        c = t + data
        return struct.pack(">I", len(data)) + c + struct.pack(">I", zlib.crc32(c) & 0xffffffff)

    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9))
           + chunk(b"IEND", b""))
    open(path, 'wb').write(png)
    return png


b64s = []
for n in range(4):
    w, h, rows = read_png(os.path.join(SRC, f"robot_frame_{n}.png"))
    out = []
    holes = 0
    for r in rows:
        line = bytearray(w * 4)
        for x in range(w):
            px = tuple(r[x * 4:x * 4 + 4])
            if px[3] > 0 and px in EYE:
                holes += 1
                continue
            # Template images use alpha only; RGB is ignored, so leave it black.
            if px[3] > 0:
                line[x * 4 + 3] = 255
        out.append(bytes(line))
    png = write_png(os.path.join(OUT, f"robot_mono_frame_{n}.png"), w, h, out)
    b64s.append(base64.b64encode(png).decode())
    print(f"frame {n}: {holes} eye px punched, {len(png)} bytes")
    if n == 0:
        for r in out:
            print("   " + "".join("#" if r[x * 4 + 3] > 128 else "." for x in range(w)))

print()
for s in b64s:
    print(f'        "{s}",')
