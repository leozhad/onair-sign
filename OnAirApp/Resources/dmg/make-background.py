"""Draws the installer window's background: On Air's colours, an arrow from the app to the
Applications folder, and one line telling you to drag it. Original artwork.

    python3 make-background.py        writes background.png (660 x 420) and background@2x.png

Needs Pillow. The PNGs are checked in, so a release doesn't need it.
"""
import os

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 660, 420
# Where make-dmg.sh puts the icons (their centres), so the arrow runs between them.
APP_X, APPS_X, ICON_Y = 180, 480, 210

NAVY = (14, 16, 28)
ORANGE = (255, 153, 0)
LILAC = (204, 153, 204)
PERIWINKLE = (153, 153, 255)
TEXT = (232, 226, 240)
DIM = (150, 146, 170)


def font(size, bold=False):
    for path in ["/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/Helvetica.ttc"]:
        try:
            f = ImageFont.truetype(path, size)
            if bold:
                try:
                    f.set_variation_by_name("Bold")
                except Exception:
                    pass
            return f
        except OSError:
            continue
    return ImageFont.load_default()


def draw(scale):
    img = Image.new("RGB", (W * scale, H * scale), NAVY)
    d = ImageDraw.Draw(img)
    s = lambda v: int(round(v * scale))

    # Frame: a bar along the top that bends down the left side, and coloured blocks.
    d.rounded_rectangle([s(-40), s(18), s(250), s(46)], radius=s(14), fill=ORANGE)
    d.rectangle([s(258), s(18), s(320), s(46)], fill=PERIWINKLE)
    d.rounded_rectangle([s(328), s(18), s(W + 40), s(46)], radius=s(14), fill=LILAC)
    d.rounded_rectangle([s(-40), s(H - 46), s(380), s(H - 18)], radius=s(14), fill=LILAC)
    d.rectangle([s(388), s(H - 46), s(450), s(H - 18)], fill=ORANGE)
    d.rounded_rectangle([s(458), s(H - 46), s(W + 40), s(H - 18)], radius=s(14), fill=PERIWINKLE)

    # Title.
    d.text((s(W / 2), s(86)), "On Air", font=font(s(30), bold=True), fill=TEXT, anchor="mm")
    d.text((s(W / 2), s(116)), "Drag On Air to Applications, then open it from there.",
           font=font(s(14)), fill=DIM, anchor="mm")

    # The arrow between the icons, in dashes, with a solid head.
    x0, x1, y = APP_X + 62, APPS_X - 72, ICON_Y - 8
    x = x0
    while x < x1 - 18:
        d.rounded_rectangle([s(x), s(y - 3), s(min(x + 14, x1 - 18)), s(y + 3)], radius=s(3), fill=ORANGE)
        x += 22
    d.polygon([(s(x1 - 18), s(y - 12)), (s(x1 + 4), s(y)), (s(x1 - 18), s(y + 12))], fill=ORANGE)

    # A footnote.
    d.text((s(W / 2), s(H - 82)), "Once it's open, On Air lives in the menu bar.     github.com/leozhad/onair-sign",
           font=font(s(11)), fill=DIM, anchor="mm")
    return img


for scale, name in [(1, "background.png"), (2, "background@2x.png")]:
    draw(scale).save(os.path.join(HERE, name), optimize=True)
print("Saved background.png and background@2x.png in", HERE)
