"""0.11.0: nothing comes back too soon, every quest says plainly what it asks, and
every quest can be finished on the route it is given."""

from __future__ import annotations

import uuid
from dataclasses import replace
from datetime import timedelta

from sqlalchemy import select

from app.core.geo import destination_point, haversine_m
from app.db.session import get_session_factory
from app.discoveries.models import Discovery
from app.quests import generator
from app.quests.models import QuestInstance
from app.quests.pay import quest_pay
from app.quests.templates import ANY_CLASS, all_templates, templates_for
from app.routing.service import TOO_FAR
from app.world_objects import service as world_objects
from app.world_objects.models import WorldObject
from tests.test_class_quests import context
from tests.test_first_playable_journey import ORIGIN, seed_discoveries

HERE = {"latitude": ORIGIN[0], "longitude": ORIGIN[1]}


async def seed_places(count: int, spacing_m: float = 220.0) -> None:
    async with get_session_factory()() as db:
        for i in range(count):
            lat, lon = destination_point(*ORIGIN, (i * 47) % 360, 300 + i * spacing_m)
            db.add(
                Discovery(
                    name=f"Place {i}",
                    category="LANDMARK",
                    latitude=lat,
                    longitude=lon,
                    source="OSM",
                    tags={},
                )
            )
        await db.commit()


async def look(c) -> list[dict]:
    world_objects.forget_checks()
    r = await c.get("/world/objects", params={**HERE, "radiusMeters": 6000})
    assert r.status_code == 200, r.text
    return r.json()


async def a_day_passes(days: float = 1.0) -> None:
    """Everything made so far is that much older."""
    back = timedelta(days=days)
    async with get_session_factory()() as db:
        for o in (await db.execute(select(WorldObject))).scalars():
            o.spawned_at -= back
            o.expires_at -= back
            o.seed = f"{uuid.uuid4().hex[:8]}{o.seed}"[:80]
            if o.claimed_at is not None:
                o.claimed_at -= back
        for q in (await db.execute(select(QuestInstance))).scalars():
            q.created_at -= back
            if q.completed_at is not None:
                q.completed_at -= back
        await db.commit()


# Chests ------------------------------------------------------------------


async def test_a_place_whose_chest_was_opened_rests_a_month(explorer_client):
    c = explorer_client
    await seed_places(4)
    opened: list[tuple[float, float]] = []
    for _ in range(12):
        chests = [o for o in await look(c) if o["kind"] == "CHEST"]
        for box in chests:
            spot = (box["latitude"], box["longitude"])
            assert all(haversine_m(*spot, *old) > 50 for old in opened), "a chest came back to a place that rests"
        if chests:
            box = chests[0]
            spot = {"latitude": box["latitude"], "longitude": box["longitude"], "horizontalAccuracyMeters": 5}
            r = await c.post(f"/world/objects/{box['id']}/claim", json=spot)
            assert r.status_code == 200, r.text
            opened.append((box["latitude"], box["longitude"]))
        await a_day_passes(2)
    # Four places, so at most four chests: fewer, never the same one.
    assert 1 <= len(opened) <= 4

    # A month on, a place has rested enough.
    await a_day_passes(31)
    seen = 0
    for _ in range(6):
        seen += sum(o["kind"] == "CHEST" for o in await look(c))
        await a_day_passes(4)
    assert seen, "no chest ever came back"


# Quests ------------------------------------------------------------------


async def deal(c, n: int = 3) -> list[dict]:
    r = await c.get("/quests", params={**HERE, "status": "AVAILABLE"})
    assert r.status_code == 200, r.text
    return r.json()["items"]


async def test_a_kind_of_quest_rests_a_fortnight_even_if_it_was_only_offered(explorer_client):
    c = explorer_client
    await seed_discoveries()
    first = {q["templateId"] for q in await deal(c)}
    async with get_session_factory()() as db:
        for q in (await db.execute(select(QuestInstance))).scalars():
            q.status = "ABANDONED"
        await db.commit()
    await a_day_passes(3)
    second = {q["templateId"] for q in await deal(c)}
    assert second and not first & second, first & second


async def test_find_more_never_repeats_and_may_find_nothing(explorer_client):
    c = explorer_client
    await seed_discoveries()
    dealt: list[str] = [q["templateId"] for q in await deal(c)]
    for _ in range(12):
        r = await c.post("/quests/generate", json={**HERE, "count": 3})
        assert r.status_code == 200, r.text
        dealt += [q["templateId"] for q in r.json()["items"]]
    assert len(dealt) == len(set(dealt))


