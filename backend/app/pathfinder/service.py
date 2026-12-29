"""Plans a ride with the rider: makes a plan, changes it, and keeps what came before.

One turn is: change the plan (by hand, or from a message), look for rides, measure them,
say what came of it. There are rides whenever there is anything to go on: what cannot be
done is left out or come near to, and the answer says which and why.
"""

from __future__ import annotations

import hashlib
import math
import uuid
from collections.abc import Sequence
from dataclasses import dataclass
from itertools import pairwise
from time import monotonic
from typing import Any

from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.characters.models import Bike
from app.characters.service import default_bike, get_rider_profile
from app.core.activity import ASSUMED_SPEED_KMH, comfortable_distance_km, is_foot, normalise
from app.core.config import Settings
from app.core.errors import AppError, Conflict, NotFound
from app.core.geo import haversine_m
from app.core.llm import LLMClient
from app.core.logging import get_logger
from app.core.schemas import Coordinate
from app.discoveries import osm_import
from app.discoveries.models import Discovery
from app.discoveries.service import nearby
from app.exploration.service import known_cells
from app.pathfinder import edits, goals, live, places, stops, talk, tasks, words
from app.pathfinder.models import RidePlan
from app.pathfinder.schemas import (
    PlanAnswer,
    PlanChange,
    PlanCreate,
    PlanMessage,
    PlanMessageOut,
    PlanOption,
    PlanOut,
)
from app.pathfinder.search import (
    SAME_RIDE,
    Base,
    Found,
    Result,
    Rider,
    climb,
    new_ground,
    on_road,
    out_of_reach,
    roads_on,
    search,
)
from app.pathfinder.shape import HOLD, STOP
from app.pathfinder.state import Around, Pin, PlanState, Question
from app.quests.models import QuestInstance
from app.quests.service import quest_extra
from app.routing.engine import RoutingEngine
from app.routing.models import Route
from app.routing.overlap import similarity
from app.routing.pois import attach_pois
from app.routing.preferences import RoutePreferences
from app.routing.scoring import scoring_config
from app.routing.service import OPEN_QUEST_STATES
from app.users.models import User

log = get_logger(__name__)

UNDO_DEPTH = 12
# A quest's route is still its route this near to where it starts.
OWN_ROUTE_M = 300.0
MESSAGES_KEPT = 40
# How far from the rider a rune ride may make its shape.
SHAPE_WITHIN_M = 1400.0


@dataclass
class Deps:
    db: AsyncSession
    settings: Settings
    engine: RoutingEngine
    llm: LLMClient
    user: User


# --- the plan's own requests ---------------------------------------------------------


async def create(d: Deps, payload: PlanCreate) -> RidePlan:
    state = stops.tidied(payload.state)
    quest = await _quest(d, payload.questId)
    if quest is not None:
        state = _for_quest(state, quest)
    plan = RidePlan(
        user_id=d.user.id, quest_id=payload.questId, state={}, questions=[], messages=[], route_ids=[], undo=[]
    )
    d.db.add(plan)
    said = (payload.text or "").strip()
    if not said:
        own = await _own_route(d, quest, payload.state)
        await _turn(d, plan, None, edits.Outcome(state=state), None)
        if own is not None and await _finishes(d, plan, own):
            _lead_with(plan, own, await _routes(d, plan))
            await d.db.flush()
        return plan
    _say(plan, "rider", said)
    reading = await talk.read(d.llm, said, state, [], [])
    unread = words.NO_READER if reading.source == "unavailable" else words.NOT_READ if not reading.changes else None
    if unread and state.empty:
        # Nothing read and nothing set: a ride made up now would not be an answer.
        plan.state = state.model_dump(mode="json")
        _say(plan, "pathfinder", unread)
        await d.db.flush()
        return plan
    outcome = await _applied(d, state, reading.changes, None)
    # What was set by hand still stands, whatever became of the sentence.
    await _turn(d, plan, None, outcome, None, notes=[unread] if unread else [])
    return plan


async def _applied(
    d: Deps, state: PlanState, changes: list[talk.Change], screen: edits.OnScreen | None
) -> edits.Outcome:
    speed = 15.0
    if any(c.op == "set_time" for c in changes):
        speed = (await _rider(d, state))[0].speed_mps * 3.6
    return await edits.apply(state, changes, _finder(d, state), screen, speed)


