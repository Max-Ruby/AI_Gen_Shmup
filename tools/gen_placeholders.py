#!/usr/bin/env python3
"""Bake placeholder pixel-art sprites (rects / circles / triangles only).

No LÖVE and no art skills required: PIL polygon + ellipse fills are flat
(non-antialiased), so every output pixel is exactly one palette entry -- safe
for `setDefaultFilter(nearest, nearest)` integer scaling.

Outputs
  assets/sprites/<name>.png        one PNG per animation frame
  assets/sprites/sheet.png         fixed 16x16 cell sheet, row-major frames
  assets/sprites/sheet.json        cell coordinates consumed by src/art.lua
  assets/palette.json              palette + index-stable names
"""
import json, os
from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets")
SPRY = os.path.join(OUT, "sprites")
CELL = 16  # fixed cell size; art.lua reads this from sheet.json, never hardcodes

# 8-colour palette, index-stable: swap these hex values to recolour the whole game.
PAL = {
    "white":   (255, 255, 255, 255),
    "red":     (224,  64,  64, 255),
    "orange":  (248, 160,  32, 255),
    "yellow":  (248, 224,  64, 255),
    "cyan":    ( 64, 208, 240, 255),
    "magenta": (224,  96, 208, 255),
    "green":   ( 96, 224,  96, 255),
    "blue":    ( 64,  96, 240, 255),
    "ink":     ( 16,  16,  24, 255),
    "clear":   (  0,   0,   0,   0),
}

def canvas(w=CELL, h=CELL):
    img = Image.new("RGBA", (w, h), PAL["clear"])
    return img, ImageDraw.Draw(img)

def rect(d, x0, y0, x1, y1, c):            # inclusive bounds
    d.rectangle([x0, y0, x1, y1], fill=c)

def tri(d, pts, c):                             # (x,y) triples, flat fill
    d.polygon(pts, fill=c)

def blob(d, cx, cy, r, c):                        # filled circle via pixel loop
    for y in range(cy - r, cy + r + 1):
        for x in range(cx - r, cx + r + 1):
            if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                d.point((x, y), fill=c)

def ring(d, cx, cy, r, c):                          # hollow circle = explosion frame
    if r < 1:
        return d.point((cx, cy), fill=c)
    for y in range(cy - r - 1, cy + r + 2):
        for x in range(cx - r - 1, cx + r + 2):
            d2 = (x - cx) ** 2 + (y - cy) ** 2
            if (r - 1) ** 2 < d2 <= r * r:
                d.point((x, y), fill=c)


# --- player: nose-up triangle + body, 3 thrust frames -------------------------
def player(frame=0):
    img, d = canvas()
    tri(d, [(8, 1), (2, 13), (13, 13)], PAL["white"])       # hull
    tri(d, [(8, 3), (5, 12), (11, 12)], PAL["cyan"])        # core
    rect(d, 1, 12, 14, 13, PAL["blue"])                     # wings
    if frame:                                             # exhaust plume
        h = 1 + frame
        rect(d, 6, 14, 9, 14 + h, PAL["orange"])
        rect(d, 7, 14, 8, 13 + h, PAL["yellow"])
    return img


# --- enemies: 16x16, two flap frames each ------------------------------------
def enemy_bee(frame=0):
    img, d = canvas()
    blob(d, 8, 8, 5, PAL["yellow"])                        # body
    for bx in (4, 7, 10):                                  # black bands
        rect(d, bx, 4, bx + 1, 12, PAL["ink"])
    wing_y = 3 if frame == 0 else 5                          # wings flap
    tri(d, [(4, 8), (1, wing_y), (7, wing_y)], PAL["white"])
    tri(d, [(12, 8), (9, wing_y), (15, wing_y)], PAL["white"])
    return img


def enemy_butterfly(frame=0):
    img, d = canvas()
    w = 6 if frame == 0 else 4                               # wing spread
    tri(d, [(8, 8), (8 - w, 2), (8 - w, 13)], PAL["magenta"])
    tri(d, [(8, 8), (8 + w, 2), (8 + w, 13)], PAL["magenta"])
    rect(d, 7, 4, 8, 12, PAL["white"])                       # body
    blob(d, 8, 3, 1, PAL["yellow"])
    return img


