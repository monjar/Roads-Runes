from __future__ import annotations

import uuid
from datetime import timedelta

from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.characters.models import Bike
from app.characters.service import maybe_character
from app.characters.sheet import CharacterSheet
from app.core.activity import normalise
from app.core.errors import NotFound, RideInvalidState
from app.core.pagination import decode_cursor, encode_cursor
from app.core.security import utcnow
from app.quests.models import QuestInstance
from app.quests.service import quest_out
from app.rides.models import Ride, RidePoint, RideRoute
from app.rides.schemas import (
    AdventureSummary,
    RideCompleteIn,
    RideCreate,
    RideGeometry,
    RideOut,
    RidePatch,
    RidePointIn,
)
from app.rides.validation import CleanPoint, as_raw, validate_points
from app.routing.models import Route
from app.social.service import unpublish
from app.users.models import User


def ride_out(ride: Ride) -> RideOut:
    return RideOut(
        id=ride.id,
        clientRideId=ride.client_ride_id,
        status=ride.status,
        activity=normalise(ride.activity),
        title=ride.title,
        startedAt=ride.started_at,
        endedAt=ride.ended_at,
        distanceMeters=ride.distance_meters,
        durationSeconds=ride.duration_seconds,
        movingSeconds=ride.moving_seconds,
        elevationGainMeters=ride.elevation_gain_meters,
        activeCalories=ride.active_calories,
        averageSpeedMps=ride.average_speed_mps,
        maxSpeedMps=ride.max_speed_mps,
        questId=ride.quest_id,
        bikeId=ride.bike_id,
        routeId=ride.route_id,
        visibility=ride.visibility,
        healthKitWorkoutId=ride.healthkit_workout_id,
        pointCount=ride.point_count,
        flags=list(ride.flags or []),
        createdAt=ride.created_at,
        stravaActivityId=ride.strava_activity_id,
        stravaUploadStatus=ride.strava_upload_status,
        stravaError=ride.strava_error,
        loadout=ride.loadout_snapshot,
        quarryId=ride.quarry_id,
        entryWritten=(ride.processing_result or {}).get("entryWritten"),
    )


async def get_ride(db: AsyncSession, user: User, ride_id: uuid.UUID) -> Ride:
    ride = await db.get(Ride, ride_id)
    if ride is None or ride.user_id != user.id or ride.status == "DISCARDED":
        raise NotFound("We couldn't find that journey. Go back and try again.")
    return ride


async def _sheet_now(db: AsyncSession, user_id: uuid.UUID) -> CharacterSheet:
    """The character as it is now, inscribed runes and worn gear and all, for
    freezing onto a ride."""
    from app.inventory.service import sheet_for

    return await sheet_for(db, await maybe_character(db, user_id))


async def _own(db: AsyncSession, model, row_id: uuid.UUID | None, user: User) -> uuid.UUID | None:
    """The id, when it is one of this rider's own. A journey is worth keeping without its
    bike or its route, so one that is gone, or someone else's, is left off."""
    row = await db.get(model, row_id) if row_id else None
    return row.id if row is not None and row.user_id == user.id else None


async def create_ride(db: AsyncSession, user: User, payload: RideCreate) -> Ride:
    existing = await db.scalar(select(Ride).where(Ride.user_id == user.id, Ride.client_ride_id == payload.clientRideId))
    if existing is not None:
        return existing
    visibility = user.effective_settings().get("defaultRideVisibility", "PRIVATE")
    quest = await db.get(QuestInstance, payload.questId) if payload.questId else None
    if quest is not None and quest.user_id != user.id:
        quest = None
    ride = Ride(
        user_id=user.id,
        client_ride_id=payload.clientRideId,
        status="RECORDING",
        activity=normalise(payload.activity),
        title=(payload.title or "").strip() or None,
        started_at=payload.startedAt,
        local_date=payload.localDate,
        quest_id=quest.id if quest else None,
        bike_id=await _own(db, Bike, payload.bikeId, user),
        route_id=await _own(db, Route, payload.routeId, user),
        quarry_id=payload.quarryId,
        visibility=visibility,
        # What the character was as the ride began: the fight is judged against
        # this, on the server and on the phone, whatever changes mid-ride.
        loadout_snapshot=(await _sheet_now(db, user.id)).to_dict(),
    )
    db.add(ride)
    await db.flush()
    if quest is not None and quest.status in ("ACCEPTED", "ACTIVE"):
        if quest.status == "ACCEPTED":
            quest.status = "ACTIVE"
            quest.started_at = utcnow()
        quest.ride_id = ride.id
    return ride


