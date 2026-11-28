"""Draws the On Air Home app's two BUSY Bar icons: a lit on-air lamp.

appmeta/icon_front_8x8.png (colour, for the front screen's APPS menu) and
appmeta/icon_back_11x11.png (greyscale, for the back screen). Plain Python, no packages.
    python3 make-icons.py
"""
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
META = os.path.join(HERE, "net.leozh.onair_home", "appmeta")


def png(path, rows, palette):
    """rows: strings of palette keys; '.' is transparent."""
    width, height = len(rows[0]), len(rows)
    raw = b""
    for row in rows:
        raw += b"\x00" + b"".join(bytes(palette[ch]) if ch != "." else b"\x00\x00\x00\x00" for ch in row)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    data = (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(data)


FRONT = [
    "..RRRR..",
    ".RrrrrR.",
    "RrrWrrrR",
    "RrWrrrrR",
    "RrrrrrrR",
    "RrrrrrrR",
    ".RrrrrR.",
    "..RRRR..",
]
BACK = [
    "...GGGGG...",
    "..GgggggG..",
    ".GggWggggG.",
    "GggWggggggG",
    "GgWgggggggG",
    "GgggggggggG",
    "GgggggggggG",
    "GgggggggggG",
    ".GgggggggG.",
    "..GgggggG..",
    "...GGGGG...",
]

png(os.path.join(META, "icon_front_8x8.png"), FRONT,
    {"R": (150, 10, 10, 255), "r": (255, 48, 32, 255), "W": (255, 210, 190, 255)})
png(os.path.join(META, "icon_back_11x11.png"), BACK,
    {"G": (110, 110, 110, 255), "g": (200, 200, 200, 255), "W": (255, 255, 255, 255)})
print("Saved the icons in", META)