async def change(d: Deps, plan: RidePlan, payload: PlanChange) -> RidePlan:
    """Set by hand: a chip, a pin dropped or dragged."""
    before = _state(plan)
    allowed = {k: v for k, v in payload.changes.items() if k in PlanState.model_fields}
    if "checkpoints" in allowed:
        # An app from before places could be ridden round sends them back without it.
        was = {p.id: p.model_dump(mode="json") for p in before.checkpoints}
        for p in allowed["checkpoints"] or []:
            for key in ("around", "follow"):
                if (was.get(p.get("id")) or {}).get(key) is not None and key not in p:
                    p[key] = was[p["id"]][key]
            before_it = was.get(p.get("id"))
            if before_it and any(abs(before_it[k] - (p.get(k) or 0)) > 1e-6 for k in ("latitude", "longitude")):
                # Dragged somewhere else: the edge it had is of the place it was.
                p["follow"] = None
                p["around"] = {**p["around"], "outline": None} if p.get("around") else None
        # A quest's objectives cannot be dragged off the map.
        kept = [p.model_dump(mode="json") for p in before.checkpoints if p.quest]
        ids = {p["id"] for p in kept}
        sent = [p for p in allowed["checkpoints"] or [] if p.get("id") not in ids]
        allowed["checkpoints"] = kept + sent
    if "stops" in allowed:
        # The same for stops from before they had a place in the ride.
        placed = [w.model_dump(mode="json") for w in before.stops]
        for w in allowed["stops"] or []:
            same = next((o for o in placed if (o["kind"], o["count"]) == (w.get("kind"), w.get("count"))), None)
            if same is not None and "at" not in w:
                w |= {"at": same["at"], "like": same["like"]}
                placed.remove(same)
    if "distanceKm" in allowed:
        allowed = {"distanceMinKm": None, "distanceMaxKm": None, "minutes": None, **allowed}
    try:
        after = PlanState.model_validate({**before.model_dump(mode="json"), **allowed})
    except ValidationError as exc:
        raise AppError("That doesn't fit a plan. Check it and try again.", details={"errors": exc.errors()}) from exc
    after = stops.tidied(after)
    if after == before and plan.route_ids:
        return plan
    _choose(plan, payload.selectedRouteId)
    # Setting a place by hand answers whatever was being asked about it.
    slots = {"start": "start", "destination": "destination", "checkpoints": "checkpoint"}
    answered = {slots[k] for k in allowed if k in slots}
    left = [Question(**q) for q in plan.questions if q["slot"] not in answered]
    await _turn(d, plan, before, edits.Outcome(state=after, questions=left), None)
    return plan


async def message(d: Deps, plan: RidePlan, payload: PlanMessage) -> RidePlan:
    before = stops.tidied(_state(plan))
    if payload.here is not None and before.start is None and not plan.route_ids:
        before.here = payload.here
    _choose(plan, payload.selectedRouteId)
    options = await _routes(d, plan)
    earlier = [dict(m) for m in plan.messages]
    _say(plan, "rider", payload.text)
    reading = await talk.read(d.llm, payload.text, before, _for_reader(options, plan.selected_route_id), earlier)
    if reading.source != "read":
        _say(plan, "pathfinder", words.NO_READER if reading.source == "unavailable" else words.NOT_READ)
        return plan
    # "Undo that and add a cafe": first back, and then the rest of it said to the plan of before.
    changes = [c for c in reading.changes if c.op != "undo"]
    back = len(changes) < len(reading.changes) and _back(plan)
    if back:
        before, options = stops.tidied(_state(plan)), await _routes(d, plan)
    elif reading.changes and not changes:
        return await undo(d, plan)
    picked = next((c for c in changes if c.op == "choose_option"), None)
    if picked is not None and 1 <= int(picked.number or 0) <= len(options):
        plan.selected_route_id = options[int(picked.number or 1) - 1].id
    shown = next((r for r in options if r.id == plan.selected_route_id), None)
    outcome = await _applied(d, before, changes, _on_screen(shown))
    if outcome.state == before and not outcome.questions and not (outcome.different or outcome.reverse):
        said = [words.cannot_say(c) for c in outcome.cannot]
        if back:
            said.insert(0, words.UNDONE)
        if picked is not None and shown is not None:
            said.insert(0, f"{shown.label} it is: {words.km(shown.distance_meters)}.")
        said += [_told(topic, shown) for topic in outcome.asked if shown is not None or topic == "thanks"]
        _say(plan, "pathfinder", " ".join(said) or words.NOTHING_TO_CHANGE)
        return plan
    await _turn(d, plan, before, outcome, shown)
    return plan


def _told(topic: str, shown: Route | None) -> str:
    kept = ((shown.request or {}) if shown else {}).get("pathfinder", {})
    return words.tell(
        topic,
        str((shown.request or {}).get("label") or shown.label) if shown else "",
        shown.distance_meters if shown else 0.0,
        shown.estimated_duration_seconds if shown else 0.0,
        shown.elevation_gain_meters if shown else 0.0,
        kept.get("checks", []),
        kept.get("shares", {}),
        [p["name"] for p in shown.pois if p.get("requested")] if shown else [],
    )


async def answer(d: Deps, plan: RidePlan, payload: PlanAnswer) -> RidePlan:
    """Which place was meant. It takes the place of the one that stood in for it."""
    asked = next((Question(**q) for q in plan.questions if q["id"] == payload.questionId), None)
    if asked is None:
        raise NotFound("That question is already answered.")
    before = _state(plan)
    rest = [Question(**q) for q in plan.questions if q["id"] != asked.id]
    pin = next((o for o in asked.options if o.id == payload.optionId), None)
    if pin is None and payload.place is not None:
        pin = Pin(latitude=payload.place.latitude, longitude=payload.place.longitude, name=asked.said[:120])
    if pin is not None and asked.around is not None:
        pin = pin.model_copy(update={"around": asked.around})
    stood_in = edits.pin_of(before, asked.assumed)
    if stood_in is not None:
        after = edits.swapped(before, stood_in.id, pin)
    else:
        after = before if pin is None else edits.placed(before, asked.slot, pin, asked.position)
    after = stops.tidied(after)
    shown = await _shown(d, plan)
    if stood_in is not None and pin is not None and pin.point == stood_in.point and plan.route_ids:
        # The one they meant is the one these rides already go to.
        plan.questions = [q.model_dump(mode="json") for q in rest]
        _say(plan, "pathfinder", f"{pin.name} it is.")
        await d.db.flush()
        return plan
    await _turn(d, plan, before, edits.Outcome(state=after, questions=rest), shown, remember=bool(plan.route_ids))
    return plan


