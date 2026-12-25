"""What the Pathfinder says, written from the routes that were measured.

Claude reads the rider; it does not answer them. Every sentence here comes from a number or
a place on the route it speaks of, so it cannot promise a cafe the ride does not pass.
"""

from __future__ import annotations

import math
from collections.abc import Callable, Sequence
from contextvars import ContextVar
from typing import Any

from app.core.geo import bearing_deg, haversine_m
from app.discoveries.models import Discovery
from app.pathfinder import goals
from app.pathfinder.search import Found, on_road
from app.pathfinder.shape import MUST
from app.pathfinder.state import DESTINATION, Pin, PlanState, StopWish
from app.pathfinder.stops import Kept, Note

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
    "BAKERY": ("bakery", "bakeries"),
    "ICE_CREAM": ("ice cream stop", "ice cream stops"),
    "BIKE_SHOP": ("bike shop", "bike shops"),
    "STATION": ("station", "stations"),
    "WATER": ("water tap", "water taps"),
    "TOILETS": ("toilet stop", "toilet stops"),
    "SHOP": ("shop", "shops"),
}
PARTS = {"start": "near the start", "halfway": "about halfway", "end": "near the end", "finish": "at the finish"}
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


def brief(name: str | None, unnamed: str) -> str:
    """A place's name without the street and town it was told apart by."""
    return (name or "").split(",")[0].strip() or unnamed


def whereabouts(wish: StopWish, state: PlanState) -> str:
    """Where on the ride a stop was asked for, to follow its name: "after Richmond Park"."""
    spot = wish.at
    if spot is None:
        return ""

    def called(ref: str | None) -> str | None:
        if ref in STOP_NAMES:
            return f"the {STOP_NAMES[ref][0]}"
        if ref == DESTINATION:
            return brief(state.destination.name, "the end") if state.destination else None
        return next((brief(p.name, "your point") for p in state.checkpoints if p.id == ref), None)

    after, before = called(spot.after), called(spot.before)
    said = []
    if after and before:
        said.append(f"between {after} and {before}")
    elif after or before:
        said.append(f"after {after}" if after else f"before {before}")
    if spot.near is not None:
        said.append(f"near {brief(spot.near.name, 'your place')}")
    if spot.part is not None:
        said.append(PARTS[spot.part])
    low, high = spot.fromKm, spot.toKm
    if low is not None and low < 0 and high is None:
        said.append(f"in the last {km(-low * 1000)}")
    elif high is not None and high > 0 and not low:
        said.append(f"in the first {km(high * 1000)}")
    elif low is not None and low >= 0:
        said.append(f"about {km((low + 1) * 1000 if high and high > low + 1 else low * 1000)} in")
    return ", ".join(said)


def asked_length(state: PlanState) -> str:
    if state.minutes:
        hours, minutes = divmod(round(state.minutes), 60)
        return " ".join([f"{hours} h"] * bool(hours) + [f"{minutes} min"] * bool(minutes))
    low, high = state.distanceMinKm, state.distanceMaxKm
    if low and high:
        return f"{km(low * 1000)} to {km(high * 1000)}"
    if low or high:
        return f"at least {km((low or 0) * 1000)}" if low else f"at most {km((high or 0) * 1000)}"
    return km((state.distanceKm or 0) * 1000)


def listed(names: list[str]) -> str:
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1] if names else ""


def km(metres: float) -> str:
    value, unit = (metres / 1609.344, "mi") if miles.get() else (metres / 1000, "km")
    return f"{value:.1f}".rstrip("0").rstrip(".") + f" {unit}"


def climbing(metres: float) -> str:
    return f"{round(metres * 3.28084)} ft of climbing" if miles.get() else f"{round(metres)} m of climbing"


def percent(share: float) -> str:
    return f"{round(share * 100)}%"


