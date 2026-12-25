"""Finds rides that come as close as the roads allow to what a plan asks for.

It tries many and keeps few. Each candidate is a list of points (`shape.py`); the roads
between them are asked for, the length is corrected until it is right, and what came back is
measured. Start, finish, checkpoints and loop are musts, true of every candidate. Distance,
stops and surface are wishes: each way of missing one costs something, and the cheapest
rides that are clearly different from each other are what the rider sees.

How many it may try depends on who answers. Our own router takes sixty requests in a
second or two; the public one takes one a second, so there it tries a few.
"""

from __future__ import annotations

import asyncio
import math
import random
import time
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field, replace
from typing import Any

from app.core.activity import is_foot
from app.core.geo import haversine_m
from app.core.logging import get_logger
from app.discoveries.models import Discovery
from app.pathfinder import area, goals, stops
from app.pathfinder.shape import (
    ALONG,
    END,
    HOLD,
    MUST,
    SHAPE,
    START,
    STOP,
    WINDING,
    Node,
    Point,
    along_line,
    bulge,
    crow_m,
    held,
    insert_along,
    nearest_index,
    positions,
    ring,
    scaled,
    spread,
    spur_base,
    travelled,
    turned,
)
from app.pathfinder.state import Pin, PlanState
from app.pathfinder.stops import judge
from app.routing import budget
from app.routing.analysis import cycleway_fraction, surface_composition, surface_kinds, traffic_exposure
from app.routing.custom_models import build_custom_model, strip_internal, valhalla_costing
from app.routing.engine import (
    PROFILE_FOR_BIKE,
    EngineRequest,
    EngineRoute,
    RegionalRouter,
    RoutingEngine,
    RoutingUnavailable,
    downgraded,
)
from app.routing.overlap import covered, exclusion_samples, ridden_twice, similarity
from app.routing.preferences import RoutePreferences

log = get_logger(__name__)

MAX_OPTIONS = 4
# Of the few asks a plan has on the public router, those kept for rides past the stops: two
# rides, each tried a second way.
STOP_CALLS = 4
# Two rides that share more of the road than this are one ride.
SAME_RIDE = 0.65
# How much worse than the best a ride may be and still be offered.
WORSE_BY = 0.9
# Close enough to a wanted distance to say it was met.
DISTANCE_OK = 0.1
# Seconds after which no further round is started; the ones under way are finished.
PATIENCE_S = 3.5
# Streets that make a triangle are rare, and nothing else will do for whoever needs one.
SHAPE_PATIENCE_S = 9.0
LONG_M = 45_000.0
SPUR_MIN_M = 60.0
STOP_REACH_M = 60.0


@dataclass
class Rider:
    """Who rides, and what fills in for whatever the plan leaves open."""

    activity: str
    bike_type: str
    allow_gravel: bool
    allow_trails: bool
    usual: RoutePreferences
    speed_mps: float
    comfortable_km: float
    known: dict[str, str] = field(default_factory=dict)
    seed: int = 0


@dataclass
class Base:
    """The ride being talked about: a change keeps to it wherever it can."""

    coords: list[list[float]]
    stops: list[Discovery] = field(default_factory=list)
    # What changed: the length, or the roads it takes. Neither: something was added.
    resized: bool = False
    rerouted: bool = False
    # Asked for something else entirely: stay off this one.
    unlike: bool = False
    # The same loop the other way round, and only that.
    turned: bool = False


@dataclass
class Found:
    """One ride, measured."""

    nodes: list[Node]
    route: EngineRoute
    prefs: RoutePreferences
    stops: list[Discovery] = field(default_factory=list)
    surface: dict[str, float] = field(default_factory=dict)
    cycleway: float = 0.0
    traffic: float = 0.0
    busy: float = 0.0  # the share on main roads with nothing between the rider and the cars
    twice: float = 0.0
    climb_per_km: float = 0.0
    cost: float = 0.0
    # Metres ridden round each place that was to be ridden round, by its pin.
    around: dict[str, float] = field(default_factory=dict)
    # Metres ridden along each path that was to be ridden along, by its pin.
    along: dict[str, float] = field(default_factory=dict)
    # Which wish of the plan each stop is for, by the stop's id, and how the ride does at them.
    wishes: dict[str, int] = field(default_factory=dict)
    kept: list[stops.Kept] = field(default_factory=list)
    # What the tasks came to on it, and the tiles on it that are new to the rider.
    done: list[goals.Done] = field(default_factory=list)
    new_tiles: list[str] = field(default_factory=list)

    @property
    def coords(self) -> list[list[float]]:
        return self.route.coordinates

    @property
    def metres(self) -> float:
        return self.route.distance_m

    @property
    def shares(self) -> dict[str, float]:
        """What it rides on, in the plan's own words."""
        return {
            "road": max(0.0, 1.0 - self.surface.get("gravel", 0.0) - self.surface.get("trail", 0.0)),
            "bikeLanes": self.cycleway,
            "gravel": self.surface.get("gravel", 0.0),
            "offroad": self.surface.get("trail", 0.0),
        }


@dataclass
class Result:
    options: list[Found]
    target_m: float | None  # the length aimed for: asked for, or this rider's usual
    asked: int = 0  # requests made
    # What was learnt looking for each wish for stops, by its place in the plan.
    notes: dict[int, stops.Note] = field(default_factory=dict)
    floor_m: float = 0.0  # what the plan's own places need, whatever length was asked for
    # No ride because nobody answered, rather than because there is none.
    unanswered: bool = False


def preferences(state: PlanState, rider: Rider, push: float = 0.0) -> RoutePreferences:
    """The plan's wishes as weights for the router. `push` leans on them harder."""
    out = replace(rider.usual)
    asked = state.surface.asked()
    loose = max(asked.get("gravel", -1.0), asked.get("offroad", -1.0))
    if loose == 0:
        out.gravelPreference = 0.0
    elif loose > 0:
        out.gravelPreference = 0.6 + 0.4 * loose + push
    elif "road" in asked:
        out.gravelPreference = 0.05 if asked["road"] >= 0.5 else 0.7 + push
    if "bikeLanes" in asked:
        lanes = asked["bikeLanes"]
        out.cyclewayPreference = 0.0 if lanes == 0 else 0.6 + 0.4 * lanes + push
    if state.quiet is not None:
        out.trafficAversion = state.quiet + (push if state.quiet > 0.5 else 0.0)
    if state.hills is not None:
        out.hillTolerance = state.hills
    if state.scenic is not None:
        out.scenicPreference = state.scenic
    return out.clamp()


