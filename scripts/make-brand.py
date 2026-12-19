#!/usr/bin/env python3
"""Draws the Snow Day mark and writes the tvOS icon, Top Shelf images and docs/brand previews.

The idea: "snow" is what an untuned TV shows, and a snow day is a day at home with the games. The mark is a
pixel snowflake; the dots around it are TV snow in the eight console colours.

Run from the repo root:  python3 scripts/make-brand.py   (needs Pillow)
"""
import json, os, random
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONT = os.path.join(ROOT, "App/Resources/Fonts/PressStart2P-Regular.ttf")
ASSETS = os.path.join(ROOT, "App/Resources/Assets.xcassets")
BRAND = os.path.join(ASSETS, "App Icon & Top Shelf Image.brandassets")
DOCS = os.path.join(ROOT, "docs/brand")

NIGHT = (10, 12, 24)
ICE = (240, 246, 255)
SHADOW = (240, 108, 168)
ACCENTS = [(255, 107, 111), (240, 108, 168), (169, 194, 63), (245, 197, 66),
           (123, 164, 247), (197, 203, 211), (47, 191, 143), (157, 147, 245)]

FLAKE = [
    "......X......",
    "...X..X..X...",
    "....X.X.X....",
    ".X...XXX...X.",
    "..X..XXX..X..",
    "...XXXXXXX...",
    "XXXXXXXXXXXXX",
    "...XXXXXXX...",
    "..X..XXX..X..",
    ".X...XXX...X.",
    "....X.X.X....",
    "...X..X..X...",
    "......X......",
]


def flake(draw, cx, cy, cell, colour, shadow=None):
    n = len(FLAKE)
    x0, y0 = cx - n * cell // 2, cy - n * cell // 2
    for layer, tint, offset in ((0, shadow, max(1, cell // 3)), (1, colour, 0)):
        if tint is None:
            continue
        for r, row in enumerate(FLAKE):
            for c, ch in enumerate(row):
                if ch == "X":
                    x, y = x0 + c * cell + offset, y0 + r * cell + offset
                    draw.rectangle([x, y, x + cell - 1, y + cell - 1], fill=tint)


def snow(draw, w, h, cell, count, seed, keep_clear=None):
    rng = random.Random(seed)
    for _ in range(count):
        x = rng.randrange(0, w // cell) * cell
        y = rng.randrange(0, h // cell) * cell
        if keep_clear and keep_clear[0] <= x <= keep_clear[2] and keep_clear[1] <= y <= keep_clear[3]:
            continue
        colour = rng.choice(ACCENTS) if rng.random() < 0.55 else (70, 78, 110)
        draw.rectangle([x, y, x + cell - 1, y + cell - 1], fill=colour)


def wordmark(draw, cx, y, size, colour):
    font = ImageFont.truetype(FONT, size)
    text = "SNOW DAY"
    w = draw.textlength(text, font=font)
    draw.text((cx - w / 2, y), text, font=font, fill=colour)


def icon_layers(w, h):
    """Back: night sky and TV snow. Front: the flake and the name, on transparency, for the parallax effect."""
    cell = max(2, h // 60)
    back = Image.new("RGB", (w, h), NIGHT)
    snow(ImageDraw.Draw(back), w, h, cell * 2, 190, seed=7, keep_clear=(w * 0.27, h * 0.08, w * 0.73, h * 0.92))
    front = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(front)
    flake_cell = h // 24
    flake(d, w // 2, int(h * 0.40), flake_cell, ICE, SHADOW)
    wordmark(d, w // 2, int(h * 0.76), h // 11, ICE)
    return back, front


def banner(w, h):
    img = Image.new("RGB", (w, h), NIGHT)
    d = ImageDraw.Draw(img)
    cell = h // 90
    snow(d, w, h, cell * 2, 420, seed=11, keep_clear=(w * 0.18, h * 0.2, w * 0.82, h * 0.8))
    flake_cell = h // 30
    flake(d, int(w * 0.30), h // 2, flake_cell, ICE, SHADOW)
    font = ImageFont.truetype(FONT, h // 8)
    d.text((int(w * 0.42), h // 2 - h // 16), "SNOW DAY", font=font, fill=ICE)
    return img


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


INFO = {"author": "xcode", "version": 1}


def stack(name, sizes):
    base = os.path.join(BRAND, name + ".imagestack")
    write_json(os.path.join(base, "Contents.json"),
               {"info": INFO, "layers": [{"filename": "Front.imagestacklayer"}, {"filename": "Back.imagestacklayer"}]})
    for layer in ("Front", "Back"):
        layer_dir = os.path.join(base, layer + ".imagestacklayer")
        write_json(os.path.join(layer_dir, "Contents.json"), {"info": INFO})
        images = []
        for scale, (w, h) in sizes.items():
            back, front = icon_layers(w, h)
            file = f"{layer.lower()}{'' if scale == '1x' else '@' + scale}.png"
            img = front if layer == "Front" else back
            os.makedirs(os.path.join(layer_dir, "Content.imageset"), exist_ok=True)
            img.save(os.path.join(layer_dir, "Content.imageset", file))
            images.append({"filename": file, "idiom": "tv", "scale": scale})
        write_json(os.path.join(layer_dir, "Content.imageset", "Contents.json"), {"images": images, "info": INFO})


def imageset(name, sizes):
    base = os.path.join(BRAND, name + ".imageset")
    images = []
    for scale, (w, h) in sizes.items():
        file = f"banner{'' if scale == '1x' else '@' + scale}.png"
        os.makedirs(base, exist_ok=True)
        banner(w, h).save(os.path.join(base, file))
        images.append({"filename": file, "idiom": "tv", "scale": scale})
    write_json(os.path.join(base, "Contents.json"), {"images": images, "info": INFO})


def svg():
    cell = 16
    n = len(FLAKE)
    rects = []
    for tint, offset in (("#F06CA8", 5), ("#F0F6FF", 0)):
        for r, row in enumerate(FLAKE):
            for c, ch in enumerate(row):
                if ch == "X":
                    rects.append(f'<rect x="{c * cell + offset + 8}" y="{r * cell + offset + 8}" width="{cell}" height="{cell}" fill="{tint}"/>')
    size = n * cell + 24
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {size} {size}" role="img" aria-label="Snow Day">'
            f'<rect width="{size}" height="{size}" fill="#0A0C18"/>' + "".join(rects) + "</svg>\n")


def main():
    write_json(os.path.join(ASSETS, "Contents.json"), {"info": INFO})
    write_json(os.path.join(BRAND, "Contents.json"), {"info": INFO, "assets": [
        {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
        {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
    ]})
    stack("App Icon", {"1x": (400, 240), "2x": (800, 480)})
    stack("App Icon - App Store", {"1x": (1280, 768)})
    imageset("Top Shelf Image", {"1x": (1920, 720), "2x": (3840, 1440)})
    imageset("Top Shelf Image Wide", {"1x": (2320, 720), "2x": (4640, 1440)})
    os.makedirs(DOCS, exist_ok=True)
    back, front = icon_layers(1280, 768)
    flat = back.convert("RGBA")
    flat.alpha_composite(front)
    flat.convert("RGB").save(os.path.join(DOCS, "icon.png"))
    banner(1920, 720).save(os.path.join(DOCS, "banner.png"))
    with open(os.path.join(DOCS, "mark.svg"), "w") as f:
        f.write(svg())
    print("brand assets written")


if __name__ == "__main__":
    main()
