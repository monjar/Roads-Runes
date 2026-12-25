"""Where on a ride a stop belongs: "a pub after the park", "coffee halfway", "lunch in Camden".

A stop that may be anywhere goes where it costs least. One with a place in the ride goes on
the stretch that place leaves it, and the finished ride is judged by the same stretch: what
was asked and what is ridden are compared here and nowhere else.
"""

from __future__ import annotations

import math
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from typing import Any

from app.core.geo import haversine_m
from app.discoveries.models import Discovery
from app.pathfinder import area
from app.pathfinder.shape import Node, Point, nearest_index
from app.pathfinder.state import DESTINATION, Pin, PlanState, Spot, StopWish

# The kinds the map keeps under another name, and how to tell them there.
FILED_UNDER = {"BAKERY": "FOOD", "ICE_CREAM": "FOOD", "BIKE_SHOP": "CYCLING"}
# Not kept at all, having no name or no story: looked up when asked for (`live.py`).
LOOKED_UP = {"STATION", "WATER", "TOILETS", "SHOP"}
PARTS = {"start": (0.0, 0.2), "halfway": (0.38, 0.62), "end": (0.8, 1.0), "finish": (0.92, 1.0)}
# What a part of the ride is about: "near the end" is better the nearer to it.
MIDDLES = {"start": 0.0, "halfway": 0.5, "end": 1.0, "finish": 1.0}
# A part of a short ride is still long enough to have something on it.
PART_MIN_M = 2500.0
# How far from a named place is still near it, and still nearly.
NEAR_M, NEARLY_M = 1000.0, 2200.0
# How long after a place, or before it, a stop is looked for before the rest of the ride is.
SOON_M = 5000.0


@dataclass(frozen=True)
class Pick:
    """A place chosen for a wish, and the coordinate of the line it is visited from."""

    place: Discovery
    wish: int
    index: int
    # False when it had to come from another part of the ride than it was wanted on.
    right: bool = True
    # False when it is where it was wanted, but long after the place it was to come after.
    prompt: bool = True


@dataclass
class Note:
    """What was learnt while looking for one wish, for the rider to be told."""

    nearest: Discovery | None = None
    nearest_m: float = 0.0
    # Nothing on the map says which of them are what was wanted ("pizza").
    unsure: bool = False
    # The map could not be asked.
    failed: bool = False
    # There are some, and no ride past them could be worked out.
    untried: bool = False


@dataclass(frozen=True)
class Stretch:
    """Metres along a line. What places leave is exact; "near the end" is only about."""

    low: float
    high: float
    slack: float = 0.0

    def has(self, metres: float) -> bool:
        return self.low - 30 - self.slack <= metres <= self.high + 30 + self.slack


def pin_ref(ref: str | None, state: PlanState) -> str | None:
    if ref == DESTINATION:
        return state.destination.id if state.destination else None
    return ref


def known(ref: str | None, state: PlanState) -> bool:
    """Whether the plan still has what a stop is placed by."""
    if ref is None or ref == DESTINATION:
        return ref is None or state.destination is not None
    return any(p.id == ref for p in state.checkpoints) or any(w.kind == ref for w in state.stops)


def tidied(state: PlanState) -> PlanState:
    """Stops placed by something the plan has no more lose that place, and all say where they go."""
    from app.pathfinder.words import whereabouts

    out = []
    for wish in state.stops:
        spot = wish.at
        if spot is not None:
            spot = spot.model_copy(update={k: None for k in ("after", "before") if not known(getattr(spot, k), state)})
            spot = spot if spot != Spot() else None
        placed = wish.model_copy(update={"at": spot})
        out.append(placed.model_copy(update={"says": (whereabouts(placed, state) or None)}))
    return state.model_copy(update={"stops": out})


def stretch(
    spot: Spot | None,
    state: PlanState,
    nodes: Sequence[Node],
    at: Sequence[int],
    along: Sequence[float],
    others: dict[str, list[float]],
) -> Stretch:
    """The part of a line a stop may be on. `others`: where the stops chosen so far are, by kind."""
    total = along[-1] or 1.0
    if spot is None:
        return Stretch(0.0, total)

    def marks(ref: str | None) -> list[float]:
        if ref in others:
            return others[ref]
        pin = pin_ref(ref, state)
        return [along[i] for i, n in zip(at, nodes, strict=True) if pin is not None and n.ref == pin]

    low = max(marks(spot.after), default=0.0)
    high = min(marks(spot.before), default=total)
    if high <= low:
        # Ridden past twice: after the first time will do.
        low = min(marks(spot.after), default=0.0)
        high = high if high > low else total
    low2, high2 = low, high
    if spot.part is not None:
        first, last = (share * total for share in PARTS[spot.part])
        spare = max(0.0, min(PART_MIN_M, total) - (last - first)) / 2
        low2, high2 = max(low2, first - spare), min(high2, last + spare)
    for value, is_low in ((spot.fromKm, True), (spot.toKm, False)):
        if value is not None:
            metres = value * 1000 if value >= 0 else total + value * 1000
            low2, high2 = (max(low2, metres), high2) if is_low else (low2, min(high2, metres))
    if high2 - low2 < 200:
        # "Near the start, after the park" when the park is not near the start: the place decides.
        return Stretch(low, high)
    soft = spot.part is not None or spot.fromKm is not None or spot.toKm is not None
    return Stretch(low2, high2, 0.04 * total if soft else 0.0)