class Roads:
    """Asks the router, within what this plan may ask of it."""

    def __init__(self, engine: RoutingEngine, rider: Rider, state: PlanState) -> None:
        self.engine, self.rider = engine, rider
        here = state.begins.point
        # The bike's settings are for rides that say nothing; what is asked for is asked for.
        self.gravel = rider.allow_gravel or bool(state.surface.gravel or state.surface.offroad)
        self.trails = rider.allow_trails or bool(state.surface.offroad)
        self.avoid = [(p.latitude, p.longitude) for a in state.avoid for p in a.points]
        self.around = [(*a.around.point, a.radiusMeters or 900.0) for a in state.avoid if a.around]
        probe = EngineRequest([here, here], "bike", activity=rider.activity)
        self.ours = engine.name in ("graphhopper", "synthetic") or (
            isinstance(engine, RegionalRouter) and engine.bbox is not None and engine.covers(probe)
        )
        self.cap = 72 if self.ours else budget.PLAN_CALLS
        self.asked = 0
        # Asks put by for what is only looked for once there are rides: the stops on them.
        self.put_by = 0
        self.unanswered = False
        self._turns = asyncio.Semaphore(8 if self.ours else 3)
        self.began = time.monotonic()

    @property
    def tired(self) -> bool:
        """Long enough at it that a better ride is not worth a longer wait."""
        return time.monotonic() - self.began > PATIENCE_S

    @property
    def left(self) -> int:
        return max(0, self.cap - self.put_by - self.asked)

    async def ride(self, nodes: list[Node], prefs: RoutePreferences, off: Sequence[Point] = ()) -> Found | None:
        """`off`: points of a line this ride should not go back along."""
        rider = self.rider
        model = build_custom_model(prefs, rider.bike_type, self.gravel, self.trails, rider.activity)
        foot = is_foot(rider.activity)
        last = len(nodes) - 1
        request = EngineRequest(
            points=[n.point for n in nodes],
            profile="foot" if foot else PROFILE_FOR_BIKE.get(rider.bike_type, "hybrid"),
            custom_model=model if self.engine.name == "synthetic" else strip_internal(model),
            costing=valhalla_costing(prefs, rider.bike_type, self.gravel, self.trails, rider.activity),
            activity=rider.activity,
            details=self.ours,
            location_types=[
                "break" if i in (0, last) else "through" if n.quiet else "break_through" for i, n in enumerate(nodes)
            ],
            exclude_points=[*self.avoid, *off],
            exclude_areas=self.around,
            guess=any(n.role == SHAPE for n in nodes),
        )
        async with self._turns:
            for attempt in (request, downgraded(request)):
                if self.left <= 0:
                    return None
                self.asked += 1
                try:
                    routes = await self.engine.route(attempt)
                except RoutingUnavailable as exc:
                    if exc.no_path:
                        continue
                    log.warning("pathfinder_no_answer", error=str(exc)[:200])
                    self.unanswered = True
                    return None
                if routes and len(routes[0].coordinates) > 1:
                    return Found(nodes=nodes, route=routes[0], prefs=prefs)
        return None

    async def rides(self, wanted: Sequence[tuple[list[Node], RoutePreferences]]) -> list[Found | None]:
        return list(await asyncio.gather(*(self.ride(nodes, prefs) for nodes, prefs in wanted[: self.left])))


# --- shapes to try ------------------------------------------------------------------


def musts(state: PlanState) -> list[Node]:
    """Start, checkpoints, destination and, on a loop, home: true of every ride."""
    start = state.begins
    nodes = [Node(*start.point, START, start.id)]
    nodes += [Node(*pin.point, MUST, pin.id) for pin in state.checkpoints]
    if state.destination is not None:
        nodes.append(Node(*state.destination.point, MUST, state.destination.id))
    if state.is_loop:
        nodes.append(Node(*start.point, END, start.id))
    nodes = _by_way_of(nodes, state)
    if not state.is_loop and len(nodes) > 1:
        nodes[-1] = replace(nodes[-1], role=END)
    return nodes


def _by_way_of(nodes: list[Node], state: PlanState) -> list[Node]:
    """`nodes` with the places stops are wanted near ("lunch in Camden") on the way, so that
    the ride is shaped to go there before anybody looks for lunch."""
    in_plan = {n.ref for n in nodes}
    for i, wish in enumerate(state.stops):
        near = wish.at.near if wish.at else None
        if wish.at is None or near is None or near.id in in_plan:
            continue
        refs = [n.ref for n in nodes]
        after, before = (stops.pin_ref(ref, state) for ref in (wish.at.after, wish.at.before))
        first = refs.index(after) + 1 if after in refs[1:] else 1
        last = (
            refs.index(before)
            if before in refs[1:]
            else len(nodes) - 1
            if state.is_loop or state.destination
            else len(nodes)
        )
        spots = range(first, max(first, last) + 1)

        def further(k: int, near: Pin = near, nodes: list[Node] = nodes) -> float:
            there = haversine_m(*nodes[k - 1].point, *near.point)
            if k == len(nodes):
                return there
            return there + haversine_m(*near.point, *nodes[k].point) - haversine_m(*nodes[k - 1].point, *nodes[k].point)

        k = min(spots, key=further)
        nodes = [*nodes[:k], Node(*near.point, HOLD, _near_ref(i)), *nodes[k:]]
    return nodes


def _near_ref(wish: int) -> str:
    return f"near{wish}"


async def ways_round(roads: Roads, state: PlanState, prefs: RoutePreferences, longest_m: float) -> list[list[Node]]:
    """The fixed points of the plan with its places to ride round ridden round, each the
    way that comes nearest to what was asked. More than one list when there is a choice."""
    plain = musts(state)
    pins = {p.id: p for p in state.checkpoints if p.around is not None}
    if not pins:
        return _ways_along([plain], state, longest_m)
    spare = None
    if state.distanceKm and any(p.around and not (p.around.km or p.around.laps) for p in pins.values()):
        # What the whole ride may still spend there, once it has been to every place.
        bare = await roads.ride(plain, prefs)
        spare = state.distanceKm * 1000 - bare.metres if bare else None
    lists = [plain]
    for pin in pins.values():
        assert pin.around is not None
        place = area.Area.of(pin.point, [(c.latitude, c.longitude) for c in pin.around.outline or []])
        if pin.around.km:
            wanted = area.Wanted(pin.around.km * 1000, (pin.around.kmMax or pin.around.km) * 1000)
        elif spare is not None and pin.around.laps is None:
            each = max(spare / len(pins), 0.5 * place.lap_m)
            wanted = area.Wanted(each, each)
        else:
            wanted = area.Wanted(laps=pin.around.laps)
        laps = await _laps(roads, place, wanted, prefs, longest_m)
        if not laps:
            continue
        i = next(i for i, n in enumerate(plain) if n.ref == pin.id)
        before, after = plain[i - 1].point, plain[i + 1].point if i + 1 < len(plain) else plain[i - 1].point
        named = pin.name or "the park"
        rounds = [
            area.round_and_on(lap.coords, wanted, before, after, named, pin.id, further)
            for further in (SHIFTS_M if roads.ours else SHIFTS_M[:1])
            for lap in laps
        ]
        rounds = await _truest(roads, rounds, place, wanted, prefs)
        if len(pins) == 1:
            lists = [_instead(plain, pin.id, nodes) for nodes, _, _ in rounds]
        else:
            lists = [_instead(nodes, pin.id, rounds[0][0]) for nodes in lists]
    return _ways_along(lists, state, longest_m)


# How much further round a lap may begin, to put the points that hold it elsewhere.
SHIFTS_M = (0.0, 90.0, 210.0, 330.0)


async def _truest(
    roads: Roads,
    rounds: list[tuple[list[Node], float, int]],
    place: area.Area,
    wanted: area.Wanted,
    prefs: RoutePreferences,
) -> list[tuple[list[Node], float, int]]:
    """The best few laps as they will be ridden. A point of a lap can land on the wrong side
    of a divided road, and the ride then goes a long way round to come by it properly: the
    same lap held by points a little further along does not."""
    if len(rounds) < 2 or not roads.ours:
        return rounds
    scored = []
    for one, ride in zip(rounds, await roads.rides([(nodes, prefs) for nodes, _, _ in rounds]), strict=False):
        nodes, metres, whole = one
        if ride is None:
            continue
        measure(ride)
        off = wanted.miss(ride.metres) if wanted.aim else abs(ride.metres / (whole * place.lap_m) - 1) / 2
        longer = abs(ride.metres - metres) / max(metres, 1.0)
        scored.append((4 * off + longer + 2 * ride.twice - place.share_inside(ride.coords), one))
    scored.sort(key=lambda s: s[0])
    return [one for score, one in scored if score <= scored[0][0] + 0.8][:3] or rounds[:3]