def checks(
    found: Found,
    state: PlanState,
    names: dict[str, str],
    *,
    notes: dict[int, Note] | None = None,
    floor: float = 0.0,
    others: Sequence[Found] = (),
    seconds: float | None = None,
) -> list[dict[str, Any]]:
    """Each thing asked for, and how this ride does at it, with the reason when it falls
    short. Nothing asked, nothing listed.

    `names` gives the checkpoints' names by pin id, `notes` what was learnt looking for each
    stop, `floor` what the places need by themselves and `others` the rides it stands beside.
    """
    out: list[dict[str, Any]] = []

    def say(kind: str, met: bool, text: str, why: str | None = None) -> None:
        out.append({"kind": kind, "met": met, "text": text, **({"why": why} if why and not met else {})})

    def best(value: Callable[[Found], float]) -> bool:
        return all(value(found) <= value(o) + 0.005 for o in others)

    length = state.length_m
    if length is not None and state.distanceKm:
        low, high = length
        ranged = bool(state.distanceMinKm or state.distanceMaxKm)
        met = low * (0.98 if ranged else 1) <= found.metres <= high * (1.02 if ranged else 1)
        near = met if ranged else abs(found.metres / 1000 - state.distanceKm) / state.distanceKm <= 0.03
        ridden = km(found.metres)
        if state.minutes and seconds:
            ridden += f", about {round(seconds / 300) * 5 // 60} h {round(seconds / 300) * 5 % 60} min"
            ridden = ridden.replace("about 0 h ", "about ").replace(" 0 min", "")
        why = None
        if found.metres > high and found.stops and floor <= high:
            why = f"Going by way of {'the stop' if len(found.stops) == 1 else 'all the stops'} takes that long"
        elif floor > high * 1.02:
            why = f"Your places alone need {km(floor)}"
        elif not met:
            why = "It is as near as the roads here come to it" if best(lambda f: _off(f, low, high)) else None
        say("distance", met, ridden if near else f"{ridden}, you asked for {asked_length(state)}", why)
    out += [task_check(one) for one in found.done if one.task.required or one.met]
    for pin in state.checkpoints:
        if pin.around is not None:
            out.append(_round(pin, found.around.get(pin.id), sum(1 for n in found.nodes if n.ref == pin.id and n.says)))
        elif pin.follow is not None and pin.id in found.along:
            out.append(_kept_to(pin, found.along[pin.id]))
    quests = {p.id for p in state.checkpoints if p.quest}
    # A goal in several places has a pin on the first of them: the goal is what is told.
    told = {one.task.name for one in found.done}
    fought = [one.task.at for one in found.done if one.task.at is not None]
    for node in found.nodes:
        if node.role != MUST or node.ref not in names:
            continue
        if node.ref in quests and any(haversine_m(*node.point, *at) < 50 for at in fought):
            continue  # what it does about the creature there has been said
        off = min(haversine_m(*node.point, c[1], c[0]) for c in found.coords)
        name = names[node.ref]
        if node.ref in quests and name in told and off <= 400:
            continue
        # A park's middle has no road through it; its edge is still the park.
        if node.ref in quests:
            # A quest's own words for what is done there: "Reach Parliament Hill".
            say("place", off <= 400, name if off <= 400 else f"{name}: this way only gets within {km(off)}", NO_CLOSER)
        else:
            text = f"Passes {name}" if off <= 400 else f"Gets within {km(off)} of {name}"
            say("place", off <= 400, text, NO_CLOSER)
    for i, kept in enumerate(found.kept):
        out += _stop_checks(kept, state, (notes or {}).get(i) or Note())
    shares = found.shares
    for kind, wanted in state.surface.asked().items():
        got, name = shares[kind], SURFACE_NAMES[kind]
        if wanted == 0:
            text = f"No {name}" if got < 0.01 else f"{percent(got)} {name}, you asked for none"
            why = "It is the least I found" if best(lambda f, k=kind: f.shares[k]) else None
            say("surface", got <= 0.05, text, why)
        else:
            met = got >= wanted - 0.07
            most = best(lambda f, k=kind: -f.shares[k])
            text = f"{percent(got)} {name}" + ("" if met else f", you asked for {percent(wanted)}")
            say("surface", met, text, "That is the most I found around here" if most else "Another of these has more")
    if state.quiet is not None and state.quiet > 0.5:
        say(
            "quiet",
            found.busy <= 0.1,
            f"{percent(found.busy)} on main roads" if found.busy >= 0.01 else "No main roads",
            "It is the quietest way I found" if best(lambda f: f.busy) else "Another of these is quieter",
        )
    if state.hills is not None:
        up = found.climb_per_km * found.metres / 1000
        say(
            "hills",
            found.climb_per_km <= 9 if state.hills < 0.5 else found.climb_per_km >= 9,
            climbing(up),
            f"Another of these is {'flatter' if state.hills < 0.5 else 'hillier'}"
            if not best(lambda f: f.climb_per_km * (1 if state.hills < 0.5 else -1))
            else "It is the flattest way I found"
            if state.hills < 0.5
            else "There are no bigger hills near this way",
        )
    if state.is_loop and found.twice >= 0.5:
        say("back", False, "Comes back the same way", _other_way_home(others))
    for avoided in state.avoid:
        still = on_road(found, avoided.name) or _inside(found, avoided)
        say(
            "avoid",
            not still,
            f"Still uses {avoided.name}" if still else f"Keeps off {avoided.name}",
            "I found no way round it",
        )
    return out


