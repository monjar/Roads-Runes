"""Applies what was said to the plan, and what a tap on the screen changed.

Names become places here (`places.py`), or questions when it is not clear which place is
meant. Nothing is planned in this file and nothing is guessed: a change that cannot be made
is reported in `cannot`, and the plan stays as it was.
"""

from __future__ import annotations

import difflib
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field

from app.pathfinder.places import Answer, words
from app.pathfinder.state import (
    MAX_CHECKPOINTS,
    MAX_STOPS,
    Around,
    Avoided,
    Pin,
    PlanState,
    Question,
    StopWish,
    SurfaceWish,
)
from app.pathfinder.talk import Change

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
    undo: bool = False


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


async def apply(state: PlanState, changes: list[Change], find: FindPlace, screen: OnScreen | None) -> Outcome:
    out = Outcome(state=state.model_copy(deep=True))
    ops = {c.op for c in changes}
    for change in changes:
        await _one(out, change, find, screen, ops)
    return out


async def _one(out: Outcome, change: Change, find: FindPlace, screen: OnScreen | None, ops: set[str]) -> None:
    s = out.state
    match change.op:
        case "undo":
            out.undo = True
        case "start_over":
            quest = [p for p in s.checkpoints if p.quest]
            out.state = PlanState(here=s.here, activity=s.activity, bikeId=s.bikeId, checkpoints=quest)
            out.questions = []
        case "choose_option":
            out.choose = int(change.number or 1)
        case "different_routes":
            out.different = True
        case "reverse" if s.is_loop:
            out.reverse = True
            if s.checkpoints and len(s.checkpoints) < MAX_CHECKPOINTS:
                turned = [*([s.destination] if s.destination else []), *reversed(s.checkpoints)]
                s.checkpoints, s.destination, s.loop = turned, None, True
        case "reverse":
            out.cannot.append("turn a one-way ride round. Swap its start and end instead")
        case "cannot":
            out.cannot.append(change.place or "that")

        case "start_here":
            s.start = None
        case "clear_destination":
            s.destination = None
        case "set_start" | "set_destination" | "add_checkpoint":
            await _place(out, change, find)
        case "ride_around" | "laps_around":
            await _around(out, change, find)
        case "remove_checkpoint":
            _remove(out, change.place or "")

        case "set_distance":
            s.distanceKm = change.number
        case "change_distance" | "scale_distance":
            now = screen.distance_m / 1000 if screen else s.distanceKm
            if s.distanceKm is not None and ops & {"set_distance"}:
                now = s.distanceKm
            if now is None:
                out.cannot.append("change the length before there is a route")
                return
            wanted = now + (change.number or 0) if change.op == "change_distance" else now * (change.number or 1)
            s.distanceKm = round(max(1.0, min(300.0, wanted)), 1)
            # "Shorter" on a ride round a park means less of the park: that is what can give.
            s.checkpoints = [
                p.model_copy(update={"around": Around(outline=p.around.outline)}) if p.around else p
                for p in s.checkpoints
            ]
        case "clear_distance":
            s.distanceKm = None
        case "set_loop":
            s.loop = change.yes

        case "set_stops":
            _stops(s, change)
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


async def _place(out: Outcome, change: Change, find: FindPlace) -> None:
    said = change.place or ""
    slot = {"set_start": "start", "set_destination": "destination"}.get(change.op, "checkpoint")
    if slot == "checkpoint" and len(out.state.checkpoints) >= MAX_CHECKPOINTS:
        out.cannot.append(f"add {said}: ten checkpoints is the most a ride can have")
        return
    answer = await find(said)
    if answer.place is None:
        out.questions = [q for q in out.questions if q.slot != slot or slot == "checkpoint"]
        out.questions.append(_question(slot, said, answer, change.position))
        return
    out.state = placed(out.state, slot, answer.place, change.position)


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
    answer = await find(said)
    if answer.place is None:
        out.questions.append(_question("checkpoint", said, answer, change.position, wish))
        return
    out.state = placed(s, "checkpoint", answer.place.model_copy(update={"around": wish}), change.position)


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


def _stops(s: PlanState, change: Change) -> None:
    wish = StopWish(kind=change.kind, count=int(change.number or 1), nice=change.nice)  # type: ignore[arg-type]
    before = next((w for w in s.stops if w.kind == wish.kind), None)
    if before is not None:
        wish.nice = wish.nice or before.nice
        s.stops = [wish if w.kind == wish.kind else w for w in s.stops]
    elif len(s.stops) < 4:
        s.stops = [*s.stops, wish]
    over = sum(w.count for w in s.stops) - MAX_STOPS
    if over > 0:
        wish.count = max(1, wish.count - over)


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
