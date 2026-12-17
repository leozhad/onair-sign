#!/usr/bin/env python3
"""Tests for the onair_bar_screen camera's frame reader, without Home Assistant or a bar.

    python3 OnAirApp/BarApp/home-assistant/test_onair_bar_screen.py
"""
import asyncio
import base64
import importlib.util
import os
import struct
import unittest
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    "screen", os.path.join(HERE, "custom_components", "onair_bar_screen", "screen.py"))
screen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(screen)

KEY = "SECRETKEY123"
URL = "http://bar.example/api/screen?display=0"


def read_png(data):
    """Our own PNGs only: 8-bit RGB, filter 0 rows. -> (width, height, rows of RGB bytes)."""
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    pos, idat, size = 8, b"", None
    while pos < len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        assert struct.unpack(">I", data[pos + 8 + n:pos + 12 + n])[0] == zlib.crc32(kind + body)
        if kind == b"IHDR":
            size = struct.unpack(">II", body[:8])
        elif kind == b"IDAT":
            idat += body
        pos += 12 + n
    w, h = size
    raw = zlib.decompress(idat)
    stride = 1 + w * 3
    return w, h, [raw[y * stride + 1:(y + 1) * stride] for y in range(h)]


def pixel(rows, x, y):
    return tuple(rows[y][x * 3:x * 3 + 3])


def frame(pixels=None):
    """Base64 BGR frame, black but for {(x, y): (b, g, r)}."""
    raw = bytearray(screen.FRAME_BYTES)
    for (x, y), bgr in (pixels or {}).items():
        i = (y * screen.WIDTH + x) * 3
        raw[i:i + 3] = bytes(bgr)
    return base64.b64encode(bytes(raw)).decode()


def run(coro):
    return asyncio.run(coro)


class Decode(unittest.TestCase):
    def test_bgr_order_and_scale(self):
        text = frame({(0, 0): (0, 0, 255), (1, 0): (0, 255, 0), (2, 0): (255, 0, 0),
                      (71, 15): (10, 20, 30)})
        w, h, rows = read_png(screen.to_png(screen.decode_frame(text)))
        self.assertEqual((w, h), (576, 128))
        self.assertEqual(pixel(rows, 0, 0), (255, 0, 0))   # BGR 0,0,255 is red
        self.assertEqual(pixel(rows, 7, 7), (255, 0, 0))   # the whole 8 x 8 block
        self.assertEqual(pixel(rows, 8, 0), (0, 255, 0))   # green
        self.assertEqual(pixel(rows, 16, 0), (0, 0, 255))  # blue
        self.assertEqual(pixel(rows, 24, 0), (0, 0, 0))
        self.assertEqual(pixel(rows, 575, 127), (30, 20, 10))
        self.assertEqual(pixel(rows, 568, 120), (30, 20, 10))
        self.assertEqual(pixel(rows, 567, 120), (0, 0, 0))

    def test_short_frame(self):
        short = base64.b64encode(b"\x01" * 100).decode()
        with self.assertRaisesRegex(screen.ScreenError, "100 bytes"):
            screen.decode_frame(short)

    def test_not_base64(self):
        with self.assertRaisesRegex(screen.ScreenError, "base64"):
            screen.decode_frame("not base64 !!")

    def test_whitespace_and_extra_bytes(self):
        raw = base64.b64decode(frame({(0, 0): (1, 2, 3)})) + b"\xff" * 9
        rgb = screen.decode_frame(base64.b64encode(raw).decode() + "\n")
        self.assertEqual(len(rgb), screen.FRAME_BYTES)
        self.assertEqual(rgb[:3], b"\x03\x02\x01")


class Reader(unittest.TestCase):
    def setUp(self):
        self.calls = 0
        self.now = 1000.0

    def reader(self, answer):
        async def fetch():
            self.calls += 1
            return await answer() if asyncio.iscoroutinefunction(answer) else answer
        return screen.ScreenReader(fetch, clock=lambda: self.now)

    def assert_safe(self, err):
        self.assertNotIn(KEY, str(err))
        self.assertNotIn("bar.example", str(err))

    def test_ok_and_cache(self):
        r = self.reader((200, frame()))
        first = run(r.png())
        self.assertEqual(run(r.png()), first)
        self.assertEqual(self.calls, 1)
        self.now += 1.0
        run(r.png())
        self.assertEqual(self.calls, 2)

    def test_viewers_share_one_read(self):
        async def slow():
            await asyncio.sleep(0.05)
            return 200, frame()
        r = self.reader(slow)

        async def three():
            return await asyncio.gather(r.png(), r.png(), r.png())
        pngs = run(three())
        self.assertEqual(self.calls, 1)
        self.assertEqual(len(set(pngs)), 1)

    def test_http_401(self):
        r = self.reader((401, '{"error":"Unauthorized"}'))
        with self.assertRaisesRegex(screen.ScreenError, "401") as cm:
            run(r.png())
        self.assert_safe(cm.exception)
        with self.assertRaises(screen.ScreenError):  # cached for a second: no second read
            run(r.png())
        self.assertEqual(self.calls, 1)

    def test_other_status(self):
        with self.assertRaisesRegex(screen.ScreenError, "HTTP 503"):
            run(self.reader((503, "")).png())

    def test_timeout(self):
        async def hang():
            await asyncio.sleep(10)
        old = screen.TIMEOUT_SECONDS
        screen.TIMEOUT_SECONDS = 0.05
        try:
            with self.assertRaisesRegex(screen.ScreenError, "didn't answer") as cm:
                run(self.reader(hang).png())
        finally:
            screen.TIMEOUT_SECONDS = old
        self.assert_safe(cm.exception)

    def test_connection_error_hides_host(self):
        async def refuse():
            raise OSError(f"Cannot connect to host bar.example:80 key={KEY}")
        with self.assertRaisesRegex(screen.ScreenError, "OSError") as cm:
            run(self.reader(refuse).png())
        self.assert_safe(cm.exception)

    def test_bad_body(self):
        with self.assertRaisesRegex(screen.ScreenError, "base64"):
            run(self.reader((200, "<html>")).png())


if __name__ == "__main__":
    unittest.main()