def _ways_along(lists: list[list[Node]], state: PlanState, longest_m: float) -> list[list[Node]]:
    """The same with the paths and rivers to be ridden along ridden along, whichever way
    along them or side of them there is to choose."""
    for pin in state.checkpoints:
        if pin.follow is None or not pin.follow.line:
            continue
        line = [(c.latitude, c.longitude) for c in pin.follow.line]
        out = []
        for nodes in lists:
            i = next((i for i, n in enumerate(nodes) if n.ref == pin.id), None)
            if i is None or i == 0:
                continue
            before, after = nodes[i - 1].point, nodes[i + 1].point if i + 1 < len(nodes) else None
            wanted = pin.follow.km * 1000 if pin.follow.km else None
            usual = 0.4 * (state.distanceKm * 1000 if state.distanceKm else longest_m)
            for part in area.parts_of(line, before, after, wanted, usual):
                for side in (70.0, -70.0) if pin.follow.water else (0.0,):
                    points = area.beside(part, side)
                    out.append(_instead(nodes, pin.id, [Node(*p, ALONG, pin.id) for p in points]))
        lists = out[:6] or lists
    if not state.is_loop:
        # A ride that only follows a river ends where it leaves it.
        lists = [[*nodes[:-1], replace(nodes[-1], role=END)] if len(nodes) > 1 else nodes for nodes in lists]
    return lists


def _instead(nodes: list[Node], ref: str, laps: list[Node]) -> list[Node]:
    """A place's own point gives way to the laps round it. The ride still ends where it did."""
    i = next(i for i, n in enumerate(nodes) if n.ref == ref)
    return [*nodes[:i], *laps, *nodes[i + 1 :]] if i + 1 < len(nodes) else [*nodes[:i], *laps]


async def _laps(
    roads: Roads, place: area.Area, wanted: area.Wanted, prefs: RoutePreferences, longest_m: float
) -> list[Found]:
    """The best few laps of a place that the roads have, clearly different from each other."""
    tried = [f for f in await roads.rides([(r, prefs) for r in area.rings(place, wanted, longest_m, roads.ours)]) if f]
    again = [(nodes, prefs) for f in tried if (cut := without_spurs(f))[1] > 0.04 * f.metres and (nodes := cut[0])]
    if again and roads.ours:
        tried += [f for f in await roads.rides(again) if f]
    for lap in tried:
        times = range(1, area.MAX_LAPS + 1) if wanted.aim else (1,)
        miss = min(wanted.miss(k * lap.metres) for k in times)
        measure(lap)
        out = 1 - place.share_inside(lap.coords)
        lap.cost = 4 * miss + 3 * lap.twice + 2.5 * out + 1.5 * lap.busy - 0.2 * min(1.0, lap.metres / place.lap_m)
        if not wanted.aim:
            # "A lap of the park" is about as long as the park is round.
            lap.cost += max(0.0, lap.metres / place.lap_m - 1.2)
    return choose(tried, 3)


def open_shapes(state: PlanState, target_m: float, seed: int, count: int) -> list[list[Node]]:
    """Rides with nowhere to be: loops, or one way, off in every direction."""
    start, turn = state.begins.point, seed % 360
    headings = [(turn + i * 360 / count) % 360 for i in range(count)]
    if state.is_loop:
        return [ring(start, target_m, h, squash=1.0 if i % 2 else 0.55) for i, h in enumerate(headings)]
    return [
        [Node(*start, START), replace(ring(start, target_m * WINDING * 1.33, h, 0.3)[2], role=END)] for h in headings
    ]


def shaped(fixed: list[Node], extra_m: float, loop: bool) -> list[list[Node]]:
    """The ways to make the ride between these places `extra_m` longer."""
    legs = [haversine_m(*a.point, *b.point) for a, b in zip(fixed, fixed[1:], strict=False)]
    longest = sorted(range(len(legs)), key=lambda i: -legs[i])
    out: list[list[Node]] = []
    free = [i for i, (a, b) in enumerate(zip(fixed, fixed[1:], strict=False)) if not held(a, b)]
    longest = [i for i in longest if i in free]
    if loop and len(free) == 2:
        # There and back: one half pushed out, then the other, then both.
        out += [bulge(fixed, leg, extra_m, side) for leg in reversed(free) for side in (1, -1)]
        out += [spread(fixed, extra_m, side) for side in (1, -1)]
    elif loop:
        outside = turned(fixed)
        out += [spread(fixed, extra_m, outside)]
        out += [bulge(fixed, leg, extra_m, side) for leg in longest[:3] for side in (outside, -outside)]
    else:
        out += [spread(fixed, extra_m, side) for side in (1, -1)]
        out += [bulge(fixed, leg, extra_m, side) for leg in longest[:3] for side in (1, -1)]
    return out


# How long a stretch of gravel is worth steering a ride to, and how far apart two are two.
STRETCH_M = 300.0
APART_M = 400.0


@dataclass
class Stretch:
    """Loose ground some ride came across, from one end to the other."""

    a: Point
    b: Point
    metres: float

    @property
    def middle(self) -> Point:
        return (self.a[0] + self.b[0]) / 2, (self.a[1] + self.b[1]) / 2


def stretches(found: Iterable[Found], kinds: set[str]) -> list[Stretch]:
    """Every stretch of `kinds` ("gravel", "trail") any of these rides uses, longest first."""
    out: list[Stretch] = []
    for ride in found:
        details, coords = ride.route.details, ride.coords
        along = travelled(coords)
        on = [k in kinds for k in surface_kinds(coords, details.get("surface"), details.get("road_class"))]
        start: int | None = None
        for i, loose in enumerate([*on, False]):
            if loose and start is None:
                start = i
            elif not loose and start is not None:
                # A few metres of kerb or bridge do not end a towpath.
                ahead = next((j for j in range(i, len(on)) if on[j]), None)
                if ahead is not None and along[ahead] - along[i] < 60:
                    continue
                metres = along[i] - along[start]
                if metres >= STRETCH_M:
                    out.append(Stretch((coords[start][1], coords[start][0]), (coords[i][1], coords[i][0]), metres))
                start = None
    kept: list[Stretch] = []
    for s in sorted(out, key=lambda s: -s.metres):
        if all(haversine_m(*s.middle, *k.middle) > APART_M for k in kept):
            kept.append(s)
    return kept


def through(nodes: list[Node], known: list[Stretch]) -> list[Node] | None:
    """These points with each of ours moved to the loose ground nearest it, ridden end to end."""
    out, used, moved = [nodes[0]], set(), False
    for before, node in zip(nodes, nodes[1:], strict=False):
        near = [(haversine_m(*node.point, *s.middle) - s.metres / 2, i) for i, s in enumerate(known) if i not in used]
        reach = 0.6 * max(haversine_m(*before.point, *node.point), 1500.0)
        best = min(near, default=(math.inf, -1))
        if node.role != SHAPE or best[0] > reach:
            out.append(node)
            continue
        used.add(best[1])
        s, moved = known[best[1]], True
        ends = (s.a, s.b) if haversine_m(*out[-1].point, *s.a) <= haversine_m(*out[-1].point, *s.b) else (s.b, s.a)
        out += [Node(*end, SHAPE) for end in ends]
    return out if moved else None


# --- getting the length right -------------------------------------------------------


