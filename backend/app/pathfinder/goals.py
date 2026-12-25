"""What a creature or a quest asks of a ride, beyond the places on it.

"Explore 3 new tiles near it" is not a place, so a planner that only knows places sends the
rider to the creature and lets it get away. A `Task` is one thing to be done, in any one of
its `ways`; `judge` measures a line of road against it with the same arithmetic that judges
the finished ride (`world_objects/claims.py`, `rides/processing.py`), asking for a little
more than is needed because a ride is never quite its route. The rest of this file finds
points that would do it; `search.py` asks the roads for them.
"""

from __future__ import annotations

import math
import random
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field, replace
from typing import Any

import h3

from app.core.geo import bearing_deg, destination_point, haversine_m
from app.districts.geo import touched_share
from app.exploration.cells import cell_center, cells_in_radius, traverse
from app.pathfinder.shape import HOLD, SHAPE, Node, Point, held
from app.world_objects import claims

TILES, NEW_ROADS, CLIMB, FORM, PASS, EDGE, NOTE = "tiles", "newRoads", "climb", "form", "pass", "edge", "note"
RESOLUTION = 9
SEEN = ("VISITED", "EXPLORED")
# Metres inside a tile that a real ride, wandering a street's width off, will also be in it.
WELL_INSIDE_M = 40.0
# What of a route's climb and new roads a GPS trace can be trusted to find again.
MARGIN = 0.85
CREATURE_REACH_M = 120.0
# Rounder than a ring has to be, for the corners a rider cuts.
RING_FILL = 0.42
# How far a corner of an outline is moved to look for a better street, try after try.
NUDGES_M = (160.0, 130.0, 100.0, 80.0, 60.0, 50.0)


@dataclass(frozen=True)
class Way:
    """One way to do a task."""

    kind: str
    need: float = 1.0
    near: Point | None = None
    within_m: float = 0.0
    # Tiles that count, when only some do; and whether they must be new to the rider.
    cells: frozenset[str] | None = None
    fresh: bool = True
    form: str = ""
    threshold: float = 0.22
    points: tuple[Point, ...] = ()
    # What the rider does there themselves, for what no route can do.
    hint: str = ""

    def counts(self, cell: str, known: dict[str, str]) -> bool:
        if self.cells is not None and cell not in self.cells:
            return False
        if self.fresh and known.get(cell) in SEEN:
            return False
        return self.near is None or haversine_m(*self.near, *cell_center(cell)) <= self.within_m


@dataclass(frozen=True)
class Task:
    name: str
    ways: tuple[Way, ...]
    # A creature has to be met as well as beaten.
    at: Point | None = None
    creature: bool = False
    required: bool = True


@dataclass
class Done:
    task: Task
    way: Way
    got: float
    met: bool
    # How near it comes to where the task is.
    off_m: float = 0.0

    @property
    def by_hand(self) -> bool:
        """Only done if the rider stops and does it: no road does it for them."""
        return self.way.kind == NOTE

    @property
    def progress(self) -> float:
        return 1.0 if self.met else min(0.95, self.got / max(self.way.need, 0.1))


@dataclass
class Line:
    """A route as the judge needs it, worked out once."""

    coords: Sequence[Sequence[float]]
    known: dict[str, str]
    points: list[Point] = field(default_factory=list)
    inside: dict[str, float] = field(default_factory=dict)

    def __post_init__(self) -> None:
        self.points = dense(self.coords)
        self.inside = {c.h3_index: c.distance_inside_m for c in traverse(self.points, RESOLUTION).cells.values()}

    @property
    def new_tiles(self) -> list[str]:
        return [c for c, m in self.inside.items() if m >= WELL_INSIDE_M and self.known.get(c) not in SEEN]


def tiles_told(line: Line, tasks: Sequence[Task]) -> list[str]:
    """The tiles to show on the map: the ones that count for a creature or a quest that
    wants tiles, or every new one."""
    ways = [w for task in tasks for w in task.ways if w.kind == TILES]
    if not ways:
        return line.new_tiles
    return [c for c, m in line.inside.items() if m >= WELL_INSIDE_M and any(w.counts(c, line.known) for w in ways)]


