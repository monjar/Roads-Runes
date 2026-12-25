"""Rides that do what a creature, a quest or a sentence asks of them, and the server
agreeing once they have been ridden."""

from __future__ import annotations

import random
import uuid
from dataclasses import replace
from datetime import UTC, datetime, timedelta

import pytest

from app.core.geo import destination_point, haversine_m
from app.core.schemas import Coordinate
from app.db.session import get_session_factory
from app.exploration.cells import cells_in_radius
from app.pathfinder import edits, goals, places, service, words
from app.pathfinder.search import Rider, search
from app.pathfinder.state import Around, Pin, PlanState
from app.pathfinder.talk import Change
from app.routing.engine import SyntheticRouter
from app.routing.preferences import RoutePreferences
from app.world_objects import service as world_objects
from app.world_objects import spawner
from tests.test_first_playable_journey import ORIGIN, seed_discoveries
from tests.test_pathfinder import HERE, HOME, at, finds, heard, plan, say, says  # noqa: F401
from tests.test_world_objects import ride, set_methods, spawned

PARK = destination_point(*HOME, 90, 5000)


def square_round(centre, half_m: float) -> list[tuple[float, float]]:
    return [destination_point(*centre, bearing, half_m * 1.414) for bearing in (45, 135, 225, 315, 45)]


def rider(known: dict[str, str] | None = None) -> Rider:
    return Rider("RIDE", "HYBRID", True, True, RoutePreferences().clamp(), 4.2, 20, known or {})


def quarry(*ways: goals.Way, at_: tuple[float, float]) -> goals.Task:
    return goals.Task("Tavern Brownie", ways, at=at_, creature=True)


# --- round a place ----------------------------------------------------------------------


@pytest.fixture
def park(monkeypatch, heard):  # noqa: F811
    """A square park two kilometres across, and a station beyond it."""
    pins = {
        "the park": Pin(latitude=PARK[0], longitude=PARK[1], name="The Park", osm="W1"),
        "the station": Pin(**at(100, 8000), name="The Station"),
    }
    finds(monkeypatch, {name: places.Answer(pin) for name, pin in pins.items()})

    async def outline(settings, osm, transport=None):
        return square_round(PARK, 1000) if osm == "W1" else []

    monkeypatch.setattr(places, "outline", outline)
    return heard


async def test_twenty_to_thirty_round_the_park_is_ridden_in_the_park(explorer_client, park):
    park(
        [
            says("ride_around", place="the park", number=20, number_to=30),
            says("set_destination", place="the station"),
        ]
    )
    made = await plan(explorer_client, "To the park, 20-30k around it, and end at the station")
    line = made["options"][0]["route"]["coordinates"]
    station = at(100, 8000)
    assert haversine_m(line[-1][1], line[-1][0], station["latitude"], station["longitude"]) < 100
    near = [c for c in line if haversine_m(*PARK, c[1], c[0]) < 1700]
    inside = sum(haversine_m(a[1], a[0], b[1], b[0]) for a, b in zip(near, near[1:], strict=False))
    assert 17_000 <= inside <= 34_500, "the distance belongs to the park, not to the whole ride"
    assert made["options"][0]["route"]["distanceMeters"] > inside + 4000
    assert next(c for c in made["options"][0]["checks"] if c["kind"] == "around")["met"]
    assert "around The Park" in made["messages"][-1]["text"] and "in all" in made["messages"][-1]["text"]


async def test_laps_are_counted_and_said(explorer_client, park):
    park([says("laps_around", place="the park", number=3)])
    made = await plan(explorer_client, "3 laps of the park")
    assert "(3 laps)" in made["messages"][-1]["text"]


async def test_an_app_that_does_not_know_of_laps_does_not_lose_them(explorer_client, park):
    park([says("ride_around", place="the park", number=12)])
    made = await plan(explorer_client, "12 km around the park")
    old = [{k: v for k, v in p.items() if k not in ("around", "osm")} for p in made["state"]["checkpoints"]]
    r = await explorer_client.patch(f"/plans/{made['id']}", json={"changes": {"checkpoints": old, "hills": 0.2}})
    assert r.status_code == 200, r.text
    assert r.json()["state"]["checkpoints"][0]["around"]["km"] == 12


