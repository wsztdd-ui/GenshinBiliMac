#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Generate a crisp macOS AppIcon.icns programmatically using CoreGraphics via Swift or pure PNG + iconutil."""

import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib


def write_png(path: str, w: int, h: int, rgba: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw.extend(rgba[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), level=6))
        + chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


def sdf_rounded_box(px: float, py: float, bx: float, by: float, r: float) -> float:
    qx = abs(px) - bx + r
    qy = abs(py) - by + r
    return math.hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - r


def clamp(v: float, lo: float = 0.0, hi: float = 1.0) -> float:
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(e0: float, e1: float, x: float) -> float:
    t = clamp((x - e0) / (e1 - e0))
    return t * t * (3.0 - 2.0 * t)


def render_icon(size: int) -> bytes:
    buf = bytearray(size * size * 4)
    inv = 2.0 / size
    aa = 2.2 / size

    for y in range(size):
        ny = (y + 0.5) * inv - 1.0
        for x in range(size):
            nx = (x + 0.5) * inv - 1.0

            # macOS squircle-like rounded rect (inset ~10% like Apple HIG)
            d_card = sdf_rounded_box(nx, ny, 0.82, 0.82, 0.36)
            alpha = 1.0 - smoothstep(-aa, aa, d_card)
            if alpha <= 0.001:
                continue

            # Rich deep cosmic blue -> violet gradient
            t = clamp((nx * 0.45 + ny * 0.55 + 0.9) / 1.8)
            r = 0.09 * (1 - t) + 0.28 * t
            g = 0.24 * (1 - t) + 0.14 * t
            b = 0.62 * (1 - t) + 0.68 * t

            # Soft cyan/gold ambient glow in center
            dist = math.hypot(nx, ny + 0.04)
            glow = math.exp(-dist * dist * 4.2)
            r += glow * 0.20
            g += glow * 0.38
            b += glow * 0.50

            # Subtle glass rim highlight
            rim = smoothstep(-0.08, -0.01, d_card) * (1.0 - smoothstep(-0.01, 0.01, d_card))
            r += rim * 0.22
            g += rim * 0.26
            b += rim * 0.32

            # 4-point star (emblematic Genshin-inspired starlight sparkle)
            ax = abs(nx)
            ay = abs(ny)
            # Hyperbolic star SDF approximation
            star_main = (ax ** 0.58 + ay ** 0.58) ** (1.0 / 0.58) - 0.50
            star_alpha = 1.0 - smoothstep(-aa * 1.4, aa * 1.4, star_main)

            # Diagonal subtle minor star
            rx = abs(nx * 0.7071 - ny * 0.7071)
            ry = abs(nx * 0.7071 + ny * 0.7071)
            star_sub = (rx ** 0.62 + ry ** 0.62) ** (1.0 / 0.62) - 0.26
            sub_alpha = (1.0 - smoothstep(-aa * 1.4, aa * 1.4, star_sub)) * 0.75

            # Outer thin ring
            ring_d = abs(math.hypot(nx, ny) - 0.57) - 0.014
            ring_alpha = (1.0 - smoothstep(-aa, aa, ring_d)) * 0.48

            fg = max(star_alpha, sub_alpha)
            # Warm champagne-white star fill
            r = r * (1 - fg) + 0.99 * fg
            g = g * (1 - fg) + 0.97 * fg
            b = b * (1 - fg) + 0.90 * fg

            r = r * (1 - ring_alpha) + 0.75 * ring_alpha
            g = g * (1 - ring_alpha) + 0.90 * ring_alpha
            b = b * (1 - ring_alpha) + 1.00 * ring_alpha

            idx = (y * size + x) * 4
            buf[idx] = int(clamp(r) * 255)
            buf[idx + 1] = int(clamp(g) * 255)
            buf[idx + 2] = int(clamp(b) * 255)
            buf[idx + 3] = int(clamp(alpha) * 255)

    return bytes(buf)


def main() -> None:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <output.icns>", file=sys.stderr)
        sys.exit(2)
    out_icns = os.path.abspath(sys.argv[1])
    os.makedirs(os.path.dirname(out_icns), exist_ok=True)

    tmp = tempfile.mkdtemp(prefix="huskmac-icon-")
    try:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.makedirs(iconset)
        master_png = os.path.join(tmp, "master_512.png")
        # Render 512x512 natively, then scale cleanly via macOS sips for all iconset sizes
        rgba = render_icon(512)
        write_png(master_png, 512, 512, rgba)

        entries = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024),
        ]
        for fname, px in entries:
            dst = os.path.join(iconset, fname)
            if px == 512:
                shutil.copy2(master_png, dst)
            else:
                subprocess.run(
                    ["sips", "-z", str(px), str(px), master_png, "--out", dst],
                    check=True,
                    stdout=subprocess.DEVNULL,
                )

        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out_icns], check=True)
        print(f"Generated {out_icns}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