def dense(coords: Sequence[Sequence[float]], every_m: float = 20.0) -> list[Point]:
    """A line with a point at least every `every_m`, as a recorded ride has."""
    out = [(coords[0][1], coords[0][0])] if coords else []
    for a, b in zip(coords, coords[1:], strict=False):
        steps = max(1, math.ceil(haversine_m(a[1], a[0], b[1], b[0]) / every_m))
        out += [(a[1] + (b[1] - a[1]) * i / steps, a[0] + (b[0] - a[0]) * i / steps) for i in range(1, steps + 1)]
    return out


def judge(task: Task, line: Line) -> Done:
    """The best this line does at a task: the first way it satisfies, or the nearest miss."""
    off = min((haversine_m(*task.at, *p) for p in line.points), default=math.inf) if task.at else 0.0
    best: Done | None = None
    for way in task.ways:
        got = _got(way, line)
        met = got >= way.need and off <= CREATURE_REACH_M
        done = Done(task, way, got, met, off)
        if best is None or (met, done.progress) > (best.met, best.progress):
            best = done
        if met:
            break
    assert best is not None
    return best


def does(way: Way, coords: Sequence[Sequence[float]]) -> bool:
    return _got(way, Line(coords, {})) >= way.need


def _got(way: Way, line: Line) -> float:
    if way.kind == NOTE:
        return way.need
    if way.kind == TILES:
        return sum(1 for c, m in line.inside.items() if m >= WELL_INSIDE_M and way.counts(c, line.known))
    if way.kind == NEW_ROADS:
        return MARGIN * sum(m for c, m in line.inside.items() if way.counts(c, line.known))
    if way.kind == PASS:
        return sum(claims.min_distance_to_path_m(*p, line.points) <= way.within_m for p in way.points)
    if way.kind == EDGE:
        return 100 * touched_share(set(line.inside), set(way.cells or ()))
    if way.kind == CLIMB:
        heights = [
            c[2]
            for c in line.coords
            if len(c) > 2 and (way.near is None or haversine_m(*way.near, c[1], c[0]) <= way.within_m)
        ]
        return MARGIN * claims.elevation_gain_m(heights)
    if way.kind == FORM and way.near is not None:
        near = [p for p in line.points if haversine_m(*way.near, *p) <= way.within_m + 100]
        if way.form == "LOOP":
            found = claims.ring(near, way.near, search_radius_m=way.within_m - 30, fill=RING_FILL)
        else:
            # Sparser than a ride's own fixes and the same shape: the match is by far the dearest.
            found = claims.traced(
                line.points[::2], way.near, way.form, threshold=way.threshold, search_radius_m=way.within_m
            )
        return float(found is not None)
    return 0.0


# --- points that would do it ----------------------------------------------------------


def spots(way: Way, known: dict[str, str], start: Point, roads: dict[str, Point]) -> list[Point]:
    """Somewhere to ride for each thing that counts: on a road in it when one is known."""
    if way.kind == PASS:
        return list(way.points)
    if way.kind not in (TILES, NEW_ROADS):
        return []
    if way.cells is not None:
        cells: Iterable[str] = way.cells
    else:
        centre = way.near or start
        # Far enough out to find as much new ground as is wanted.
        reach = way.within_m or (1500 + 150 * way.need if way.kind == TILES else 1500 + 0.6 * way.need)
        cells = cells_in_radius(*centre, min(reach, 15_000.0), RESOLUTION)
    wanted = [c for c in sorted(cells) if way.counts(c, known)]
    if way.kind == NEW_ROADS or way.need > 9:
        # Every third tile is enough to aim at: the way between them is new as well.
        wanted = _apart(wanted)
    return [roads.get(c) or cell_center(c) for c in wanted]


def left_to_pass(way: Way, nodes: Sequence[Node]) -> tuple[list[Point], int]:
    """The things to pass that these places are not already, and how many they are."""
    left = [p for p in way.points if all(haversine_m(*p, *n.point) > way.within_m for n in nodes)]
    return left, len(way.points) - len(left)


