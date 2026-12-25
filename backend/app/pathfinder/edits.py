"""Applies what was said to the plan, and what a tap on the screen changed.

Names become places here (`places.py`), or questions when it is not clear which place is
meant. Nothing is planned in this file and nothing is guessed: a change that cannot be made
is reported in `cannot`, and the plan stays as it was.
"""

from __future__ import annotations

import difflib
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field, replace

from app.pathfinder import stops
from app.pathfinder.places import Answer, words
from app.pathfinder.state import (
    DESTINATION,
    MAX_CHECKPOINTS,
    MAX_STOPS,
    MAX_WISHES,
    Around,
    Avoided,
    Follow,
    Pin,
    PlanState,
    Question,
    Spot,
    StopWish,
    SurfaceWish,
)
from app.pathfinder.talk import KINDS, Change

FindPlace = Callable[[str], Awaitable[Answer]]


@dataclass
class OnScreen:
    """The ride the rider is looking at, as far as a change to it needs to know."""

    distance_m: float
    # Each kind of stop on it, by the ids of the places.
    stops: dict[str, list[str]] = field(default_factory=dict)
    shares: dict[str, float] = field(default_factory=dict)
    # Named roads on it and a few points along each.
    roads: dict[str, list[tuple[float, float]]] = field(default_factory=dict)


@dataclass
class Outcome:
    state: PlanState
    questions: list[Question] = field(default_factory=list)
    cannot: list[str] = field(default_factory=list)
    choose: int | None = None
    different: bool = False
    reverse: bool = False
    # What the rider asked about the ride on screen, rather than of it.
    asked: list[str] = field(default_factory=list)
    # The pins that names said in this message became.
    named: dict[str, str] = field(default_factory=dict)
    # Kinds of stop this message has begun to list: the first of a kind replaces the plan's.
    listed: set[str] = field(default_factory=set)


def _names(pin: Pin, said: str) -> bool:
    asked, own = words(said), words(pin.name or "")
    return bool(asked) and all(any(difflib.SequenceMatcher(None, w, o).ratio() > 0.8 for o in own) for w in asked)


def _question(
    slot: str, said: str, answer: Answer, position: int | None = None, around: Around | None = None
) -> Question:
    text = (
        f"Which {said} do you mean?"
        if answer.options
        else f"I can't find {said}. Tap it on the map, or try another name."
    )
    return Question(
        slot=slot,  # type: ignore[arg-type]
        said=said,
        text=text,
        options=answer.options,
        position=position,
        around=around,
        assumed=answer.options[0].id if answer.options else None,
    )


def placed(state: PlanState, slot: str, pin: Pin, position: int | None = None) -> PlanState:
    """A place put where it was asked for."""
    if slot == "start":
        return state.model_copy(update={"start": pin})
    if slot == "destination":
        return state.model_copy(update={"destination": pin})
    pins = list(state.checkpoints)
    pins.insert(len(pins) if position is None else max(0, min(position - 1, len(pins))), pin)
    return state.model_copy(update={"checkpoints": pins})


def pin_of(state: PlanState, pin: str | None) -> Pin | None:
    pins = [state.start, state.destination, *state.checkpoints]
    return next((p for p in pins if p is not None and p.id == pin), None)


def swapped(state: PlanState, old: str, new: Pin | None) -> PlanState:
    """Another place where a pin is, or none. It keeps the old one's id, by which stops may be placed."""
    pin = new.model_copy(update={"id": old}) if new is not None else None

    def put(p: Pin | None) -> Pin | None:
        return pin if p is not None and p.id == old else p

    kept = [q for p in state.checkpoints if (q := put(p)) is not None]
    return state.model_copy(
        update={"start": put(state.start), "destination": put(state.destination), "checkpoints": kept}
    )


