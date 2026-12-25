#!/usr/bin/env python3
"""Makes the pictures of the animation in linux_apps_setup_wizard.sh from photos.

Every photo is scaled to a few sizes. A character cell of the terminal shows two pixels on top of each other (a half
block with one colour for the upper and one for the lower half), with a palette of 64 colours per picture. The script
scales the stored sizes further down to whatever fits the right half of the screen. Every picture is gzip-compressed +
base64-encoded and written into the script between the BEGIN/END WIZARD ART lines.

    python3 tools/render_wizard_art.py --source NAME=photo.jpg[@x0,y0,x1,y1] [--source ...] [--update linux_apps_setup_wizard.sh]

The photos must be square (or cut square with the optional @x0,y0,x1,y1 box). Needs Python 3 and Pillow (only to render;
the script itself needs nothing extra).
"""
import argparse
import base64
import gzip
import re
import sys

from PIL import Image

ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"   # one letter per palette colour (64)
# stored sizes: a picture n pixels wide and high is n columns x n/2 rows of the terminal
SIZES = (40, 64, 84, 104)


def xterm_colors():
    """The 240 colours of the 256-colour palette that are not the 16 system colours (their number -> RGB)."""
    levels = (0, 95, 135, 175, 215, 255)
    cols = {16 + 36 * r + 6 * g + b: (levels[r], levels[g], levels[b]) for r in range(6) for g in range(6) for b in range(6)}
    cols.update({232 + i: (8 + 10 * i,) * 3 for i in range(24)})
    return cols


XTERM = xterm_colors()


def nearest_xterm(rgb):
    """The closest of the 240 colours (only used by terminals that have 256 colours but no true colour)."""
    return min(XTERM, key=lambda i: sum((a - b) ** 2 for a, b in zip(XTERM[i], rgb)))


def render_size(photo, n, dither):
    small = photo.resize((n, n), Image.LANCZOS)
    q = small.quantize(colors=64, method=Image.Quantize.MEDIANCUT,
                       dither=Image.Dither.FLOYDSTEINBERG if dither else Image.Dither.NONE)
    flat = q.getpalette()
    data = q.tobytes()                                             # one palette number per pixel
    used = sorted(set(data))
    remap = {old: new for new, old in enumerate(used)}
    palette = [tuple(flat[3 * i:3 * i + 3]) for i in used]
    pixels = [remap[v] for v in data]
    return palette, [pixels[y * n:(y + 1) * n] for y in range(n)]


def pack(n, palette, rows):
    """Text: 'columns rows pictures colours', one line per colour ('R G B 256-colour-number'), then the pixel rows."""
    lines = [f"{n} {n // 2} 1 {len(palette)}"]
    lines += [f"{r} {g} {b} {nearest_xterm((r, g, b))}" for r, g, b in palette]
    lines += ["".join(ALPHABET[v] for v in row) for row in rows]
    return ("\n".join(lines) + "\n").encode()


def encode(raw):
    b = base64.b64encode(gzip.compress(raw, 9, mtime=0)).decode()
    return "\n".join(b[i:i + 100] for i in range(0, len(b), 100))


BEGIN = "# BEGIN WIZARD ART (written by tools/render_wizard_art.py, do not edit by hand)"
END = "# END WIZARD ART"


def block(names, packed):
    out = [BEGIN, "wizard_art_data() {    # wizard_art_data <picture number> <size>: gzip + base64", "    case $1:$2 in"]
    for (i, n), raw in packed.items():
        out += [f"        {i}:{n}) cat <<'EOF'   # {names[i]}, {n} x {n} pixels", encode(raw), "EOF", "            ;;"]
    out += ["    esac", "}", f"WIZARD_ART_NAMES=({' '.join(names)})", f"WIZARD_ART_SIZES=({' '.join(map(str, SIZES))})   # smallest first", END]
    return "\n".join(out) + "\n"


def write_preview(path, n, palette, rows):
    img = Image.new("RGB", (n, n))
    img.putdata([palette[v] for row in rows for v in row])
    img.resize((n * 4, n * 4), Image.NEAREST).save(path)


def load_photo(spec):
    """'NAME=path[@x0,y0,x1,y1]'  ->  (name, square RGB image)"""
    name, _, path = spec.partition("=")
    box = None
    if "@" in path:
        path, _, b = path.partition("@")
        box = tuple(int(v) for v in b.split(","))
    img = Image.open(path).convert("RGB")
    if box:
        img = img.crop(box)
    if img.size[0] != img.size[1]:
        sys.exit(f"{name}: the photo must be square (use @x0,y0,x1,y1 to cut it), it is {img.size}")
    return name, img


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", action="append", required=True, metavar="NAME=PHOTO[@BOX]", help="a photo, repeat for every picture")
    ap.add_argument("--dither", action="store_true", help="dither the colours (bigger, noisier, smoother gradients)")
    ap.add_argument("--preview", metavar="PNG", help="save the biggest size of every picture side by side as a PNG")
    ap.add_argument("--update", metavar="SCRIPT", help="write the pictures into this script")
    a = ap.parse_args()
    photos = [load_photo(s) for s in a.source]
    names = [n for n, _ in photos]
    packed = {}
    previews = []
    for i, (name, photo) in enumerate(photos):
        for n in SIZES:
            palette, rows = render_size(photo, n, a.dither)
            raw = pack(n, palette, rows)
            packed[(i, n)] = raw
            print(f"{name} {n}x{n // 2}: {len(palette)} colours, {len(raw)} bytes raw, {len(encode(raw))} bytes encoded", file=sys.stderr)
            if n == SIZES[-1]:
                previews.append((palette, rows))
    if a.preview:
        sheet = Image.new("RGB", (SIZES[-1] * 4 * len(previews), SIZES[-1] * 4))
        for k, (palette, rows) in enumerate(previews):
            write_preview(a.preview + f".{k}.png", SIZES[-1], palette, rows)
            sheet.paste(Image.open(a.preview + f".{k}.png"), (k * SIZES[-1] * 4, 0))
        sheet.save(a.preview)
    if a.update:
        with open(a.update, encoding="utf-8") as f:
            text = f.read()
        pat = re.compile(re.escape(BEGIN) + r".*?" + re.escape(END) + r"\n", re.S)
        if not pat.search(text):
            sys.exit("markers not found in " + a.update)
        with open(a.update, "w", encoding="utf-8") as f:
            f.write(pat.sub(lambda m: block(names, packed), text))


if __name__ == "__main__":
    main()
