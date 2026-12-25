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
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any, get_args

from app.core.llm import LLMClient
from app.pathfinder.state import DESTINATION, SURFACES, Part, Pin, PlanState, StopKind, StopWish

KINDS = [*get_args(StopKind)]
PARTS = [*get_args(Part)]
TOPICS = ["length", "hills", "surface", "stops", "why", "thanks"]
MOST_CHANGES = 20
# Words that only say what kind of stop it is. As something the place must have ("lunch"), they
# would have the ride doubt a good one: no map says that a restaurant serves lunch.
PLAIN = set(
    "a an some the nice good breakfast brunch lunch dinner supper tea food meal bite snack snacks eat drink drinks "
    "pint pints beer beers ale coffee coffees cake cakes cafe pub bar restaurant view views toilet loo water".split()
)
OPS = [
    "set_start",
    "start_here",
    "set_destination",
    "clear_destination",
    "add_checkpoint",
    "remove_checkpoint",
    "ride_around",
    "laps_around",
    "ride_along",
    "set_distance",
    "set_time",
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
    "ask",
    "cannot",
]

SYSTEM = """You turn what a rider says into changes to their ride plan. Riders cycle, run or walk.

You get the plan as it is now, the routes on screen, the last few messages, and the new message. Return the changes the new message asks for, in order, and nothing it does not ask for. The plan keeps everything you leave alone. Usually that is one to three changes; a long sentence may hold many, and every wish in it has to come out as a change. Return an empty list only when the message has nothing to do with a ride: a greeting, a stray word, small talk, a question about something else.

"Ride", "run", "walk" and "jog" only say how they travel, which is chosen elsewhere: no change, and no cannot.

Each change has an `op` and only the fields named for it here. Leave the others out.

Places. `place` is the name as the rider said it, trimmed to the name, with its area only if they said one ("Tate Modern museum London"). Never coordinates, and never a description ("somewhere nice").
- set_start (place): the ride starts there. "from X", "start at X". "Start here", "from home", "from my location" is start_here.
- set_destination (place): the ride goes TO there: "to X", "take me to X", "finish at X", "ending in X". "To X and back" is set_destination plus set_loop true. "A loop to X" too. There is one at most: when they ride to X and then finish at Y, only Y is the destination, and X is a checkpoint or a ride_around.
- add_checkpoint (place): a NAMED place to pass on the way: "through X", "past X", "via X", "visit X". Give several in the order they are to be ridden. To put one among places the plan already has: `position` 1 for "first", or `after` / `before` with the name of a place in the plan.
- ride_around (place, number, number_to): ride round INSIDE or around a named place, not only through it: "around X", "a loop in X", "20 km in X", "explore X". `number` is the km to ride there, only when the distance belongs to the place ("20-30k around the park" is number 20, number_to 30). A distance for the whole ride is set_distance as always: "a 40 km ride with a loop of X" is set_distance 40 and ride_around with no number. "Around the park" means the park they already named.
- laps_around (place, number): so many laps of a named place: "3 laps of X". "A lap of X", "once round X" is number 1; "a loop of X" is ride_around.
  Either of these also takes the ride there: do not add a checkpoint for X as well. If they then go on somewhere ("and end at Y"), that is set_destination Y.
- ride_along (place, number): keep to a named path, canal, river or cycle route for a while: "along the Regent's Canal", "follow the Thames Path", "use Cycleway 4" (place "C4"). `number` is the km along it, when they say. For the Thames write "Thames Path".
- remove_checkpoint (place), clear_destination.
  A named place is never a stop: "the Moby Dick pub" is a place; "a pub" is a stop.

Stops: any places of a kind, chosen for the rider.
- set_stops (kind, number, nice, like, and where it goes): how many of that kind the ride should pass IN TOTAL. "Go through 2 nice cafes" is kind CAFE, number 2, nice true. "One more cafe" is the number in the plan plus one. No number: 1 for "a", 2 for "some" or a plural. nice is true for nice, good, best, cosy, proper. "A cafe every 10 km" on 40 km is number 3.
  Kinds: PUB (pub, bar, pint), CAFE (cafe, coffee, cake), FOOD (lunch, dinner, restaurant), VIEWPOINT (views, lookout), NATURE (park, woods, river, lake), HISTORICAL (castle, church, ruins), CULTURAL (museum, gallery), LANDMARK (sights), TRAIL, BAKERY (bread, pastries), ICE_CREAM, BIKE_SHOP (also a pump or repair), STATION (any train station), WATER (somewhere to fill a bottle), TOILETS, SHOP (supermarket, corner shop).
  like: a word or two on what it must have beyond being one of its kind: "pizza", "outdoor seating", "ramen". Never the meal or the drink itself: "lunch", "a pint" and "a coffee" are the kind and nothing more.
  A bare word is a wish for one: "cafe", "lunch?", "pastries!".
  Where it goes. ALWAYS give this when the rider says it or the order of the sentence shows it:
  - after, before: the full name of a place in the plan or in this message, or another kind of stop in capitals ("CAFE"). "A pub after the park" is after "Richmond Park". "Ride to X, then a pub, then on to Y" is after X and before Y. "On the way there" is before the place they go to; "on the way back" or "home" is after it.
  - near: a named place the stop should be at or near, which the ride need not otherwise visit: "lunch in Camden", "a pub near the station". A stop inside a park that is ridden round is near that park.
  - part: "start", "halfway", "end" (near the end) or "finish" (the ride ENDS there: "finish at a pub", "end at any station", "then the train home").
  - km, km_to: distance along the ride. "After 20 km" is km 20. "In the first 10 km" is km 0, km_to 10. "In the last 5 km" is km -5.
  "On the way", "somewhere along it" say nothing about where: leave these out.
  All set_stops of one kind in your answer REPLACE what the plan has of that kind. So when a stop is moved, give it again with its new place. When one is added to others that stay ("another pub at the end"), give each: the old one as it is in the plan, and the new one. Two cafes in different places are two changes with number 1.
- remove_stops (kind, or no kind for all). other_stops (kind or none): the same number, different places ("a different cafe").

Length, in km. Convert miles (1.61).
- set_distance (number, number_to, limit): "20 km", "make it 30". "20 to 30" is number 20, number_to 30. limit "most" for "up to 40", "no more than 40", "under 40"; limit "least" for "at least 40", "over 40".
- set_time (number): minutes, when the length is given as time: "two hours" 120, "I have 45 minutes" 45. It is riding time.
- change_distance (number, negative for shorter): "5 km longer". For time use 15 km/h riding, 9 running, 5 walking: "10 minutes shorter" is -2.5.
- scale_distance (number): no amount given anywhere in the message; "shorter, 40 km" is only set_distance 40. "Shorter" 0.8, "longer" 1.25; with "a bit" or "slightly" 0.9 and 1.1; "much longer" 1.5, "half as long" 0.5, "twice as long" 2.
- clear_distance: "any distance".
- set_loop (yes): true for loop, circular, round trip, there and back, or when it comes back to the start: "then home", "and home", "back home", "back to the start". Give it each time one of these is said, last in a long sentence too, even when the plan is a loop already. false for one way.
  "A loop", with a length or a place or neither, is a loop ride: "a 15 km loop", "a loop around X" both need set_loop true beside their other changes. "Do a loop of X, then go to Y" is only ride_around.

Roads.
- set_surface (surface, share): how much of the ride is on it, 0 to 1. surface is road (tarmac, paved), bikeLanes (bike lanes, cycle paths), gravel, or offroad (trails, dirt, mud, singletrack). "Some" 0.3, "more" 0.2 above what the route on screen has, "mostly", "make it gravelly", "muddy" 0.7, "all" or "only" 1, "no gravel" gravel 0. "Off road" alone means offroad; "gravel and off road" is both.
- clear_surface (surface, or none for all): only when they no longer mind ("any surface is fine"). "No gravel" is set_surface gravel 0.
- set_quiet (share): 0.9 for quiet, calm, safe, no traffic, avoid main or busy roads; 0.2 for "traffic is fine", fast, direct.
- set_hills (share): 0.1 flat, easy, no hills; 0.3 less climbing; 0.9 hilly, climbs, hard.
- set_scenic (share): 0.9 scenic, pretty.
- avoid (place): stay off a road or place that has a NAME ("avoid the A2", "not through Peckham"). Main, busy or big roads have no name: that is set_quiet alone. stop_avoiding (place).
  These hold for the whole ride. Wanted for one part of it only ("gravel in the park, tarmac after"), use the share that comes nearest for the whole ride and add a cannot for the rest.

The routes on screen.
- choose_option (number): "the second one", "I like the gravel one". Say other changes to it after.
- different_routes: "show me others", "something else", "surprise me", with no other wish.
- reverse: the same loop ridden the other way round.
- undo: "go back", "undo that", "the one from before". start_over: "forget all that".
- ask (topic): a question about the ride on screen, or a message that only says thanks or that they like the ride ("cheers", "great, that works"). topic is length (how far, how long will it take), hills, surface, stops (which pub, where do I stop), why (why this way, and anything missing: "why no pub", "how come it has no gravel") or thanks. Never together with a change, and never for a message that is not about the ride.

cannot (place): they want something of the ride that none of these do, such as avoiding traffic lights, riding with the wind behind, being back by a time of day, or lit paths. `place` says what in a few words, starting with the verb. Everything else in the message still comes out as changes.

Examples
"Make it go through 2 nice cafes" -> set_stops CAFE 2 nice
"take out the pub and make it shorter" -> remove_stops PUB, scale_distance 0.8
"no cafes" -> remove_stops CAFE
"start from Clapham Junction instead" -> set_start "Clapham Junction"
"ride out to Hyde Park, 10 to 15 km round it, then a pub and finish at Paddington station" -> ride_around "Hyde Park" 10 to 15, set_stops PUB 1 after "Hyde Park" before "Paddington station", set_destination "Paddington station"
"I asked for the pub after the park" -> set_stops PUB 1 after "Hyde Park"
"a loop around Victoria Park" -> ride_around "Victoria Park", set_loop true
"over to Wimbledon Common, lunch, then home avoiding big roads" -> add_checkpoint "Wimbledon Common", set_stops FOOD 1 after "Wimbledon Common", set_loop true, set_quiet 0.9
"good morning" -> no changes
"30k gravel loop through Richmond Park, home by a pub" -> set_distance 30, set_surface gravel 0.7, set_loop true, add_checkpoint "Richmond Park", set_stops PUB 1 after "Richmond Park"
"coffee halfway and a pint at the end" -> set_stops CAFE 1 halfway, set_stops PUB 1 end
"about 3 hours, somewhere I can get the train back from" -> set_time 180, set_stops STATION 1 finish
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
                    "place": {"type": "string"},
                    "kind": {"type": "string", "enum": KINDS},
                    "surface": {"type": "string", "enum": list(SURFACES)},
                    "number": {"type": "number"},
                    "number_to": {"type": "number"},
                    "limit": {"type": "string", "enum": ["most", "least"]},
                    "share": {"type": "number"},
                    "position": {"type": "integer"},
                    "yes": {"type": "boolean"},
                    "nice": {"type": "boolean"},
                    "like": {"type": "string"},
                    "after": {"type": "string"},
                    "before": {"type": "string"},
                    "near": {"type": "string"},
                    "part": {"type": "string", "enum": PARTS},
                    "km": {"type": "number"},
                    "km_to": {"type": "number"},
                    "topic": {"type": "string", "enum": TOPICS},
                },
                "required": ["op"],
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
    limit: str | None = None
    like: str | None = None
    # Where on the ride a stop goes, or where among the places a checkpoint does.
    after: str | None = None
    before: str | None = None
    near: str | None = None
    part: str | None = None
    km: float | None = None
    km_to: float | None = None
    topic: str | None = None

    @property
    def placed(self) -> bool:
        return any(v is not None for v in (self.after, self.before, self.near, self.part, self.km, self.km_to))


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
        "distanceMinKm": state.distanceMinKm,
        "distanceMaxKm": state.distanceMaxKm,
        "minutes": state.minutes,
        "loop": state.is_loop,
        "stops": [_stop(w, state) for w in state.stops],
        "surface": state.surface.asked(),
        "quiet": state.quiet,
        "hills": state.hills,
        "scenic": state.scenic,
        "avoid": [a.name for a in state.avoid],
        "activity": state.activity or "RIDE",
    }
    return {"plan": {k: v for k, v in plan.items() if v not in (None, [], {})}, "routes": options}


def _stop(wish: StopWish, state: PlanState) -> dict[str, Any]:
    """In the words it would be asked for in, so that it can be given back as it is."""
    spot = wish.at
    out: dict[str, Any] = {"kind": wish.kind, "number": wish.count, "nice": wish.nice or None, "like": wish.like}
    if spot is not None:
        named = {p.id: p.name for p in state.checkpoints}
        named[DESTINATION] = state.destination.name if state.destination else None
        out |= {"after": named.get(spot.after or "", spot.after), "before": named.get(spot.before or "", spot.before)}
        out |= {"near": spot.near.name if spot.near else None, "part": spot.part, "km": spot.fromKm, "km_to": spot.toKm}
    return {k: v for k, v in out.items() if v is not None}


def _checkpoint(pin: Pin) -> str:
    name, round_it = pin.name or "a point on the map", pin.around
    if pin.follow is not None:
        return f"{name} (ridden along{f' for {pin.follow.km:g} km' if pin.follow.km else ''})"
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
    return Reading([c for raw in answer["changes"][:MOST_CHANGES] if (c := checked(raw))])


# "Near the start" is a part of the ride, not a place called the start.
ENDS = {"start": "start", "beginning": "start", "end": "end", "finish": "end"}


def checked(raw: Any) -> Change | None:
    """One change with what it needs, within range; anything else is dropped."""
    if not isinstance(raw, dict) or raw.get("op") not in OPS:
        return None
    op = raw["op"]
    if part := ENDS.get(str(raw.get("near") or "").lower().removeprefix("the ")):
        raw = {**raw, "near": None, "part": raw.get("part") or part}
    for side in ("after", "before"):
        if str(raw.get(side) or "").lower().removeprefix("the ") in ENDS:
            raw = {**raw, side: None}  # everything is after the start

    def number(key: str, low: float, high: float) -> float | None:
        value = raw.get(key)
        if isinstance(value, bool) or not isinstance(value, int | float):
            return None
        return max(low, min(high, float(value)))

    def name(key: str, most: int = 80) -> str | None:
        value = raw.get(key)
        return " ".join(value.split())[:most] if isinstance(value, str) and value.strip() else None

    def one_of(key: str, allowed: Sequence[str]) -> str | None:
        return raw[key] if raw.get(key) in allowed else None

    ranges = {
        "set_distance": (1, 300),
        "change_distance": (-200, 200),
        "scale_distance": (0.2, 4),
        "set_stops": (1, 8),
        "ride_around": (0.5, 200),
        "laps_around": (1, 20),
        "choose_option": (1, 4),
        "ride_along": (0.5, 200),
        "set_time": (5, 1440),
    }
    change = Change(
        op=op,
        place=name("place"),
        kind=one_of("kind", KINDS),
        surface=one_of("surface", SURFACES),
        number=number("number", *ranges.get(op, (-1000, 1000))),
        number_to=number("number_to", 0.5, 300) if op in ("ride_around", "set_distance") else None,
        share=number("share", 0, 1),
        position=int(raw["position"]) if isinstance(raw.get("position"), int) and raw["position"] > 0 else None,
        yes=raw.get("yes") if isinstance(raw.get("yes"), bool) else None,
        nice=raw.get("nice") is True,
        limit=one_of("limit", ("most", "least")),
        like=None if set((name("like") or "").lower().split()) <= PLAIN else name("like", 40),
        after=name("after"),
        before=name("before"),
        near=name("near"),
        part=one_of("part", PARTS),
        km=number("km", -300, 300),
        km_to=number("km_to", -300, 300),
        topic=one_of("topic", TOPICS),
    )
    needs = {
        "place": {
            "set_start",
            "set_destination",
            "add_checkpoint",
            "remove_checkpoint",
            "ride_around",
            "laps_around",
            "ride_along",
            "avoid",
            "stop_avoiding",
        },
        "number": {"set_distance", "change_distance", "scale_distance", "choose_option", "laps_around", "set_time"},
        "share": {"set_surface", "set_quiet", "set_hills", "set_scenic"},
        "kind": {"set_stops"},
        "surface": {"set_surface"},
        "yes": {"set_loop"},
        "topic": {"ask"},
    }
    if any(op in ops and getattr(change, name) is None for name, ops in needs.items()):
        return None
    return change