# A journey the phone has ended and the server has counted. What reaches it late is
# still part of it (0.9.3): it joins the track and the map, and is never paid for,
# because the rewards were settled when it was counted.
COUNTED = ("PROCESSED", "FLAGGED")
# Sent but not counted for this long: the machine stopped with the job (`count_if_stalled`).
COUNTING_STALLED_S = 120


def _refuse_while_counting(ride: Ride) -> None:
    """Points stored while the job reads them could be missed by it, and by the merge
    after it. The phone keeps them and sends them again."""
    if ride.status in ("UPLOADED", "PROCESSING"):
        raise RideInvalidState("This journey is being counted. Try again in a moment.")


async def add_points(db: AsyncSession, ride: Ride, points: list[RidePointIn]) -> int:
    """Stores the fixes not held yet, whatever order they arrive in.

    A fix is known by its time. Batches can arrive in any order (one fails and is sent
    again after the next got through), so a late one is put in its place rather than
    skipped for being older than the newest.
    """
    _refuse_while_counting(ride)
    if ride.status in COUNTED and ride.ended_at is not None:
        # A journey trimmed to where it last moved leaves the fixes after that out.
        points = [p for p in points if p.timestamp <= ride.ended_at]
    if not points:
        return 0
    rows = (await db.execute(select(RidePoint.sequence, RidePoint.timestamp).where(RidePoint.ride_id == ride.id))).all()
    held = {row.timestamp for row in rows}
    newest = max(held, default=None)
    seq = max((row.sequence for row in rows), default=-1) + 1
    added = 0
    out_of_order = False
    for p in sorted(points, key=lambda x: x.timestamp):
        if p.timestamp in held:
            continue  # sent before
        held.add(p.timestamp)
        out_of_order = out_of_order or (newest is not None and p.timestamp < newest)
        db.add(
            RidePoint(
                ride_id=ride.id,
                sequence=seq,
                latitude=p.latitude,
                longitude=p.longitude,
                timestamp=p.timestamp,
                altitude_meters=p.altitudeMeters,
                horizontal_accuracy_meters=p.horizontalAccuracyMeters,
                speed_mps=p.speedMps,
                heart_rate_bpm=p.heartRateBpm,
            )
        )
        seq += 1
        added += 1
    await db.flush()
    if out_of_order:
        await _renumber(db, ride.id)
    ride.point_count += added
    await db.flush()
    return added


async def _renumber(db: AsyncSession, ride_id: uuid.UUID) -> None:
    """The fixes in time order again: everything reads them by sequence."""
    rows = (
        await db.execute(select(RidePoint).where(RidePoint.ride_id == ride_id).order_by(RidePoint.timestamp))
    ).scalars()
    for index, row in enumerate(rows):
        if row.sequence != index:
            row.sequence = index
    await db.flush()


async def add_cells(db: AsyncSession, ride: Ride, cells: list[str]) -> int:
    _refuse_while_counting(ride)
    merged = list(
        dict.fromkeys(list(ride.client_cells or []) + [c for c in cells if isinstance(c, str) and len(c) <= 16])
    )
    added = len(merged) - len(ride.client_cells or [])
    if added:
        ride.client_cells = merged
        await db.flush()
    return added


def counting_stalled(ride: Ride) -> bool:
    """Sent, and nothing has counted it since: an inline job dies with the machine,
    and Fly stops an idle one."""
    return ride.status == "UPLOADED" and utcnow() - ride.updated_at > timedelta(seconds=COUNTING_STALLED_S)


async def complete_ride(db: AsyncSession, ride: Ride, payload: RideCompleteIn) -> Ride:
    if ride.status != "RECORDING":
        if ride.status in ("UPLOADED", "PROCESSING", "PROCESSED", "FLAGGED"):
            return ride  # idempotent
        raise RideInvalidState("This journey can't be finished now. Start a new one.")
    if payload.points:
        await add_points(db, ride, payload.points)
    if payload.cellsVisited:
        await add_cells(db, ride, payload.cellsVisited)
    ride.ended_at = payload.endedAt
    ride.distance_meters = payload.distanceMeters
    ride.duration_seconds = payload.durationSeconds
    ride.moving_seconds = payload.movingSeconds or 0
    ride.elevation_gain_meters = payload.elevationGainMeters
    ride.active_calories = payload.activeCalories
    ride.healthkit_workout_id = payload.healthKitWorkoutId
    ride.objective_events = [e.model_dump(mode="json") for e in payload.objectiveEvents]
    ride.encounter_events = [e.model_dump(mode="json") for e in payload.encounterEvents]
    ride.status = "UPLOADED"
    await db.flush()
    return ride


