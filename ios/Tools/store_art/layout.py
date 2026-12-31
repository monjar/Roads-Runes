# /// script
# requires-python = ">=3.11"
# dependencies = ["shapely>=2", "numpy", "opencv-python-headless", "svgelements"]
# ///
"""The board for the App Store's header and search pictures: a made-up town on Tabletop's tiles.

    uv run ios/Tools/store_art/layout.py OUT.json

Writes flat shapes with a bottom, a top and a colour; render.py stands them up in Blender.
The town is invented, so the pictures need no map credit (Apple allows no (c) in them).
The pieces are the app's own: the logo, and icons from game-icons.net (CC BY 3.0, credited in the app).
"""
import json, math, pathlib, random, re, sys

import cv2
import numpy as np
from shapely import affinity
from shapely.geometry import LineString, MultiPolygon, Point, Polygon, box
from shapely.ops import unary_union

IOS = pathlib.Path(__file__).resolve().parents[2]
ICONS = IOS / "Packages/RoadsAndRunesCore/Sources/RoadsAndRunesArt/GameIcons.swift"
LOGO = IOS / "RoadsAndRunes/Resources/Assets.xcassets/Logo.imageset/logo.png"
rng = random.Random(16)

# As HexBoard.swift: parts of a tile's radius, which is 1 here.
GAP, BLUE_GAP, BLUE, TABLE = 0.010, 0.020, -0.21, -0.32
# Rows go away from the camera. (row, first column, last column) of the ridden tiles.
RIDDEN = {(0, q) for q in (-3, -2, -1, 0, 1, 2)} | {(1, q) for q in (-3, -1, 0, 1, 2)} | {(-1, q) for q in (-1, 0, 1, 3)} | {(2, q) for q in (0, 1, 3)} | {(-2, 2), (3, -3), (-1, -4), (1, 4)}

out = []


def polys(g):
    if g.is_empty: return []
    gs = g.geoms if hasattr(g, "geoms") else [g]
    return [p for p in gs if p.geom_type == "Polygon" and p.area > 2e-4]


def add(g, z0, z1, color, **more):
    for p in polys(g):
        out.append({"rings": [[list(c) for c in r.coords[:-1]] for r in (p.exterior, *p.interiors)], "z0": z0, "z1": z1, "color": color, **more})


def whole(g):
    """Without the slivers a tile's edge or a bent lane cuts off a house."""
    return unary_union([p for p in polys(g) if p.area > .010 and not p.buffer(-.032).is_empty])


def hexagon(row, col, size):
    x, y = math.sqrt(3) * (col + (row % 2) / 2), 1.5 * row
    h = Polygon([(x + math.sin(k * math.pi / 3), y + math.cos(k * math.pi / 3)) for k in range(6)])
    return h.buffer(-(1 - size) * math.sqrt(3) / 2 - 0.03, join_style=2).buffer(0.03, quad_segs=5)


def curve(points, n=24):
    """A smooth line through points."""
    p = np.array([points[0], *points, points[-1]], float); line = []
    for i in range(1, len(p) - 2):
        a, b, c, d = p[i - 1:i + 3]
        for t in np.linspace(0, 1, n, endpoint=False):
            line.append(.5 * ((2 * b) + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t**2 + (3 * b - a - 3 * c + d) * t**3))
    return LineString([*line, p[-1]])


# --- the town -------------------------------------------------------------
river = curve([(-9, 3.4), (-5.5, 2.3), (-3.2, 2.5), (-1.2, 1.55), (.9, 1.95), (2.9, 1.2), (4.3, -.4), (6.2, -1.3), (9, -3.4)]).buffer(.36)
route = curve([(-9, -1.0), (-5.6, -.1), (-3.7, .05), (-2.2, -.72), (-.2, -.80), (1.6, -.62), (2.9, -.25), (3.5, .75), (4.6, 1.55), (9, 3.4)])
main = [route, curve([(-1.9, -6), (-1.55, -2), (-1.75, 0), (-1.2, 1.6), (-1.6, 3.2), (-1.2, 7)]), curve([(-9, 1.0), (-5, 1.25), (-2.6, 1.25), (-.2, .85), (1.4, .75), (2.6, .2), (4.2, .75), (9, .4)]),
        curve([(2.4, -6), (2.0, -2), (2.35, 0), (1.9, 1.6), (2.4, 3.5), (2.2, 7)])]