NO_CLOSER = "No road I know goes closer"


def _other_way_home(others: Sequence[Found]) -> str:
    if any(o.twice < 0.5 for o in others):
        return "The other rides here come home another way"
    return "I found no other way home that fits"


def _off(found: Found, low: float, high: float) -> float:
    return max(low - found.metres, found.metres - high, 0.0) / 1000


def _stop_checks(kept: Kept, state: PlanState, note: Note) -> list[dict[str, Any]]:
    """The places for one wish, where on the ride they are, and what stood in the way."""
    wish, out = kept.wish, []
    one, many = STOP_NAMES[wish.kind]
    where = whereabouts(wish, state)
    where = f" {where}" if where else ""
    if kept.right:
        text = f"{stops_named(wish.kind, len(kept.right))}{where}: {listed([s.name for s in kept.right])}"
        short = kept.missing > 0 and not kept.wrong
        if short:
            text += f". You asked for {wish.count}"
        entry: dict[str, Any] = {"kind": "stop", "met": not short, "text": text}
        if short:
            entry["why"] = f"I found no more {many} close enough to it"
        elif note.unsure and wish.like:
            entry |= {"met": False, "why": f"The map doesn't say if it has {wish.like}, so check first"}
        out.append(entry)
    if kept.wrong:
        found = listed([s.name for s in kept.wrong])
        text = f"{stops_named(wish.kind, len(kept.wrong))}, but not{where}: {found}"
        out.append({"kind": "stop", "met": False, "text": text, "why": _why_none(wish, note, where, kept.wrong[0])})
    if not kept.right and not kept.wrong:
        text = f"No {one}{where}" if where else f"No {one} near this way"
        out.append({"kind": "stop", "met": False, "text": text, "why": _why_none(wish, note, where)})
    return out


def _why_none(wish: StopWish, note: Note, where: str, elsewhere: Discovery | None = None) -> str:
    one = STOP_NAMES[wish.kind][0]
    if note.failed:
        return f"I couldn't look up {STOP_NAMES[wish.kind][1]} just now, so try again in a minute"
    if note.untried:
        return f"I couldn't work out a way past the {STOP_NAMES[wish.kind][1]} there, so try again in a minute"
    if note.nearest is None:
        return f"The map shows no {one} there" if where else f"The map shows no {one} around here"
    if elsewhere is not None and note.nearest.id == elsewhere.id:
        return "There is none nearer to where you wanted it"
    off = f"{km(note.nearest_m)} off"
    return (
        f"The nearest one there is {note.nearest.name}, {off}"
        if where
        else f"The nearest is {note.nearest.name}, {off}"
    )


def _kept_to(pin: Pin, metres: float) -> dict[str, Any]:
    """How far it rides along a path or river it was to be ridden along."""
    name, wanted = pin.name or "it", (pin.follow.km or 0) * 1000 if pin.follow else 0.0
    met = metres >= 0.75 * wanted
    check: dict[str, Any] = {"kind": "around", "met": met, "text": f"{km(metres)} along {name}"}
    if not met:
        check["text"] += f", you asked for {km(wanted)}"
        check["why"] = "That is as much of it as fits this way"
    return check