async def test_shorter_takes_it_out_of_the_park():
    pin = Pin(latitude=PARK[0], longitude=PARK[1], name="The Park", around=Around(km=20, kmMax=30))
    state = PlanState(here=Coordinate(**HERE), checkpoints=[pin])

    async def nowhere(said):
        return places.Answer()

    screen = edits.OnScreen(50_000, {}, {}, {})
    after = (await edits.apply(state, [Change(op="scale_distance", number=0.7)], nowhere, screen)).state
    assert after.checkpoints[0].around is not None and after.checkpoints[0].around.km is None
    assert after.distanceKm == pytest.approx(35)


# --- what a creature asks ------------------------------------------------------------------


async def test_a_ride_for_a_creature_explores_the_tiles_it_wants():
    there = destination_point(*HOME, 40, 2500)
    task = quarry(goals.Way(goals.TILES, 5, there, 1500), at_=there)
    pin = Pin(latitude=there[0], longitude=there[1], name="Tavern Brownie")
    state = PlanState(here=Coordinate(**HERE), destination=pin, loop=True)
    # Everything the plain way there passes has been explored before.
    plain = (await search(SyntheticRouter(), rider(), state)).options[0]
    known = dict.fromkeys(goals.Line(plain.coords, {}).inside, "EXPLORED")
    assert not goals.judge(task, goals.Line(plain.coords, known)).met
    best = (await search(SyntheticRouter(), rider(known), state, tasks=[task])).options[0]
    assert best.done[0].met and best.done[0].got >= 5 and best.done[0].off_m <= 120
    assert "Defeats the Tavern Brownie" in words.task_check(best.done[0])["text"]


@pytest.mark.parametrize("form", ["LOOP", "SQUARE", "TRIANGLE", "ZIGZAG"])
async def test_a_shape_is_ridden_when_it_is_the_only_way(form):
    there = destination_point(*HOME, 40, 2500)
    task = quarry(goals.Way(goals.FORM, 1, there, 1000, form=form), at_=there)
    state = PlanState(here=Coordinate(**HERE), destination=Pin(latitude=there[0], longitude=there[1]), loop=True)
    assert (await search(SyntheticRouter(), rider(), state, tasks=[task])).options[0].done[0].met


async def test_a_note_is_what_is_left_when_no_road_will_do():
    there = destination_point(*HOME, 40, 2500)
    note, tiles = goals.Way(goals.NOTE, 1, there, 120, hint="write a note"), goals.Way(goals.TILES, 4, there, 1500)
    state = PlanState(here=Coordinate(**HERE), destination=Pin(latitude=there[0], longitude=there[1]), loop=True)
    best = (await search(SyntheticRouter(), rider(), state, tasks=[quarry(tiles, note, at_=there)])).options[0]
    assert best.done[0].way is tiles and not best.done[0].by_hand
    known = dict.fromkeys(cells_in_radius(*there, 2500, 9), "EXPLORED")
    best = (await search(SyntheticRouter(), rider(known), state, tasks=[quarry(tiles, note, at_=there)])).options[0]
    assert best.done[0].met and best.done[0].by_hand
    assert words.task_check(best.done[0])["text"] == "To defeat the Tavern Brownie, stop there and write a note"


def recorded(option: dict, speed_mps: float = 5.0) -> list[dict]:
    """The route as a phone would have recorded it: a fix every five seconds."""
    t0, out = datetime(2026, 6, 1, 9, 0, tzinfo=UTC), []
    for i, (lat, lon) in enumerate(goals.dense(option["route"]["coordinates"], speed_mps * 5)):
        when = (t0 + timedelta(seconds=5 * i)).isoformat()
        out.append(
            {
                "latitude": lat,
                "longitude": lon,
                "timestamp": when,
                "altitudeMeters": 10,
                "horizontalAccuracyMeters": 5,
                "speedMps": speed_mps,
            }
        )
    return out