def out_of_hand(way: Way, place: Point, rides: Sequence[Any]) -> bool:
    """Whether rides sent to a place all stayed too far from it."""
    sent = [r for r in rides if any(n.point == place for n in r.nodes)]
    return bool(sent) and all(
        claims.min_distance_to_path_m(*place, [(c[1], c[0]) for c in r.coords]) > way.within_m for r in sent
    )


def _apart(cells: list[str]) -> list[str]:
    out: list[str] = []
    near: set[str] = set()
    for cell in cells:
        if cell not in near:
            out.append(cell)
            near.update(h3.grid_disk(cell, 1))
    return out


def how_many(way: Way) -> int:
    """One more than is asked for, so that one with no road through it does not spoil it."""
    if way.kind == NEW_ROADS:
        return max(2, math.ceil(way.need / 800))
    return math.ceil(way.need / 3) + 1 if way.need > 9 else math.ceil(way.need) + (way.kind == TILES)


def tours(fixed: Sequence[Node], places: Sequence[Point], count: int, about: Point, sides: int) -> list[list[Node]]:
    """`fixed` with `count` of the places added where they cost least, once freely and once
    starting off towards each of `sides` headings from `about`."""
    out: list[list[Node]] = []
    for side in range(-1, sides):
        nodes, left = list(fixed), list(places)
        if side >= 0:
            heading = side * 360 / sides
            that_way = [
                p for p in left if abs((bearing_deg(*about, *p) - heading + 180) % 360 - 180) <= 180 / sides + 1
            ]
            if not that_way:
                continue
            first = min(that_way, key=lambda p: haversine_m(*about, *p))
            nodes = _put(nodes, first)[1]
            left.remove(first)
        while left and sum(n.role == HOLD and not n.lap for n in nodes) < count:
            cost, place = min((_put(nodes, p)[0], p) for p in left)
            del cost
            nodes = _put(nodes, place)[1]
            left.remove(place)
        if nodes not in out:
            out.append(nodes)
    return out


def _put(nodes: Sequence[Node], place: Point) -> tuple[float, list[Node]]:
    """A place where it makes the way least longer, and how much longer that is."""
    best = (math.inf, 1)
    for i, (a, b) in enumerate(zip(nodes, nodes[1:], strict=False)):
        if held(a, b) and a.lap:
            continue  # inside a lap of a park
        extra = haversine_m(*a.point, *place) + haversine_m(*place, *b.point) - haversine_m(*a.point, *b.point)
        best = min(best, (extra, i + 1))
    return best[0], [*nodes[: best[1]], Node(*place, HOLD), *nodes[best[1] :]]