def without_spurs(found: Found) -> tuple[list[Node], float]:
    """Our own points pulled back to where the ride turned off for them, and how many
    metres of there-and-back that saves. A spur to a café is a visit; to a point of our
    own it is a dead end nobody asked for."""
    at = positions(found.coords, found.nodes)
    along = travelled(found.coords)
    nodes, saved = [], 0.0
    for node, index in zip(found.nodes, at, strict=True):
        if node.role in (SHAPE, ALONG):
            left, right = spur_base(found.coords, index)
            length = along[right] - along[left]
            if length > 2 * SPUR_MIN_M:
                saved += length
                node = replace(node, lat=found.coords[left][1], lon=found.coords[left][0])
        nodes.append(node)
    return nodes, saved


def corrected(found: Found, target_m: float | None, floor_m: float) -> list[Node] | None:
    """The points to try next, or None when this ride is as good as it will get."""
    nodes, saved = without_spurs(found)
    length = found.metres - saved
    if target_m is None or not any(n.role == SHAPE for n in nodes):
        return nodes if saved else None
    off = abs(found.metres - target_m) / target_m
    if off <= 0.04 and saved < 0.04 * found.metres:
        return None
    # The places themselves cost `floor_m`; only the rest of the length can be changed.
    ours = max(length - floor_m, 0.1 * length)
    factor = max(0.35, min(2.2, (target_m - floor_m) / ours))
    return scaled(nodes, factor)


async def settle(roads: Roads, found: list[Found], target_m: float | None, floor_m: float, rounds: int) -> list[Found]:
    """Each ride corrected up to `rounds` times; of its tries, the best one is kept."""

    def miss(f: Found) -> float:
        _, spurs = without_spurs(f)
        off = abs(f.metres - target_m) / target_m if target_m else 0.0
        return off + spurs / max(f.metres, 1.0)

    best = list(found)
    current: list[Found | None] = list(found)
    for turn in range(rounds):
        if turn and roads.tired:
            break
        todo = [(i, nodes) for i, f in enumerate(current) if f and (nodes := corrected(f, target_m, floor_m))]
        if not todo or roads.left <= 0:
            break
        # Four rides are shown: the nearest are worth another try, the rest are not.
        todo = sorted(todo, key=lambda t: miss(best[t[0]]))[: max(4, 8 - 2 * turn)]
        tried = await roads.rides([(nodes, best[i].prefs) for i, nodes in todo])
        current = [None] * len(best)
        for (i, _nodes), again in zip(todo, tried, strict=False):
            if again is None:
                continue
            again.stops, again.wishes = best[i].stops, best[i].wishes
            current[i] = again
            if miss(again) < miss(best[i]):
                best[i] = again
    return best


# --- stops --------------------------------------------------------------------------


def appeal(place: Discovery) -> float:
    """OpenStreetMap has no ratings, only how much somebody bothered to write down."""
    from app.routing.service import _appeal_m

    return _appeal_m(place)


def stops_on(
    found: Found,
    state: PlanState,
    pool: dict[int, list[Discovery]],
    kept: set[Any],
    not_these: set[Any],
    notes: dict[int, stops.Note],
) -> list[stops.Pick]:
    """Places for each wish, near this ride and on the part of it they were wanted on."""
    at, along = positions(found.coords, found.nodes), travelled(found.coords)
    return stops.choose(state, found.nodes, at, found.coords, along, pool, kept, not_these, notes, appeal)


def with_stops(found: Found, picks: list[stops.Pick], state: PlanState) -> list[Node]:
    """The ride by way of its stops. One gives way to nothing but a point of ours that was
    only there to bring the ride near it, or to end it somewhere."""
    picked = {_near_ref(p.wish) for p in picks}
    nodes = [n for n in found.nodes if n.ref not in picked or n.role == END]
    last, picks = nodes[-1], list(picks)
    ends = [p for p in picks if (w := state.stops[p.wish].at) and (w.part == "finish" or w.near)]
    if last.role == END and ends and (last.ref is None or last.ref == _near_ref(ends[-1].wish)):
        final = ends[-1]
        picks.remove(final)
        nodes[-1] = Node(final.place.latitude, final.place.longitude, END, str(final.place.id))
    elif ends and not state.is_loop and state.destination is None and state.stops[ends[-1].wish].at.part == "finish":  # type: ignore[union-attr]
        # The last place of the plan is on the way to where the ride is to finish.
        final = ends[-1]
        picks.remove(final)
        nodes[-1] = replace(last, role=MUST if last.role == END else last.role)
        nodes.append(Node(final.place.latitude, final.place.longitude, END, str(final.place.id)))
    new = [Node(p.place.latitude, p.place.longitude, STOP, str(p.place.id)) for p in picks]
    return insert_along(nodes, found.coords, new, [min(p.index, len(found.coords) - 1) for p in picks])


# --- measuring and choosing ---------------------------------------------------------


def measure(found: Found) -> Found:
    details, coords = found.route.details, found.coords
    found.surface = surface_composition(coords, details.get("surface"), details.get("road_class"))
    lanes = details.get("cycle_lane")
    found.cycleway = cycleway_fraction(coords, details.get("road_class"), details.get("bike_network"), lanes)
    found.traffic = traffic_exposure(coords, details.get("road_class"), lanes)
    found.busy = _busy(coords, details.get("road_class"), lanes)
    found.twice = ridden_twice(_once_round(found))
    for ref in dict.fromkeys(n.ref for n in found.nodes if n.role == ALONG and n.ref):
        on = [i for i, n in zip(positions(coords, found.nodes), found.nodes, strict=True) if n.ref == ref]
        gone = travelled(coords)
        found.along[str(ref)] = gone[on[-1]] - gone[on[0]]
    found.climb_per_km = climb(coords) / max(found.metres / 1000, 0.1)
    return found


def _once_round(found: Found) -> list[list[float]]:
    """The line with one lap of each place on it: a second lap was asked for, and is no
    road ridden twice. Notes how far each place was ridden round on the way."""
    if not any(n.lap for n in found.nodes):
        return found.coords
    at, along = positions(found.coords, found.nodes), travelled(found.coords)
    out, last = [], 0
    found.around = {}
    for ref in dict.fromkeys(n.ref for n in found.nodes if n.lap and n.ref):
        laps = [(i, n.lap) for i, n in zip(at, found.nodes, strict=True) if n.ref == ref and n.lap]
        found.around[str(ref)] = along[laps[-1][0]] - along[laps[0][0]]
        again = next((i for i, lap in laps if lap == 2), None)
        if again is not None:
            out += found.coords[last:again]
            last = laps[-1][0]
    return [*out, *found.coords[last:]]


def climb(coords: list[list[float]]) -> float:
    return sum(max(0.0, b[2] - a[2]) for a, b in zip(coords, coords[1:], strict=False) if len(a) > 2 and len(b) > 2)


def _busy(coords: list[list[float]], roads: Any, lanes: Any) -> float:
    along = travelled(coords)
    beside: set[int] = set()
    for start, end, lane in lanes or []:
        if lane == 2:
            beside.update(range(int(start), int(end)))
    on = sum(
        along[i + 1] - along[i]
        for start, end, road in roads or []
        if str(road).lower() in ("trunk", "primary", "secondary")
        for i in range(int(start), min(int(end), len(coords) - 1))
        if i not in beside
    )
    return on / (along[-1] or 1.0)


