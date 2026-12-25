"""The shape of a ride before any road is asked for: an ordered list of points.

A ride goes through the places that were asked for (`MUST`, `STOP`) and, where it has to be
longer than the way between them or come home another way, through points of our own
(`SHAPE`). Those mean nothing to the rider, so they may be moved, scaled or dropped until
the length is right. `HOLD` points are ours too, but they are what was asked for: a lap of
a park, a tile a quest wants. They stay where they are. Everything here is arithmetic; `search.py` asks the roads.
"""

from __future__ import annotations

import math
from collections.abc import Sequence
from dataclasses import dataclass, replace

from app.core.geo import destination_point, haversine_m

START, MUST, STOP, SHAPE, HOLD, END = "start", "must", "stop", "shape", "hold", "end"
# A point of a path or river that is to be ridden along: kept, but moved onto the road there.
ALONG = "along"
# Roads wind: a ride through points is about this much longer than the lines between them.
WINDING = 1.3

Point = tuple[float, float]  # (lat, lon)


@dataclass(frozen=True)
class Node:
    lat: float
    lon: float
    role: str
    # What it is: a pin's id, or a discovery's.
    ref: str | None = None
    # Which lap of a place it is on, from 1, and what to say there ("Lap 2 of 3: ...").
    lap: int = 0
    says: str | None = None

    @property
    def point(self) -> Point:
        return self.lat, self.lon

    @property
    def quiet(self) -> bool:
        """A point of ours with nothing to say to the rider."""
        return self.role in (SHAPE, ALONG) or (self.role == HOLD and self.says is None)


def crow_m(nodes: Sequence[Node]) -> float:
    return sum(haversine_m(*a.point, *b.point) for a, b in zip(nodes, nodes[1:], strict=False) if not held(a, b))


def held(a: Node, b: Node) -> bool:
    """A leg that is part of what was asked for: it is not ours to push about."""
    return a.role in (HOLD, ALONG) and b.role == a.role and a.ref == b.ref


def offset(a: Point, b: Point, along: float, metres: float) -> Point:
    """`along` the line from a to b (0 to 1), then `metres` to its left (right if negative)."""
    scale = math.cos(math.radians((a[0] + b[0]) / 2)) * 111_320.0
    bx, by = (b[1] - a[1]) * scale, (b[0] - a[0]) * 110_540.0
    length = math.hypot(bx, by) or 1.0
    x, y = bx * along - by / length * metres, by * along + bx / length * metres
    return a[0] + y / 110_540.0, a[1] + x / scale


def ring(start: Point, target_m: float, heading: float, squash: float = 1.0) -> list[Node]:
    """A loop that sets off on `heading` and comes home: four corners, the start one of them.

    `squash` below 1 makes it long and narrow in the direction of the heading.
    """
    # The diagonals of a rhombus: along the heading, and across it.
    side = target_m / WINDING / 4
    half_along = side / math.hypot(1.0, squash)
    half_across = half_along * squash
    centre = destination_point(*start, heading, half_along)
    corners = [
        destination_point(*centre, heading - 90, half_across),
        destination_point(*start, heading, 2 * half_along),
        destination_point(*centre, heading + 90, half_across),
    ]
    return [Node(*start, START), *(Node(*c, SHAPE) for c in corners), Node(*start, END)]


def bulge(nodes: Sequence[Node], leg: int, extra_m: float, side: int) -> list[Node]:
    """One leg pushed out to `side` (+1 left, -1 right) so the ride is `extra_m` longer."""
    a, b = nodes[leg], nodes[leg + 1]
    direct = haversine_m(*a.point, *b.point)
    longer = direct + extra_m
    if direct < 50:
        # Out from where it stands and back: a ring of its own.
        inner = ring(a.point, longer * WINDING, 90.0 * side)[1:-1]
    elif longer < 1.8 * direct:
        height = math.sqrt(longer * longer - direct * direct) / 2
        inner = [Node(*offset(a.point, b.point, 0.5, side * height), SHAPE)]
    else:
        # A single point far out makes a spike; two make a way round.
        height = (longer - direct) / 2
        inner = [Node(*offset(a.point, b.point, along, side * height), SHAPE) for along in (0.0, 1.0)]
    return [*nodes[: leg + 1], *inner, *nodes[leg + 1 :]]


def spread(nodes: Sequence[Node], extra_m: float, side: int) -> list[Node]:
    """Every leg pushed out a little, each by its share of the length, all to one side:
    on a loop that is a wider loop, and on a way there and back two different ways."""
    legs = zip(nodes, nodes[1:], strict=False)
    lengths = [0.0 if held(a, b) else haversine_m(*a.point, *b.point) for a, b in legs]
    total = sum(lengths) or 1.0
    out = list(nodes)
    for leg in reversed(range(len(lengths))):
        if lengths[leg] > 300:
            out = bulge(out, leg, extra_m * lengths[leg] / total, side)
    return out


def turned(nodes: Sequence[Node]) -> int:
    """+1 when a loop runs clockwise, so that its outside is on the left; -1 the other way."""
    lat0 = nodes[0].lat
    scale = math.cos(math.radians(lat0))
    pts = [((n.lon - nodes[0].lon) * scale, n.lat - lat0) for n in nodes]
    area = sum(x1 * y2 - x2 * y1 for (x1, y1), (x2, y2) in zip(pts, pts[1:], strict=False))
    return -1 if area > 0 else 1


