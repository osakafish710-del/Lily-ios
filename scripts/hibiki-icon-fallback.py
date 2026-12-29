#!/usr/bin/env python3
"""Last-resort Hibiki icon: the purple gradient alone, written with the
standard library, so a failed Audiowide download or Swift run never fails
the whole build over an alternate icon. The word is missing; the build log
says so. Usage: hibiki-icon-fallback.py <Hibiki.appiconset dir>"""

import struct
import sys
import zlib
from pathlib import Path

SIZE = 1024
TOP = (120, 80, 220)
BOTTOM = (60, 40, 150)


def chunk(kind: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def png() -> bytes:
    rows = []
    for y in range(SIZE):
        ratio = y / (SIZE - 1)
        colour = bytes(round(top + (bottom - top) * ratio) for top, bottom in zip(TOP, BOTTOM))
        rows.append(b"\x00" + colour * SIZE)
    ihdr = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(b"".join(rows)))
        + chunk(b"IEND", b"")
    )


def main() -> int:
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    data = png()
    for name in ("default.png", "dark.png", "tinted.png"):
        (out / name).write_bytes(data)
    print(f"WARNING: hibiki icon is the gradient alone ({len(data)} bytes), the word is missing")
    return 0


if __name__ == "__main__":
    sys.exit(main())
