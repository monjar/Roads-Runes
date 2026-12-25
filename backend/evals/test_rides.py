"""Rides from what is typed, through the whole planner."""

from __future__ import annotations

import pytest

from app.core.geo import destination_point, haversine_m
from app.core.schemas import Coordinate
from app.db.session import get_session_factory
from app.discoveries.models import Discovery
from app.pathfinder.places import Answer
from app.pathfinder.state import Pin
from evals.rides import PARKS, PLACES, SCENES, STOPS, TWICE, fair
from tests.test_pathfinder import HOME, plan, say


@pytest.fixture
async def country(engine, monkeypatch):
    """The made-up map: what names mean, where the parks end and what there is to stop at."""
    async with get_session_factory()() as db:
        for turn, (kind, around) in enumerate(STOPS.items()):
            for i in range(around):
                for ring in range(9):
                    lat, lon = destination_point(*HOME, i * 360 / around + turn * 7 + ring * 5, 1300 + 1500 * ring)
                    name = f"{kind.title()} {i}-{ring}"
                    db.add(Discovery(name=name, category=kind, source="osm", latitude=lat, longitude=lon, tags={}))
        await db.commit()

    async def find(settings, said, near, transport=None):
        name = said.lower().replace("the ", "").strip()
        for known, options in TWICE.items():
            if known in name:
                return Answer(options=[Pin(name=n, **where) for n, where in options])
        known = next((k for k in PLACES if k in name or name in k), None)
        return Answer(place=Pin(name=known.title(), **PLACES[known])) if known else Answer()

    async def edge(d, pin):
        for where, radius in PARKS.values():
            if haversine_m(*pin.point, *where.values()) < 50:
                points = [destination_point(*pin.point, i * 30, radius) for i in range(12)]
                return [Coordinate(latitude=lat, longitude=lon) for lat, lon in points]
        return []

    monkeypatch.setattr("app.pathfinder.service.places.find", find)
    monkeypatch.setattr("app.pathfinder.service._edge", edge)


@pytest.mark.parametrize("scene", SCENES, ids=lambda scene: scene.name)
async def test_ride(scene, explorer_client, app, claude, country):
    app.state.pathfinder_llm = claude
    made = [await plan(explorer_client, scene.said[0], **scene.state)]
    for text in scene.said[1:]:
        made.append(await say(explorer_client, made[-1], text))
    for one in made:
        fair(one)
    scene.holds(made)