def cost(
    found: Found, state: PlanState, target_m: float | None, base: Base | None, new_ground: float, floor: float = 0.0
) -> float:
    """How far a ride is from what was asked. What was asked for weighs most; what the
    rider's profile would like decides between rides that do it equally well."""
    total = 0.0
    if target_m and (state.distanceMinKm or state.distanceMaxKm):
        low, high = state.length_m or (0.0, math.inf)
        over = max(low - found.metres, found.metres - high, 0.0) / target_m
        total += 8.0 * over + (1.5 if over > 0.02 else 0.0) + 0.4 * abs(found.metres - target_m) / target_m
    elif target_m:
        off = abs(found.metres - target_m) / target_m
        weight = 1.0 if state.distanceKm else 0.3
        total += weight * (5.0 * max(0.0, off - 0.03) + (1.5 if off > DISTANCE_OK else 0.0))
    elif floor:
        # Nobody asked for longer: another way there has to be worth its length.
        total += 1.5 * max(0.0, found.metres / floor - 1.0)
    shares = found.shares
    for kind, wanted in state.surface.asked().items():
        got = shares[kind]
        if wanted and kind in ("gravel", "offroad"):
            # Asked for one and given the other is half of what was meant.
            got += 0.5 * shares["offroad" if kind == "gravel" else "gravel"]
        total += 3.0 * got if wanted == 0 else 4.0 * max(0.0, wanted - got) + 0.6 * max(0.0, got - wanted)
    total += found.traffic * (2.5 * state.quiet if state.quiet is not None else 0.8 * found.prefs.trafficAversion)
    if state.surface.bikeLanes is None:
        total += 0.3 * found.prefs.cyclewayPreference * (1 - found.cycleway)
    if state.hills is not None:
        total += (0.5 - state.hills) * 5 * min(1.5, found.climb_per_km / 12)
    if state.scenic is not None and state.scenic > 0.5:
        total += 0.5 * (1 - found.surface.get("gravel", 0) - found.surface.get("trail", 0) - 0.5 * found.cycleway)
    # A few streets twice is nothing; half the ride twice is there and back again.
    total += 1.8 * found.twice + 3.0 * max(0.0, found.twice - 0.15)
    for pin in state.checkpoints:
        # Round the park for as long as was asked is as much of the wish as going there.
        if pin.around is not None and pin.around.km:
            low, high = 850 * pin.around.km, 1150 * (pin.around.kmMax or pin.around.km)
            ridden = found.around.get(pin.id, 0.0)
            over = max(low - ridden, ridden - high, 0.0)
            total += (1.0 + 2.0 * over / low) if over else 0.0
    if state.stops:
        total += sum(1.5 * k.missing + 1.1 * len(k.wrong) for k in found.kept)
    total += 2.0 * sum(1 for a in state.avoid if on_road(found, a.name))
    total -= 0.25 * new_ground
    # A ride that leaves the quest undone is no answer to it, however pretty.
    total += sum((3.0 + 2.0 * (1 - d.progress)) if d.task.required else 0.4 for d in found.done if not d.met)
    # Stopping to write is always possible, so it is what is left when no road will do it.
    total += sum(1.5 for d in found.done if d.met and d.by_hand and d.task.required)
    if base is not None and base.unlike:
        total += 2.0 * max(0.0, similarity(found.coords, base.coords) - 0.4)
    elif base is not None:
        # A ride made shorter cannot keep to its line, but it can keep to its side of town.
        weight, near = (1.0, 400) if base.resized and not base.rerouted else (0.4, 60) if base.rerouted else (1.2, 60)
        total += weight * (1 - covered(base.coords, found.coords, near=near))
    return total


def roads_on(found: Found) -> dict[str, list[tuple[int, int]]]:
    """Every named or numbered road ridden, and the stretches of the line on it."""
    out: dict[str, list[tuple[int, int]]] = {}
    for key in ("street_name", "street_ref"):
        for start, end, name in found.route.details.get(key) or []:
            if name:
                out.setdefault(str(name), []).append((int(start), int(end)))
    return out


def on_road(found: Found, name: str) -> bool:
    return any(name.replace(" ", "").lower() == road.replace(" ", "").lower() for road in roads_on(found))


def choose(found: list[Found], limit: int = MAX_OPTIONS, *, alone: bool = False) -> list[Found]:
    """The best ride, then the next best that is clearly another one."""
    out: list[Found] = []
    for ride in sorted(found, key=lambda f: f.cost):
        if out and ride.cost > out[0].cost + WORSE_BY:
            break
        if all(similarity(ride.coords, other.coords) < SAME_RIDE for other in out):
            out.append(ride)
        if len(out) == (1 if alone else limit):
            break
    return out


def _spread_out(found: list[Found], count: int) -> list[Found]:
    """The best few to work on further, near copies left out."""
    out: list[Found] = []
    for ride in sorted(found, key=lambda f: f.cost):
        if len(out) < count and all(similarity(ride.coords, other.coords) < 0.8 for other in out):
            out.append(ride)
    return out


def new_ground(coords: Iterable[Sequence[float]], known: dict[str, str]) -> float:
    from app.exploration.cells import cell_for

    cells = {cell_for(c[1], c[0], 9) for c in coords}
    return sum(known.get(c) not in ("VISITED", "EXPLORED") for c in cells) / max(1, len(cells))


@dataclass
class Scales:
    """Measures rides and says what each is worth, the same way every time."""

    state: PlanState
    rider: Rider
    target: float | None
    base: Base | None
    tasks: Sequence[goals.Task] = ()
    floor: float = 0.0

    def weigh(self, ride: Found, *, stops: bool = False) -> Found:
        measure(ride)
        if self.tasks:
            line = goals.Line(ride.coords, self.rider.known)
            ride.done = [goals.judge(task, line) for task in self.tasks]
        return self.price(ride, stops=stops)

    def price(self, ride: Found, *, stops: bool = False) -> Found:
        state = self.state if stops else replace_stops(self.state)
        if stops:
            at, along = positions(ride.coords, ride.nodes), travelled(ride.coords)
            ride.kept = judge(state, ride.nodes, at, along, ride.stops, ride.wishes)
        new = new_ground(ride.coords, self.rider.known)
        ride.cost = cost(ride, state, self.target, self.base, new, self.floor)
        return ride