async def test_a_board_is_never_left_bare(explorer_client):
    """Every kind is resting: the longest rested come back rather than an empty board."""
    c = explorer_client
    await seed_discoveries()
    await deal(c)
    for _ in range(12):
        await c.post("/quests/generate", json={**HERE, "count": 3})
    async with get_session_factory()() as db:
        for q in (await db.execute(select(QuestInstance))).scalars():
            q.status = "EXPIRED"
        await db.commit()
    await a_day_passes(5)
    assert len(await deal(c)) >= 2


def test_a_place_a_quest_sent_you_to_rests():
    ctx = context("EXPLORER")
    green = [p for p in ctx.pois if p.category == "NATURE"]
    template = next(t for t in all_templates() if t["id"] == "ANY_GREEN_HOUR")
    for p in green[1:]:
        p.rested = True
    for salt in range(12):
        quest = generator.instantiate(template, ctx, salt=salt)
        if quest is not None:
            assert quest.variables["poiName"] == green[0].name
    green[0].rested = True
    assert all(generator.instantiate(template, ctx, salt=s) is None for s in range(12))
    # A story step waits for nothing it need not wait for: any place will do.
    assert any(generator.instantiate(template, replace(ctx, allow_rested=True), salt=s) for s in range(12))


def test_suitable_class_quests_are_open_to_everyone():
    own = {c: [t for t in all_templates() if t["characterClass"] == c] for c in ("EXPLORER", "WIZARD", "WARRIOR")}
    for character_class in own:
        pool = templates_for(character_class, 15)
        assert len(pool) >= 25, f"{character_class}: {len(pool)}"
        lent = [t for t in pool if t["characterClass"] not in (character_class, ANY_CLASS)]
        assert lent and all(t.get("open") for t in lent)
    # To anyone else it is simply a quest: no other class's name on it.
    lent = next(t for t in templates_for("WIZARD", 15) if t["characterClass"] == "EXPLORER")
    ctx = context("WIZARD", class_level=15)
    made = next(filter(None, (generator.instantiate(lent, ctx, salt=s) for s in range(20))))
    assert made.character_class == ANY_CLASS


# Plain words -------------------------------------------------------------

RIDDLES = ("riddle", "shadow", "refuse", "the way you did not go", "unread", "see off", "frontier", "region", "corners")


def test_every_quest_says_what_it_asks_in_one_plain_sentence():
    for template in all_templates():
        if template.get("retired"):
            continue
        summary = template.get("summary")
        assert summary, f"{template['id']} has no summary"
        assert len(summary) <= 90 and summary.count(".") <= 1, summary
        for text in [summary, *(o["title"] for o in template["objectives"])]:
            low = text.lower()
            assert not any(word in low for word in RIDDLES), f"{template['id']}: {text}"
            assert "!" not in text


async def test_the_sentence_reaches_the_app_and_an_old_quest_has_one_too(explorer_client):
    c = explorer_client
    await seed_discoveries()
    for quest in await deal(c):
        assert quest["narrative"]["summary"] and "{" not in quest["narrative"]["summary"]
    async with get_session_factory()() as db:
        for q in (await db.execute(select(QuestInstance))).scalars():
            q.narrative = {k: v for k, v in q.narrative.items() if k != "summary"}
        await db.commit()
    for quest in await deal(c):
        required = [o["title"] for o in quest["objectives"] if o["required"]]
        assert quest["narrative"]["summary"] == required[0]


# Doable, and paid for what it is ------------------------------------------


async def test_every_goal_can_be_met_on_the_quests_own_route(explorer_client):
    c = explorer_client
    await seed_discoveries()
    async with get_session_factory()() as db:
        from app.quests.models import QuestObjective

        quest = QuestInstance(
            user_id=uuid.UUID((await c.get("/users/me")).json()["id"]),
            template_id="WARRIOR_HILL_TOLL",
            quest_type="COMPLETE_CLIMB",
            character_class="ANY",
            activity="RIDE",
            title="The Hill Toll",
            description="Pay it all in one ride.",
            narrative={"summary": "Climb 5000 m on one ride"},
            difficulty="HARD",
            recommended_distance_km=12.0,
            estimated_duration_minutes=60,
            base_xp=500,
            status="AVAILABLE",
            latitude=ORIGIN[0],
            longitude=ORIGIN[1],
            rewards={"xp": 500, "ac": 70},
        )
        quest.objectives.append(
            QuestObjective(
                objective_type="COMPLETE_CLIMB",
                title="Climb 5000 m in total",
                target_elevation_meters=5000.0,
                required=True,
                order=1,
                progress_target=5000.0,
                extra={},
            )
        )
        quest.objectives.append(
            QuestObjective(
                objective_type="EXPLORE_NEW_ROADS",
                title="Ride 90 km of new roads",
                target_meters=90_000.0,
                required=True,
                order=2,
                progress_target=90_000.0,
                extra={},
            )
        )
        db.add(quest)
        await db.commit()
        quest_id = quest.id
    r = await c.get(f"/quests/{quest_id}/route", params=HERE)
    assert r.status_code == 200, r.text
    route = r.json()
    quest = (await c.get(f"/quests/{quest_id}")).json()
    climb, new = sorted(quest["objectives"], key=lambda o: o["order"])
    assert climb["targetElevationMeters"] <= max(20, route["elevationGainMeters"])
    assert climb["title"] == f"Climb {climb['targetElevationMeters']:.0f} m in total"
    assert climb["progress"]["target"] == climb["targetElevationMeters"]
    assert quest["narrative"]["summary"] == f"Climb {climb['targetElevationMeters']:.0f} m on one ride"
    assert new["targetMeters"] <= max(500, route["distanceMeters"] * route["newTerritoryFraction"])
    assert new["title"] == f"Ride {new['targetMeters'] / 1000:g} km of new roads"