def scaled(nodes: Sequence[Node], factor: float) -> list[Node]:
    """The same shape, larger or smaller. Only our own points move, each towards or away
    from the line between the fixed points on either side of it."""
    out = list(nodes)
    fixed = [i for i, n in enumerate(nodes) if n.role != SHAPE]
    for left, right in zip(fixed, fixed[1:], strict=False):
        if right - left < 2:
            continue
        a, b = nodes[left], nodes[right]
        for i in range(left + 1, right):
            n = nodes[i]
            foot = _foot(n.point, a.point, b.point)
            out[i] = replace(n, lat=foot[0] + (n.lat - foot[0]) * factor, lon=foot[1] + (n.lon - foot[1]) * factor)
    return out


def _foot(p: Point, a: Point, b: Point) -> Point:
    """The point of the segment a–b nearest to p."""
    scale = math.cos(math.radians(a[0]))
    ax, ay, bx, by = a[1] * scale, a[0], b[1] * scale, b[0]
    dx, dy = bx - ax, by - ay
    length = dx * dx + dy * dy
    if length < 1e-12:
        return a
    t = max(0.0, min(1.0, ((p[1] * scale - ax) * dx + (p[0] - ay) * dy) / length))
    return ay + dy * t, (ax + dx * t) / scale


def travelled(coords: Sequence[Sequence[float]]) -> list[float]:
    out = [0.0]
    for a, b in zip(coords, coords[1:], strict=False):
        out.append(out[-1] + haversine_m(a[1], a[0], b[1], b[0]))
    return out


def nearest_index(coords: Sequence[Sequence[float]], point: Point, first: int = 0) -> tuple[int, float]:
    """Where a line passes closest to a point, looking from `first` on, and how close."""
    best, index = float("inf"), first
    scale = math.cos(math.radians(point[0]))
    for i in range(first, len(coords)):
        d = ((coords[i][0] - point[1]) * scale) ** 2 + (coords[i][1] - point[0]) ** 2
        if d < best:
            best, index = d, i
    return index, haversine_m(*point, coords[index][1], coords[index][0])


def positions(coords: Sequence[Sequence[float]], nodes: Sequence[Node]) -> list[int]:
    """The coordinate at which a line passes each node, in order: where two nodes are the
    same place (a loop's start and end) or a road is ridden twice, order decides."""
    out: list[int] = []
    first = 0
    for i, node in enumerate(nodes):
        if i == 0:
            index = 0
        elif i == len(nodes) - 1:
            index = len(coords) - 1
        else:
            index, off = nearest_index(coords, node.point, first)
            # The first pass that is about as close as the closest one.
            for k in range(first, index):
                if haversine_m(*node.point, coords[k][1], coords[k][0]) <= off + 15:
                    index = k
                    break
        out.append(index)
        first = index
    return out


def spur_base(coords: Sequence[Sequence[float]], at: int, near_m: float = 12.0) -> tuple[int, int]:
    """How far the line runs back along itself on either side of `at`: (from, to) are the
    coordinates where the way in and the way out part. Equal when there is no spur."""
    left, right = at, at
    while left > 0 and right < len(coords) - 1:
        a, b = coords[left - 1], coords[right + 1]
        if haversine_m(a[1], a[0], b[1], b[0]) > near_m:
            # Points along the same road need not fall in the same places: step the
            # shorter side on its own as long as it stays on the other's line.
            if haversine_m(a[1], a[0], coords[right][1], coords[right][0]) <= near_m:
                left -= 1
                continue
            if haversine_m(b[1], b[0], coords[left][1], coords[left][0]) <= near_m:
                right += 1
                continue
            break
        left, right = left - 1, right + 1
    return left, right


def along_line(coords: Sequence[Sequence[float]], every_m: float, clear: Sequence[Point] = ()) -> list[Node]:
    """Points on a ridden line that hold a new ride to it, none close to `clear`."""
    total = travelled(coords)
    out: list[Node] = []
    wanted = every_m
    for i, done in enumerate(total):
        if done < wanted or total[-1] - done < every_m / 2:
            continue
        point = (coords[i][1], coords[i][0])
        if all(haversine_m(*point, *c) > min(400.0, every_m / 3) for c in clear):
            out.append(Node(*point, SHAPE))
            wanted = done + every_m
    return out


def insert_along(
    nodes: Sequence[Node], coords: Sequence[Sequence[float]], new: Sequence[Node], where: Sequence[int] | None = None
) -> list[Node]:
    """`new` nodes put where the ridden line passes nearest to each, or at the coordinates
    `where` says, the rest kept in order."""
    at = positions(coords, nodes)
    keyed = [(position, 1, i, node) for i, (position, node) in enumerate(zip(at, nodes, strict=True))]
    keyed[0] = (-1, 0, 0, nodes[0])
    keyed[-1] = (len(coords), 2, len(nodes), nodes[-1])
    for i, node in enumerate(new):
        index = where[i] if where is not None else nearest_index(coords, node.point)[0]
        keyed.append((index, 1, len(nodes) + i, node))
    return [node for *_, node in sorted(keyed, key=lambda k: k[:3])]
