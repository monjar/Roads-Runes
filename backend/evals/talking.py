"""Conversations: what a plan comes to after several messages.

Each turn names what it should change. Everything it does not name has to be as it was, so a
"shorter" that quietly loses the pub is a failure. Places are found by a map that knows every
name except those beginning "Zxq".
"""

from __future__ import annotations

import zlib
from dataclasses import dataclass, field
from typing import Any

from app.core.geo import destination_point
from app.pathfinder import edits
from app.pathfinder.places import Answer
from app.pathfinder.state import Pin, PlanState
from app.pathfinder.stops import tidied
from app.pathfinder.talk import read
from evals.claude import Claude
from evals.plans import HERE

ANY = object()  # whatever it is, it is not what this turn is about


@dataclass(frozen=True)
class Turn:
    said: str
    now: dict[str, Any] = field(default_factory=dict)


def t(said: str, **now: Any) -> Turn:
    return Turn(said, now)


@dataclass(frozen=True)
class Talk:
    name: str
    turns: tuple[Turn, ...]
    plan: PlanState = field(default_factory=lambda: PlanState(here=HERE))
    group: str = "conversations"


def picture(state: PlanState) -> dict[str, Any]:
    """A plan in a few words, small enough to write down what it should be."""
    via = []
    for pin in state.checkpoints:
        name = (pin.name or "").lower().removeprefix("the ")
        if pin.follow:
            name += " along" + (f" {pin.follow.km:g} km" if pin.follow.km else "")
        elif pin.around:
            ends = [f"{n:g}" for n in (pin.around.km, pin.around.kmMax) if n]
            name += f" x{pin.around.laps}" if pin.around.laps else f" {'-'.join(ends)} km" if ends else " round"
        via.append(name)
    stops = [
        " ".join(filter(None, [str(w.count), "nice" if w.nice else "", w.kind, w.like or "", (w.says or "").lower()]))
        for w in state.stops
    ]
    return {
        "start": state.start.name.lower() if state.start and state.start.name else None,
        "to": state.destination.name.lower() if state.destination and state.destination.name else None,
        "via": via,
        "km": state.distanceKm,
        "loop": state.is_loop,
        "stops": sorted(stops),
        "avoid": sorted(a.name.lower() for a in state.avoid),
        "quiet": state.quiet,
        "hills": state.hills,
        "scenic": state.scenic,
        **{kind: getattr(state.surface, kind) for kind in ("road", "bikeLanes", "gravel", "offroad")},
    }


def same(have: Any, want: Any) -> bool:
    if want is ANY:
        return True
    if isinstance(want, tuple):  # anywhere between the two
        return have is not None and want[0] <= have <= want[1]
    if isinstance(want, bool) or want is None or have is None:
        return have is want
    if isinstance(want, int | float):
        return abs(have - want) <= 0.06 * abs(want) + 0.01
    return have == (
        sorted(want) if isinstance(want, list) and isinstance(have, list) and have == sorted(have) else want
    )


async def _find(said: str) -> Answer:
    if said.lower().startswith("zxq"):
        return Answer()
    where = zlib.crc32(said.lower().encode())
    lat, lon = destination_point(HERE.latitude, HERE.longitude, where % 360, 2000 + where % 9000)
    return Answer(place=Pin(latitude=lat, longitude=lon, name=said))


def _shown(state: PlanState) -> list[dict[str, Any]]:
    km = state.distanceKm or 20.0
    stops = [f"{w.kind.title()} {i + 1}" for w in state.stops for i in range(w.count)]
    return [
        {"number": 1, "name": "North loop", "km": km, "road": 0.8, "bikeLanes": 0.4, "gravel": 0.1, "offroad": 0.05,
         "stops": stops, "selected": True},
        {"number": 2, "name": "Most gravel", "km": round(km * 1.06, 1), "road": 0.6, "bikeLanes": 0.2, "gravel": 0.3,
         "offroad": 0.1, "stops": stops, "selected": False},
    ]  # fmt: skip


async def conversation(claude: Claude, talk: Talk) -> str | None:
    """What goes wrong first in a conversation, or None."""
    state, earlier, before = tidied(talk.plan.model_copy(deep=True)), [], []
    for number, turn in enumerate(talk.turns, start=1):
        shown = [] if state.empty else _shown(state)
        reading = await read(claude, turn.said, state, shown, earlier)
        at = f"turn {number}, {turn.said!r}: "
        if reading.source != "read":
            return at + reading.source
        # As the app does: back first, and then whatever else was said.
        changes = [ch for ch in reading.changes if ch.op != "undo"]
        undone = len(changes) < len(reading.changes)
        if undone and before:
            state = before.pop()
            shown = [] if state.empty else _shown(state)
        screen = None
        if shown:
            stops = {w.kind: [f"{w.kind}-{n}" for n in range(w.count)] for w in state.stops}
            screen = edits.OnScreen(shown[0]["km"] * 1000, stops)
        out = await edits.apply(state, changes, _find, screen)
        wants = dict(turn.now)
        did = {
            "cannot": bool(out.cannot),
            "asked": out.asked[0] if out.asked else None,
            "choose": out.choose,
            "undo": undone,
            "different": out.different or out.state.refusedStops != state.refusedStops,
            "reverse": out.reverse,
            "question": bool(out.questions),
        }
        for what, have in did.items():
            want = wants.pop(what, type(have)() if isinstance(have, bool) else None)
            if want is not ANY and have != want:
                return at + f"{what} is {have!r}, not {want!r} ({out.cannot or [c.op for c in reading.changes]})"
        after = out.state
        unknown = wants.keys() - picture(state).keys()
        assert not unknown, f"no such thing in a plan: {unknown}"
        want_now = {**picture(state), **wants}
        if after != state:
            before.append(state)
        have_now = picture(after)
        wrong = [f"{k} is {have_now[k]!r}, not {want_now[k]!r}" for k in have_now if not same(have_now[k], want_now[k])]
        if wrong:
            return at + "; ".join(wrong)
        state = after
        earlier += [
            {"role": "rider", "text": turn.said},
            {"role": "pathfinder", "text": f"Here are 2 ways, {_shown(state)[0]['km']:g} km."},
        ]
    return None