async def list_rides(db: AsyncSession, user: User, limit: int, cursor: str | None) -> tuple[list[Ride], str | None]:
    stmt = (
        select(Ride)
        .where(Ride.user_id == user.id, Ride.status != "DISCARDED")
        .order_by(Ride.started_at.desc(), Ride.id.desc())
    )
    decoded = decode_cursor(cursor)
    if decoded:
        started, rid = decoded
        stmt = stmt.where((Ride.started_at < started) | ((Ride.started_at == started) & (Ride.id < rid)))
    rows = list((await db.execute(stmt.limit(limit + 1))).scalars())
    next_cursor = None
    if len(rows) > limit:
        rows = rows[:limit]
        next_cursor = encode_cursor(rows[-1].started_at, rows[-1].id)
    return rows, next_cursor


async def summary(db: AsyncSession, user: User, ride: Ride) -> AdventureSummary | None:
    if ride.status in ("RECORDING", "UPLOADED", "PROCESSING"):
        return None
    result = ride.processing_result or {}
    quest = await db.get(QuestInstance, ride.quest_id) if ride.quest_id else None
    return AdventureSummary(
        ride=ride_out(ride),
        quest=quest_out(quest).model_dump(mode="json") if quest else None,
        questCompletion=result.get("questCompletion"),
        xpAwarded=int(result.get("xpAwarded", 0)),
        xpBreakdown=result.get("xpBreakdown", []),
        newCells=int(result.get("newCells", 0)),
        newTerritoryMeters=float(result.get("newTerritoryMeters", 0.0)),
        newRoadsMeters=float(result.get("newRoadsMeters", 0.0)),
        discoveries=result.get("discoveries", []),
        levelUps=result.get("levelUps", []),
        abilitiesUnlocked=result.get("abilitiesUnlocked", []),
        titlesUnlocked=result.get("titlesUnlocked", []),
        flags=list(ride.flags or []),
        acAwarded=int(result.get("acAwarded", 0)),
        acBreakdown=result.get("acBreakdown", []),
        walletBalance=result.get("walletBalance"),
        worldObjects=result.get("worldObjects"),
        quarryId=result.get("quarryId"),
        streak=result.get("streak"),
        entry=result.get("entry"),
        weekNotice=result.get("weekNotice"),
        codexFirsts=result.get("codexFirsts") or [],
        runesFound=result.get("runesFound"),
        deeds=result.get("deeds"),
        itemsFound=result.get("itemsFound"),
        entryWritten=result.get("entryWritten"),
        pledge=result.get("pledge"),
        letters=result.get("letters"),
        legend=result.get("legend"),
        lair=result.get("lair"),
        treasureFound=result.get("treasureFound"),
        legendWoke=result.get("legendWoke"),
        districts=result.get("districts") or [],
        districtPay=result.get("districtPay"),
        alsoFinished=result.get("alsoFinished"),
    )


async def geometry(db: AsyncSession, ride: Ride) -> RideGeometry:
    route = await db.scalar(select(RideRoute).where(RideRoute.ride_id == ride.id))
    if route is None:
        return RideGeometry(coordinates=[], encodedPolyline="")
    return RideGeometry(coordinates=route.coordinates, encodedPolyline=route.encoded_polyline)


async def points(db: AsyncSession, ride: Ride) -> list[RidePoint]:
    return list(
        (await db.execute(select(RidePoint).where(RidePoint.ride_id == ride.id).order_by(RidePoint.sequence))).scalars()
    )


async def kept_points(db: AsyncSession, ride: Ride) -> list[CleanPoint]:
    """The fixes processing keeps, in time order: what an export carries. Malformed
    and inaccurate fixes stay in the table but leave the journey's files."""
    return validate_points(as_raw(await points(db, ride)), activity=ride.activity).points


async def patch(db: AsyncSession, ride: Ride, payload: RidePatch) -> Ride:
    if payload.visibility is not None:
        ride.visibility = payload.visibility
        if ride.visibility == "PRIVATE":
            await unpublish(db, ride.id)
    if payload.title is not None:
        ride.title = payload.title
    if payload.notes is not None:
        ride.notes = payload.notes
    await db.flush()
    return ride


async def discard(db: AsyncSession, ride: Ride) -> None:
    """Deleted means deleted: the track, its heart rate, the notes and what was worked out
    from them all go. An empty row stays, so a phone that sends the journey again late is
    told it is gone and does not bring it back. What it earned stays earned."""
    await db.execute(delete(RidePoint).where(RidePoint.ride_id == ride.id))
    await db.execute(delete(RideRoute).where(RideRoute.ride_id == ride.id))
    await unpublish(db, ride.id)
    ride.status = "DISCARDED"
    ride.title = ride.notes = ride.healthkit_workout_id = ride.strava_error = None
    ride.active_calories = None
    ride.point_count = 0
    ride.client_cells, ride.objective_events, ride.encounter_events, ride.flags = [], [], [], []
    ride.processing_result = ride.loadout_snapshot = None
    await db.flush()