def _kept(state: PlanState, changes: list[Change]) -> list[Change]:
    """ "Two laps of the park instead" may come as the park taken out and ridden round. It
    stays, as the pin it is: a pub after the park is placed by that pin."""
    ridden = [c.place for c in changes if c.place and c.op in ("ride_around", "laps_around")]
    if any(c.op == "set_loop" and c.yes for c in changes):
        # "Out to the park, once round it and home" goes to the park once, not twice.
        named = {" ".join(words(said)) for said in ridden}
        changes = [c for c in changes if c.op != "set_destination" or " ".join(words(c.place or "")) not in named]
    stay = [p for p in state.checkpoints if any(_names(p, said) for said in ridden)]
    return [c for c in changes if c.op != "remove_checkpoint" or not any(_names(p, c.place or "") for p in stay)]


async def apply(
    state: PlanState, changes: list[Change], find: FindPlace, screen: OnScreen | None, speed_kmh: float = 15.0
) -> Outcome:
    out = Outcome(state=state.model_copy(deep=True))
    changes = _kept(state, changes)
    ops = {c.op for c in changes}
    # What is placed by something else waits for it: "a pub after the park" may be said first.
    waits = {c: 2 if c.op == "set_stops" else 1 if c.after or c.before else 0 for c in changes}
    for change in sorted(changes, key=lambda c: waits[c]):
        await _one(out, change, find, screen, ops, speed_kmh)
    out.state = stops.tidied(out.state)
    return out


async def _one(
    out: Outcome, change: Change, find: FindPlace, screen: OnScreen | None, ops: set[str], speed_kmh: float
) -> None:
    s = out.state
    match change.op:
        case "start_over":
            quest = [p for p in s.checkpoints if p.quest]
            out.state = PlanState(here=s.here, activity=s.activity, bikeId=s.bikeId, checkpoints=quest)
            out.questions, out.named = [], {}
        case "choose_option":
            out.choose = int(change.number or 1)
        case "different_routes":
            out.different = True
        case "reverse" if s.is_loop:
            out.reverse = True
            if s.checkpoints and len(s.checkpoints) < MAX_CHECKPOINTS:
                if s.destination:
                    _stops_by(s, s.destination.id)
                turned = [*([s.destination] if s.destination else []), *reversed(s.checkpoints)]
                s.checkpoints, s.destination, s.loop = turned, None, True
        case "reverse":
            out.cannot.append("turn a one-way ride round. Swap its start and end instead")
        case "cannot":
            out.cannot.append(change.place or "that")
        case "ask":
            out.asked.append(change.topic or "why")

        case "start_here":
            s.start = None
        case "clear_destination":
            s.destination = None
        case "set_start" | "set_destination" | "add_checkpoint":
            await _place(out, change, find)
        case "ride_around" | "laps_around":
            await _around(out, change, find)
        case "ride_along":
            _along(out, change)
        case "remove_checkpoint":
            _remove(out, change.place or "")

        case "set_distance":
            _length(s, change)
        case "set_time":
            s.distanceKm = round(max(1.0, min(300.0, (change.number or 60) / 60 * speed_kmh)), 1)
            s.distanceMinKm = s.distanceMaxKm = None
            s.minutes = change.number
        case "change_distance" | "scale_distance":
            now = screen.distance_m / 1000 if screen else s.distanceKm
            if s.distanceKm is not None and ops & {"set_distance"}:
                now = s.distanceKm
            if now is None:
                out.cannot.append("change the length before there is a route")
                return
            wanted = now + (change.number or 0) if change.op == "change_distance" else now * (change.number or 1)
            s.distanceKm = round(max(1.0, min(300.0, wanted)), 1)
            s.distanceMinKm = s.distanceMaxKm = s.minutes = None
            # "Shorter" on a ride round a park means less of the park: that is what can give.
            s.checkpoints = [
                p.model_copy(update={"around": Around(outline=p.around.outline)}) if p.around else p
                for p in s.checkpoints
            ]
        case "clear_distance":
            s.distanceKm = s.distanceMinKm = s.distanceMaxKm = s.minutes = None
        case "set_loop":
            s.loop = change.yes

        case "set_stops":
            await _stops(out, change, find, ops)
        case "remove_stops":
            s.stops = [w for w in s.stops if change.kind is not None and w.kind != change.kind]
        case "other_stops":
            now_on = screen.stops if screen else {}
            for kind, ids in now_on.items():
                if change.kind in (None, kind):
                    s.refusedStops = [*s.refusedStops, *(i for i in ids if i not in s.refusedStops)][-60:]

        case "set_surface":
            _surface(s, change)
        case "clear_surface":
            kinds = [change.surface] if change.surface else list(SurfaceWish.model_fields)
            s.surface = s.surface.model_copy(update=dict.fromkeys(kinds))
        case "set_quiet":
            s.quiet = change.share
        case "set_hills":
            s.hills = change.share
        case "set_scenic":
            s.scenic = change.share

        case "avoid":
            await _avoid(out, change.place or "", find, screen)
        case "stop_avoiding":
            s.avoid = [a for a in s.avoid if not _alike(a.name, change.place or "")]


