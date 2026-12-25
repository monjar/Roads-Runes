"""What a rider says to the Pathfinder, read by Claude into changes to the plan.

One reader for the first sentence and every one after it: "a 20 km loop with a cafe" and
"actually make it two cafes" are both changes to a plan, the first one to an empty one.

Claude returns names and numbers, never a coordinate and never a promise. `places.py` finds
the names, `edits.py` applies the changes, the roads decide what comes of them, and the
reply is written from the route that was measured (`words.py`). So a wrong reading costs an
undo; it cannot send a rider somewhere that does not exist or claim a cafe that is not there.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any

from app.core.llm import LLMClient
from app.pathfinder.state import SURFACES, Pin, PlanState

KINDS = ["PUB", "CAFE", "FOOD", "VIEWPOINT", "NATURE", "HISTORICAL", "CULTURAL", "LANDMARK", "TRAIL"]
OPS = [
    "set_start",
    "start_here",
    "set_destination",
    "clear_destination",
    "add_checkpoint",
    "remove_checkpoint",
    "ride_around",
    "laps_around",
    "set_distance",
    "change_distance",
    "scale_distance",
    "clear_distance",
    "set_loop",
    "set_stops",
    "remove_stops",
    "other_stops",
    "set_surface",
    "clear_surface",
    "set_quiet",
    "set_hills",
    "set_scenic",
    "avoid",
    "stop_avoiding",
    "choose_option",
    "different_routes",
    "reverse",
    "undo",
    "start_over",
    "cannot",
]

SYSTEM = """You turn what a rider says into changes to their ride plan. Riders cycle, run or walk.

You get the plan as it is now, the routes on screen, the last few messages, and the new message. Return the changes the new message asks for, in order, and nothing it does not ask for. The plan keeps everything you leave alone. Usually that is one or two changes. Return an empty list when the message asks for nothing (a thank you, a question).

Each change has an `op` and uses only the fields named here; the others are null.

Places. `place` is the name as the rider said it, trimmed to the name, with its area if they gave one ("Tate Modern museum London"). Never coordinates, and never a description ("somewhere nice").
- set_start (place): the ride starts there. "from X", "start at X". "Start here", "from home", "from my location" is start_here.
- set_destination (place): the ride goes TO there: "to X", "take me to X", "finish at X", "ending in X". "To X and back" is set_destination plus set_loop true. "A loop to X" too.
- add_checkpoint (place, position): a NAMED place to pass on the way: "through X", "past X", "via X", "visit X". `position` is null, or 1 for "first".
- ride_around (place, number, number_to): ride round INSIDE or around a named place, not only through it: "around X", "a loop in X", "20 km in X", "explore X". `number` is the km to ride there, only when the distance belongs to the place ("20-30k around the park" is number 20, number_to 30); otherwise null. A distance for the whole ride is set_distance as always: "a 40 km ride with a loop of X" is set_distance 40 and ride_around with number null. "Around the park" means the park they already named.
- laps_around (place, number): so many laps of a named place: "3 laps of X".
  Either of these also takes the ride there: do not add a checkpoint for X as well. If they then go on somewhere ("and end at Y"), that is set_destination Y.
- remove_checkpoint (place), clear_destination.
  A named place is never a stop: "the Moby Dick pub" is a place; "a pub" is a stop.

Stops: any places of a kind, chosen for the rider.
- set_stops (kind, number, nice): how many of that kind the ride should pass IN TOTAL. "Go through 2 nice cafes" is kind CAFE, number 2, nice true. "One more cafe" is the number in the plan plus one. No number: 1 for "a", 2 for "some" or a plural. nice is true for nice, good, best, cosy, proper; otherwise false.
  Kinds: PUB (pub, bar, pint), CAFE (cafe, coffee, cake), FOOD (lunch, restaurant), VIEWPOINT (views, lookout), NATURE (park, woods, river, lake), HISTORICAL (castle, church, ruins), CULTURAL (museum, gallery), LANDMARK (sights), TRAIL.
- remove_stops (kind, or null for all). other_stops (kind or null): the same number, different places ("a different cafe").

