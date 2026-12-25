"""What the Pathfinder says, written from the routes that were measured.

Claude reads the rider; it does not answer them. Every sentence here comes from a number or
a place on the route it speaks of, so it cannot promise a cafe the ride does not pass.
"""

from __future__ import annotations

import math
from contextvars import ContextVar
from typing import Any

from app.core.geo import bearing_deg, haversine_m
from app.pathfinder import goals
from app.pathfinder.search import DISTANCE_OK, Found, on_road
from app.pathfinder.shape import MUST
from app.pathfinder.state import Pin, PlanState

STOP_NAMES = {
    "PUB": ("pub", "pubs"),
    "CAFE": ("café", "cafés"),
    "FOOD": ("place to eat", "places to eat"),
    "VIEWPOINT": ("viewpoint", "viewpoints"),
    "NATURE": ("green place", "green places"),
    "HISTORICAL": ("old place", "old places"),
    "CULTURAL": ("museum or gallery", "museums or galleries"),
    "LANDMARK": ("sight", "sights"),
    "TRAIL": ("trail", "trails"),
}
SURFACE_NAMES = {"road": "tarmac", "bikeLanes": "bike lanes", "gravel": "gravel", "offroad": "off-road"}
SUPERLATIVES = {
    "road": "Most tarmac",
    "bikeLanes": "Most bike lanes",
    "gravel": "Most gravel",
    "offroad": "Most off-road",
}
# How the rider being answered counts distance; set once per request.
miles: ContextVar[bool] = ContextVar("pathfinder_miles", default=False)
COMPASS = ("North", "North-east", "East", "South-east", "South", "South-west", "West", "North-west")


def stops_named(kind: str, count: int) -> str:
    one, many = STOP_NAMES[kind]
    return f"{count} {one if count == 1 else many}"


def listed(names: list[str]) -> str:
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1] if names else ""


def km(metres: float) -> str:
    value, unit = (metres / 1609.344, "mi") if miles.get() else (metres / 1000, "km")
    return f"{value:.1f}".rstrip("0").rstrip(".") + f" {unit}"


def climbing(metres: float) -> str:
    return f"{round(metres * 3.28084)} ft of climbing" if miles.get() else f"{round(metres)} m of climbing"


def percent(share: float) -> str:
    return f"{round(share * 100)}%"


def checks(found: Found, state: PlanState, names: dict[str, str]) -> list[dict[str, Any]]:
    """Each thing asked for, and how this ride does at it. Nothing asked, nothing listed.

    `names` gives the checkpoints' names by pin id.
    """
    out: list[dict[str, Any]] = []

    def say(kind: str, met: bool, text: str) -> None:
        out.append({"kind": kind, "met": met, "text": text})

    if state.distanceKm:
        off = abs(found.metres / 1000 - state.distanceKm) / state.distanceKm
        near = off <= 0.03
        say(
            "distance",
            off <= DISTANCE_OK,
            km(found.metres) if near else f"{km(found.metres)}, you asked for {km(state.distanceKm * 1000)}",
        )
    out += [task_check(one) for one in found.done if one.task.required or one.met]
    for pin in state.checkpoints:
        if pin.around is not None:
            out.append(_round(pin, found.around.get(pin.id), sum(1 for n in found.nodes if n.ref == pin.id and n.says)))
    quests = {p.id for p in state.checkpoints if p.quest}
    fought = [one.task.at for one in found.done if one.task.at is not None]
    for node in found.nodes:
        if node.role != MUST or node.ref not in names:
            continue
        if node.ref in quests and any(haversine_m(*node.point, *at) < 50 for at in fought):
            continue  # what it does about the creature there has been said
        off = min(haversine_m(*node.point, c[1], c[0]) for c in found.coords)
        name = names[node.ref]
        # A park's middle has no road through it; its edge is still the park.
        if node.ref in quests:
            # A quest's own words for what is done there: "Reach Parliament Hill".
            say("place", off <= 400, name if off <= 400 else f"{name}: this way only gets within {km(off)}")
        else:
            say("place", off <= 400, f"Passes {name}" if off <= 400 else f"Gets within {km(off)} of {name}")
    for wish in state.stops:
        on = [s.name for s in found.stops if s.category == wish.kind]
        text = (
            f"{stops_named(wish.kind, len(on))}: {listed(on)}" if on else f"No {STOP_NAMES[wish.kind][0]} near this way"
        )
        if 0 < len(on) < wish.count:
            text += f". You asked for {wish.count}"
        say("stop", len(on) >= wish.count, text)
    shares = found.shares
    for kind, wanted in state.surface.asked().items():
        got, name = shares[kind], SURFACE_NAMES[kind]
        if wanted == 0:
            say("surface", got <= 0.05, f"No {name}" if got < 0.01 else f"{percent(got)} {name}, you asked for none")
        else:
            met = got >= wanted - 0.07
            say("surface", met, f"{percent(got)} {name}" + ("" if met else f", you asked for {percent(wanted)}"))
    if state.quiet is not None and state.quiet > 0.5:
        say(
            "quiet",
            found.busy <= 0.1,
            f"{percent(found.busy)} on main roads" if found.busy >= 0.01 else "No main roads",
        )
    if state.hills is not None:
        up = found.climb_per_km * found.metres / 1000
        say(
            "hills",
            found.climb_per_km <= 9 if state.hills < 0.5 else found.climb_per_km >= 9,
            climbing(up),
        )
    if state.is_loop and found.twice >= 0.5:
        say("back", False, "Comes back the same way")
    for avoided in state.avoid:
        still = on_road(found, avoided.name) or _inside(found, avoided)
        say("avoid", not still, f"Still uses {avoided.name}" if still else f"Keeps off {avoided.name}")
    return out


