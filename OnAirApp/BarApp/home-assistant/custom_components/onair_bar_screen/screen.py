"""Reads the BUSY Bar's front screen and turns it into a PNG. No Home Assistant imports, so the
tests run without Home Assistant.

GET /api/screen?display=0 answers base64 text of raw BGR bytes, 72 x 16 x 3, row by row from the
top left (its image/bmp content type is wrong; there is no BMP header). On Air's
BusyBar.frontScreen() reads it the same way.
"""
import asyncio
import base64
import binascii
import struct
import time
import zlib

WIDTH = 72
HEIGHT = 16
SCALE = 8
FRAME_BYTES = WIDTH * HEIGHT * 3
CACHE_SECONDS = 1.0
TIMEOUT_SECONDS = 3.0


class ScreenError(Exception):
    """A read that gave no picture. The text never holds the bar's address or key."""


def decode_frame(text):
    """Base64 BGR text -> RGB bytes, 72 x 16 x 3."""
    try:
        raw = base64.b64decode(text.strip(), validate=True)
    except (binascii.Error, ValueError) as err:
        raise ScreenError("bar sent a frame that isn't base64") from err
    if len(raw) < FRAME_BYTES:
        raise ScreenError(f"bar sent {len(raw)} bytes, need {FRAME_BYTES}")
    rgb = bytearray(raw[:FRAME_BYTES])
    rgb[0::3], rgb[2::3] = rgb[2::3], rgb[0::3]  # B and R swap places
    return bytes(rgb)


def to_png(rgb, width=WIDTH, height=HEIGHT, scale=SCALE):
    """RGB bytes -> PNG, each pixel a scale x scale block (nearest neighbour)."""
    rows = []
    for y in range(height):
        row = rgb[y * width * 3:(y + 1) * width * 3]
        big = b"".join(row[x * 3:x * 3 + 3] * scale for x in range(width))
        rows.append((b"\x00" + big) * scale)  # filter type 0 on every row

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    head = struct.pack(">IIBBBBB", width * scale, height * scale, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head)
            + chunk(b"IDAT", zlib.compress(b"".join(rows), 6)) + chunk(b"IEND", b""))


class ScreenReader:
    """One bar read at a time, shared by every viewer for CACHE_SECONDS. Reads only when asked.

    fetch is an async function that returns (HTTP status, body text). It is given the timeout
    here, so a slow bar holds a viewer for at most TIMEOUT_SECONDS.
    """

    def __init__(self, fetch, clock=time.monotonic):
        self._fetch = fetch
        self._clock = clock
        self._lock = asyncio.Lock()
        self._at = None
        self._result = None

    async def png(self):
        async with self._lock:
            if self._at is None or self._clock() - self._at >= CACHE_SECONDS:
                self._result = await self._read()
                self._at = self._clock()
        if isinstance(self._result, ScreenError):
            raise self._result
        return self._result

    async def _read(self):
        try:
            status, text = await asyncio.wait_for(self._fetch(), TIMEOUT_SECONDS)
        except asyncio.TimeoutError:
            return ScreenError(f"bar didn't answer in {TIMEOUT_SECONDS:g} s")
        except Exception as err:  # noqa: BLE001 - connection errors name the host, so only the type
            return ScreenError(f"bar read failed ({type(err).__name__})")
        if status == 401:
            return ScreenError("bar refused the key (HTTP 401)")
        if status != 200:
            return ScreenError(f"bar answered HTTP {status}")
        try:
            return to_png(decode_frame(text))
        except ScreenError as err:
            return err
