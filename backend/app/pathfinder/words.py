"""What the Pathfinder says, written from the routes that were measured.

Claude reads the rider; it does not answer them. Every sentence here comes from a number or
a place on the route it speaks of, so it cannot promise a cafe the ride does not pass.
"""

from __future__ import annotations

from contextvars import ContextVar
from typing import Any

from app.core.geo import bearing_deg, haversine_m
from app.pathfinder.search import DISTANCE_OK, Found, on_road
from app.pathfinder.shape import MUST
from app.pathfinder.state import PlanState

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
    for node in found.nodes:
        if node.role != MUST or node.ref not in names:
            continue
        off = min(haversine_m(*node.point, c[1], c[0]) for c in found.coords)
        name = names[node.ref]
        # A park's middle has no road through it; its edge is still the park.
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
    told = [c for c in listed_checks if (first and not c["met"]) or c["kind"] in kinds]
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