Distance, in km. Convert miles (1.61). Convert time at 15 km/h riding, 9 running, 5 walking.
- set_distance (number): "20 km", "make it 30". "Up to 40" is 40. "20 to 30" is 25.
- change_distance (number, negative for shorter): "5 km longer", "10 minutes shorter".
- scale_distance (number): no amount given. "Shorter" 0.8, "a bit shorter" 0.9, "much longer" 1.5, "half as long" 0.5.
- clear_distance: "any distance".
- set_loop (yes): true for loop, circular, round trip, there and back, come home; false for one way.

Roads.
- set_surface (surface, share): how much of the ride is on it, 0 to 1. surface is road (tarmac, paved), bikeLanes (bike lanes, cycle paths), gravel, or offroad (trails, dirt, mud, singletrack). "Some" 0.3, "more" 0.2 above what the route on screen has, "mostly" 0.7, "all" or "only" 1, "no gravel" gravel 0. "Off road" alone means offroad; "gravel and off road" is both.
- clear_surface (surface or null for all).
- set_quiet (share): 0.9 for quiet, calm, safe, no traffic, avoid main or busy roads; 0.2 for "traffic is fine", fast, direct.
- set_hills (share): 0.1 flat, easy, no hills; 0.3 less climbing; 0.9 hilly, climbs, hard.
- set_scenic (share): 0.9 scenic, pretty.
- avoid (place): stay off a NAMED road or place ("avoid the A2", "not through Peckham"). stop_avoiding (place).

The routes on screen.
- choose_option (number): "the second one", "I like the gravel one". Say other changes to it after.
- different_routes: "show me others", "something else", "surprise me", with no other wish.
- reverse: the same loop ridden the other way round.
- undo: "go back", "undo that". start_over: "forget all that".

cannot (place): they want a change to the ride that none of these make, such as avoiding traffic lights or riding with the wind behind. `place` says what in a few words.

