#!/usr/bin/env python3
"""Send any image, GIF or video to a BUSY Bar's 72x16 front screen.

1. Loads the file (images, animated GIF/WebP/APNG, or video through ffmpeg).
2. Asks Claude on Amazon Bedrock where to crop, so the subject stays big and
   readable. Credentials come from On Air's IAM Roles Anywhere setup (a role that
   can only call Bedrock); see README.md. Use --no-ai or --box to skip the model.
3. Shrinks every frame to 72x16 and, for motion, encodes BUSY's .anim format
   with the firmware's own encoder (vendor/seq2anim.py).
4. Writes an LED-style preview, then uploads and shows it (skip with --dry-run).
"""
from __future__ import annotations

import argparse
import io
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

from PIL import Image, ImageDraw, ImageEnhance, ImageSequence

HERE = Path(__file__).resolve().parent
# IAM Roles Anywhere files: On Air's own setup (Settings > Calendar > Set Up), else this
# tool's older folder. BUSYBAR_AWS_DIR picks another folder.
ONAIR_AWS = Path.home() / "Library" / "Application Support" / "On Air" / "AWS"
LEGACY_AWS = Path.home() / ".config" / "busybar-push"
CONF = Path(os.environ["BUSYBAR_AWS_DIR"]).expanduser() if os.environ.get("BUSYBAR_AWS_DIR") else (
    ONAIR_AWS if (ONAIR_AWS / "aws.json").exists() else LEGACY_AWS)
HELPER = CONF / "aws_signing_helper" if (CONF / "aws_signing_helper").exists() else HERE / "bin" / "aws_signing_helper"
SCREEN_W, SCREEN_H = 72, 16
ASPECT = SCREEN_W / SCREEN_H
VIDEO_EXT = {".mp4", ".mov", ".m4v", ".webm", ".mkv", ".avi"}
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff", ".gif", ".apng"}
WORK_MAX = 1280      # longest side kept while working, to bound memory
SAMPLE_MAX = 1024    # longest side of frames sent to the model


@dataclass
class Plan:
    mode: str            # "crop" fills the screen, "fit" letterboxes
    box: tuple[int, int, int, int]   # x, y, w, h in working-frame pixels
    source: str          # "ai", "manual" or "heuristic"
    reason: str = ""


def log(msg: str) -> None:
    print(msg, file=sys.stderr)


# ---------- loading ----------

def _shrink(im: Image.Image) -> Image.Image:
    im = im.convert("RGBA")
    bg = Image.new("RGBA", im.size, (0, 0, 0, 255))
    im = Image.alpha_composite(bg, im).convert("RGB")
    if max(im.size) > WORK_MAX:
        im.thumbnail((WORK_MAX, WORK_MAX), Image.Resampling.LANCZOS)
    return im


def load_frames(path: Path, fps: int, max_secs: float, start: float) -> tuple[list[Image.Image], bool]:
    """Return (frames, is_motion). Motion frames are resampled to a steady fps."""
    ext = path.suffix.lower()
    if ext in VIDEO_EXT:
        if not shutil.which("ffmpeg"):
            sys.exit("ffmpeg is needed for video files (brew install ffmpeg).")
        with tempfile.TemporaryDirectory(prefix="busybar-video-") as tmp:
            cmd = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-ss", str(start), "-t", str(max_secs),
                   "-i", str(path), "-vf", f"fps={fps},scale='min({WORK_MAX},iw)':-2", f"{tmp}/%05d.png"]
            subprocess.run(cmd, check=True, timeout=300)
            frames = [_shrink(Image.open(p)) for p in sorted(Path(tmp).glob("*.png"))]
        if not frames:
            sys.exit("ffmpeg returned no frames; check --start and the file.")
        return frames, len(frames) > 1

    im = Image.open(path)
    if getattr(im, "n_frames", 1) <= 1:
        return [_shrink(im)], False

    src, durs = [], []
    for fr in ImageSequence.Iterator(im):
        src.append(_shrink(fr.copy()))
        durs.append(max(int(fr.info.get("duration", 100) or 100), 20))
    total = min(sum(durs), int(max_secs * 1000))
    count = max(1, round(total / 1000 * fps))
    out, edges, acc = [], [], 0
    for d in durs:
        acc += d
        edges.append(acc)
    j = 0
    for i in range(count):
        t = i * 1000 / fps
        while j < len(edges) - 1 and t >= edges[j]:
            j += 1
        out.append(src[j])
    return out, True