def _length(s: PlanState, change: Change) -> None:
    """A distance, a range or a limit. What is aimed for inside a limit is a little under it."""
    number = change.number or 0.0
    s.minutes = s.distanceMinKm = s.distanceMaxKm = None
    s.distanceKm = number
    if change.number_to and change.number_to != number:
        s.distanceMinKm, s.distanceMaxKm = sorted((number, change.number_to))
        s.distanceKm = round((number + change.number_to) / 2, 1)
    elif change.limit == "most":
        s.distanceMaxKm, s.distanceKm = number, max(1.0, round(0.92 * number, 1))
    elif change.limit == "least":
        s.distanceMinKm, s.distanceKm = number, min(300.0, round(1.08 * number, 1))


async def _place(out: Outcome, change: Change, find: FindPlace) -> None:
    said = change.place or ""
    slot = {"set_start": "start", "set_destination": "destination"}.get(change.op, "checkpoint")
    if slot == "checkpoint":
        if len(out.state.checkpoints) >= MAX_CHECKPOINTS:
            out.cannot.append(f"add {said}: ten checkpoints is the most a ride can have")
            return
        change = _in_turn(out, change)
    answer = await find(said)
    if answer.place is None:
        out.questions = [q for q in out.questions if q.slot != slot or slot == "checkpoint"]
        out.questions.append(_question(slot, said, answer, change.position))
    pin = answer.place or next(iter(answer.options), None)
    if pin is not None:
        # The likeliest of several stands in for the one meant until the rider says which.
        out.named[said.lower()] = pin.id
        out.state = placed(out.state, slot, pin, change.position)


def _in_turn(out: Outcome, change: Change) -> Change:
    """`after` and `before` a place of the plan as a position among its checkpoints."""
    s = out.state
    ids = [p.id for p in s.checkpoints]
    after, before = (_ref(out, said) for said in (change.after, change.before))
    if after == DESTINATION and s.destination is not None and s.is_loop and len(ids) < MAX_CHECKPOINTS - 1:
        # On the way home: where the ride went to becomes a place on the way like any other.
        _stops_by(s, s.destination.id)
        s.checkpoints, s.destination, s.loop = [*s.checkpoints, s.destination], None, True
        return replace(change, position=None)
    if after in ids:
        return replace(change, position=ids.index(after) + 2)
    if before in ids:
        return replace(change, position=ids.index(before) + 1)
    return change


def _stops_by(s: PlanState, pin: str) -> None:
    """Stops placed by the end of the ride, when that end becomes a place on the way."""
    for wish in s.stops:
        for side in ("after", "before"):
            if wish.at is not None and getattr(wish.at, side) == DESTINATION:
                setattr(wish.at, side, pin)


def _ref(out: Outcome, said: str | None) -> str | None:
    """What a stop or a place is placed by: a pin of the plan, or another kind of stop."""
    if not said:
        return None
    if said.upper().replace(" ", "_") in KINDS:
        return said.upper().replace(" ", "_")
    s = out.state
    pins = [*s.checkpoints, *([s.destination] if s.destination else [])]
    known = out.named.get(said.lower())
    exact = [p for p in pins if p.id == known or (p.name or "").lower() == said.lower()]
    pin = next(iter(exact or [p for p in pins if _names(p, said)]), None)
    if pin is None:
        return None
    return DESTINATION if s.destination is not None and pin.id == s.destination.id else pin.id