def _round(pin: Pin, metres: float | None, laps: int) -> dict[str, Any]:
    """How far it rides round a place it was to be ridden round."""
    name, wish = pin.name or "your place", pin.around
    assert wish is not None
    if metres is None:
        return {"kind": "around", "met": False, "text": f"I can't find a way round {name}"}
    times = f" ({laps} laps)" if laps > 1 else ""
    text, met = f"{km(metres)} around {name}{times}", True
    if wish.km:
        low, high = wish.km * 1000, (wish.kmMax or wish.km) * 1000
        met = low * 0.85 <= metres <= high * 1.15
        if not met:
            text += f", you asked for {km(low)}" + (f" to {km(high)}" if high > low else "")
    return {"kind": "around", "met": met, "text": text}


FORMS = {"LOOP": "loop", "TRIANGLE": "triangle", "SQUARE": "square", "STAR": "star", "ZIGZAG": "zigzag"}


def task_check(done: goals.Done) -> dict[str, Any]:
    """What the ride does about a creature or a quest's goal, in the words of the goal."""
    way, task = done.way, done.task
    got, need = int(done.got), math.ceil(way.need)
    if way.kind == goals.TILES:
        has, asks = f"{got} {'new ' if way.fresh else ''}tile{'' if got == 1 else 's'}", str(need)
    elif way.kind == goals.NEW_ROADS:
        has, asks = f"{km(done.got)} of new roads", km(way.need)
    elif way.kind == goals.CLIMB:
        has, asks = climbing(done.got), climbing(way.need).removesuffix(" of climbing")
    elif way.kind == goals.PASS:
        has, asks = f"Passes {got} of them", str(need)
    elif way.kind == goals.EDGE:
        has, asks = f"{percent(done.got / 100)} of the edge", percent(way.need / 100)
    elif way.kind == goals.FORM:
        has = f"{'Makes' if done.met else 'No room for'} a {FORMS.get(way.form, 'shape')} shape"
        asks = ""
    else:
        has, asks = f"stop there and {way.hint}", ""
    if not task.creature:
        text = has + ("" if done.met or not asks else f", the quest asks for {asks}")
        return {"kind": "task", "met": done.met, "text": text}
    name = task.name if task.name.lower().startswith("the ") else f"the {task.name}"
    if done.off_m > goals.CREATURE_REACH_M:
        text = f"Gets within {km(done.off_m)} of {name}, not close enough to defeat it"
    elif way.kind == goals.NOTE:
        text = f"To defeat {name}, {has}"
    elif done.met:
        text = f"Defeats {name}: {has[0].lower() + has[1:]} near it" + (f" (needs {asks})" if asks else "")
    else:
        text = f"Won't defeat {name}: {has[0].lower() + has[1:]} near it" + (f", it takes {asks}" if asks else "")
    return {"kind": "task", "met": done.met, "text": text}


def _inside(found: Found, avoided: Any) -> bool:
    if avoided.around is None:
        return False
    reach = 0.8 * (avoided.radiusMeters or 900.0)
    return any(haversine_m(*avoided.around.point, c[1], c[0]) < reach for c in found.coords[::5])


def names(options: list[Found], state: PlanState) -> list[str]:
    """What sets each ride apart, in a few words; no two the same."""
    out: list[str] = []
    for i, ride in enumerate(options):
        others = [o for o in options if o is not ride]
        picks: list[str] = []
        if others:
            for kind in state.surface.asked():
                if ride.shares[kind] >= max(o.shares[kind] for o in others) + 0.05 and state.surface.asked()[kind] > 0:
                    picks.append(SUPERLATIVES[kind])
            if ride.busy <= min(o.busy for o in others) - 0.05:
                picks.append("Quietest")
            if ride.metres <= 0.88 * min(o.metres for o in others):
                picks.append("Shortest")
            if ride.climb_per_km <= 0.7 * min(o.climb_per_km for o in others) and state.hills is not None:
                picks.append("Flattest")
            if ride.shares["gravel"] + ride.shares["offroad"] >= 0.1 + max(
                o.shares["gravel"] + o.shares["offroad"] for o in others
            ):
                picks.append("Most gravel")
        picks.append(f"{_side(ride, state)} {'loop' if state.is_loop else 'way'}")
        picks += [f"{picks[-1]} {n}" for n in range(2, 9)]
        out.append(next(p for p in picks if p not in out))
        del i
    return out


