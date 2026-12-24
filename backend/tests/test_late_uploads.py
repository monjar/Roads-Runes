"""Nothing a phone recorded is lost for reaching the server late or out of order (0.9.3).

RR-3 and RR-5 both show the same rides' points and cells sent again on every launch
and refused with a 409 each time: the ride had finished before they arrived.
"""

from __future__ import annotations

import uuid
from datetime import timedelta

import pytest
from sqlalchemy import select

from app.core.security import utcnow
from app.db.session import get_session_factory
from app.exploration.models import UserExplorationCell
from app.jobs.handlers import process_ride_job
from app.rides import service as rides
from app.rides.models import Ride, RidePoint
from tests.test_first_playable_journey import ORIGIN
from tests.test_reprocess import HeldQueue, ride_row
from tests.test_world_objects import line_trace

FAR = (51.5180, -0.0400)


async def start(c, pts) -> str:
    r = await c.post("/rides", json={"clientRideId": str(uuid.uuid4()), "startedAt": pts[0]["timestamp"]})
    assert r.status_code == 201, r.text
    return r.json()["id"]


async def finish(c, ride_id: str, pts, points=()) -> None:
    body = {"endedAt": pts[-1]["timestamp"], "distanceMeters": 1500, "durationSeconds": 600, "points": list(points)}
    r = await c.post(f"/rides/{ride_id}/complete", json=body)
    assert r.status_code == 200, r.text


async def stored(ride_id: str) -> list[RidePoint]:
    async with get_session_factory()() as db:
        rows = await db.execute(
            select(RidePoint).where(RidePoint.ride_id == uuid.UUID(ride_id)).order_by(RidePoint.sequence)
        )
        return list(rows.scalars())


async def cells() -> dict[str, tuple[int, float]]:
    async with get_session_factory()() as db:
        rows = (await db.execute(select(UserExplorationCell))).scalars()
        return {row.h3_index: (row.visit_count, row.distance_inside_m) for row in rows}


async def test_a_batch_that_arrives_after_a_later_one_is_kept(explorer_client):
    """The first batch fails, the second gets through, the first is sent again: every
    point of it used to be skipped as out of order, with a 200."""
    c = explorer_client
    pts = line_trace(ORIGIN, FAR, speed_mps=5, and_back=False)
    ride_id = await start(c, pts)
    half = len(pts) // 2
    assert (await c.post(f"/rides/{ride_id}/points", json={"points": pts[half:]})).status_code == 200
    assert (await c.post(f"/rides/{ride_id}/points", json={"points": pts[:half]})).status_code == 200
    assert (await c.post(f"/rides/{ride_id}/points", json={"points": pts[:half]})).status_code == 200  # and twice
    rows = await stored(ride_id)
    assert len(rows) == len(pts)
    assert [r.timestamp for r in rows] == sorted(r.timestamp for r in rows)
    assert [r.sequence for r in rows] == list(range(len(pts)))


async def test_points_that_arrive_after_the_end_join_the_journey(explorer_client):
    c = explorer_client
    pts = line_trace(ORIGIN, FAR, speed_mps=5, and_back=False)
    ride_id = await start(c, pts)
    half = len(pts) // 2
    await finish(c, ride_id, pts, points=pts[:half])
    before = (await c.get(f"/rides/{ride_id}/summary")).json()
    line = (await c.get(f"/rides/{ride_id}/geometry")).json()["coordinates"]
    seen = await cells()
    character = (await c.get("/character")).json()

    r = await c.post(f"/rides/{ride_id}/points", json={"points": pts[half:]})
    assert r.status_code == 200, r.text
    longer = (await c.get(f"/rides/{ride_id}/geometry")).json()["coordinates"]
    assert longer[0] == line[0] and longer[-1][1] == pytest.approx(FAR[0], abs=5e-4)
    after = await cells()
    assert len(after) > len(seen)
    # What was already counted is not counted again, and nothing is paid twice.
    assert {k: after[k] for k in seen} == seen
    again = (await c.get(f"/rides/{ride_id}/summary")).json()
    assert again["xpAwarded"] == before["xpAwarded"] and again["acAwarded"] == before["acAwarded"]
    assert (await c.get("/character")).json()["overallXP"] == character["overallXP"]

    # The phone may send the same batch on every launch: it changes nothing.
    assert (await c.post(f"/rides/{ride_id}/points", json={"points": pts[half:]})).status_code == 200
    assert await cells() == after


async def test_fixes_after_the_end_of_a_trimmed_ride_stay_out(explorer_client):
    c = explorer_client
    pts = line_trace(ORIGIN, FAR, speed_mps=5, and_back=False)
    ride_id = await start(c, pts)
    half = len(pts) // 2
    await finish(c, ride_id, pts[:half], points=pts[:half])  # ended itself where it last moved
    assert (await c.post(f"/rides/{ride_id}/points", json={"points": pts[half:]})).status_code == 200
    assert len(await stored(ride_id)) == half


async def test_cells_that_arrive_after_the_end_are_taken(explorer_client):
    c = explorer_client
    pts = line_trace(ORIGIN, FAR, speed_mps=5, and_back=False)
    ride_id = await start(c, pts)
    await finish(c, ride_id, pts, points=pts)
    seen = await cells()
    r = await c.post(f"/rides/{ride_id}/exploration", json={"cellsVisited": list(seen)})
    assert r.status_code == 200, r.text
    assert await cells() == seen


async def test_a_ride_whose_counting_was_cut_off_is_counted_when_asked_about(explorer_client, app):
    """Fly stops an idle machine, and an inline job with it: the ride stayed UPLOADED."""
    c = explorer_client
    pts = line_trace(ORIGIN, FAR, speed_mps=5, and_back=False)
    ride_id = await start(c, pts)
    working, app.state.jobs = app.state.jobs, HeldQueue()
    await finish(c, ride_id, pts, points=pts)
    app.state.jobs = working
    assert (await c.get(f"/rides/{ride_id}/summary")).status_code == 202  # only just sent: leave it be
    async with get_session_factory()() as db:
        ride = await db.get(Ride, uuid.UUID(ride_id))
        ride.updated_at = utcnow() - timedelta(seconds=rides.COUNTING_STALLED_S + 1)
        await db.commit()
    await c.get(f"/rides/{ride_id}/summary")
    r = await c.get(f"/rides/{ride_id}/summary")
    assert r.status_code == 200 and r.json()["xpAwarded"] > 0


async def test_counting_a_counted_ride_again_changes_nothing(explorer_client):
    c = explorer_client
    pts = line_trace(ORIGIN, FAR, speed_mps=5, and_back=False)
    ride_id = await start(c, pts)
    await finish(c, ride_id, pts, points=pts)
    xp = (await c.get("/character")).json()["overallXP"]
    await process_ride_job({"rideId": ride_id})
    assert (await ride_row(ride_id)).status == "PROCESSED"
    assert (await c.get("/character")).json()["overallXP"] == xp