async def undo(d: Deps, plan: RidePlan) -> RidePlan:
    _say(plan, "pathfinder", words.UNDONE if _back(plan) else "There is nothing to undo.")
    await d.db.flush()
    return plan


def _back(plan: RidePlan) -> bool:
    """The plan as it was before the last change, if there was one."""
    if not plan.undo:
        return False
    *earlier, last = plan.undo
    plan.undo = earlier
    plan.state, plan.route_ids = last["state"], last["routeIds"]
    plan.selected_route_id = uuid.UUID(last["selected"]) if last["selected"] else None
    plan.questions = []
    return True


def choose(plan: RidePlan, route_id: uuid.UUID) -> RidePlan:
    if str(route_id) not in plan.route_ids:
        raise NotFound("That ride isn't part of this plan any more.")
    plan.selected_route_id = route_id
    return plan


async def get(d: Deps, plan_id: uuid.UUID) -> RidePlan:
    plan = await d.db.get(RidePlan, plan_id)
    if plan is None or plan.user_id != d.user.id:
        raise NotFound("We couldn't find that plan. Start a new one.")
    return plan


async def out(d: Deps, plan: RidePlan) -> PlanOut:
    from app.routing.service import route_out

    options = []
    for route in await _routes(d, plan):
        kept = (route.request or {}).get("pathfinder", {})
        options.append(
            PlanOption(
                route=route_out(route),
                name=route.label,
                checks=kept.get("checks", []),
                shares=kept.get("shares", {}),
                newTiles=kept.get("newTiles", []),
            )
        )
    return PlanOut(
        id=plan.id,
        questId=plan.quest_id,
        state=_state(plan),
        questions=[Question(**q) for q in plan.questions],
        messages=[PlanMessageOut(**m) for m in plan.messages],
        options=options,
        selectedRouteId=plan.selected_route_id,
        canUndo=bool(plan.undo),
        updatedAt=plan.updated_at,
    )


# --- one turn ------------------------------------------------------------------------


async def _turn(
    d: Deps,
    plan: RidePlan,
    before: PlanState | None,
    outcome: edits.Outcome,
    shown: Route | None,
    *,
    remember: bool = True,
    notes: Sequence[str] = (),
) -> None:
    after = outcome.state = _keep_quarry(before, outcome.state)
    lost = [q for q in outcome.questions if edits.pin_of(after, q.assumed) is None]
    if lost and _nothing_else(after):
        plan.questions = [q.model_dump(mode="json") for q in outcome.questions]
        # The place was all they asked for. Rides to nowhere in particular are no answer to that.
        if before is not None and remember:
            _remember(plan, before)
        plan.state = after.model_dump(mode="json")
        _say(plan, "pathfinder", " ".join(q.text for q in outcome.questions))
        await d.db.flush()
        return
    notes = [*notes, *_meanwhile(after, outcome.questions)]
    plan.questions = [q.model_dump(mode="json") for q in outcome.questions]
    shown = shown or await _shown(d, plan)
    base = await _base(d, before, after, shown, outcome)
    began = monotonic()
    rider, bike = await _rider(d, after)
    routes, result, left_out = await _look_anyway(d, plan, after, rider, bike, base)
    notes += left_out
    if not routes:
        # The plan keeps what was asked, so the rider can take one thing out of it.
        if before is not None and remember:
            _remember(plan, before)
        plan.state = after.model_dump(mode="json")
        why = [words.NO_ANSWER if result.unanswered else words.no_way(after)]
        why += ["The rides shown are the ones from before."] if plan.route_ids else []
        _say(plan, "pathfinder", " ".join([*notes, *why]))
        await d.db.flush()
        return
    if before is not None and remember:
        _remember(plan, before)
    plan.state = after.model_dump(mode="json")
    plan.route_ids = [str(r.id) for r in routes]
    plan.selected_route_id = routes[0].id
    reply = words.answer(
        before if shown is not None else None,
        after,
        routes[0].request["pathfinder"]["checks"],
        routes[0].distance_meters,
        shown.distance_meters if shown is not None else None,
        len(routes),
        outcome.cannot,
        climb_change=climb(routes[0].coordinates) - climb(shown.coordinates) if shown is not None else None,
        notes=notes,
        turned=outcome.reverse,
    )
    _say(plan, "pathfinder", reply)
    # Said in the reply already, and kept on the rides for whoever only reads the cards.
    unknown = [f"Leaves out {q.said}" for q in lost if q.text.startswith("I can't find")]
    _fell_short(routes, "place", unknown, "I can't find it on the map")
    await d.db.flush()
    log.info(
        "ride_planned",
        plan=str(plan.id),
        asked=sorted(k for k, v in after.model_dump(exclude_defaults=True).items() if k != "here" and v),
        options=len(routes),
        unmet=[c["kind"] for c in routes[0].request["pathfinder"]["checks"] if not c["met"]],
        engine=routes[0].engine,
        engine_calls=result.asked,
        ms=int((monotonic() - began) * 1000),
    )


def _nothing_else(state: PlanState) -> bool:
    """Whether a plan without the place that was asked for says anything about a ride."""
    return state.model_copy(update={"loop": None, "start": None}).empty