@pytest.mark.parametrize("way", ["EXPLORE", "RUNE"])
async def test_riding_the_plan_defeats_the_creature(explorer_client, way):
    c = explorer_client
    await seed_discoveries()
    world_objects.forget_checks()
    monster = next(o for o in await spawned(c) if o["kind"] == "MONSTER" and not o["bounty"])
    method = spawner.resolve_method(
        way, 1, world_objects.load_config(), character_class="WIZARD", activity="RIDE", rng=random.Random(1), shape="LOOP"
    )  # fmt: skip
    await set_methods(monster["id"], [method])
    here = {"latitude": ORIGIN[0], "longitude": ORIGIN[1]}
    pin = {"latitude": monster["latitude"], "longitude": monster["longitude"], "name": monster["name"]}
    body = {"state": {"here": here, "destination": pin, "loop": True, "quarryId": monster["id"]}}
    made = (await c.post("/plans", json=body)).json()
    option = made["options"][0]
    assert next(k for k in option["checks"] if k["kind"] == "task")["met"], option["checks"]
    assert option["newTiles"], "the map is told which tiles are new"
    summary = await ride(c, recorded(option))
    beaten = {o["id"]: o["method"] for o in summary["worldObjects"]["claimed"]}
    assert beaten.get(monster["id"]) == way, summary["worldObjects"]


async def test_a_creature_left_for_somewhere_else_is_passed_on_the_way():
    at_creature, station = Pin(**at(40, 2500), name="Brownie"), Pin(**at(80, 6000), name="The Station")
    before = PlanState(here=Coordinate(**HERE), destination=at_creature, loop=True, quarryId=uuid.uuid4())
    kept = service._keep_quarry(before, before.model_copy(update={"destination": station}))
    assert [p.name for p in kept.checkpoints] == ["Brownie"] and kept.quarryId == before.quarryId
    assert service._keep_quarry(before, before.model_copy(update={"destination": None})).quarryId is None


async def test_a_creature_that_has_gone_is_not_ridden_for(explorer_client):
    made = await plan(explorer_client, destination=at(40, 2500), quarryId=str(uuid.uuid4()))
    assert made["state"]["quarryId"] is None and made["options"]


# --- what creatures are dealt ---------------------------------------------------------------


def test_the_first_way_in_can_always_be_done_there():
    cfg, rng = world_objects.load_config(), random.Random(3)
    for _ in range(60):
        fresh, been = spawner._pick_methods(rng, cfg, 60), spawner._pick_methods(rng, cfg, 3)
        assert fresh[0] == "EXPLORE" and been[0] == "RUNE" and "EXPLORE" not in been
        assert len(set(fresh)) == len(set(been)) == 2 and "PACE" not in (*fresh, *been)


def test_a_place_explored_all_round_gets_a_creature_that_wants_a_loop():
    anchor = spawner.Anchor("a", "The Green", "PARK", *HOME, None)
    known = dict.fromkeys(cells_in_radius(*HOME, 2500, 9), "EXPLORED")
    plans = spawner.plan_spawns(
        seed="s",
        kind="MONSTER",
        indices=[0],
        anchors=[anchor],
        taken_anchor_ids=set(),
        occupied=[],
        cfg=world_objects.load_config(),
        ac_rules=world_objects.load_ac_rules(),
        frontier=set(),
        known=known,
        character_class="WIZARD",
        activity="RIDE",
    )
    first = plans[0].payload["killMethods"][0]
    assert first["method"] == "RUNE" and first["params"]["shape"] == "LOOP"


def test_a_creature_from_before_is_told_of_in_plain_words_and_needs_no_photo():
    old = {"method": "EXPLORE", "params": {"cells": 3, "withinMeters": 1500}, "hint": "Explore 3 new tiles."}
    assert spawner.as_told(old)["hint"] == "Pass through 3 tiles you haven't been to, within 1.5 km of it."
    lore = {"method": "LORE", "params": {"requires": ["photo", "note"], "radiusMeters": 120}, "hint": "x"}
    assert spawner.as_told(lore)["params"]["requires"] == ["note"] and "photo" not in spawner.as_told(lore)["hint"]