Examples
"Make it go through 2 nice cafes" -> set_stops CAFE 2 nice
"take out the pub and make it shorter" -> remove_stops PUB, scale_distance 0.8
"no cafes" -> remove_stops CAFE
"start from Clapham Junction instead" -> set_start "Clapham Junction"
"ride out to Hyde Park, 10 to 15 km round it, finish at Paddington station" -> ride_around "Hyde Park" 10 to 15, set_destination "Paddington station"
"a loop around Victoria Park" -> ride_around "Victoria Park", set_loop true
"30k gravel loop through Richmond Park, home by a pub" -> set_distance 30, set_surface gravel 0.7, set_loop true, add_checkpoint "Richmond Park", set_stops PUB 1
"""

SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "changes": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "op": {"type": "string", "enum": OPS},
                    "place": {"type": ["string", "null"]},
                    "kind": {"anyOf": [{"type": "string", "enum": KINDS}, {"type": "null"}]},
                    "surface": {"anyOf": [{"type": "string", "enum": list(SURFACES)}, {"type": "null"}]},
                    "number": {"type": ["number", "null"]},
                    "number_to": {"type": ["number", "null"]},
                    "share": {"type": ["number", "null"]},
                    "position": {"type": ["integer", "null"]},
                    "yes": {"type": ["boolean", "null"]},
                    "nice": {"type": ["boolean", "null"]},
                },
                "required": [
                    "op",
                    "place",
                    "kind",
                    "surface",
                    "number",
                    "number_to",
                    "share",
                    "position",
                    "yes",
                    "nice",
                ],
                "additionalProperties": False,
            },
        }
    },
    "required": ["changes"],
    "additionalProperties": False,
}


@dataclass(frozen=True)
class Change:
    op: str
    place: str | None = None
    kind: str | None = None
    surface: str | None = None
    number: float | None = None
    number_to: float | None = None
    share: float | None = None
    position: int | None = None
    yes: bool | None = None
    nice: bool = False


@dataclass
class Reading:
    changes: list[Change] = field(default_factory=list)
    # "read", or why not: "unavailable" with no Claude, "unreadable" when it gave nothing usable.
    source: str = "read"


def described(state: PlanState, options: list[dict[str, Any]]) -> dict[str, Any]:
    """The plan and the routes on screen, as the reader sees them: names and numbers only."""
    plan: dict[str, Any] = {
        "start": state.start.name or "a point on the map" if state.start else "here",
        "destination": (state.destination.name or "a point on the map") if state.destination else None,
        "checkpoints": [_checkpoint(p) for p in state.checkpoints],
        "distanceKm": state.distanceKm,
        "loop": state.is_loop,
        "stops": [w.model_dump() for w in state.stops],
        "surface": state.surface.asked(),
        "quiet": state.quiet,
        "hills": state.hills,
        "scenic": state.scenic,
        "avoid": [a.name for a in state.avoid],
        "activity": state.activity or "RIDE",
    }
    return {"plan": {k: v for k, v in plan.items() if v not in (None, [], {})}, "routes": options}


def _checkpoint(pin: Pin) -> str:
    name, round_it = pin.name or "a point on the map", pin.around
    if round_it is None:
        return name
    if round_it.laps:
        return f"{name} ({round_it.laps} laps around it)"
    if round_it.km:
        return f"{name} ({round_it.km:g}{f' to {round_it.kmMax:g}' if round_it.kmMax else ''} km around it)"
    return f"{name} (a loop around it)"


async def read(
    llm: LLMClient, said: str, state: PlanState, options: list[dict[str, Any]], before: list[dict[str, str]]
) -> Reading:
    if not llm.enabled:
        return Reading(source="unavailable")
    prompt = json.dumps(
        {**described(state, options), "earlier": before[-6:], "message": said}, ensure_ascii=False, indent=1
    )
    answer = await llm.extract(SYSTEM, prompt, SCHEMA)
    if not isinstance(answer, dict) or not isinstance(answer.get("changes"), list):
        return Reading(source="unreadable")
    return Reading([c for raw in answer["changes"][:12] if (c := checked(raw))])


def checked(raw: Any) -> Change | None:
    """One change with what it needs, within range; anything else is dropped."""
    if not isinstance(raw, dict) or raw.get("op") not in OPS:
        return None
    op = raw["op"]

    def number(key: str, low: float, high: float) -> float | None:
        value = raw.get(key)
        if isinstance(value, bool) or not isinstance(value, int | float):
            return None
        return max(low, min(high, float(value)))

    place = raw.get("place")
    place = " ".join(place.split())[:80] if isinstance(place, str) and place.strip() else None
    ranges = {
        "set_distance": (1, 300),
        "change_distance": (-200, 200),
        "scale_distance": (0.2, 4),
        "set_stops": (1, 8),
        "ride_around": (0.5, 200),
        "laps_around": (1, 20),
        "choose_option": (1, 4),
    }
    change = Change(
        op=op,
        place=place,
        kind=raw.get("kind") if raw.get("kind") in KINDS else None,
        surface=raw.get("surface") if raw.get("surface") in SURFACES else None,
        number=number("number", *ranges.get(op, (-1000, 1000))),
        number_to=number("number_to", 0.5, 200) if op == "ride_around" else None,
        share=number("share", 0, 1),
        position=int(raw["position"]) if isinstance(raw.get("position"), int) and raw["position"] > 0 else None,
        yes=raw.get("yes") if isinstance(raw.get("yes"), bool) else None,
        nice=raw.get("nice") is True,
    )
    needs = {
        "place": {
            "set_start",
            "set_destination",
            "add_checkpoint",
            "remove_checkpoint",
            "ride_around",
            "laps_around",
            "avoid",
            "stop_avoiding",
        },
        "number": {"set_distance", "change_distance", "scale_distance", "choose_option", "laps_around"},
        "share": {"set_surface", "set_quiet", "set_hills", "set_scenic"},
        "kind": {"set_stops"},
        "surface": {"set_surface"},
        "yes": {"set_loop"},
    }
    if any(op in ops and getattr(change, name) is None for name, ops in needs.items()):
        return None
    return change
