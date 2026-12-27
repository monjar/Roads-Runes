"""Quicker, with the same answers as the slow way (0.16.0)."""

from __future__ import annotations

import random
import uuid
from types import SimpleNamespace

import pytest

from app.core.geo import destination_point, haversine_m
from app.db.session import get_session_factory
from app.discoveries import osm_import
from app.discoveries import service as discoveries
from app.quests import generator
from app.world_objects.claims import min_distance_to_path_m, point_to_segment_m
from tests.test_first_playable_journey import seed_discoveries

HOME = (51.4816, -0.0277)


def wander(rng: random.Random, n: int, step: float = 0.0004) -> list[tuple[float, float]]:
    lat, lon, out = *HOME, []
    for _ in range(n):
        lat, lon = lat + rng.uniform(-step, step * 1.2), lon + rng.uniform(-step, step * 1.4)
        out.append((lat, lon))
    return out


def test_the_nearest_a_track_came_is_what_measuring_every_piece_says():
    rng = random.Random(4)
    for _ in range(60):
        track = wander(rng, rng.randint(2, 200), rng.choice((0.0002, 0.003, 0.05)))
        lat, lon = HOME[0] + rng.uniform(-0.3, 0.3), HOME[1] + rng.uniform(-0.3, 0.3)
        every = min(point_to_segment_m(lat, lon, *a, *b) for a, b in zip(track, track[1:], strict=False))
        assert min_distance_to_path_m(lat, lon, track) == every


async def test_places_along_a_ride_are_the_ones_measuring_everything_finds(app, monkeypatch):
    rng = random.Random(7)
    track = wander(rng, 1500)
    spots = [rng.choice(track) for _ in range(300)]
    places = [
        SimpleNamespace(
            id=uuid.uuid4(), latitude=a + rng.uniform(-0.0012, 0.0012), longitude=b + rng.uniform(-0.002, 0.002)
        )
        for a, b in spots
    ]

    async def nearby(*_a, **_k):
        return places

    async def none(*_a, **_k):
        return {}

    monkeypatch.setattr(discoveries, "nearby", nearby)
    monkeypatch.setattr(discoveries, "user_found", none)
    monkeypatch.setattr(discoveries, "mark_found", none)
    for reach in (None, 140.0):
        got = await discoveries.discoveries_along(None, uuid.uuid4(), track, uuid.uuid4(), None, radius_m=reach)
        slow = [
            p for p in places if any(haversine_m(*t, p.latitude, p.longitude) <= (reach or 60.0) for t in track[::5])
        ]
        assert 20 < len(slow) < 300 and [p.id for p in got] == [p.id for p in slow]


async def test_places_are_read_once_a_request_until_new_ones_come(app, settings):
    from sqlalchemy import event

    await seed_discoveries()
    read = []
    async with get_session_factory()() as db:
        engine = db.get_bind()
        event.listen(engine, "before_cursor_execute", lambda *a: read.append(a[2]))
        first = await discoveries.nearby(db, *HOME, 5000)
        again = await discoveries.nearby(db, *HOME, 5000)
        assert first and [d.id for d in again] == [d.id for d in first] and len(read) == 1
        again.clear()  # the list is the caller's own
        assert await discoveries.nearby(db, *HOME, 5000)
        place = {
            "osm_id": "N1",
            "name": "The New Well",
            "category": "VIEWPOINT",
            "latitude": HOME[0],
            "longitude": HOME[1],
        }
        async with get_session_factory()() as other:
            await osm_import.store(other, [{**place, "h3_index": first[0].h3_index, "tags": {}}])
            await other.commit()
        assert "The New Well" in {d.name for d in await discoveries.nearby(db, *HOME, 5000)}


async def test_a_new_riders_first_quests_are_short(explorer_client):
    await seed_discoveries()
    assert (await explorer_client.get("/character/rider-profile")).json()["comfortableDistanceKm"] == 8
    board = (await explorer_client.get("/quests", params={"latitude": HOME[0], "longitude": HOME[1]})).json()["items"]
    assert board and all(q["recommendedDistanceKm"] <= 8 * 1.35 for q in board), [
        q["recommendedDistanceKm"] for q in board
    ]


def test_the_way_round_is_what_counts_not_the_furthest_place():
    """Three places on three sides of town, each 2 km off, are not a 4 km ride."""
    ctx = SimpleNamespace(latitude=HOME[0], longitude=HOME[1])
    apart = [destination_point(*HOME, bearing, 2000) for bearing in (0, 120, 240)]
    together = [destination_point(*HOME, bearing, 2000) for bearing in (0, 5, 10)]
    assert 13 < generator._round_km(ctx, apart) < 14 and generator._round_km(ctx, together) < 6
    assert generator._round_km(ctx, apart[::-1]) == pytest.approx(generator._round_km(ctx, apart))


async def test_a_quest_is_not_paid_on_the_phones_word_alone(explorer_client):
    """Naming a journey already counted used to be enough."""
    from tests.test_wallet import ride_out_and_back

    await seed_discoveries()
    await ride_out_and_back(explorer_client)
    ride = (await explorer_client.get("/rides")).json()["items"][0]
    board = (await explorer_client.get("/quests", params={"latitude": HOME[0], "longitude": HOME[1]})).json()["items"]
    quest = next(q for q in board if q["status"] == "AVAILABLE")
    await explorer_client.post(f"/quests/{quest['id']}/accept")
    await explorer_client.post(f"/quests/{quest['id']}/start", json={})
    said = [
        {
            "objectiveId": o["id"],
            "occurredAt": "2026-07-01T09:00:00Z",
            "latitude": o["latitude"] or HOME[0],
            "longitude": o["longitude"] or HOME[1],
            "value": 1e9,
        }
        for o in quest["objectives"]
    ]
    await explorer_client.post(f"/quests/{quest['id']}/progress", json={"events": said})
    for body in ({"rideId": ride["id"]}, {}):
        r = await explorer_client.post(f"/quests/{quest['id']}/complete", json=body)
        assert (r.status_code, r.json()["error"]["code"]) == (409, "QUEST_OBJECTIVES_INCOMPLETE")