def _along(out: Outcome, change: Change) -> None:
    """A path or river to keep to. Where it runs is found when the plan is searched."""
    said, s = change.place or "", out.state
    if len(s.checkpoints) >= MAX_CHECKPOINTS:
        out.cannot.append(f"add {said}: ten checkpoints is the most a ride can have")
        return
    change = _in_turn(out, change)
    pin = next((p for p in s.checkpoints if p.follow and _names(p, said)), None)
    if pin is not None:
        follow = Follow(km=change.number, line=pin.follow.line if pin.follow else None)
        follow.water = bool(pin.follow and pin.follow.water)
        s.checkpoints = [p.model_copy(update={"follow": follow}) if p.id == pin.id else p for p in s.checkpoints]
        return
    lat, lon = s.begins.point
    pin = Pin(latitude=lat, longitude=lon, name=said[:120], follow=Follow(km=change.number))
    out.named[said.lower()] = pin.id
    out.state = placed(s, "checkpoint", pin, change.position)


async def _around(out: Outcome, change: Change, find: FindPlace) -> None:
    """A place to ride round: one the plan already passes, or a new one."""
    said, s = change.place or "", out.state
    if change.op == "laps_around":
        wish = Around(laps=int(change.number or 1))
    else:
        ends = sorted(n for n in (change.number, change.number_to) if n is not None)
        wish = Around(km=ends[0] if ends else None, kmMax=ends[1] if len(ends) > 1 and ends[1] > ends[0] else None)
    known = next((p for p in s.checkpoints if _names(p, said)), None)
    if known is not None:
        wish.outline = known.around.outline if known.around else None
        s.checkpoints = [p.model_copy(update={"around": wish}) if p.id == known.id else p for p in s.checkpoints]
        return
    if len(s.checkpoints) >= MAX_CHECKPOINTS:
        out.cannot.append(f"add {said}: ten checkpoints is the most a ride can have")
        return
    change = _in_turn(out, change)
    answer = await find(said)
    if answer.place is None:
        out.questions.append(_question("checkpoint", said, answer, change.position, wish))
    pin = answer.place or next(iter(answer.options), None)
    if pin is not None:
        out.named[said.lower()] = pin.id
        out.state = placed(s, "checkpoint", pin.model_copy(update={"around": wish}), change.position)


def _remove(out: Outcome, said: str) -> None:
    s = out.state
    named = [p for p in s.checkpoints if _names(p, said)]
    if any(p.quest for p in named):
        out.cannot.append(f"skip {said}: your quest needs it")
    gone = {p.id for p in named if not p.quest}
    s.checkpoints = [p for p in s.checkpoints if p.id not in gone]
    if s.destination and _names(s.destination, said):
        s.destination = None
    elif not named:
        out.cannot.append(f"remove {said}: it isn't in the plan")


async def _stops(out: Outcome, change: Change, find: FindPlace, ops: set[str]) -> None:
    """So many of a kind, and where on the ride. The first of a kind in a message replaces
    what the plan had of it; more of the same kind add to that."""
    s, kind = out.state, change.kind or ""
    before = [w for w in s.stops if w.kind == kind] if kind not in out.listed else []
    wish = StopWish(kind=kind, count=int(change.number or 1), nice=change.nice, like=change.like)  # type: ignore[arg-type]
    if len(before) == 1:
        wish.nice, wish.like = wish.nice or before[0].nice, wish.like or before[0].like
        if not change.placed and wish.count != before[0].count:
            # "Make it two": where they go was not in question.
            wish.at = before[0].at
    if change.placed:
        wish.at = await _spot(out, change, find)
    others = [w for w in s.stops if w.kind != kind or kind in out.listed]
    if len(others) >= MAX_WISHES:
        out.cannot.append(f"add more stops: {MAX_WISHES} kinds is the most a ride can have")
        return
    spare = MAX_STOPS - sum(w.count for w in others)
    if spare <= 0:
        out.cannot.append(f"add more stops: {MAX_STOPS} is the most a ride can have")
        return
    wish.count = min(wish.count, spare)
    # Kept where it was in the list, so that "two cafés" does not shuffle the plan.
    index = s.stops.index(before[0]) if before else len(others)
    s.stops = [*others[:index], wish, *others[index:]]
    out.listed.add(kind)
    if wish.at and wish.at.part == "finish" and s.destination is None and s.loop is None and "set_loop" not in ops:
        s.loop = False  # it ends there, not back here