def by_a_place(spot: Spot | None) -> bool:
    """Whether a stop is placed by one thing it comes after or before, and nothing else."""
    if spot is None or spot.near or spot.part or spot.fromKm is not None or spot.toKm is not None:
        return False
    return (spot.after is None) != (spot.before is None)


def soon(spot: Spot | None, part: Stretch) -> Stretch:
    """The first few kilometres after a place, or the last before it. "A pub after the park" is
    not one an hour later, if there is any sooner."""
    if spot is None or not by_a_place(spot) or part.high - part.low <= SOON_M:
        return part
    return Stretch(part.low, part.low + SOON_M) if spot.after else Stretch(part.high - SOON_M, part.high)


def off_place(near: Pin, place: Point) -> float:
    """Metres from a place to where a stop is, none when it is inside the place's edge."""
    edge = [(c.latitude, c.longitude) for c in (near.around.outline if near.around else None) or []]
    if edge and area.inside(place, edge):
        return 0.0
    return min(haversine_m(*place, *p) for p in [near.point, *edge])


def tells(place: Discovery, like: str) -> bool:
    """Whether the map says a place is `like` that."""
    tags = place.tags or {}
    if "outdoor" in like or "outside" in like or "garden" in like:
        return tags.get("outdoor_seating") in ("yes", "garden", "terrace") or "garden" in place.name.lower()
    known_as = " ".join([place.name, *(str(tags.get(k, "")) for k in ("cuisine", "amenity", "shop", "brand"))]).lower()
    words = [w.removesuffix("s") for w in like.lower().split() if len(w) > 2]
    return bool(words) and any(w in known_as for w in words)


def of_kind(kind: str, places: Iterable[Discovery]) -> list[Discovery]:
    """Those of the places the map filed under another kind that are this one."""

    def tag(place: Discovery, key: str) -> str:
        return str((place.tags or {}).get(key, ""))

    if kind == "BAKERY":
        return [p for p in places if tag(p, "shop") == "bakery"]
    if kind == "ICE_CREAM":
        return [p for p in places if tag(p, "amenity") == "ice_cream" or "ice_cream" in tag(p, "cuisine")]
    return list(places)


def sorted_out(wish: StopWish, places: list[Discovery], note: Note) -> list[Discovery]:
    """What is left of the places of a kind once the rest of the wish is held against them."""
    if wish.like:
        such = [p for p in places if tells(p, wish.like)]
        note.unsure = not such and bool(places)
        # Not a chain, when nobody can say: whoever wants ramen does not want those.
        places = such or [p for p in places if not (p.tags or {}).get("brand")] or places
    if wish.at is not None and wish.at.near is not None:
        far = [(off_place(wish.at.near, (p.latitude, p.longitude)), p) for p in places]
        close = [p for off, p in far if off <= NEAR_M] or [p for off, p in far if off <= NEARLY_M]
        if not close and far:
            note.nearest_m, note.nearest = min(far, key=lambda f: f[0])
        places = close
    return places


def turns(stops: Sequence[StopWish]) -> list[int]:
    """The order to choose in: a stop placed by another one after that one."""
    waits = {i for i, w in enumerate(stops) if w.at and {w.at.after, w.at.before} & {o.kind for o in stops}}
    return [*(i for i in range(len(stops)) if i not in waits), *sorted(waits)]


