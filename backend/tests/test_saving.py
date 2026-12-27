"""Saved means saved, a busy moment is not a lost ride, and nothing waits for ever (0.16.0)."""

from __future__ import annotations

import asyncio
import uuid

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession

from app.core import llm
from app.routing.engine import RegionalRouter, SyntheticRouter, ours
from app.world_objects import service as world
from tests.conftest import sign_in
from tests.test_wallet import ride_out_and_back

HERE = {"latitude": 51.4816, "longitude": -0.0277}


def a_ride() -> dict:
    return {"clientRideId": str(uuid.uuid4()), "startedAt": "2026-07-01T09:00:00Z"}


async def test_nothing_is_called_saved_before_it_is(app, monkeypatch):
    """The answer used to go out first and the save happen after it."""
    transport = ASGITransport(app=app, raise_app_exceptions=False)
    async with AsyncClient(transport=transport, base_url="http://test/api/v1") as c:
        await sign_in(c)

        async def broken(self):
            raise RuntimeError("the database went away")

        monkeypatch.setattr(AsyncSession, "commit", broken)
        r = await c.post("/rides", json=a_ride())
        assert (r.status_code, r.json()["error"]["code"]) == (500, "INTERNAL")


@pytest.mark.parametrize(("failures", "status"), [(1, "PROCESSED"), (2, "PROCESSED"), (3, "FLAGGED")])
async def test_a_ride_is_counted_again_before_it_is_called_a_failure(
    explorer_client, app, monkeypatch, failures, status
):
    from app.rides import processing

    real, tries = processing.process_ride, []

    async def busy(*args):
        tries.append(1)
        if len(tries) <= failures:
            raise RuntimeError("deadlock detected")
        return await real(*args)

    monkeypatch.setattr(processing, "process_ride", busy)
    try:
        await ride_out_and_back(explorer_client)
    except Exception:  # noqa: BLE001 - the inline queue passes a given-up job's error on
        assert status == "FLAGGED"
    ride = (await explorer_client.get("/rides")).json()["items"][0]
    assert ride["status"] == status and len(tries) == min(3, failures + 1)
    assert ("PROCESSING_ERROR" in ride["flags"]) == (status == "FLAGGED")


async def test_a_failing_strava_does_not_undo_a_counted_ride(explorer_client, monkeypatch):
    from app.integrations import strava

    async def broken(*_):
        raise RuntimeError("no")

    monkeypatch.setattr(strava, "upload_after_processing", broken)
    await ride_out_and_back(explorer_client)
    assert (await explorer_client.get("/rides")).json()["items"][0]["status"] == "PROCESSED"


async def test_one_request_that_looks_twice_fills_the_ground_once(explorer_client, settings):
    from app.db.session import get_session_factory
    from tests.test_world_objects import seed_discoveries

    await seed_discoveries()
    world._checked.clear()
    me = uuid.UUID((await explorer_client.get("/users/me")).json()["id"])
    async with get_session_factory()() as db:
        look = (db, settings, me, HERE["latitude"], HERE["longitude"], 6000.0)
        first = await world.ensure_spawned(*look)
        again = await world.ensure_spawned(*look)
        assert first and {o.id for o in again} == {o.id for o in first}


async def test_ground_counts_as_looked_at_once_it_is_saved(app):
    from app.db.session import get_session_factory

    world._checked.clear()
    key = ("someone", "tile", "today")
    async with get_session_factory()() as db:
        async with db.begin_nested():
            world._remember_once_saved(db, key)
        assert key not in world._checked, "a savepoint is not a save"
        await db.rollback()
    assert key not in world._checked
    async with get_session_factory()() as db:
        world._remember_once_saved(db, key)
        await db.commit()
    assert key in world._checked


def test_the_model_is_not_waited_for_longer_than_a_rider_would():
    pytest.importorskip("anthropic")
    client = llm.AnthropicLLM("key", "claude-haiku-4-5")._get_client()
    assert (client.timeout, client.max_retries) == (llm.CALL_TIMEOUT_S, llm.CALL_RETRIES)


async def test_ready_asks_the_database_and_health_does_not(client, monkeypatch):
    assert (await client.get("/ready")).json()["status"] == "ok"

    async def broken(*_a, **_k):
        raise RuntimeError("the database went away")

    monkeypatch.setattr(AsyncSession, "execute", broken)
    assert (await client.get("/health")).status_code == 200
    with pytest.raises(RuntimeError):
        await client.get("/ready")


async def test_what_was_wrong_is_told_without_repeating_what_was_sent(explorer_client):
    r = await explorer_client.post(
        "/quests/generate",
        content='{"latitude": NaN, "longitude": 512.25}',
        headers={"Content-Type": "application/json"},
    )
    assert r.status_code == 400 and "512.25" not in r.text


async def test_opening_the_app_wakes_the_router_once_and_everything_uses_it():
    asked = []

    class Asleep(SyntheticRouter):
        name = "graphhopper"

        async def bbox(self):
            asked.append(1)
            await asyncio.sleep(0.01)
            return (-0.6, 51.2, 0.4, 51.8)

    router = RegionalRouter(Asleep(), None, SyntheticRouter())
    london = HERE["latitude"], HERE["longitude"]
    assert await asyncio.gather(*(ours(router, *london) for _ in range(4))) == [True] * 4
    assert len(asked) == 1
    assert not await ours(router, 53.35, -6.26), "Dublin is not on the map"
    router._resting_until = float("inf")
    assert not await ours(router, *london), "found down a moment ago"


async def test_a_first_look_waits_for_the_places(explorer_client, monkeypatch):
    from app.discoveries import osm_import

    waited = []

    async def ensure(_settings, _lat, _lon, *, wait=True, wait_s=0.0, **_):
        waited.append((wait, wait_s))

    monkeypatch.setattr(osm_import, "ensure_pois", ensure)
    assert (await explorer_client.get("/world/objects", params=HERE)).status_code == 200
    assert waited == [(True, 10.0)]
    # Out on a ride, nobody waits.
    assert (await explorer_client.get("/world/around", params=HERE)).status_code == 200
    assert waited[-1] == (False, 0.0)


async def test_the_story_is_there_before_anybody_asks(app):
    """Two first requests at once both wrote a new chapter, and one of them failed."""
    import asyncio

    import sqlalchemy as sa

    from app.db.session import get_session_factory
    from app.main import write_story
    from app.quests import story
    from app.quests.models import StoryArc

    await write_story()
    async with get_session_factory()() as db:
        assert await db.scalar(sa.select(sa.func.count()).select_from(StoryArc)) == len(story.load_arcs())

    async def ask() -> None:
        async with get_session_factory()() as db:
            await story.sync(db)
            await db.commit()

    await asyncio.gather(ask(), ask(), ask())


async def test_a_server_starts_without_its_database(app, monkeypatch):
    from app import main

    def gone():
        raise OSError("no database")

    monkeypatch.setattr(main, "get_session_factory", gone)
    await main.write_story()