def enemy_diver(frame=0):                                  # points DOWN: diving
    img, d = canvas()
    tri(d, [(8, 14), (2, 3), (14, 3)], PAL["green"])
    tri(d, [(8, 12), (5, 5), (11, 5)], PAL["ink"])
    s = 1 if frame == 0 else 2                                # speed streaks
    rect(d, 2, 1, 3, 1 + s, PAL["white"])
    rect(d, 12, 1, 13, 1 + s, PAL["white"])
    return img


# --- fx: 6-frame expanding-and-fading explosion ------------------------------
def explosion(frame=0):
    img, d = canvas()
    order = [PAL["white"], PAL["yellow"], PAL["orange"], PAL["red"], PAL["red"], PAL["ink"]]
    r = 2 + frame
    ring(d, 8, 8, r, order[frame])
    if frame < 3:
        ring(d, 8, 8, max(1, r - 2), order[min(frame + 1, 5)])
    if frame == 5:                                             # embers
        for (x, y) in ((3, 4), (12, 5), (5, 12), (11, 11)):
            d.point((x, y), fill=PAL["orange"])
    return img


def bullet():
    img, d = canvas(4, 10)
    rect(d, 1, 2, 2, 8, PAL["white"])
    rect(d, 1, 0, 2, 1, PAL["yellow"])
    return img


def star():
    img, d = canvas(2, 2)
    rect(d, 0, 0, 1, 1, PAL["white"])
    return img


# --- emit: frames + fixed-cell sheet + machine-readable layout ----------------
def emit():
    os.makedirs(SPRY, exist_ok=True)
    frames = {
        "player":    [player(f) for f in range(3)],
        "bee":       [enemy_bee(f) for f in range(2)],
        "butterfly": [enemy_butterfly(f) for f in range(2)],
        "diver":     [enemy_diver(f) for f in range(2)],
        "explosion": [explosion(f) for f in range(6)],
        "bullet":    [bullet()],
        "star":      [star()],
    }
    for name, ims in frames.items():
        for i, im in enumerate(ims):
            im.save(os.path.join(SPRY, f"{name}_{i}.png"))
        ims[0].save(os.path.join(SPRY, f"{name}.png"))   # frame 0 alias, handy for solo use

    names = list(frames)
    cols = max(len(frames[n]) for n in names)
    rows = len(names)
    sheet = Image.new("RGBA", (cols * CELL, rows * CELL), PAL["clear"])
    layout = {"cell": CELL, "cols": cols, "sprites": {}}
    for r, name in enumerate(names):
        layout["sprites"][name] = {"frames": [], "row": r}
        for c, im in enumerate(frames[name]):
            if im.size != (CELL, CELL):                       # pad small sprites
                pad = Image.new("RGBA", (CELL, CELL), PAL["clear"])
                pad.paste(im, ((CELL - im.size[0]) // 2, (CELL - im.size[1]) // 2))
                sheet.paste(pad, (c * CELL, r * CELL))
            else:
                sheet.paste(im, (c * CELL, r * CELL))
            layout["sprites"][name]["frames"].append({"x": c * CELL, "y": r * CELL})
    sheet.save(os.path.join(SPRY, "sheet.png"))
    layout["order"] = names
    with open(os.path.join(SPRY, "sheet.json"), "w") as fh:
        json.dump(layout, fh, indent=1)
    with open(os.path.join(SPRY, "sheet.lua"), "w") as fh:   # art.lua loads this; no JSON parser needed in LÖVE
        fh.write("return " + luaify(layout) + "\n")
    with open(os.path.join(OUT, "palette.json"), "w") as fh:
        json.dump(PAL, fh, indent=1)
    return layout, sheet.size


def luaify(v):
    if isinstance(v, dict):
        return "{" + ", ".join(f"[{luaify(k)}]={luaify(x)}" for k, x in v.items()) + "}"
    if isinstance(v, list):
        return "{" + ", ".join(f"[{i + 1}]={luaify(x)}" for i, x in enumerate(v)) + "}"
    if isinstance(v, str):
        return json.dumps(v)          # "..." quoting is shared by Lua and JSON
    if isinstance(v, bool):
        return "true" if v else "false"
    if v is None:
        return "nil"
    return repr(v) if isinstance(v, float) else str(v)


if __name__ == "__main__":
    layout, size = emit()
    print("sheet", size, "cell", CELL, "sprites", ", ".join(layout["order"]))