def _meanwhile(state: PlanState, questions: list[Question]) -> list[str]:
    """What these rides do about the places nobody could tell, while the rider thinks."""
    out = []
    for q in questions:
        pin = edits.pin_of(state, q.assumed)
        if pin is not None:
            q.text = f"I took {q.said} to be {pin.name}. If you meant another, pick it below."
        elif not q.text.startswith("I can't find"):
            continue
        else:
            home = q.slot == "destination" and state.is_loop
            instead = "these come back here instead" if home else "these leave it out"
            q.text = f"I can't find {q.said}, so {instead}. Tap it on the map, or try another name."
        out.append(q.text)
    return out


async def _look_anyway(
    d: Deps, plan: RidePlan, state: PlanState, rider: Rider, bike: Bike | None, base: Base | None
) -> tuple[list[Route], Result, list[str]]:
    """Rides for this plan or, when it has none, for as much of it as there are, and what
    had to go. The plan itself keeps everything that was asked."""
    notes = await _find_edges(d, state)
    routes, result = await _look(d, plan, state, rider, bike, base)
    if routes or result.unanswered:
        return routes, result, notes
    if state.avoid:
        eased = state.model_copy(update={"avoid": []})
        routes, result = await _look(d, plan, eased, rider, bike, None)
        if routes:
            names = words.listed([a.name for a in state.avoid])
            _fell_short(
                routes, "avoid", [f"May use {a.name}" for a in state.avoid], "There is no way that keeps off it"
            )
            return routes, result, [*notes, f"There is no way that keeps off {names}, so these don't."]
    gone = await out_of_reach(d.engine, rider, state)
    if gone is None:
        result.unanswered = True
        return [], result, notes
    pins = [*state.checkpoints, *([state.destination] if state.destination else [])]
    if not gone or len(gone) == len(pins) and not await _roads_here(d, rider, state):
        return [], result, notes
    left = state.model_copy(
        update={
            "checkpoints": [p for p in state.checkpoints if p.id not in gone],
            "destination": None if state.destination and state.destination.id in gone else state.destination,
            "loop": True if state.destination and state.destination.id in gone else state.loop,
            "avoid": [],
        }
    )
    routes, result = await _look(d, plan, stops.tidied(left), rider, bike, None)
    names = words.listed([p.name or "your point" for p in pins if p.id in gone])
    if routes:
        notes = [
            *notes,
            f"I know no road that gets to {names}, so these leave {'it' if len(gone) == 1 else 'them'} out.",
        ]
        without = [f"Leaves out {p.name or 'your point'}" for p in pins if p.id in gone]
        _fell_short(routes, "place", without, "I know no road that gets there")
    return routes, result, notes


def _fell_short(routes: list[Route], kind: str, texts: list[str], why: str) -> None:
    """Put on every ride what had to go before there were any."""
    for route in routes:
        kept = dict(route.request["pathfinder"])
        kept["checks"] = [*({"kind": kind, "met": False, "text": t, "why": why} for t in texts), *kept["checks"]]
        route.request = {**route.request, "pathfinder": kept}


async def _roads_here(d: Deps, rider: Rider, state: PlanState) -> bool:
    """Whether there is anywhere at all to ride from where the plan starts."""
    bare = PlanState(here=state.here, start=state.start, activity=state.activity, distanceKm=5, loop=True)
    return bool((await search(d.engine, rider, bare)).options)


async def _look(
    d: Deps, plan: RidePlan, state: PlanState, rider: Rider, bike: Bike | None, base: Base | None
) -> tuple[list[Route], Result]:
    todo = await _tasks(d, plan, state, rider.activity)

    async def find_places(
        kind: str, centre: tuple[float, float], radius_m: float, closer: bool = False
    ) -> list[Discovery] | None:
        if kind in stops.LOOKED_UP:
            return await live.places(d.settings, kind, centre, radius_m)
        if closer:
            return await live.places(d.settings, kind, centre, min(radius_m, 6000.0)) if kind in live.ASKED else []
        filed = stops.FILED_UNDER.get(kind, kind)
        return stops.of_kind(kind, await nearby(d.db, *centre, radius_m, category=filed, limit=500))

    start = state.begins
    if any(w.kind not in stops.LOOKED_UP for w in state.stops):
        # Stops are promised, so the ground they come from is waited for: where the ride
        # starts, and the way to each place in turn.
        await osm_import.ensure_pois(d.settings, start.latitude, start.longitude, wait=True)
        until = monotonic() + 12.0
        wanted = [w.at.near for w in state.stops if w.at and w.at.near]
        ends = [start, *state.checkpoints, *([state.destination] if state.destination else []), *wanted]
        for a, b in pairwise(ends):
            await osm_import.ensure_pois_along(
                d.settings, a.latitude, a.longitude, b.latitude, b.longitude, budget_s=max(0.0, until - monotonic())
            )
    else:
        await osm_import.ensure_pois(d.settings, start.latitude, start.longitude, wait=False)

    result = await search(d.engine, rider, state, find_places, base, todo)
    # A road known only by name can be kept off once a ride has shown where it runs.
    located = _located(state, result.options)
    if located is not None:
        again = await search(d.engine, rider, located, find_places, base, todo)
        again.asked += result.asked
        if again.options:
            result = again
            state.avoid = located.avoid
    routes = await _stored(d, plan, state, rider, bike, result.options, result)
    return routes, result