def choose(
    state: PlanState,
    nodes: Sequence[Node],
    at: Sequence[int],
    coords: Sequence[Sequence[float]],
    along: Sequence[float],
    pool: dict[int, list[Discovery]],
    kept: set[Any],
    not_these: set[Any],
    notes: dict[int, Note],
    appeal: Any,
) -> list[Pick]:
    """Places for every wish, each on its own stretch of this line and spread out along it.

    What its stretch has none of is taken from the rest of the ride: a pub too early is told
    as one, and is still a pub.
    """
    total = along[-1] or 1.0
    step = max(1, len(coords) // 400)
    looked = [*range(0, len(coords), step), len(coords) - 1]
    chosen: list[Pick] = []
    others: dict[str, list[float]] = {}
    for i in turns(state.stops):
        wish = state.stops[i]
        part = stretch(wish.at, state, nodes, at, along, others)
        low, high = part.low, part.high
        # Room for what is to come after this one, or before it.
        if any(o.at and o.at.after == wish.kind for o in state.stops):
            high = min(high, low + 0.6 * (high - low))
        if any(o.at and o.at.before == wish.kind for o in state.stops):
            low = max(low, low + 0.4 * (high - low))
        near = wish.at.near if wish.at else None
        ends = wish.at is not None and wish.at.part == "finish"
        wide = wish.at is None or ends  # a ride that may end at any of them can bend to one
        reach = math.inf if near else max(3000.0, 0.25 * total) if wide else max(1500.0, 0.1 * total)
        reach = min(reach, 3000.0) if by_a_place(wish.at) else reach
        found = _along(wish, pool.get(i, []), coords, along, looked, (low, high), kept, not_these, appeal)
        if found and near is None:
            note = notes.setdefault(i, Note())
            off, place = min(((off, p) for _, off, _, p in found), key=lambda f: f[0])
            if note.nearest is None or off < note.nearest_m:
                note.nearest_m, note.nearest = off, place
        taken = {p.place.id for p in chosen}
        picked = _spread([f for f in found if f[1] <= reach], wish.count, along, high - low, taken)
        right = len(picked)
        if len(picked) < wish.count and wish.at is not None and near is None:
            rest = _along(wish, pool.get(i, []), coords, along, looked, (0.0, total), kept, not_these, appeal)
            taken |= {p.id for _, _, p in picked}
            most = max(1500.0, 0.1 * total)
            picked += _spread([f for f in rest if f[1] <= most], wish.count - len(picked), along, total, taken)
        first = soon(wish.at, part)
        chosen += [
            Pick(place, i, index, n < right, n < right and first.has(along[index]))
            for n, (index, _, place) in enumerate(picked)
        ]
        others.setdefault(wish.kind, []).extend(along[index] for index, _, _ in picked)
    return sorted(chosen, key=lambda p: p.index)


def _along(
    wish: StopWish,
    places: Iterable[Discovery],
    coords: Sequence[Sequence[float]],
    along: Sequence[float],
    looked: Sequence[int],
    part: tuple[float, float],
    kept: set[Any],
    not_these: set[Any],
    appeal: Any,
) -> list[tuple[float, float, int, Discovery]]:
    """Each place by what stopping there costs: (cost, metres off the line, where, place)."""
    total = along[-1] or 1.0
    indices = [i for i in looked if part[0] <= along[i] <= part[1]]
    if not indices:
        middle = (part[0] + part[1]) / 2
        indices = [min(looked, key=lambda i: abs(along[i] - middle))]
    line = [coords[i] for i in indices]
    out = []
    for place in places:
        if place.id in not_these:
            continue
        nearest, off = nearest_index(line, (place.latitude, place.longitude))
        index = indices[nearest]
        cost = 2 * off - (1.0 if wish.nice else 0.25) * appeal(place) - (5000 if place.id in kept else 0)
        # Coffee in the first or last few hundred metres is not a stop on a ride, unless asked for there.
        if wish.at is None and min(along[index], total - along[index]) < 500:
            cost += 1500
        if wish.at is not None and wish.at.part is not None:
            cost += 0.25 * abs(along[index] - MIDDLES[wish.at.part] * total)
        if wish.at is not None and by_a_place(wish.at):
            cost += 0.25 * abs(along[index] - (part[0] if wish.at.after else part[1]))
        out.append((cost, off, index, place))
    return sorted(out, key=lambda f: f[0])


def _spread(
    found: list[tuple[float, float, int, Discovery]],
    count: int,
    along: Sequence[float],
    room: float,
    taken: set[Any],
) -> list[tuple[int, float, Discovery]]:
    """The cheapest `count` that are not all in one street, or as many as there are."""
    picked: list[tuple[int, float, Discovery]] = []
    for apart in (0.5 * room / count, 0.2 * room / count, 0.0):
        for _, off, index, place in found[:60]:
            if len(picked) == count:
                return picked
            used = taken | {p.id for _, _, p in picked}
            if place.id not in used and all(abs(along[index] - along[other]) >= apart for other, _, _ in picked):
                picked.append((index, off, place))
    return picked


@dataclass(frozen=True)
class Kept:
    """One wish as the ride does it: the places on it, and which are where they were wanted."""

    wish: StopWish
    right: list[Discovery]
    wrong: list[Discovery]

    @property
    def missing(self) -> int:
        return max(0, self.wish.count - len(self.right) - len(self.wrong))


def judge(
    state: PlanState,
    nodes: Sequence[Node],
    at: Sequence[int],
    along: Sequence[float],
    stops: Sequence[Discovery],
    wishes: dict[str, int],
) -> list[Kept]:
    where = {n.ref: along[i] for i, n in zip(at, nodes, strict=True) if n.ref in wishes}
    others: dict[str, list[float]] = {}
    for stop in stops:
        i = wishes.get(str(stop.id))
        if i is not None and i < len(state.stops) and str(stop.id) in where:
            others.setdefault(state.stops[i].kind, []).append(where[str(stop.id)])
    out = []
    for i, wish in enumerate(state.stops):
        mine = [s for s in stops if wishes.get(str(s.id)) == i]
        # "A pub after the café" is after a café, not after itself.
        part = stretch(wish.at, state, nodes, at, along, {k: v for k, v in others.items() if k != wish.kind})
        near = wish.at.near if wish.at else None

        def fits(stop: Discovery, part: Stretch = part, near: Pin | None = near) -> bool:
            close = near is None or off_place(near, (stop.latitude, stop.longitude)) <= NEARLY_M
            return close and part.has(where.get(str(stop.id), part.low))

        out.append(Kept(wish, [s for s in mine if fits(s)], [s for s in mine if not fits(s)]))
    return out