# ---------- framing ----------

def fix_box(x: float, y: float, w: float, h: float, fw: int, fh: int, mode: str) -> tuple[int, int, int, int]:
    w = min(max(w, 1), fw)
    h = min(max(h, 1), fh)
    if mode == "crop":
        cx, cy = x + w / 2, y + h / 2
        if w / h < ASPECT:
            w = h * ASPECT
        else:
            h = w / ASPECT
        if w > fw:
            w, h = fw, fw / ASPECT
        if h > fh:
            h, w = fh, fh * ASPECT
        x, y = cx - w / 2, cy - h / 2
    x = min(max(x, 0), fw - w)
    y = min(max(y, 0), fh - h)
    return round(x), round(y), max(1, round(w)), max(1, round(h))


def heuristic_plan(fw: int, fh: int, mode: str) -> Plan:
    if mode == "auto":
        mode = "crop" if fw / fh >= 1.5 else "fit"
    box = fix_box(0, 0, fw, fh, fw, fh, mode)
    return Plan(mode, box, "heuristic", "centered (no model used)")


DEFAULT_REGION = "us-west-2"
DEFAULT_MODEL = "us.anthropic.claude-haiku-4-5-20251001-v1:0"


def _bedrock(profile: str | None = None):
    """Bedrock client from an AWS CLI profile (any sign-in the CLI supports, such as SSO),
    or by default from IAM Roles Anywhere with the Bedrock-only role."""
    cfg = json.loads((CONF / "aws.json").read_text()) if (CONF / "aws.json").exists() else {}
    region, model = cfg.get("Region", DEFAULT_REGION), cfg.get("ModelId", DEFAULT_MODEL)
    import boto3
    if profile:
        return boto3.Session(profile_name=profile).client("bedrock-runtime", region_name=region), model
    if not cfg:
        raise RuntimeError(f"no {CONF / 'aws.json'}: set up Roles Anywhere, or pass --aws-profile")
    cmd = [str(HELPER), "credential-process",
           "--certificate", str(CONF / "cert.pem"), "--private-key", str(CONF / "key.pem"),
           "--trust-anchor-arn", cfg["TrustAnchorArn"], "--profile-arn", cfg["ProfileArn"],
           "--role-arn", cfg["RoleArn"]]
    res = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    if res.returncode:
        raise RuntimeError(f"aws_signing_helper failed: {res.stderr.strip()[-300:]}")
    cr = json.loads(res.stdout)
    client = boto3.client("bedrock-runtime", region_name=region,
                          aws_access_key_id=cr["AccessKeyId"], aws_secret_access_key=cr["SecretAccessKey"],
                          aws_session_token=cr["SessionToken"])
    return client, model


def _png(im: Image.Image) -> dict:
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return {"image": {"format": "png", "source": {"bytes": buf.getvalue()}}}


def _grid(im: Image.Image) -> Image.Image:
    """Copy of the frame with a labelled 10% grid, so the model can read off coordinates."""
    g = im.convert("RGB").copy()
    d = ImageDraw.Draw(g)
    w, h = g.size
    for k in range(1, 10):
        x, y = round(w * k / 10), round(h * k / 10)
        d.line([(x, 0), (x, h)], fill=(255, 0, 255), width=1)
        d.line([(0, y), (w, y)], fill=(255, 0, 255), width=1)
        d.text((x + 2, 2), str(x), fill=(255, 0, 255))
        d.text((2, y + 2), str(y), fill=(255, 0, 255))
    return g


