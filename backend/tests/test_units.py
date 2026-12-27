"""Distances inside the server's own sentences, for a rider who counts in miles (0.16.0)."""

from __future__ import annotations

import re

import pytest

from app.core.units import in_miles
from tests.conftest import sign_in

KM = re.compile(r"\d ?(km|m)\b")


@pytest.mark.parametrize(
    ("metric", "imperial"),
    [
        # Something to do is never said short: 1.2 miles would stop 70 m before 2 km.
        ("Ride 2 km of it", "Ride 1.3 mi of it"),
        ("Ride at least 8 km", "Ride at least 5 mi"),
        ("Climb 120 m on one ride", "Climb 394 ft on one ride"),
        ("Average 20 km/h over the ride", "Average 12.5 mph over the ride"),
        ("Travel 5,000 km in all.", "Travel 3,107 mi in all."),
        # A limit is never said long.
        ("Stop within 60 m of it and write a note.", "Stop within 200 ft of it and write a note."),
        ("Climb 80 m in all, within 1 km of it.", "Climb 263 ft in all, within 0.6 mi of it."),
        ("within 1 km of it: 600 m to 4 km, ending", "within 0.6 mi of it: 0.4 to 2.5 mi, ending"),
        (
            "Cover 1000 m at 3:20/km or faster within a kilometre of it.",
            "Cover 0.7 mi at 5:21/mi or faster within half a mile of it.",
        ),
        ("Longest journey: 42.3 km.", "Longest journey: 26.3 mi."),
        # Not distances, or already in miles.
        ("5 mi, 10 minutes, 3 m² and the M25", "5 mi, 10 minutes, 3 m² and the M25"),
    ],
)
def test_a_sentence_in_miles(metric, imperial):
    assert in_miles(metric) == imperial
    assert in_miles(imperial) == imperial


async def test_quests_and_titles_are_told_in_the_riders_units(client):
    token = (await sign_in(client))["accessToken"]
    headers = {"Authorization": f"Bearer {token}"}
    await client.post("/character", json={"name": "Aldermoor", "characterClass": "EXPLORER"}, headers=headers)

    async def seen() -> dict[str, str]:
        made = await client.get("/character/titles", headers=headers)
        return {t["slug"]: t["how"] for t in made.json()}

    assert (await seen())["deed-legs-1"] == "Travel 50 km in all."
    done = await client.patch("/users/me", json={"settings": {"units": "IMPERIAL"}}, headers=headers)
    assert done.status_code == 200, done.text
    assert (await seen())["deed-legs-1"] == "Travel 31.1 mi in all."

    asked = {"latitude": 51.4906, "longitude": -0.0316, "count": 6}
    board = await client.post("/quests/generate", json=asked, headers=headers)
    assert board.status_code < 300, board.text
    quests = board.json()["items"]
    assert quests
    for quest in quests:
        for text in [quest["title"], quest["description"], *(o["title"] for o in quest["objectives"])]:
            assert not KM.search(text), text


async def test_what_the_rider_wrote_is_left_alone(client):
    token = (await sign_in(client))["accessToken"]
    headers = {"Authorization": f"Bearer {token}"}
    await client.patch("/users/me", json={"settings": {"units": "IMPERIAL"}}, headers=headers)
    from uuid import uuid4

    ride = {"clientRideId": str(uuid4()), "startedAt": "2026-12-20T09:00:00Z", "title": "My 10 km commute"}
    made = await client.post("/rides", json=ride, headers=headers)
    assert made.status_code < 300, made.text
    assert made.json()["title"] == "My 10 km commute"