def test_a_longer_quest_pays_more():
    pays = [quest_pay(km, 25.0) for km in (0.2, 4, 10, 18, 25, 32, 50)]
    xp = [p.xp for p in pays]
    coins = [p.ac for p in pays]
    assert xp == sorted(xp) and coins == sorted(coins)
    assert xp[0] < xp[2] < xp[4] < xp[6] and coins[0] < coins[2] < coins[4] < coins[6]
    assert pays[0].difficulty == "EASY" and pays[-1].difficulty == "EPIC"
    # The same going is worth the same, however far this rider usually goes: a share of it.
    assert quest_pay(10, 10.0) == quest_pay(25, 25.0)


def test_no_quest_is_far_beyond_what_the_rider_is_comfortable_with():
    for character_class in ("EXPLORER", "WIZARD", "WARRIOR", "SCRIBE"):
        ctx = replace(context(character_class, class_level=15), comfortable_distance_km=25)
        for template in templates_for(character_class, 15):
            for salt in range(8):
                quest = generator.instantiate(template, ctx, salt=salt)
                if quest is not None:
                    assert quest.recommended_distance_km <= 25 * 1.5 + 0.1, (
                        template["id"],
                        quest.recommended_distance_km,
                    )


async def test_far_too_long_is_a_board_quest_nobody_took_at_1_8_times_comfortable(monkeypatch):
    from types import SimpleNamespace

    from app.routing import service as routing

    monkeypatch.setattr(routing, "TOO_FAR", TOO_FAR)

    def left(km: float, status: str = "AVAILABLE", story: str | None = None, rewards: dict | None = None) -> bool:
        rewards = {"scale": {"comfortableKm": 25}} if rewards is None else rewards
        quest = SimpleNamespace(status=status, story_quest_id=story, rewards=rewards)
        return routing._too_far(quest, SimpleNamespace(distance_meters=km * 1000))

    assert not left(44.9) and left(45.1)
    assert not left(83, status="ACCEPTED") and not left(83, story="a step") and not left(83, rewards={})


async def test_a_quest_whose_road_is_far_too_long_is_swapped_before_it_is_seen(explorer_client, monkeypatch):
    from app.routing import service as routing

    c = explorer_client
    await seed_discoveries()
    real = routing._too_far
    turned_away: list[str] = []

    def first_one_is(quest, route):
        if not turned_away and quest.story_quest_id is None:
            turned_away.append(quest.template_id)
            return True
        return real(quest, route)

    monkeypatch.setattr(routing, "_too_far", first_one_is)
    board = [q for q in await deal(c) if not q["storyQuestId"]]
    assert turned_away and len(board) >= 3
    assert all(q["status"] == "AVAILABLE" for q in board)
    # Nor on the whole list, today or the next time it is asked for.
    for _ in range(2):
        everything = (await c.get("/quests", params=HERE)).json()["items"]
        assert "EXPIRED" not in {q["status"] for q in everything}
    # Never seen, so its kind does not rest for two weeks, only until tomorrow: the
    # same quest used to be drawn in its own place, and leave the board one short.
    assert turned_away[0] not in {q["templateId"] for q in board}
    async with get_session_factory()() as db:
        from app.quests.service import _resting

        gone = next(q for q in (await db.execute(select(QuestInstance))).scalars() if q.status == "EXPIRED")
        kinds, _, _ = await _resting(db, gone.user_id, *ORIGIN)
        assert gone.template_id not in kinds


async def test_every_quest_on_the_board_has_its_route_before_it_is_shown(explorer_client):
    """The sixth used to be listed with its first guess: "Climb 450 m" on a road that climbs 103."""
    await seed_discoveries()
    r = await explorer_client.post("/quests/generate", json={**HERE, "count": 6})
    assert r.status_code == 200, r.text
    board = await deal(explorer_client)
    assert len(board) >= 6
    assert [q["title"] for q in board if q["suggestedRouteId"] is None] == []