def _ask(client, model: str, content: list) -> dict:
    messages = [{"role": "user", "content": content}]
    try:
        resp = client.converse(modelId=model, messages=messages, inferenceConfig={"maxTokens": 300, "temperature": 0})
    except Exception as e:  # newer models choose their own temperature and refuse the setting
        if "temperature" not in str(e).lower():
            raise
        resp = client.converse(modelId=model, messages=messages, inferenceConfig={"maxTokens": 300})
    text = "".join(c.get("text", "") for c in resp["output"]["message"]["content"])
    m = re.search(r"\{.*\}", text, re.S)
    if not m:
        raise ValueError(f"model gave no JSON: {text[:200]!r}")
    return json.loads(m.group(0))


def plan_from_subject(sx: float, sy: float, sw: float, sh: float, fw: int, fh: int, mode: str) -> Plan:
    """Frame a subject box: fill the screen with a 4.5:1 crop around it when the
    picture is big enough, otherwise shrink the subject to fit with black bars."""
    m = 0.06 * max(sw, sh)
    x0, y0 = max(0, sx - m), max(0, sy - m)
    x1, y1 = min(fw, sx + sw + m), min(fh, sy + sh + m)
    sw, sh = max(1, x1 - x0), max(1, y1 - y0)
    cw, ch = (sw, sw / ASPECT) if sw / sh >= ASPECT else (sh * ASPECT, sh)
    if mode == "crop" or (mode == "auto" and cw <= fw and ch <= fh):
        return Plan("crop", fix_box(x0 + sw / 2 - cw / 2, y0 + sh / 2 - ch / 2, cw, ch, fw, fh, "crop"), "ai")
    return Plan("fit", fix_box(x0, y0, sw, sh, fw, fh, "fit"), "ai")