parks = unary_union([Point(-3.5, -.55).buffer(.62), Point(.25, 1.35).buffer(.42), Point(4.1, 1.45).buffer(.5), Point(1.0, -1.35).buffer(.55), Point(-5.2, .55).buffer(.5), Point(.9, 2.95).buffer(.6)]).difference(river.buffer(.05))
# Clear ground for the pieces, so nothing stands in a house.
PIECES = {  # x, y, height, turn
    "wizard": (-.12, -.50, 2.0), "wyvern": (2.12, .02, 1.42), "chest": (-2.12, -.42, 1.02), "scroll": (-4.75, .62, 1.0), "raven": (4.95, .95, 1.0)}
clear = unary_union([affinity.scale(Point(x, y).buffer(1), h * (.62 if n == "wizard" else .40), .30) for n, (x, y, h) in PIECES.items()])

lanes = []
for i in range(-40, 41):
    k = i * .62
    lanes.append(curve([(k + .25 * math.sin(k * 2 + y) + .10 * y, y) for y in np.arange(-7, 8, 1.4)], 6))
    lanes.append(curve([(x, k * .9 + .16 * math.sin(k * 3 + x * .8) - .06 * x) for x in np.arange(-10, 11, 1.6)], 6))
small = unary_union([l.buffer(.028) for l in lanes]).difference(river.buffer(.04)).difference(parks.buffer(-.02))
paths = unary_union([l.buffer(.014) for l in lanes[::3]]).intersection(parks)
big = unary_union([l.buffer(.062) for l in main]); big_edge = unary_union([l.buffer(.078) for l in main] + [route.buffer(.115)])
red = route.buffer(.060, cap_style=2); red_edge = route.buffer(.098, cap_style=2)

ground = box(-10, -7, 10, 7).difference(unary_union([small, big_edge, river.buffer(.07), parks])).difference(clear).difference(route.buffer(.17))
houses = []
for block in polys(ground):
    block = block.buffer(-.022)
    for b in polys(block):
        x0, y0, x1, y1 = b.bounds
        nx, ny = max(1, round((x1 - x0) / .25)), max(1, round((y1 - y0) / .25))
        for i in range(nx):
            for j in range(ny):
                if rng.random() < .20: continue
                cell = box(x0 + (x1 - x0) * i / nx, y0 + (y1 - y0) * j / ny, x0 + (x1 - x0) * (i + 1) / nx, y0 + (y1 - y0) * (j + 1) / ny).buffer(-.012, join_style=2)
                for p in polys(whole(cell.intersection(b))):
                    if p.minimum_rotated_rectangle.area < p.area * 1.6: houses.append((p, rng.choice((.05, .06, .08, .10, .14)), rng.choice(("F7E7B4", "F4B9A0", "FFF1D2"))))
trees = []
for park in polys(parks.buffer(-.05)):
    x0, y0, x1, y1 = park.bounds
    for _ in range(int(park.area * 42)):
        p = Point(rng.uniform(x0, x1), rng.uniform(y0, y1))
        if park.contains(p) and not clear.contains(p) and p.distance(paths) > .05 and p.distance(big_edge) > .06 and all(math.dist(p.coords[0], t[:2]) > .11 for t in trees): trees.append((p.x, p.y, rng.uniform(.055, .095)))