async def search(
    engine: RoutingEngine,
    rider: Rider,
    state: PlanState,
    find_places: Any = None,
    base: Base | None = None,
    tasks: Sequence[goals.Task] = (),
) -> Result:
    """`find_places(kind, centre, radius_m)` gives the places of a kind around a point."""
    if isinstance(engine, RegionalRouter):
        await engine.awake()
    roads = Roads(engine, rider, state)
    if roads.ours and (tasks or any(p.around for p in state.checkpoints)):
        roads.cap += 60  # laps and tasks are tried on the roads before the ride is
        if any(way.kind == goals.FORM for task in tasks for way in task.ways):
            roads.cap += 200  # few outlines land on streets that make them: many are tried
    elif not roads.ours and state.stops and find_places is not None:
        roads.put_by = STOP_CALLS
    target = state.distanceKm * 1000 if state.distanceKm else None
    prefs = preferences(state, rider)

    with budget.plan_budget(roads.cap):
        ways = await ways_round(roads, state, prefs, rider.comfortable_km * 1000)
        fixed = ways[0]
        somewhere = len(fixed) > (2 if state.is_loop else 1)
        floor, found = 0.0, []
        if somewhere:
            harder = preferences(state, rider, 0.25)
            plain = await roads.rides(
                [(fixed, prefs), (fixed, harder), *((w, prefs) for w in ways[1:])][: 4 if roads.ours else 1]
            )
            found = [f for f in plain if f]
            if not found:
                return Result([], target, roads.asked, unanswered=roads.unanswered)
            floor = found[0].metres
            if target and floor > target:
                # The places alone are further than that. The plainest way is the nearest to it.
                plainest = await roads.ride(fixed, replace(prefs, trafficAversion=0.0, cyclewayPreference=0.0))
                found += [plainest] if plainest else []
                floor = min(f.metres for f in found)
            if base is not None and base.turned:
                found = []
        elif target is None:
            target = rider.comfortable_km * 1000

        tries = _tries(state, rider, roads, fixed, somewhere, target, floor, base)
        first = [f for f in await roads.rides(tries) if f]
        # A ride through points of ours aims at a length even when the rider named none:
        # the way between the places, and a little more to come home another way.
        aim = target or None
        beyond = bool(target and floor > target)
        if first:
            first = await settle(roads, first, aim, floor, rounds=3 if roads.ours and not beyond else 1)
        found += first
        if somewhere and state.is_loop and roads.ours and not beyond and not (base and base.turned):
            other = await _home_another_way(roads, fixed, prefs)
            if other is not None:
                found += await settle(roads, [other], aim, floor, rounds=2)
        scales = Scales(state, rider, target, base, tasks, floor)
        for ride in found:
            scales.weigh(ride)

        kinds = {k for k, name in (("gravel", state.surface.gravel), ("trail", state.surface.offroad)) if name}
        if kinds and roads.ours and found and not beyond:
            found += await _by_loose_ground(roads, scales, found, kinds)
        if tasks and found:
            found = await _do_tasks(roads, scales, fixed, found)

        notes: dict[int, stops.Note] = {}
        roads.put_by = 0
        if state.stops and find_places is not None and found:
            found, notes = await _add_stops(roads, scales, found, find_places)

        options = choose(found, MAX_OPTIONS)
        if somewhere and target is None and len(options) < MAX_OPTIONS:
            # The best ride may be a long way round. Whoever just wants to get there may.
            enough = [f for f in found if all(d.met or not d.task.required for d in f.done)]
            plain = min(enough or found, key=lambda f: f.metres)
            if plain.metres < 0.8 * min(o.metres for o in options):
                options.append(plain)
        if not roads.ours:
            options = await _with_details(roads, options)
    for ride in options:
        ride.new_tiles = goals.tiles_told(goals.Line(ride.coords, rider.known), tasks)
    return Result(options, target, roads.asked, notes, floor, unanswered=not options and roads.unanswered)


async def out_of_reach(engine: RoutingEngine, rider: Rider, state: PlanState) -> set[str] | None:
    """The pins no road leads to from the start; None when the router is not answering."""
    roads = Roads(engine, rider, state.model_copy(update={"avoid": []}))
    prefs, start = preferences(state, rider), state.begins
    pins = [*state.checkpoints, *([state.destination] if state.destination else [])]
    with budget.plan_budget(roads.cap):
        rides = await roads.rides([([Node(*start.point, START), Node(*p.point, END)], prefs) for p in pins])
    if roads.unanswered and not any(rides):
        return None
    return {p.id for p, ride in zip(pins, rides, strict=False) if ride is None}


async def _home_another_way(roads: Roads, fixed: list[Node], prefs: RoutePreferences) -> Found | None:
    """There, and home off the roads that were ridden out. A guess at a point to one side
    cannot find the next bridge along; the router can, once the first one is closed to it."""
    out = await roads.ride(fixed[:-1], prefs)
    if out is None:
        return None
    off = exclusion_samples(out.coords, avoid=[n.point for n in fixed], every_m=200, start=0.05, end=0.95, cap=40)
    back = await roads.ride(fixed[-2:], prefs, off)
    if back is None:
        return None
    # Held by points on it, so that it can be measured, stretched and changed like any other.
    held = along_line(back.coords, max(700.0, back.metres / 6), [n.point for n in fixed])
    return await roads.ride([*fixed[:-1], *held, fixed[-1]], prefs)


async def _do_tasks(roads: Roads, scales: Scales, fixed: list[Node], found: list[Found]) -> list[Found]:
    """Rides that do what the quest or the creature asks, where the ones found do not."""
    known, prefs = scales.rider.known, preferences(scales.state, scales.rider)
    kept, few = list(found), not roads.ours
    lines: list[tuple[list[Node], RoutePreferences]] = [(fixed, prefs)]
    for i, task in enumerate(scales.tasks):
        if any(all(d.met and not d.by_hand for d in f.done[: i + 1]) for f in kept):
            continue
        seen = [f.coords for f in kept]
        tried: list[Found] = []
        # A shape is the dearest thing to find, so it is looked for when nothing else will do.
        for way in sorted(task.ways, key=lambda w: w.kind == goals.FORM):
            if way.kind == goals.NOTE:
                continue
            if way.kind == goals.FORM and any(f.done[i].met and not f.done[i].by_hand for f in tried):
                continue
            base_nodes = lines[0][0]
            shapes: list[list[Node]] = []
            if way.kind == goals.EDGE:
                shapes = goals.round_the_edge(way, base_nodes)
            elif way.kind == goals.CLIMB:
                shapes = goals.up_and_down(way, base_nodes, seen)
            elif way.kind == goals.FORM:
                shapes = await _formed(roads, way, base_nodes, prefs, few)
            else:
                about = task.at or way.near or base_nodes[0].point
                places, count = goals.spots(way, known, about, goals.on_roads(seen)), goals.how_many(way)
                if way.kind == goals.PASS:
                    # What the ride goes to anyway is one of them, and not another one.
                    places, had = goals.left_to_pass(way, base_nodes)
                    count -= had
                if places and count > 0:
                    shapes = goals.tours(base_nodes, places, count, about, 2 if few else 5)
            rides = [f for f in await roads.rides([(nodes, prefs) for nodes in shapes[: 3 if few else 8]]) if f]
            if way.kind == goals.PASS and rides and not any(goals.does(way, f.coords) for f in rides):
                # A piece no road comes close enough to: the others will have to do.
                places = [p for p in places if not goals.out_of_hand(way, p, rides)]
                shapes = goals.tours(base_nodes, places, count, about, 2 if few else 5)
                rides += [f for f in await roads.rides([(nodes, prefs) for nodes in shapes[: 3 if few else 8]]) if f]
            trimmed = [(nodes, prefs) for f in rides if (nodes := _to_the_tile(f)) is not None]
            rides += [f for f in await roads.rides(trimmed) if f] if roads.ours else []
            if scales.target and roads.ours:
                # A quest's own length still holds: what is left over goes on the open legs.
                rides = await _to_length(roads, rides, scales.target, scales.state.is_loop, scales.floor)
            tried += [scales.weigh(f) for f in rides]
        kept += tried
        doing = _doing(kept, i + 1)
        if doing:
            # The next task starts from the shortest ride that does the ones before it.
            best = min(doing, key=lambda f: f.metres)
            lines = [([n for n in best.nodes if n.role != SHAPE], best.prefs)]
    doing = _doing(kept, len(scales.tasks))
    if doing:
        # The places alone are nearer than that, but they are not what was asked.
        scales.floor = max(scales.floor, min(f.metres for f in doing))
        for ride in kept:
            scales.price(ride)
    return kept


def _doing(rides: list[Found], first: int) -> list[Found]:
    """The rides that do the first tasks, by road where any of them does."""
    doing = [f for f in rides if all(d.met or not d.task.required for d in f.done[:first])]
    return [f for f in doing if not any(d.by_hand for d in f.done[:first])] or doing


def _to_the_tile(found: Found) -> list[Node] | None:
    """The same ride turning round once it is inside a tile, not at its very middle."""
    at, along = positions(found.coords, found.nodes), travelled(found.coords)
    nodes, moved = [], False
    for node, index in zip(found.nodes, at, strict=True):
        left, right = spur_base(found.coords, index)
        if node.role == HOLD and not node.lap and along[right] - along[left] > 2 * SPUR_MIN_M:
            turn = _inside_by(found.coords, along, left, index)
            if turn is not None and along[index] - along[turn] > SPUR_MIN_M:
                node, moved = replace(node, lat=found.coords[turn][1], lon=found.coords[turn][0]), True
        nodes.append(node)
    return nodes if moved else None