def ai_plan(frames: list[Image.Image], mode: str, hint: str, profile: str | None = None) -> Plan:
    """Ask the model for a tight box around what matters, on up to 3 frames, and union them."""
    fw, fh = frames[0].size
    picks = sorted({0, len(frames) // 2, len(frames) - 1})
    scale = min(1.0, SAMPLE_MAX / max(fw, fh))
    sw, sh = max(1, round(fw * scale)), max(1, round(fh * scale))
    client, model = _bedrock(profile)
    boxes = []
    for i in picks:
        s = frames[i].resize((sw, sh), Image.Resampling.LANCZOS)
        prompt = (
            f"The first image is {sw} x {sh} pixels; the second is the same with a magenta pixel grid. "
            "Give a tight box around the essential content a viewer must see "
            "(text, logo, face or main object)."
            + (f" The user says: {hint}." if hint else "")
            + ' Reply with JSON only: {"x": int, "y": int, "w": int, "h": int}'
        )
        d = _ask(client, model, [_png(s), _png(_grid(s)), {"text": prompt}])
        boxes.append([float(d["x"]), float(d["y"]), float(d["x"]) + float(d["w"]), float(d["y"]) + float(d["h"])])
    x0, y0 = min(b[0] for b in boxes) / scale, min(b[1] for b in boxes) / scale
    x1, y1 = max(b[2] for b in boxes) / scale, max(b[3] for b in boxes) / scale
    plan = plan_from_subject(x0, y0, x1 - x0, y1 - y0, fw, fh, mode)
    plan.reason = f"subject box {round(x0)},{round(y0)},{round(x1 - x0)},{round(y1 - y0)} from {len(picks)} frame(s)"
    return plan


# ---------- rendering ----------

def render(frame: Image.Image, plan: Plan, boost: float) -> Image.Image:
    x, y, w, h = plan.box
    region = frame.crop((x, y, x + w, y + h))
    if plan.mode == "crop":
        out = region.resize((SCREEN_W, SCREEN_H), Image.Resampling.LANCZOS)
    else:
        s = min(SCREEN_W / w, SCREEN_H / h)
        nw, nh = max(1, round(w * s)), max(1, round(h * s))
        out = Image.new("RGB", (SCREEN_W, SCREEN_H))
        out.paste(region.resize((nw, nh), Image.Resampling.LANCZOS), ((SCREEN_W - nw) // 2, (SCREEN_H - nh) // 2))
    if boost != 1.0:
        out = ImageEnhance.Contrast(ImageEnhance.Color(out).enhance(boost)).enhance(1 + (boost - 1) / 2)
    return out


def led_preview(im: Image.Image, cell: int = 12) -> Image.Image:
    big = Image.new("RGB", (SCREEN_W * cell, SCREEN_H * cell), (5, 5, 5))
    d = ImageDraw.Draw(big)
    px = im.load()
    for yy in range(SCREEN_H):
        for xx in range(SCREEN_W):
            r, g, b = px[xx, yy]
            c = (r, g, b) if r + g + b > 24 else (20, 20, 20)
            d.rounded_rectangle([xx * cell + 1, yy * cell + 1, xx * cell + cell - 2, yy * cell + cell - 2], 2, fill=c)
    return big


def encode_anim(frames: list[Image.Image], fps: int, dest: Path) -> None:
    sys.path.insert(0, str(HERE / "vendor"))
    from seq2anim import BSBAnimConverter  # BUSY's own encoder, pinned in vendor/SOURCE.txt
    with tempfile.TemporaryDirectory(prefix="busybar-anim-") as tmp:
        for i, fr in enumerate(frames):
            fr.save(Path(tmp) / f"{i}.png")
        (Path(tmp) / "meta.json").write_text(json.dumps({"fps": fps, "color_mode": "rgb888", "sections": []}))
        info = BSBAnimConverter().convert_dir(Path(tmp), dest)
    log(f"anim: {len(frames)} frames -> {info.frame_cnt} stored, {dest.stat().st_size} bytes")


# ---------- device ----------

def access_key(cli: str | None) -> str | None:
    if cli:
        return cli
    if os.environ.get("BUSYBAR_TOKEN"):
        return os.environ["BUSYBAR_TOKEN"]
    res = subprocess.run(["security", "find-generic-password", "-s", "busybar-access-key", "-w"],
                         capture_output=True, text=True)
    return res.stdout.strip() or None if res.returncode == 0 else None


def push(host: str, token: str | None, app: str, fname: str, data: bytes, motion: bool,
         loop: bool, priority: int, seconds: int | None, transport=None) -> None:
    from busylib import BusyBar, types
    bb = BusyBar(host, token=token, transport=transport) if transport else BusyBar(host, token=token)
    bb.assets_upload(application_name=app, filename=fname, data=data)
    common = {"id": "pushed", "path": fname, "x": 0, "y": 0, "timeout": seconds}
    elem = types.AnimationElement(loop=loop, **common) if motion else types.ImageElement(**common)
    bb.display_draw(types.DisplayElements(application_name=app, priority=priority, elements=[elem]),
                    clear_before_draw=True)


# ---------- main ----------

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("file", type=Path)
    ap.add_argument("--bar", default=os.environ.get("BUSYBAR_HOST", "10.0.4.20"),
                    help="BUSY Bar address (default 10.0.4.20, the USB link; or set BUSYBAR_HOST)")
    ap.add_argument("--hint", default="", help='what to keep, e.g. "the logo on the left"')
    ap.add_argument("--mode", choices=["auto", "crop", "fit"], default="auto",
                    help="crop fills the screen, fit letterboxes, auto lets the model pick")
    ap.add_argument("--box", help="manual crop box x,y,w,h in the source pixels (skips the model)")
    ap.add_argument("--no-ai", action="store_true", help="center the crop without calling the model")
    ap.add_argument("--aws-profile", default=os.environ.get("BUSYBAR_AWS_PROFILE") or None,
                    help="use this AWS CLI profile for Bedrock instead of IAM Roles Anywhere")
    ap.add_argument("--fps", type=int, default=15)
    ap.add_argument("--max-secs", type=float, default=10.0, help="longest clip to keep")
    ap.add_argument("--start", type=float, default=0.0, help="video start time in seconds")
    ap.add_argument("--boost", type=float, default=1.2, help="color and contrast boost for LEDs (1 = off)")
    ap.add_argument("--app", default="onair", help="BUSY application name the asset belongs to")
    ap.add_argument("--name", help="asset file name (default: input file name)")
    ap.add_argument("--priority", type=int, default=50)
    ap.add_argument("--seconds", type=int, help="how long to show it (default: until replaced)")
    ap.add_argument("--no-loop", action="store_true", help="play an animation once")
    ap.add_argument("--token", help="BUSY Bar access key (better: Keychain item busybar-access-key)")
    ap.add_argument("--out", type=Path, default=Path.home() / ".cache" / "busybar-push" / "out")
    ap.add_argument("--dry-run", action="store_true", help="make the files and preview, do not upload")
    ap.add_argument("--open", action="store_true", help="open the preview when done")
    a = ap.parse_args(argv)

    if not a.file.is_file():
        sys.exit(f"not a file: {a.file}")
    if a.file.suffix.lower() not in IMAGE_EXT | VIDEO_EXT:
        sys.exit(f"unsupported type {a.file.suffix}; use an image, GIF or video")

    src_w, src_h = Image.open(a.file).size if a.file.suffix.lower() in IMAGE_EXT else (None, None)
    frames, motion = load_frames(a.file, a.fps, a.max_secs, a.start)
    fw, fh = frames[0].size
    log(f"loaded {len(frames)} frame(s) at {fw}x{fh}{' (motion)' if motion else ''}")

    if a.box:
        x, y, w, h = (float(v) for v in a.box.split(","))
        k = fw / src_w if src_w else 1.0
        mode = "fit" if a.mode == "fit" else "crop"
        plan = Plan(mode, fix_box(x * k, y * k, w * k, h * k, fw, fh, mode), "manual")
    elif a.no_ai:
        plan = heuristic_plan(fw, fh, a.mode)
    else:
        try:
            plan = ai_plan(frames, a.mode, a.hint, a.aws_profile)
        except Exception as exc:  # keep going without the model
            log(f"model step failed ({exc}); using a centered crop")
            plan = heuristic_plan(fw, fh, a.mode)
    log(f"framing: {plan.mode} box={plan.box} by {plan.source}{' - ' + plan.reason if plan.reason else ''}")

    small = [render(f, plan, a.boost) for f in frames]
    a.out.mkdir(parents=True, exist_ok=True)
    stem = re.sub(r"[^A-Za-z0-9_-]+", "-", a.name or a.file.stem).strip("-")[:40] or "pushed"
    if motion:
        asset = a.out / f"{stem}.anim"
        encode_anim(small, a.fps, asset)
        preview = a.out / f"{stem}.preview.gif"
        leds = [led_preview(s) for s in small]
        leds[0].save(preview, save_all=True, append_images=leds[1:], duration=round(1000 / a.fps), loop=0)
    else:
        asset = a.out / f"{stem}.png"
        small[0].save(asset)
        preview = a.out / f"{stem}.preview.png"
        led_preview(small[0]).save(preview)
    (a.out / f"{stem}.plan.json").write_text(json.dumps(plan.__dict__, indent=2))
    print(f"asset:   {asset}\npreview: {preview}")
    if a.open:
        subprocess.run(["open", str(preview)])

    if a.dry_run:
        return 0
    push(a.bar, access_key(a.token), a.app, asset.name, asset.read_bytes(), motion,
         not a.no_loop, a.priority, a.seconds)
    print(f"shown on {a.bar} as {a.app}/{asset.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