# --- the tiles ------------------------------------------------------------
for row in range(-6, 13):
    for col in range(-11, 12):
        if (row, col) in RIDDEN:
            h = hexagon(row, col, 1 - GAP)
            add(h, TABLE, -.055, "AB723A", bevel=.006)
            add(h.difference(river), -.055, 0, "BFE07A")
            add(h.intersection(river), -.055, -.035, "35B6E6", shiny=1)
            add(h.intersection(river.buffer(.03).difference(river)), 0, .004, "FFFDF3")
            add(h.intersection(parks), 0, .003, "8FCB5B")
            add(h.intersection(paths), .003, .006, "F4E7B0")
            add(h.intersection(small), 0, .005, "FFF6D0")
            add(h.intersection(big_edge), -.05, .008, "E08A2B")
            add(h.intersection(big), .008, .012, "FFD23F")
            add(h.intersection(red_edge), .012, .019, "FFFFFF")
            add(h.intersection(red), .019, .026, "F0523D")
            for p, tall, color in houses:
                if p.intersects(h): add(whole(p.intersection(h)), 0, tall, color, group="houses", bevel=.003)
            for x, y, r in trees:
                if h.buffer(-r).contains(Point(x, y)): out.append({"tree": [x, y, r]})
        else:
            h = hexagon(row, col, 1 - BLUE_GAP); c = h.centroid
            add(h, TABLE, BLUE, "3F7FDB", bevel=.012)
            ring = affinity.scale(h, .88, .88).difference(affinity.scale(h, .83, .83))
            add(ring, BLUE, BLUE + .004, "5F99EA")
            star = Polygon([(c.x + math.sin(k * math.pi / 4) * (.44 if k % 2 == 0 else .13), c.y + math.cos(k * math.pi / 4) * (.44 if k % 2 == 0 else .13)) for k in range(8)])
            add(star.difference(Point(c.x, c.y).buffer(.08)), BLUE, BLUE + .004, "5C96E8")


# --- the pieces -----------------------------------------------------------
def traced(mask):
    """A black and white picture's shapes, one unit tall, standing on nought."""
    cs, tree = cv2.findContours(mask, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE)
    g = Polygon()
    for i, c in enumerate(cs):
        if tree[0][i][3] < 0 and len(c) > 20:
            holes = [cs[j][:, 0] for j in range(len(cs)) if tree[0][j][3] == i and len(cs[j]) > 20]
            g = g.union(Polygon(c[:, 0], holes).buffer(0))
    g = g.simplify(.7).buffer(1.2).buffer(-2.4).buffer(1.2)
    x0, y0, x1, y1 = g.bounds; s = 1 / (y1 - y0)
    return affinity.affine_transform(g, [s, 0, 0, -s, -(x0 + x1) / 2 * s, y1 * s])


def icon(name):
    from svgelements import Path
    d = re.search(r"case \.%s: return \"(M[^\"]*)\"" % name, ICONS.read_text()).group(1)
    mask = np.zeros((2048, 2048), np.uint8); lines = []
    for sub in Path(d).as_subpaths():
        lines.append(np.array([[p.x * 4, p.y * 4] for seg in Path(sub) if seg.start is not None for p in (seg.point(t) for t in np.linspace(0, 1, 24))], np.int32))
    cv2.fillPoly(mask, lines, 255)  # even-odd, as the shapes are drawn
    return traced(mask)


logo = cv2.copyMakeBorder(cv2.resize(cv2.imread(str(LOGO), cv2.IMREAD_UNCHANGED)[..., 3], None, fx=2, fy=2, interpolation=cv2.INTER_CUBIC), 40, 40, 40, 40, cv2.BORDER_CONSTANT)
shapes = {n: icon(n) for n in ("wyvern", "chest", "scroll", "raven")} | {"wizard": traced(((logo > 127) * 255).astype(np.uint8))}
LOOK = {"wizard": ("E8432D", "FFFFFF", .040), "chest": ("2B1450", "FFD9A0", .045), "scroll": ("2B1450", "FFD23F", .045), "wyvern": ("2B1450", "FF6B52", .040), "raven": ("2B1450", "FF6B52", .040)}
pieces = []
for name, g in shapes.items():
    x, y, tall = PIECES[name]; ink, rim, wide = LOOK[name]
    card = g.buffer(wide * .9); card = unary_union([Polygon(p.exterior) for p in polys(card)])
    whole = card.buffer(wide)
    pieces.append({"name": name, "at": [x, y], "tall": tall, "ink": ink, "rim": rim, "layers": [[[list(c) for c in r.coords[:-1]] for p in polys(layer) for r in (p.exterior, *p.interiors)] for layer in (whole.simplify(.001), card.simplify(.001), g.simplify(.0008))], "low": whole.bounds[1], "wide": whole.bounds[2] - whole.bounds[0]})

pathlib.Path(sys.argv[1]).write_text(json.dumps({"flat": out, "pieces": pieces}))
print(len(out), "shapes,", len(houses), "houses,", len(trees), "trees,", [(p["name"], round(p["wide"] * p["tall"], 2)) for p in pieces])
