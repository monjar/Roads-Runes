"""The Journal's totals: "newly explored" is what was new, not all that was ridden (0.9.3)."""

from __future__ import annotations

from tests.test_first_playable_journey import ORIGIN
from tests.test_late_uploads import FAR, finish, start
from tests.test_world_objects import line_trace


async def test_riding_the_same_road_twice_is_not_newly_explored_twice(explorer_client):
    c = explorer_client
    pts = line_trace(ORIGIN, FAR, speed_mps=5, and_back=False)
    for _ in range(2):
        await finish(c, await start(c, pts), pts, points=pts)
    entries = (await c.get("/journal/adventures")).json()["items"]
    found_new = [entry["newTerritoryMeters"] for entry in entries]
    assert len(found_new) == 2 and min(found_new) == 0 < max(found_new)

    stats = (await c.get("/journal/stats")).json()
    assert stats["totalDistanceMeters"] == 3000
    assert stats["newTerritoryKm"] == round(sum(found_new) / 1000, 1)