def _inside_by(coords: list[list[float]], along: list[float], first: int, last: int) -> int | None:
    from app.exploration.cells import cell_for

    cell = cell_for(coords[last][1], coords[last][0], goals.RESOLUTION)
    entered = next((i for i in range(first, last + 1) if cell_for(coords[i][1], coords[i][0], 9) == cell), None)
    if entered is None:
        return None
    return next((i for i in range(entered, last + 1) if along[i] - along[entered] >= 1.5 * goals.WELL_INSIDE_M), None)


async def _to_length(roads: Roads, rides: list[Found], target: float, loop: bool, floor: float) -> list[Found]:
    short = [f for f in rides if f.metres < 0.94 * target]
    if not short:
        return rides
    wider = [
        (nodes, f.prefs)
        for f in sorted(short, key=lambda f: f.metres)[:4]
        for nodes in shaped(f.nodes, (target - f.metres) / WINDING, loop)[:2]
    ]
    more = [f for f in await roads.rides(wider) if f]
    return rides + await settle(roads, more, target, max(floor, min(f.metres for f in short)), rounds=2)


async def _formed(
    roads: Roads, way: goals.Way, fixed: list[Node], prefs: RoutePreferences, few: bool
) -> list[list[Node]]:
    """`fixed` with a shape on the way: outlines tried on the roads by themselves, the
    nearest ones tried again with their corners on other streets, and the ones that still
    read as the shape once ridden put in whole."""
    rng, pool, joined = random.Random(roads.rider.seed), [], set()
    outlines = goals.forms(way, few)
    for nudge in (None,) if few else (None, *goals.NUDGES_M):
        if nudge is not None:
            if time.monotonic() - roads.began > SHAPE_PATIENCE_S:
                break
            outlines = [goals.nudged(f.nodes, nudge, rng) for _, _, f in pool[:6] for _ in range(4)]
        got = [f for f in await roads.rides([(nodes, prefs) for nodes in outlines]) if f]
        scored = _by_miss(got, way)
        cut = [nodes for _, _, f in scored[:8] if (short := without_spurs(f))[1] > 0 and (nodes := short[0])]
        trimmed = [f for f in await roads.rides([(nodes, prefs) for nodes in cut]) if f]
        pool = sorted([*pool, *scored, *_by_miss(trimmed, way)], key=lambda x: x[:2])[:12]
        made = [f for missed, _, f in pool if not missed and id(f) not in joined][:3]
        joined.update(id(f) for f in made)
        # On the way somewhere it may be ridden into from a side that spoils it.
        whole = await roads.rides([(nodes, prefs) for f in made for nodes in _joined(fixed, f.nodes)])
        good = [f.nodes for f in whole if f and goals.does(way, f.coords)]
        if good:
            return good[:3]
    return []


def _joined(fixed: list[Node], corners: list[Node]) -> list[list[Node]]:
    """`fixed` with a shape in it, by the shape's own corners: more points on its line
    would each pull it a little out of shape. A closed one is begun at the corner nearest
    the way there, or where it was found."""
    points = [replace(n, role=HOLD, lap=1) for n in corners]
    leg = min(
        range(len(fixed) - 1),
        key=lambda k: math.inf if held(fixed[k], fixed[k + 1]) else _extra(fixed[k], fixed[k + 1], points),
    )
    ways = [points]
    if points[0].point == points[-1].point:
        first = min(range(len(points)), key=lambda k: haversine_m(*fixed[leg].point, *points[k].point))
        if points[first].point != points[0].point:
            ways.insert(0, [*points[first:-1], *points[: first + 1]])
    else:
        ways.append(points[::-1])
    return [[*fixed[: leg + 1], *way, *fixed[leg + 1 :]] for way in ways]


def _by_miss(rides: list[Found], way: goals.Way) -> list[tuple[bool, float, Found]]:
    """Whether each misses the shape and by how much, the nearest to it first."""
    judged = [(*goals.form_miss(f.coords, way), f) for f in rides]
    return sorted(((not made, miss, f) for made, miss, f in judged), key=lambda x: x[:2])


def _extra(a: Node, b: Node, points: list[Node]) -> float:
    return haversine_m(*a.point, *points[0].point) + haversine_m(*points[-1].point, *b.point)


