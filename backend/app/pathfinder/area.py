"""Riding round a place, not only through it: "20-30 km around the park".

A lap is a ring inside the place's edge, asked of the roads on its own and measured. Laps
of several sizes are tried both ways round, and the one is kept that comes to the length
wanted in whole laps. It then goes into the ride as points the ride must keep, entered
where the way in meets it and left where the way on does.
"""

from __future__ import annotations

import math
from collections.abc import Sequence
from dataclasses import dataclass

from app.core.geo import destination_point, haversine_m
from app.pathfinder.shape import HOLD, SHAPE, START, WINDING, Node, Point, nearest_index, offset, travelled

# A place the map has no edge for ("around Peckham") is a circle this wide.
NO_EDGE_M = 1100.0
RAYS = 12
# Rings nearer the edge than this share of the way to it fall on the roads outside.
WIDEST, TIGHTEST = 0.9, 0.3
MAX_LAPS = 20
MAX_POINTS = 60


@dataclass(frozen=True)
class Area:
    """A place as the ring round its middle sees it: how far the edge is each way."""

    middle: Point
    reach: tuple[float, ...]  # metres to the edge, clockwise from north, `RAYS` of them
    edge: tuple[Point, ...] = ()

    @classmethod
    def of(cls, middle: Point, outline: Sequence[Point]) -> Area:
        if len(outline) < 4:
            return cls(middle, (NO_EDGE_M,) * RAYS)
        centre = _centroid(outline)
        # A crescent's middle is outside it; then the place's own point is the better one.
        middle = centre if inside(centre, outline) else middle
        reach = tuple(_to_edge(middle, i * 360 / RAYS, outline) for i in range(RAYS))
        return cls(middle, reach, tuple(outline))

    @property
    def lap_m(self) -> float:
        """About how long the widest lap is."""
        corners = [destination_point(*self.middle, i * 360 / RAYS, r) for i, r in enumerate(self.reach)]
        return (
            0.85 * WINDING * sum(haversine_m(*a, *b) for a, b in zip(corners, [*corners[1:], corners[0]], strict=True))
        )

    def ring(self, scale: float, clockwise: bool, turn: int = 0) -> list[Node]:
        """Six points round the middle, `scale` of the way to the edge, and the first again."""
        rays = [(turn + i * 2) % RAYS for i in range(RAYS // 2)]
        rays = rays if clockwise else rays[::-1]
        points = [destination_point(*self.middle, i * 360 / RAYS, scale * self.reach[i]) for i in rays]
        return [Node(*points[0], START), *(Node(*p, SHAPE) for p in points[1:]), Node(*points[0], START)]

    def share_inside(self, coords: Sequence[Sequence[float]]) -> float:
        """How much of a line is in the place, a street's width over its edge included."""
        if not self.edge:
            return 1.0
        step = max(1, len(coords) // 150)
        looked = [(c[1], c[0]) for c in coords[::step]]
        return sum(inside(p, self.edge) or _off_edge(p, self.edge) < 60 for p in looked) / len(looked)


def _centroid(outline: Sequence[Point]) -> Point:
    lat0, lon0 = outline[0]
    area = x = y = 0.0
    for a, b in zip(outline, [*outline[1:], outline[0]], strict=True):
        ax, ay, bx, by = a[1] - lon0, a[0] - lat0, b[1] - lon0, b[0] - lat0
        cross = ax * by - bx * ay
        area, x, y = area + cross, x + (ax + bx) * cross, y + (ay + by) * cross
    if abs(area) < 1e-14:
        return outline[0]
    return lat0 + y / (3 * area), lon0 + x / (3 * area)


def inside(p: Point, outline: Sequence[Point]) -> bool:
    odd = False
    for a, b in zip(outline, [*outline[1:], outline[0]], strict=True):
        if (a[0] > p[0]) != (b[0] > p[0]) and p[1] < (b[1] - a[1]) * (p[0] - a[0]) / (b[0] - a[0]) + a[1]:
            odd = not odd
    return odd


def _to_edge(middle: Point, heading: float, outline: Sequence[Point]) -> float:
    """How far the first edge is that way: beyond a bay in it is not the place any more."""
    furthest = max(haversine_m(*middle, *p) for p in outline)
    step, gone = max(20.0, furthest / 60), 0.0
    while gone < furthest and inside(destination_point(*middle, heading, gone + step), outline):
        gone += step
    return max(gone, step)


def _off_edge(p: Point, outline: Sequence[Point]) -> float:
    from app.world_objects.claims import min_distance_to_path_m

    return min_distance_to_path_m(*p, [*outline, outline[0]])


@dataclass(frozen=True)
class Wanted:
    """Metres to ride there: at least and at most. Or so many laps, whatever they come to."""

    low: float | None = None
    high: float | None = None
    laps: int | None = None

    @property
    def aim(self) -> float | None:
        return (self.low + self.high) / 2 if self.low is not None and self.high is not None else None

    def miss(self, metres: float) -> float:
        """How far outside what was wanted, as a share of it."""
        if self.low is None or self.high is None:
            return 0.0
        off = max(self.low - metres, metres - self.high, 0.0) / max(self.low, 1.0)
        # Within a range the middle of it is a little better than its ends.
        return off + 0.05 * abs(metres - (self.aim or metres)) / max(self.low, 1.0)


def rings(area: Area, wanted: Wanted, longest_m: float, many: bool) -> list[list[Node]]:
    """Laps to try. A long distance in a small place is more laps of it, not a wider one."""
    full = area.lap_m
    if wanted.aim is None:
        scale = min(0.85, longest_m / full)
        scales = [scale, 0.8 * scale] if many else [scale]
    else:
        fewest = max(1, math.ceil(wanted.aim / (WIDEST * full)))
        counts = range(fewest, fewest + (3 if many else 1))
        scales = [s for k in counts if (s := wanted.aim / (k * full)) >= TIGHTEST] or [max(0.1, wanted.aim / full)]
    out = [area.ring(s, way, turn) for turn in ((0, 1) if many else (0,)) for s in scales for way in (True, False)]
    return out[: 12 if many else 2]


def round_and_on(
    lap: Sequence[Sequence[float]],
    wanted: Wanted,
    before: Point,
    after: Point,
    name: str,
    ref: str,
    further_m: float = 0.0,
) -> tuple[list[Node], float, int]:
    """The laps as points to keep: in where `before` is nearest, round, and out where
    `after` is. Also the metres they come to and how many whole laps that is. `further_m`
    begins that much further round, which puts every point somewhere else on the lap."""
    line = [*lap[:-1]] if len(lap) > 2 and lap[0][:2] == lap[-1][:2] else [*lap]
    first, _ = nearest_index(line, before)
    if further_m:
        gone = travelled(line)
        first = nearest_along(gone, (gone[first] + further_m) % (gone[-1] or 1.0))
    line = [*line[first:], *line[:first], line[first]]
    along = travelled(line)
    length = along[-1] or 1.0
    leave, _ = nearest_index(line, after)
    on = along[leave] if leave < len(line) - 1 else 0.0
    if on > 0.8 * length:
        on = 0.0  # out where it came in, rather than nearly all the way round again
    if wanted.laps:
        whole = wanted.laps
    elif wanted.aim is None:
        whole = 1
    else:
        whole = min(range(1, MAX_LAPS + 1), key=lambda k: (wanted.miss(k * length + on), k))
    # Enough points on each lap that the roads between them are the lap's own.
    per = max(3, min(8, MAX_POINTS // (whole + 1), math.ceil(length / 700)))
    marks = [nearest_along(along, length * i / per) for i in range(per)]
    nodes = [
        Node(line[i][1], line[i][0], HOLD, ref, lap=k + 1, says=f"Lap {k + 1} of {whole}: {name}" if n == 0 and whole > 1 else None)
        for k in range(whole)
        for n, i in enumerate(marks)
    ]  # fmt: skip
    tail = [i for i in marks if along[i] < on - 150]
    nodes += [Node(line[i][1], line[i][0], HOLD, ref, lap=whole + 1) for i in [*tail, leave if on else 0]]
    return nodes, whole * length + on, whole


def nearest_along(along: Sequence[float], metres: float) -> int:
    return min(range(len(along)), key=lambda i: abs(along[i] - metres))


def parts_of(
    line: Sequence[Point], before: Point, after: Point | None, wanted: float | None, usual: float
) -> list[list[Point]]:
    """The stretches of a path worth riding between two places: from where it is nearest to
    the one to where it is nearest to the other, or from there either way along it when that
    comes to next to nothing (a loop leaves from where it comes back to)."""
    coords = [[p[1], p[0]] for p in line]
    along = travelled(coords)
    on, _ = nearest_index(coords, before)
    off = nearest_index(coords, after)[0] if after is not None else on
    between = abs(along[off] - along[on])
    if between >= max(1000.0, 0.5 * (wanted or 0.0)):
        part = line[on : off + 1] if off > on else line[off : on + 1][::-1]
        return [_cut(part, wanted) if wanted else [*part]]
    length = min(wanted or usual, along[-1])
    ways = [_cut(line[on:], length), _cut(line[: on + 1][::-1], length)]
    longest = max(_long(way) for way in ways)
    if longest < 0.8 * length:
        # Joined in the middle of a short one: the whole of it, from the nearer end.
        whole = [*line] if on < len(line) - 1 - on else [*line][::-1]
        ways.append(_cut(whole, length))
        longest = _long(ways[-1])
    return [way for way in ways if len(way) > 1 and _long(way) >= 0.6 * longest][:2]


def _long(points: Sequence[Point]) -> float:
    return sum(haversine_m(*a, *b) for a, b in zip(points, points[1:], strict=False))


def _cut(points: Sequence[Point], metres: float) -> list[Point]:
    out, gone = [points[0]], 0.0
    for a, b in zip(points, points[1:], strict=False):
        gone += haversine_m(*a, *b)
        out.append(b)
        if gone >= metres:
            break
    return out


def beside(points: Sequence[Point], side_m: float) -> list[Point]:
    """Points of a line close enough together that the way between them is along it, moved
    `side_m` to one side: a river is followed from its bank."""
    length = _long(points)
    every = max(500.0, length / 24)
    out, gone, due = [], 0.0, 0.0
    pairs = list(zip(points, points[1:], strict=False))
    for a, b in pairs:
        step = haversine_m(*a, *b)
        while step > 0 and due <= gone + step:
            out.append(offset(a, b, (due - gone) / step, side_m))
            due += every
        gone += step
    a, b = pairs[-1]
    return [*out, offset(a, b, 1.0, side_m)]