def round_the_edge(way: Way, fixed: Sequence[Node]) -> list[list[Node]]:
    """All the way round a district: its edge tiles in order, both ways."""
    middles = [cell_center(c) for c in sorted(way.cells or ())]
    if len(middles) < 3:
        return []
    centre = (sum(p[0] for p in middles) / len(middles), sum(p[1] for p in middles) / len(middles))
    ordered = sorted(middles, key=lambda p: bearing_deg(*centre, *p))
    ordered = ordered[:: max(1, len(ordered) // 14)]
    out = []
    for points in (ordered, ordered[::-1]):
        first = min(range(len(points)), key=lambda i: haversine_m(*fixed[0].point, *points[i]))
        turned = [*points[first:], *points[:first]]
        out.append([fixed[0], *(Node(*p, HOLD) for p in turned), *fixed[1:]])
    return out


def up_and_down(way: Way, fixed: Sequence[Node], lines: Iterable[Sequence[Sequence[float]]]) -> list[list[Node]]:
    """From the lowest road seen near by to the highest, as often as the climb wants."""
    seen = {
        (c[1], c[0]): c[2]
        for line in lines
        for c in line[::3]
        if len(c) > 2 and (way.near is None or haversine_m(*way.near, c[1], c[0]) <= 0.95 * way.within_m)
    }
    if len(seen) < 10:
        return []
    out = []
    tops = sorted(seen, key=lambda p: -seen[p])[:: max(1, len(seen) // 60)][:2]
    for top in tops:
        # Low ground near the top is a climb; low ground far off is a long way round.
        low = max(seen, key=lambda p: (seen[top] - seen[p]) / (400 + haversine_m(*top, *p)))
        rise = MARGIN * (seen[top] - seen[low])
        if rise < 5:
            continue
        times = min(4, math.ceil(way.need / rise))
        at = _put(fixed, low)[1]
        i = next(i for i, n in enumerate(at) if n.role == HOLD and n.point == low)
        climb = [Node(*p, HOLD) for _ in range(times) for p in (low, top)]
        out.append([*at[:i], *climb, *at[i + 1 :]])
    return out


def forms(way: Way, few: bool) -> list[list[Node]]:
    """Outlines of the shape in several sizes and turns round its place, to ask the roads for."""
    from app.routing.rune_rides import shape

    assert way.near is not None
    out = []
    sizes = (1500.0,) if few else (1000.0, 1500.0, 2200.0, 3000.0)
    turns = 3 if few else {"LOOP": 6, "TRIANGLE": 6, "SQUARE": 4}.get(way.form, 6)
    if way.form == "STAR":
        return []  # nobody finds five crossing streets by asking for them
    for outline in sizes:
        for turn in range(turns):
            heading = turn * 360 / turns
            # The shape's middle is its place, so it starts to one side of it.
            back = outline / {"LOOP": 2 * math.pi, "TRIANGLE": 5.2, "SQUARE": 5.7}.get(way.form, 2.9)
            lean = {"TRIANGLE": 30.0, "SQUARE": 45.0}.get(way.form, 0.0)
            start = destination_point(*way.near, (heading + lean + 180) % 360, back)
            points, closed = shape(way.form, start, heading, outline)
            nodes = [Node(*start, SHAPE), *(Node(*p, SHAPE) for p in points)]
            out.append([*nodes, nodes[0]] if closed else nodes)
    return out


def form_miss(coords: Sequence[Sequence[float]], way: Way) -> tuple[bool, float]:
    """Whether a line on its own makes the shape, and how far off it is (lower is better)."""
    assert way.near is not None
    points = dense(coords)
    xy = [complex(*claims.local_xy(*p, *way.near)) for p in points]
    arc = sum(abs(b - a) for a, b in zip(xy, xy[1:], strict=False))
    if arc < 350:
        return False, math.inf
    outside = 5.0 * (max(abs(p) for p in xy) > way.within_m - 30) + 5.0 * (arc > 3900)
    if way.form == "LOOP":
        found = claims.ring(points, way.near, search_radius_m=way.within_m - 30, fill=0.0)
        fill = 1 - found.score if found else 0.0
        return fill >= RING_FILL and not outside, 1 - fill + outside
    closed = claims.CLOSED[way.form]
    even = claims.normalise(claims.resample(xy, closed=closed))
    turns, _ = claims.corners(even, closed=closed)
    score = claims.score_against(even, claims.rune_templates()[way.form], closed=closed)
    limit = 0.95 * claims.tolerance(way.form, way.threshold)
    miss = score / limit + 0.3 * max(0, abs(turns - claims.CORNERS[way.form]) - 1) + outside
    # A little better than it has to be: a ride is never quite its route.
    makes = score <= limit and claims.classify(xy, threshold=limit, only=way.form)
    return bool(makes) and not outside, miss


def nudged(nodes: Sequence[Node], reach_m: float, rng: random.Random) -> list[Node]:
    """The same outline with some of its corners moved to other streets near by."""
    out = list(nodes)
    closed = out[0].point == out[-1].point
    for i in range(len(out) - closed):
        if rng.random() < 0.6:
            lat, lon = destination_point(*out[i].point, rng.random() * 360, rng.random() * reach_m)
            out[i] = replace(out[i], lat=lat, lon=lon)
    if closed:
        out[-1] = out[0]
    return out


def on_roads(lines: Iterable[Sequence[Sequence[float]]]) -> dict[str, Point]:
    """For every tile any of these lines was in, the point of them nearest its middle."""
    best: dict[str, tuple[float, Point]] = {}
    for line in lines:
        for p in dense(line, 40.0):
            cell = h3.latlng_to_cell(*p, RESOLUTION)
            off = haversine_m(*p, *cell_center(cell))
            if cell not in best or off < best[cell][0]:
                best[cell] = (off, p)
    return {cell: p for cell, (_, p) in best.items()}