async def _by_loose_ground(roads: Roads, scales: Scales, found: list[Found], kinds: set[str]) -> list[Found]:
    """A router takes gravel it passes; it does not go looking. These rides go by way of the
    gravel the first ones came across, wherever in the plan's reach that was."""
    prefs, out = preferences(scales.state, scales.rider, 0.25), []
    for turn in range(2):
        if turn and roads.tired:
            break
        known = stretches([*found, *out], kinds)
        lines = _spread_out([*found, *out], 4 if scales.floor > LONG_M else 8)
        tries = [nodes for line in lines if (nodes := through(line.nodes, known))]
        rides = [f for f in await roads.rides([(nodes, prefs) for nodes in tries[: max(0, roads.left // 3)]]) if f]
        if rides:
            rides = await settle(roads, rides, scales.target, scales.floor, rounds=2)
        out += [scales.weigh(ride) for ride in rides]
    return out


def replace_stops(state: PlanState) -> PlanState:
    """The plan before its stops are looked for: missing them is not held against a line."""
    return state.model_copy(update={"stops": []})


def _tries(
    state: PlanState,
    rider: Rider,
    roads: Roads,
    fixed: list[Node],
    somewhere: bool,
    target: float | None,
    floor: float,
    base: Base | None,
) -> list[tuple[list[Node], RoutePreferences]]:
    asked, harder = preferences(state, rider), preferences(state, rider, 0.25)
    picky = bool(state.surface.asked()) or state.quiet is not None
    # A guess at a long ride takes the router longer, and a ride being talked about
    # already is most of the answer: both do with fewer.
    fresh = (base is None or base.unlike) and max(floor, target or 0.0) < LONG_M
    out: list[tuple[list[Node], RoutePreferences]] = []
    if base is not None and not base.unlike:
        out += [(nodes, asked) for nodes in _held(base, fixed, state, target)]
        if base.rerouted:
            out += [(nodes, harder) for nodes, _ in list(out)]
        if base.turned:
            return out
    if not somewhere:
        assert target is not None
        shapes = open_shapes(state, target, rider.seed, (12 if fresh else 7) if roads.ours else 4)
        out += [(nodes, harder if picky and i % 2 else asked) for i, nodes in enumerate(shapes)]
        return out
    if target and target > floor * 1.06:
        extra = (target - floor) / WINDING
    elif state.is_loop or (target is None and roads.ours):
        # Nobody asked for longer: just enough to come home, or get there, another way.
        extra = 0.12 * crow_m(fixed)
    else:
        return out
    shapes = shaped(fixed, extra, state.is_loop)[: (8 if fresh else 5) if roads.ours else 3]
    out += [(nodes, asked) for nodes in shapes]
    if picky and roads.ours:
        out += [(nodes, harder) for nodes in shapes[:4]]
    return out


def _held(base: Base, fixed: list[Node], state: PlanState, target: float | None) -> list[list[Node]]:
    """The ride being talked about, with the plan's places in it as they are now."""
    laps = [i for i, n in enumerate(fixed) if n.role == ALONG or n.lap]
    if laps:
        return _held_round(base, fixed, laps[0], laps[-1])
    length = travelled(base.coords)[-1]
    clear = [n.point for n in fixed]
    out = []
    # Held in many places it stays the same ride; in few, the roads between may change.
    for parts in (4, 7) if base.rerouted or base.resized else (12, 7):
        holds = along_line(base.coords, max(600.0, length / parts), clear)
        frame = [fixed[0], *holds, fixed[-1]]
        nodes = insert_along(frame, base.coords, fixed[1:-1]) if len(fixed) > 2 else frame
        # Checkpoints are ridden in the order they were given, wherever the line has them.
        order = iter(fixed[1:-1])
        nodes = [next(order) if n.role in (MUST, HOLD, ALONG) else n for n in nodes]
        if base.resized and target:
            nodes = scaled(nodes, target / length)
        out.append(nodes)
    return out


def _held_round(base: Base, fixed: list[Node], first: int, last: int) -> list[list[Node]]:
    """The same with a place ridden round: the way there and the way on are held to the
    ride on screen, and the laps between them are the plan's own."""
    coords = base.coords
    there, _ = nearest_index(coords, fixed[first].point)
    back, _ = nearest_index(coords[::-1], fixed[last].point)
    on = max(there, len(coords) - 1 - back)

    def piece(line: list[list[float]], nodes: list[Node]) -> list[Node]:
        if len(line) < 2 or len(nodes) < 2:
            return nodes
        holds = along_line(line, max(600.0, travelled(line)[-1] / 5), [n.point for n in nodes])
        frame = [nodes[0], *holds, nodes[-1]]
        return insert_along(frame, line, nodes[1:-1]) if len(nodes) > 2 else frame

    out, home = piece(coords[: there + 1], fixed[: first + 1]), piece(coords[on:], fixed[last:])
    return [[*out[:-1], *fixed[first : last + 1], *home[1:]]]


async def _add_stops(
    roads: Roads, scales: Scales, found: list[Found], find_places: Any
) -> tuple[list[Found], dict[int, stops.Note]]:
    state, base, target = scales.state, scales.base, scales.target
    lines = _spread_out(found, 6 if roads.ours else 2)
    notes = {i: stops.Note() for i in range(len(state.stops))}
    pool: dict[int, list[Discovery]] = {}
    refused = set(state.refusedStops)

    async def look(i: int, ground: tuple[Point, float], closer: bool = False) -> list[Discovery]:
        found = await find_places(state.stops[i].kind, *ground, closer)
        # "The map shows none" is only for when the map was asked and answered every time.
        notes[i].failed |= found is None
        open_ = [p for p in found or [] if str(p.id) not in refused]
        return stops.sorted_out(state.stops[i], open_, notes[i])

    for i in range(len(state.stops)):
        pool[i] = await look(i, _ground(lines, state, i))
    kept = {s.id for s in base.stops} if base else set()
    chosen = [stops_on(line, state, pool, kept, set(), notes) for line in lines]

    def without() -> list[int]:
        return [
            i for i, w in enumerate(state.stops) if not any(p.wish == i and p.right for picks in chosen for p in picks)
        ]

    # The places the game keeps are a few of each kind in a town. Before saying there is none
    # the map itself is asked.
    prompt = {p.wish for picks in chosen for p in picks if p.prompt}
    for i in [i for i in range(len(state.stops)) if i not in prompt or notes[i].unsure]:
        note, before = replace(notes[i]), pool[i]
        pool[i] = await look(i, _ground(lines, state, i), closer=True)
        note.failed |= notes[i].failed
        if not pool[i] or (notes[i].unsure and before):
            pool[i], notes[i] = before, note
        else:
            pool[i] = _both(before, pool[i])
        chosen = [stops_on(line, state, pool, kept, set(), notes) for line in lines]
    # Not soon after the park: any time after it, then.
    late = [i for i in without() if stops.by_a_place(state.stops[i].at)]
    for i in late:
        pool[i] = _both(pool[i], await look(i, _ground(lines, state, i, soon=False)))
    if late:
        chosen = [stops_on(line, state, pool, kept, set(), notes) for line in lines]
    # Nothing where it was wanted: one elsewhere on the ride is better than none, and is said to be.
    bare = [i for i in without() if (w := state.stops[i].at) is not None and w.near is None]
    for i in bare:
        note = replace(notes[i])
        pool[i] = _both(pool[i], await look(i, _around_all([c for line in lines for c in line.coords])))
        notes[i] = note if note.nearest else notes[i]
    if bare:
        chosen = [stops_on(line, state, pool, kept, set(), notes) for line in lines]
    wanted: list[tuple[Found, list[stops.Pick]]] = []
    for i, (line, picks) in enumerate(zip(lines, chosen, strict=True)):
        wanted.append((line, picks))
        if i < 2 and roads.ours:
            # The same way round, with other places on it.
            others = stops_on(line, state, pool, set(), {p.place.id for p in picks}, {})
            if len(others) == len(picks):
                wanted.append((line, others))
    rides = await roads.rides([(with_stops(line, picks, state), line.prefs) for line, picks in wanted])
    out = []
    for (_, picks), ride in zip(wanted, rides, strict=False):
        if ride is not None:
            ride.stops = [p.place for p in picks]
            ride.wishes = {str(p.place.id): p.wish for p in picks}
            out.append(ride)
    if target and roads.ours:
        out = await settle(roads, out, target, scales.floor, rounds=2)
    if not out:
        for i in {p.wish for picks in chosen for p in picks}:
            notes[i].untried = True
    for ride in out or found:
        scales.weigh(ride, stops=True)
        ride.cost -= 0.0002 * sum(appeal(s) for s in ride.stops) / max(1, len(ride.stops))
    return (out or found), notes


def _both(some: list[Discovery], more: list[Discovery]) -> list[Discovery]:
    return list({p.id: p for p in [*some, *more]}.values())


def _ground(lines: list[Found], state: PlanState, wish: int, soon: bool = True) -> tuple[Point, float]:
    """Where to look for a stop: round the place it is wanted near, or along the part of
    these rides it is wanted on. London has more pubs than can be looked at."""
    spot = state.stops[wish].at
    if spot is not None and spot.near is not None:
        edge = (spot.near.around.outline if spot.near.around else None) or []
        wide = max((haversine_m(*spot.near.point, c.latitude, c.longitude) for c in edge), default=0.0)
        return spot.near.point, wide + stops.NEARLY_M + 1500
    parts = []
    for line in lines:
        at, along = positions(line.coords, line.nodes), travelled(line.coords)
        part = stops.stretch(spot, state, line.nodes, at, along, {})
        part = stops.soon(spot, part) if soon else part
        parts += [c for c, metres in zip(line.coords, along, strict=True) if part.low <= metres <= part.high]
    middle, reach = _around_all(parts or [c for line in lines for c in line.coords])
    return middle, reach + 1500


def _around_all(coords: Sequence[Sequence[float]]) -> tuple[Point, float]:
    looked = coords[:: max(1, len(coords) // 500)]
    lats, lons = [c[1] for c in looked], [c[0] for c in looked]
    middle = ((min(lats) + max(lats)) / 2, (min(lons) + max(lons)) / 2)
    return middle, haversine_m(*middle, max(lats), max(lons))


async def _with_details(roads: Roads, options: list[Found]) -> list[Found]:
    """The public router says what a road is made of in a second request; only the rides
    that are shown are worth it."""

    async def one(found: Found) -> Found:
        request = EngineRequest([n.point for n in found.nodes], "bike", activity=roads.rider.activity)
        found.route = await roads.engine.details(found.route, request)
        return measure(found)

    return list(await asyncio.gather(*(one(f) for f in options)))


def stop_position(found: Found, stop: Discovery) -> float:
    index, off = nearest_index(found.coords, (stop.latitude, stop.longitude))
    return travelled(found.coords)[index] if off < math.inf else 0.0