def _round(pin: Pin, metres: float | None, laps: int) -> dict[str, Any]:
    """How far it rides round a place it was to be ridden round."""
    name, wish = pin.name or "your place", pin.around
    assert wish is not None
    if metres is None:
        text = f"I can't find a way round {name}"
        why = "I found no loop of roads and paths there"
        return {"kind": "around", "met": False, "text": text, "why": why}
    times = f" ({laps} laps)" if laps > 1 else ""
    text, met = f"{km(metres)} around {name}{times}", True
    if wish.km:
        low, high = wish.km * 1000, (wish.kmMax or wish.km) * 1000
        met = low * 0.85 <= metres <= high * 1.15
        if not met:
            text += f", you asked for {km(low)}" + (f" to {km(high)}" if high > low else "")
            why = f"One lap there is about {km(metres / max(1, laps))}, and I only ride whole ones"
            return {"kind": "around", "met": met, "text": text, "why": why}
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
        has, asks = f"{task.name}: this way passes {got}", str(need)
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
        return {"kind": "task", "met": False, "text": text, "why": NO_CLOSER}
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
    turned: bool = False,
    notes: Sequence[str] = (),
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
    if first and any(w.at for w in after.stops):
        # That the pub is after the park is what they will look for.
        always |= {"stop"}
    told = [c for c in listed_checks if (first and not c["met"]) or c["kind"] in kinds | always]
    missed = [c for c in listed_checks if not c["met"] and c not in told]
    if first:
        said.append("Here is a way." if count == 1 else f"Here are {count} ways.")
    if turned:
        said.append("The other way round now.")
    said += notes
    said += _moved(before, after, changed)
    for check in told:
        said.append(told_with_why(check))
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
    said += [told_with_why(c) for c in missed if c["kind"] != "distance" or "distanceKm" in changed or first]
    said += [cannot_say(c) for c in cannot]
    return " ".join(said)


def told_with_why(check: dict[str, Any]) -> str:
    return check["text"] + "." + (f" {check['why']}." if check.get("why") else "")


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
    if what.startswith("I "):
        return f"{what}."
    return (
        f"I can't {what}."
        if what.split(" ")[0] in {"skip", "remove", "avoid", "add", "change", "turn"}
        else f"I can't do that yet: {what}."
    )


def tell(
    topic: str,
    name: str,
    metres: float,
    seconds: float,
    climb_m: float,
    listed_checks: list[dict[str, Any]],
    shares: dict[str, float],
    stops: list[str],
) -> str:
    """The answer to a question about the ride on screen, from what was measured on it."""
    if topic == "thanks":
        return "Any time. Have a good one."
    if topic == "length":
        hours, minutes = divmod(round(seconds / 60), 60)
        return f"{name} is {km(metres)}, about {f'{hours} h ' if hours else ''}{minutes} min without stops."
    if topic == "hills":
        return f"{name} has {climbing(climb_m)}."
    if topic == "surface":
        parts = [f"{percent(shares.get(k, 0.0))} {SURFACE_NAMES[k]}" for k in ("road", "gravel", "offroad")]
        return f"{name} is {listed(parts)}, with {percent(shares.get('bikeLanes', 0.0))} on bike lanes."
    if topic == "stops" and not stops:
        # One asked for and not found is not one nobody asked for.
        missing = [told_with_why(c) for c in listed_checks if c["kind"] == "stop" and not c["met"]]
        if missing:
            return " ".join(missing)
    if topic == "stops":
        return f"{name} stops at {listed(stops)}." if stops else f"{name} has no stops yet. Ask me for one."
    short = [told_with_why(c) for c in listed_checks if not c["met"]]
    done = [c["text"] for c in listed_checks if c["met"]]
    if short:
        return " ".join(short)
    return f"{name} does all you asked: {'; '.join(done)}." if done else f"{name} suits how you usually ride."


UNDONE = "Back to how it was."
NOTHING_TO_CHANGE = "Tell me what to change, like “shorter”, “a pub after the park” or “avoid main roads”."
NO_READER = "I can't read messages right now. The buttons above still work."
NOT_READ = "I couldn't read that just now. Try again, or use the buttons above."
NO_ANSWER = "The maps aren't answering right now. Your plan is kept, so try again in a minute."


def no_way(state: PlanState) -> str:
    if state.start is not None:
        return f"I know no roads near {state.start.name or 'that start'}. Move the start and I'll look again."
    return "I know no roads near where you are. Set a start and I'll look again."