async def _find_edges(d: Deps, state: PlanState) -> list[str]:
    """The edge of every place to be ridden round and the line of every path to be ridden
    along, kept with the plan once known. Says what could not be found."""
    said = []
    for pin in list(state.checkpoints):
        if pin.around is not None and pin.around.outline is None:
            pin.around = pin.around.model_copy(update={"outline": await _edge(d, pin)})
        if pin.follow is not None and not pin.follow.line:
            said += await _find_line(d, state, pin)
    for wish in state.stops:
        near = wish.at.near if wish.at else None
        if wish.at is None or near is None:
            continue
        in_plan = next((p for p in state.checkpoints if p.id == near.id), None)
        if in_plan is not None:
            wish.at.near = in_plan.model_copy(deep=True)
        elif near.around is None:
            near.around = Around(outline=await _edge(d, near))
    return said


async def _edge(d: Deps, pin: Pin) -> list[Coordinate]:
    return [Coordinate(latitude=lat, longitude=lon) for lat, lon in await places.outline(d.settings, pin.osm)]


async def _find_line(d: Deps, state: PlanState, pin: Pin) -> list[str]:
    """Where a path or river runs near this ride. One nobody can find is passed if it is a
    place at all, and left out if it is not."""
    assert pin.follow is not None
    begins, ends = state.begins.point, state.destination.point if state.destination else None
    middle = ((begins[0] + ends[0]) / 2, (begins[1] + ends[1]) / 2) if ends else begins
    reach = haversine_m(*begins, *ends) / 2 + 4000 if ends else max(8000.0, 500 * (state.distanceKm or 0))
    name = pin.name or ""
    found = await live.line(d.settings, name, middle, reach)
    if found and found[0]:
        line, water = found
        every = math.ceil(len(line) / 200)
        kept = [*line[:-1][::every], line[-1]][-200:]
        pin.follow.line = [Coordinate(latitude=lat, longitude=lon) for lat, lon in kept]
        pin.follow.water = water
        nearest = min(line, key=lambda p: haversine_m(*begins, *p))
        pin.latitude, pin.longitude = nearest
        return []
    why = "I couldn't look up where it runs just now" if found is None else "the map doesn't show me where it runs"
    answer = await places.find(d.settings, name, begins)
    if answer.place is None:
        state.checkpoints = [p for p in state.checkpoints if p.id != pin.id]
        return [f"I can't keep to {name}: {why}, so these leave it out."]
    pin.latitude, pin.longitude, pin.osm = *answer.place.point, answer.place.osm
    return [f"I can't keep to {name}: {why}, so these only go past it."]


async def _tasks(d: Deps, plan: RidePlan, state: PlanState, activity: str) -> list[goals.Task]:
    """What this ride has to do besides being ridden: beat its creature, finish its quest."""
    out = []
    if state.quarryId is not None:
        task = await tasks.of_creature(d.db, d.settings, d.user.id, state.quarryId, activity)
        if task is None:
            state.quarryId = None  # gone, or beaten already
        else:
            out.append(task)
    quest = await _quest(d, plan.quest_id)
    if quest is not None:
        out += await tasks.of_quest(d.db, d.settings, quest, activity)
    return out


QUARRY_NEAR_M = 200.0


def _keep_quarry(before: PlanState | None, after: PlanState) -> PlanState:
    """A ride for a creature goes to it. Sent on somewhere else ("and end at the station")
    it passes the creature on the way; told to leave it out, it is a ride like any other."""
    if after.quarryId is None or before is None:
        return after
    was = before.destination
    if was is None or after.destination == was or any(p.point == was.point for p in after.checkpoints):
        return after
    if after.destination is None or len(after.checkpoints) >= 10:
        return after.model_copy(update={"quarryId": None})
    if haversine_m(*after.destination.point, *was.point) < QUARRY_NEAR_M:
        return after
    return after.model_copy(update={"checkpoints": [*after.checkpoints, was]})


def _located(state: PlanState, options: list[Found]) -> PlanState | None:
    out, found_any = state.model_copy(deep=True), False
    for avoided in out.avoid:
        if avoided.around is not None:
            continue
        for ride in options:
            if not on_road(ride, avoided.name):
                continue
            points = _points_on(ride, avoided.name)
            room = 40 - len(avoided.points)
            avoided.points += [Coordinate(latitude=lat, longitude=lon) for lat, lon in points[:room]]
            found_any = found_any or bool(points[:room])
    return out if found_any else None