def _side(ride: Found, state: PlanState) -> str:
    """Which way it goes: from the start for a loop, off the straight line for the rest."""
    coords = ride.coords
    lat = sum(c[1] for c in coords) / len(coords)
    lon = sum(c[0] for c in coords) / len(coords)
    first, last = coords[0], coords[-1]
    origin = (first[1], first[0]) if state.is_loop else ((first[1] + last[1]) / 2, (first[0] + last[0]) / 2)
    return COMPASS[round(bearing_deg(*origin, lat, lon) / 45) % 8]


def answer(
    before: PlanState | None,
    after: PlanState,
    listed_checks: list[dict[str, Any]],
    metres: float,
    metres_before: float | None,
    count: int,
    cannot: list[str],
    *,
    climb_change: float | None = None,
    floor: float = 0.0,
    turned: bool = False,
) -> str:
    """The Pathfinder's reply about the ride on screen."""
    said: list[str] = []
    first = before is None or metres_before is None
    changed = {k for k in PlanState.model_fields if before is not None and getattr(before, k) != getattr(after, k)}
    about = {
        "stops": "stop",
        "refusedStops": "stop",
        "surface": "surface",
        "quiet": "quiet",
        "hills": "hills",
        "checkpoints": "place",
        "avoid": "avoid",
    }
    kinds = {about[k] for k in changed if k in about}
    # How far round the park, and what it does about the creature: said without being asked.
    always = {"around", "task"} if first else {"around"} if "checkpoints" in changed else set()
    told = [c for c in listed_checks if (first and not c["met"]) or c["kind"] in kinds | always]
    missed = [c for c in listed_checks if not c["met"] and c not in told]
    if first:
        said.append("Here is a way." if count == 1 else f"Here are {count} ways.")
    if turned:
        said.append("The other way round now.")
    said += _moved(before, after, changed)
    for check in told:
        said.append(check["text"] + ".")
        if check["kind"] == "hills" and climb_change is not None and abs(climb_change) >= 5:
            more = climbing(abs(climb_change)).removesuffix(" of climbing")
            said[-1] = f"{check['text']}, {more} {'more' if climb_change > 0 else 'less'}."
    if first and any(c["kind"] == "around" for c in told) and not after.distanceKm:
        said.append(f"{km(metres)} in all.")
    if not first and metres_before is not None:
        gap = metres - metres_before
        if abs(gap) < 150:
            said.append(f"Still {km(metres)}.")
        else:
            said.append(f"Now {km(metres)}, {km(abs(gap))} {'longer' if gap > 0 else 'shorter'}.")
    said += [c["text"] + "." for c in missed if c["kind"] != "distance" or "distanceKm" in changed or first]
    if after.distanceKm and floor > after.distanceKm * 1000 * (1 + DISTANCE_OK) and (first or "distanceKm" in changed):
        said.append(f"Your places alone need {km(floor)}.")
    said += [cannot_say(c) for c in cannot]
    return " ".join(said)


def _moved(before: PlanState | None, after: PlanState, changed: set[str]) -> list[str]:
    """Where it starts and ends, when that is what changed."""
    if before is None:
        return []
    said = []
    if before.begins.point != after.begins.point:
        named = after.start.name if after.start else "where you are"
        said.append(f"Starts from {named or 'the new place'}.")
    if "destination" in changed and after.destination is not None:
        way = ", one way" if before.is_loop and not after.is_loop else ""
        said.append(f"Goes to {after.destination.name or 'the new place'}{way}.")
    elif before.is_loop != after.is_loop:
        said.append("Comes back to the start." if after.is_loop else "Goes one way.")
    return said


def cannot_say(what: str) -> str:
    return (
        f"I can't {what}."
        if what.split(" ")[0] in {"skip", "remove", "avoid", "add", "change"}
        else f"I can't do that yet: {what}."
    )


NOTHING_TO_CHANGE = "Tell me what to change, like “shorter”, “past a pub” or “avoid main roads”."
NO_READER = "I can't read messages right now. The buttons above still work."
NOT_READ = "I didn't catch that. Try it in other words."
NO_WAY = "I can't find a way through all of that. Try moving a place, or take one out."