async def _spot(out: Outcome, change: Change, find: FindPlace) -> Spot | None:
    """Where on the ride a stop goes. A place the plan does not pass yet is one to pass."""
    spot = Spot(part=change.part)  # type: ignore[arg-type]
    for side in ("after", "before"):
        said = getattr(change, side)
        ref = _ref(out, said)
        if said and ref is None and not any(q.said.lower() == said.lower() for q in out.questions):
            await _place(out, Change("add_checkpoint", place=said), find)
            out.questions = [q for q in out.questions if q.said != said or q.options]
            ref = _ref(out, said)
        if said and ref is None:
            out.cannot.append(f"I can't tell where {said} is, so the stop may be anywhere on the way")
        setattr(spot, side, ref)
    if spot.after == change.kind or spot.before == change.kind:
        spot.after, spot.before = (None if ref == change.kind else ref for ref in (spot.after, spot.before))
    if change.near:
        ref = _ref(out, change.near)
        s = out.state
        pin = s.destination if ref == DESTINATION else next((p for p in s.checkpoints if p.id == ref), None)
        if pin is None:
            answer = await find(change.near)
            pin = answer.place or next(iter(answer.options), None)
        if pin is None:
            out.cannot.append(f"I can't tell where {change.near} is, so the stop may be anywhere on the way")
        spot.near = pin
    if change.km is not None and change.km_to is None:
        # "After 20 km" is about there; "in the last 5 km" is all of them.
        room = max(2.0, 0.15 * change.km)
        spot.fromKm, spot.toKm = (change.km, None) if change.km < 0 else (max(0.0, change.km - 1), change.km + room)
    else:
        spot.fromKm, spot.toKm = change.km, change.km_to
    return spot if spot != Spot() else None


def _surface(s: PlanState, change: Change) -> None:
    update = {change.surface: change.share}
    share = change.share or 0.0
    if change.surface == "road" and share >= 0.95:
        update |= {"gravel": 0.0, "offroad": 0.0}
    # What is asked for cannot come to more than the whole ride. Bike lanes are a kind of
    # way, not a surface, so they go with any of the others.
    others = [k for k in ("road", "gravel", "offroad") if k != change.surface]
    if change.surface != "bikeLanes":
        now = s.surface.asked()
        room, taken = 1.0 - share, sum(now.get(k, 0.0) for k in others)
        if taken > room + 0.01:
            update |= {k: round(now[k] * room / taken, 2) for k in others if k in now}
    s.surface = s.surface.model_copy(update=update)


def _alike(a: str, b: str) -> bool:
    return a.lower() == b.lower() or bool(set(words(a)) & set(words(b)))


async def _avoid(out: Outcome, said: str, find: FindPlace, screen: OnScreen | None) -> None:
    s = out.state
    if len(s.avoid) >= 8:
        out.cannot.append(f"avoid {said}: that is as many as I can keep off at once")
        return
    asked = " ".join(words(said))
    points = [
        p for name, along in (screen.roads if screen else {}).items() if " ".join(words(name)) == asked for p in along
    ]
    avoided = Avoided(name=said)
    if points:
        avoided.points = [{"latitude": lat, "longitude": lon} for lat, lon in points[:40]]  # type: ignore[misc]
    elif not is_road_number(said):
        answer = await find(said)
        if answer.place is None:
            out.cannot.append(f"avoid {said}: I can't tell where that is")
            return
        pin = answer.place
        avoided.around, avoided.radiusMeters = pin, 900.0
    s.avoid = [*(a for a in s.avoid if a.name.lower() != said.lower()), avoided]


def is_road_number(said: str) -> bool:
    name = "".join(words(said)).upper()
    return len(name) > 1 and name[0] in "ABM" and name[1:].isdigit()