def _points_on(ride: Found, name: str, every: int = 12) -> list[tuple[float, float]]:
    wanted = name.replace(" ", "").lower()
    return [
        (ride.coords[i][1], ride.coords[i][0])
        for road, stretches in roads_on(ride).items()
        if road.replace(" ", "").lower() == wanted
        for start, end in stretches
        for i in range(start + (end - start) % every // 2, end + 1, every)
    ]


async def _stored(
    d: Deps,
    plan: RidePlan,
    state: PlanState,
    rider: Rider,
    bike: Bike | None,
    options: list[Found],
    result: Result | None = None,
) -> list[Route]:
    from app.routing.service import _coverage, _quest_targets, _route_row

    if not options:
        return []
    quest = await _quest(d, plan.quest_id)
    targets = _quest_targets(quest)
    pins = {
        p.id: p.name or "your point" for p in [*state.checkpoints, *([state.destination] if state.destination else [])]
    }
    around = options[0].coords[len(options[0].coords) // 2]
    reach = max(3000.0, options[0].metres * 0.5)
    candidates = await nearby(d.db, around[1], around[0], reach, limit=600)
    routes = []
    for ride, name in zip(options, words.names(options, state), strict=True):
        ids = {s.id for s in ride.stops}
        pois = attach_pois(
            ride.coords,
            [*ride.stops, *(p for p in candidates if p.id not in ids)],
            speed_mps=rider.speed_mps,
            required_ids={str(i) for i in ids},
        )
        _tidy(ride)
        route = _route_row(
            user=d.user,
            quest=quest,
            bike_id=bike.id if bike else None,
            label=name[:20],
            profile="foot" if is_foot(rider.activity) else "bike",
            activity=rider.activity,
            er=ride.route,
            speed_mps=rider.speed_mps,
            pois=[p.to_dict() for p in pois],
            request={
                "preferences": ride.prefs.to_dict(),
                "label": name,
                "targetKm": state.distanceKm,
                "loop": state.is_loop,
                "selfOverlap": round(ride.twice, 3) if state.is_loop else None,
                **({"detailsMissing": True} if not ride.route.details else {}),
                "pathfinder": {
                    "checks": words.checks(
                        ride,
                        state,
                        pins,
                        notes=result.notes if result else None,
                        # The rides were moved about after that was measured, some to less.
                        floor=min([result.floor_m if result else 0.0, *(o.metres for o in options)]),
                        others=[o for o in options if o is not ride],
                        seconds=ride.metres / rider.speed_mps,
                    ),
                    "shares": {k: round(v, 3) for k, v in ride.shares.items()},
                    "stops": [str(s.id) for s in ride.stops],
                    "newTiles": ride.new_tiles[:600],
                    "roads": {name: _points_on(ride, name)[:40] for name in roads_on(ride)},
                },
            },
            surface=ride.surface,
            cycleway=ride.cycleway,
            traffic=ride.traffic,
            new_fraction=round(new_ground(ride.coords, rider.known), 3),
            coverage=_coverage(ride.coords, targets),
        )
        route.score = round(max(0.0, 1.0 - ride.cost / 4), 3)
        d.db.add(route)
        routes.append(route)
    await d.db.flush()
    return routes


def _tidy(ride: Found) -> None:
    """Nobody is told of a point of ours ("Waypoint 2"), and a stop is told by its name."""
    inner = ride.nodes[1:-1]
    told = [i for i, ins in enumerate(ride.route.instructions) if ins.get("sign") == "WAYPOINT"]
    if len(told) != len(inner):
        # The public router says nothing at the points it only rides through.
        inner = [n for n in inner if not n.quiet]
    if len(told) != len(inner):
        return
    named = {str(s.id): s.name for s in ride.stops}
    gone = set()
    for index, node in zip(told, inner, strict=True):
        if node.quiet and index > 0:
            gone.add(index)
        elif node.role == HOLD:
            ride.route.instructions[index]["text"] = node.says
        elif node.role == STOP and node.ref in named:
            ride.route.instructions[index]["text"] = f"Stop at {named[node.ref]}"
    out: list[dict[str, Any]] = []
    for index, ins in enumerate(ride.route.instructions):
        if index in gone:
            out[-1]["distanceMeters"] = round(out[-1]["distanceMeters"] + ins["distanceMeters"], 1)
            out[-1]["durationSeconds"] += ins["durationSeconds"]
        else:
            out.append({**ins, "index": len(out)})
    ride.route.instructions = out


# --- who rides, and what they were looking at ----------------------------------------


async def _rider(d: Deps, state: PlanState) -> tuple[Rider, Bike | None]:
    profile = await get_rider_profile(d.db, d.user.id)
    activity = normalise(state.activity or profile.default_activity)
    foot = is_foot(activity)
    bike: Bike | None = None
    if not foot:
        bike = await d.db.get(Bike, state.bikeId) if state.bikeId else await default_bike(d.db, d.user.id)
        if state.bikeId and (bike is None or bike.user_id != d.user.id):
            raise NotFound("That bike isn't in your list. Pick one of your bikes and try again.")
    kind = bike.bike_type if bike else ("FOOT" if foot else "HYBRID")
    gravel = bike.allow_gravel if bike else True
    speed = ASSUMED_SPEED_KMH[activity] if foot else scoring_config()["assumedSpeedKmh"].get(kind, 15)
    start = state.begins
    seed = hashlib.sha256(f"{d.user.id}:{start.latitude:.3f}:{start.longitude:.3f}".encode()).hexdigest()[:8]
    return Rider(
        activity=activity,
        bike_type=kind,
        allow_gravel=gravel,
        allow_trails=bike.allow_trails if bike else foot,
        usual=RoutePreferences(
            trafficAversion=1 - profile.traffic_tolerance,
            cyclewayPreference=profile.cycleway_preference,
            gravelPreference=profile.gravel_comfort if gravel else 0.0,
            hillTolerance=min(1.0, profile.max_preferred_gradient / 12),
        ).clamp(),
        speed_mps=speed / 3.6,
        comfortable_km=comfortable_distance_km(profile, activity),
        known=await known_cells(d.db, d.user.id),
        seed=int(seed, 16),
    ), bike


async def _base(
    d: Deps, before: PlanState | None, after: PlanState, shown: Route | None, outcome: edits.Outcome
) -> Base | None:
    if before is None or shown is None:
        return None
    if outcome.different:
        return Base(shown.coordinates, unlike=True)
    # Turned round, a destination becomes the first place on the way: still the same ride.
    gone = before.destination != after.destination and not outcome.reverse
    if gone or before.activity != after.activity:
        return None
    moved = before.begins.point != after.begins.point or before.loop != after.loop
    ids = [uuid.UUID(i) for i in (shown.request or {}).get("pathfinder", {}).get("stops", [])]
    stops = list((await d.db.execute(select(Discovery).where(Discovery.id.in_(ids)))).scalars()) if ids else []
    stops += live.recalled(ids)
    return Base(
        shown.coordinates[::-1] if outcome.reverse else shown.coordinates,
        turned=outcome.reverse,
        stops=[s for s in stops if str(s.id) not in after.refusedStops],
        resized=moved or before.distanceKm != after.distanceKm,
        rerouted=moved
        or any(getattr(before, k) != getattr(after, k) for k in ("surface", "quiet", "hills", "scenic", "avoid")),
    )


def _on_screen(route: Route | None) -> edits.OnScreen | None:
    if route is None:
        return None
    kept = (route.request or {}).get("pathfinder", {})
    stops: dict[str, list[str]] = {}
    for poi in route.pois:
        if poi.get("requested"):
            stops.setdefault(poi["category"], []).append(poi["discoveryId"])
    roads = {name: [(p[0], p[1]) for p in points] for name, points in kept.get("roads", {}).items()}
    return edits.OnScreen(route.distance_meters, stops, kept.get("shares", {}), roads)


def _for_reader(options: list[Route], selected: uuid.UUID | None) -> list[dict[str, Any]]:
    out = []
    for number, route in enumerate(options, start=1):
        kept = (route.request or {}).get("pathfinder", {})
        shares = {k: round(v, 2) for k, v in kept.get("shares", {}).items()}
        entry = {"number": number, "name": route.label, "km": round(route.distance_meters / 1000, 1), **shares}
        out.append(
            {**entry, "stops": [p["name"] for p in route.pois if p.get("requested")], "selected": route.id == selected}
        )
    return out


async def _quest(d: Deps, quest_id: uuid.UUID | None) -> QuestInstance | None:
    if quest_id is None:
        return None
    quest = await d.db.get(QuestInstance, quest_id)
    if quest is None or quest.user_id != d.user.id:
        raise NotFound("We couldn't find that quest. It may have ended, so check the quest board.")
    if quest_extra(quest).get("sealed") and quest.status in OPEN_QUEST_STATES:
        # Its places would be pins on the map, and the goal is not to be known yet.
        raise Conflict("A surprise quest keeps its route secret, so it can't be changed.", code="ROUTE_SEALED")
    return quest


async def _own_route(d: Deps, quest: QuestInstance | None, asked: PlanState) -> Route | None:
    """The quest's route as its card shows it, when it still starts here and nothing else is asked."""
    if quest is None or quest.suggested_route_id is None or not asked.empty:
        return None
    route = await d.db.get(Route, quest.suggested_route_id)
    if route is None or len(route.coordinates) < 2:
        return None
    lon, lat = route.coordinates[0][:2]
    return route if haversine_m(lat, lon, *asked.begins.point) <= OWN_ROUTE_M else None


async def quest_ride(d: Deps, quest: QuestInstance, own: Route) -> Route | None:
    """A route that does what the quest asks, when the one it was drawn does not and a
    better can be found. `own` remembers it was looked at, until more ground is explored."""
    known = await known_cells(d.db, d.user.id)
    kept = dict((own.request or {}).get("pathfinder", {}))
    if kept.get("judgedAt") == len(known):
        return None
    todo = [t for t in await tasks.of_quest(d.db, d.settings, quest, own.activity) if t.required]
    if quest.status in ("AVAILABLE", "ACCEPTED"):
        # What it has to climb or explore comes down to what its route gives (fit_goals).
        todo = [t for t in todo if not {w.kind for w in t.ways} & {goals.CLIMB, goals.NEW_ROADS}]

    def undone(route: Route) -> int:
        line = goals.Line(route.coordinates, known)
        return sum(not done.met or done.by_hand for done in (goals.judge(task, line) for task in todo))

    kept["judgedAt"] = len(known)
    own.request = {**(own.request or {}), "pathfinder": kept}
    left = undone(own) if todo else 0
    if not left:
        return None
    state = _for_quest(PlanState(here=Coordinate(latitude=quest.latitude, longitude=quest.longitude)), quest)
    rider, bike = await _rider(d, state)
    result = await search(d.engine, rider, state, tasks=todo)
    plan = RidePlan(user_id=d.user.id, quest_id=quest.id)
    for route in await _stored(d, plan, state, rider, bike, result.options[:1]):
        if undone(route) < left:
            route.label = own.label
            route.request["pathfinder"]["judgedAt"] = len(known)
            return route
        await d.db.delete(route)
    return None


async def shape_rides(
    d: Deps, name: str, form: str, origin: Coordinate, activity: str, bike_id: uuid.UUID | None, outline_m: float
) -> list[Route]:
    """Rides from here that make a shape, each of them checked on the roads it takes."""
    here = origin.latitude, origin.longitude
    state = PlanState(
        here=origin, loop=True, activity=normalise(activity), bikeId=bike_id, distanceKm=max(1.0, 1.4 * outline_m / 1000)
    )  # fmt: skip
    rider, bike = await _rider(d, state)
    task = goals.Task(name, (goals.Way(goals.FORM, 1, here, SHAPE_WITHIN_M, form=form),))
    result = await search(d.engine, rider, state, tasks=[task])
    made = [ride for ride in result.options if all(done.met for done in ride.done)]
    plan = RidePlan(user_id=d.user.id, quest_id=None)
    return await _stored(d, plan, state, rider, bike, made)


async def _finishes(d: Deps, plan: RidePlan, own: Route) -> bool:
    """Whether the quest's own route does what the quest asks: only then does it lead."""
    todo = [t for t in await _tasks(d, plan, _state(plan), own.activity) if t.required]
    if not todo:
        return True
    line = goals.Line(own.coordinates, await known_cells(d.db, d.user.id))
    done = [goals.judge(task, line) for task in todo]
    kept = dict((own.request or {}).get("pathfinder", {}))
    kept["checks"] = [words.task_check(one) for one in done]
    kept["newTiles"] = goals.tiles_told(line, todo)[:600]
    own.request = {**(own.request or {}), "pathfinder": kept}
    return all(one.met for one in done)


def _lead_with(plan: RidePlan, own: Route, found: list[Route]) -> None:
    """The ride the quest's card promised comes first, and the others are the others."""
    others = [r for r in found if r.id != own.id and similarity(own.coordinates, r.coordinates) < SAME_RIDE][:3]
    kept = dict((own.request or {}).get("pathfinder", {}))
    kept.setdefault("checks", [{"kind": "quest", "met": True, "text": "The way on the quest's card"}])
    kept.setdefault("stops", [p["discoveryId"] for p in own.pois if p.get("requested")])
    own.request = {**(own.request or {}), "pathfinder": kept}
    plan.route_ids = [str(r.id) for r in [own, *others]]
    plan.selected_route_id = own.id
    more = {0: "", 1: " There is one other way."}.get(len(others), f" There are {len(others)} other ways.")
    plan.messages = [{"role": "pathfinder", "text": f"This is your quest's route.{more}"}]


def _for_quest(state: PlanState, quest: QuestInstance) -> PlanState:
    """The quest's places as checkpoints that stay, and its distance when it has one to cover."""
    from app.routing.service import _must_cover_m, _quest_targets

    targets = _quest_targets(quest)
    # Going there comes first in a quest, and what is done there after it: one pin, named for the first.
    named = {(o.latitude, o.longitude): o.title for o in reversed(quest.objectives) if o.latitude is not None}
    places_once = {(lat, lon): radius for lat, lon, radius in reversed(targets.points)}
    pins = [
        Pin(id=f"quest{i}", latitude=lat, longitude=lon, name=named.get((lat, lon)), quest=True, radiusMeters=radius)
        for i, ((lat, lon), radius) in enumerate([*places_once.items()][::-1][:10])
    ]
    update: dict[str, Any] = {"checkpoints": [*pins, *(p for p in state.checkpoints if not p.quest)][:10]}
    if state.distanceKm is None and _must_cover_m(quest) > 0:
        # A little over, so that a short cut on the day does not leave the quest undone.
        update["distanceKm"] = round(_must_cover_m(quest) / 1000 * 1.05, 1)
    elif state.distanceKm is None and not pins and state.destination is None:
        # Nowhere to go leaves the length open, and the quest has one in mind.
        update["distanceKm"] = round(quest.recommended_distance_km, 1)
    if state.activity is None:
        update["activity"] = normalise(quest.activity)
    if state.loop is None and targets.return_to_start:
        update["loop"] = True
    return state.model_copy(update=update)


def _finder(d: Deps, state: PlanState) -> edits.FindPlace:
    async def find(said: str) -> places.Answer:
        return await places.find(d.settings, said, state.begins.point)

    return find


# --- small things --------------------------------------------------------------------


def _state(plan: RidePlan) -> PlanState:
    return PlanState.model_validate(plan.state)


def _choose(plan: RidePlan, route_id: uuid.UUID | None) -> None:
    if route_id is not None and str(route_id) in plan.route_ids:
        plan.selected_route_id = route_id


async def _routes(d: Deps, plan: RidePlan) -> list[Route]:
    ids = [uuid.UUID(i) for i in plan.route_ids]
    if not ids:
        return []
    rows = {r.id: r for r in (await d.db.execute(select(Route).where(Route.id.in_(ids)))).scalars()}
    return [rows[i] for i in ids if i in rows]


async def _shown(d: Deps, plan: RidePlan) -> Route | None:
    return await d.db.get(Route, plan.selected_route_id) if plan.selected_route_id else None


def _say(plan: RidePlan, role: str, text: str) -> None:
    # JSON columns notice a new list, not a change to the old one.
    plan.messages = [*plan.messages, {"role": role, "text": text}][-MESSAGES_KEPT:]


def _remember(plan: RidePlan, before: PlanState) -> None:
    entry = {
        "state": before.model_dump(mode="json"),
        "routeIds": list(plan.route_ids),
        "selected": str(plan.selected_route_id) if plan.selected_route_id else None,
    }
    plan.undo = [*plan.undo, entry][-UNDO_DEPTH:]