async def test_a_note_alone_is_enough(explorer_client):
    c = explorer_client
    await seed_discoveries()
    world_objects.forget_checks()
    monster = next(o for o in await spawned(c) if o["kind"] == "MONSTER" and not o["bounty"])
    lore = {"method": "LORE", "params": {"requires": ["photo", "note"], "radiusMeters": 120}, "hint": "x"}
    await set_methods(monster["id"], [lore])
    there = (monster["latitude"], monster["longitude"])
    start = destination_point(*there, 180, 600)
    line = [[start[1], start[0]], [there[1], there[0]], [start[1], start[0]]]
    event = {
        "objectId": monster["id"],
        "method": "LORE",
        "occurredAt": "2026-06-01T09:02:00Z",
        "latitude": there[0],
        "longitude": there[1],
        "note": "It was asleep under a bench.",
    }
    summary = await ride(c, recorded({"route": {"coordinates": line}}), encounter_events=[event])
    assert monster["id"] in {o["id"] for o in summary["worldObjects"]["claimed"]}


# --- a quest's own route ----------------------------------------------------------------------


async def test_a_quests_own_route_defeats_its_creature(explorer_client, monkeypatch):
    """The route on a quest's card used to go to the creature and straight home."""
    from app.quests.models import QuestInstance, QuestObjective

    c = explorer_client
    await seed_discoveries()
    world_objects.forget_checks()
    monster = next(o for o in await spawned(c) if o["kind"] == "MONSTER" and not o["bounty"])
    loop = {"method": "RUNE", "params": {"shape": "LOOP", "searchRadiusMeters": 1000}, "hint": "x"}
    await set_methods(monster["id"], [loop])
    user_id = uuid.UUID((await c.get("/users/me")).json()["id"])
    async with get_session_factory()() as db:
        quest = QuestInstance(
            user_id=user_id,
            template_id="ANY_SLAY",
            quest_type="SLAY_MONSTER",
            character_class="ANY",
            title="A Creature",
            description="…",
            difficulty="EASY",
            recommended_distance_km=8,
            estimated_duration_minutes=40,
            base_xp=100,
            status="AVAILABLE",
            latitude=ORIGIN[0],
            longitude=ORIGIN[1],
            expires_at=datetime.now(UTC) + timedelta(days=3),
        )
        quest.objectives = [
            QuestObjective(
                objective_type="SLAY_MONSTER",
                title="Defeat it",
                latitude=monster["latitude"],
                longitude=monster["longitude"],
                radius_meters=150,
                extra={"objectId": monster["id"]},
            )
        ]
        db.add(quest)
        await db.commit()
        quest_id = str(quest.id)
    here = {"latitude": ORIGIN[0], "longitude": ORIGIN[1]}
    r = await c.get(f"/quests/{quest_id}/route", params=here)
    assert r.status_code == 200, r.text
    task = quarry(
        goals.Way(goals.FORM, 1, (monster["latitude"], monster["longitude"]), 1000, form="LOOP"),
        at_=(monster["latitude"], monster["longitude"]),
    )
    assert goals.judge(task, goals.Line(r.json()["coordinates"], {})).met
    # The same one the next time, and the one the planner opens on.
    assert (await c.get(f"/quests/{quest_id}/route", params=here)).json()["id"] == r.json()["id"]
    made = (await c.post("/plans", json={"state": {"here": here}, "questId": quest_id})).json()
    assert made["selectedRouteId"] == r.json()["id"]
    assert next(k for k in made["options"][0]["checks"] if k["kind"] == "task")["met"]


async def test_three_pieces_are_passed_when_a_road_stays_clear_of_one():
    """The quest has a pin on one of them; one more is across a railway from any road."""
    first, across, *others = [destination_point(*HOME, 30 + 12 * i, 2500 + 150 * i) for i in range(5)]

    class Kept(SyntheticRouter):
        async def route(self, request):
            points = [destination_point(*p, 0, 90) if haversine_m(*p, *across) < 90 else p for p in request.points]
            return await super().route(replace(request, points=points))

    pieces = goals.Way(goals.PASS, 3, within_m=30, points=(first, across, *others))
    task = goals.Task("Pick up 3 pieces on one journey", (pieces,))
    pin = Pin(latitude=first[0], longitude=first[1], name="Pick up 3 pieces on one journey", quest=True)
    state = PlanState(here=Coordinate(**HERE), checkpoints=[pin], loop=True)
    best = (await search(Kept(), rider(), state, tasks=[task])).options[0]
    assert best.done[0].met and best.done[0].got >= 3
    told = words.checks(best, state, {pin.id: pin.name})
    assert [c["text"] for c in told if "Pick up" in c["text"]] == ["Pick up 3 pieces on one journey: this way passes 3"]
