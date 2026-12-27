from __future__ import annotations

import uuid
from typing import Annotated

from fastapi import APIRouter, Depends, Query

from app.characters.service import get_character
from app.core.deps import CurrentUser, DBDep, SettingsDep, get_job_queue, get_llm, get_router_client
from app.core.feature_flags import require_flag
from app.core.limits import spend
from app.core.pagination import Page, clamp_limit
from app.core.schemas import Coordinate
from app.quests import service, story
from app.quests.models import QuestInstance
from app.quests.schemas import (
    QuestCompleteRequest,
    QuestCompletion,
    QuestGenerateRequest,
    QuestOut,
    QuestProgressRequest,
    QuestStartRequest,
    QuestWayChoice,
    QuestWaysOut,
    SealedQuestRequest,
    StoryArcOut,
    WeekNoticeOut,
)
from app.routing import quest_ways
from app.routing import service as routing
from app.routing.schemas import RouteOptionOut

router = APIRouter(prefix="/quests", tags=["quests"])


@router.get("", response_model=Page[QuestOut])
async def list_quests(
    user: CurrentUser,
    db: DBDep,
    settings: SettingsDep,
    llm: Annotated[object, Depends(get_llm)],
    engine: Annotated[object, Depends(get_router_client)],
    latitude: float | None = Query(default=None, ge=-90, le=90),
    longitude: float | None = Query(default=None, ge=-180, le=180),
    status: str | None = None,
    limit: int | None = None,
    activity: str | None = None,
) -> Page[QuestOut]:
    size = clamp_limit(limit)
    rows: list[QuestInstance] = []
    # Twice at most: a quest whose road turned out far too long leaves before it is
    # seen, and another takes its place. The shared engine then draws only that one.
    dropped = 0
    for _ in range(2):
        if latitude is not None and longitude is not None and status in (None, "AVAILABLE"):
            character = await get_character(db, user)
            await service.ensure_available(db, settings, llm, user, character, latitude, longitude, activity=activity)  # type: ignore[arg-type]
        rows = list(await service.list_quests(db, user, status, latitude, longitude, size))
        if status not in (None, "AVAILABLE", "ACCEPTED"):
            break
        # The distance on the card is the distance of the route behind it, from here.
        origin = (
            Coordinate(latitude=latitude, longitude=longitude)
            if latitude is not None and longitude is not None
            else None
        )
        dropped = await routing.settle_quest_routes(
            db,
            settings,
            engine,  # type: ignore[arg-type]
            llm,  # type: ignore[arg-type]
            user,
            rows,
            origin=origin,
            on_shared=dropped or routing.PREFETCH_ON_SHARED_ENGINE,
        )
        if not dropped:
            break
        rows = [q for q in rows if not (q.narrative or {}).get("unseen")]
    return Page(items=[service.quest_out(q) for q in rows], nextCursor=None)


@router.post("/generate", response_model=Page[QuestOut])
async def generate(
    payload: QuestGenerateRequest,
    user: CurrentUser,
    db: DBDep,
    settings: SettingsDep,
    llm: Annotated[object, Depends(get_llm)],
) -> Page[QuestOut]:
    character = await get_character(db, user)
    await spend(settings, user, "quests")
    quests = await service.generate_quests(
        db,
        settings,
        llm,
        user,
        character,
        payload.latitude,
        payload.longitude,
        payload.count,
        payload.request,
        activity=payload.activity,
    )  # type: ignore[arg-type]
    return Page(items=[service.quest_out(q) for q in quests], nextCursor=None)


@router.post("/sealed", response_model=QuestOut)
async def sealed(
    payload: SealedQuestRequest,
    user: CurrentUser,
    db: DBDep,
    settings: SettingsDep,
    llm: Annotated[object, Depends(get_llm)],
    engine: Annotated[object, Depends(get_router_client)],
) -> QuestOut:
    """A sealed quest (0.7.3): the board picks somewhere about half the time away and
    a way there and back; the goal stays hidden until `revealAtFraction` of the route."""
    from app.quests import sealed as sealed_quests

    character = await get_character(db, user)
    await spend(settings, user, "quests")
    quest = await sealed_quests.create(
        db,
        settings,
        engine,  # type: ignore[arg-type]
        llm,  # type: ignore[arg-type]
        user,
        character,
        minutes=payload.minutes,
        latitude=payload.latitude,
        longitude=payload.longitude,
        activity=payload.activity,
    )
    return service.quest_out(quest)


@router.get("/story", response_model=list[StoryArcOut])
async def story_arcs(user: CurrentUser, db: DBDep, settings: SettingsDep) -> list[StoryArcOut]:
    """The authored arcs and where the rider stands in each.

    Every arc is returned, locked ones included: an arc the rider cannot start yet
    is the reason to come back, and hiding it hides the game.
    """
    require_flag(settings, "story_quests")
    character = await get_character(db, user)
    return [StoryArcOut(**arc) for arc in await story.progress(db, user, character)]


@router.get("/week", response_model=WeekNoticeOut)
async def week_notice(user: CurrentUser, db: DBDep) -> WeekNoticeOut:
    """This week's notice and how far along it is."""
    from app.core.security import utcnow
    from app.quests import week

    state = await week.standing(db, user.id, utcnow().date())
    return WeekNoticeOut(**{k: v for k, v in state.items() if k != "startsAt"})


@router.get("/{quest_id}", response_model=QuestOut)
async def get(quest_id: uuid.UUID, user: CurrentUser, db: DBDep) -> QuestOut:
    return service.quest_out(await service.get_quest(db, user, quest_id))


@router.get("/{quest_id}/route", response_model=RouteOptionOut)
async def route(
    quest_id: uuid.UUID,
    user: CurrentUser,
    db: DBDep,
    settings: SettingsDep,
    engine: Annotated[object, Depends(get_router_client)],
    llm: Annotated[object, Depends(get_llm)],
    latitude: float | None = Query(default=None, ge=-90, le=90),
    longitude: float | None = Query(default=None, ge=-180, le=180),
) -> RouteOptionOut:
    """The quest's route from where the player is: stable while they stay about
    there, drawn again once they have moved. Without a position, the stored one."""
    origin = (
        Coordinate(latitude=latitude, longitude=longitude) if latitude is not None and longitude is not None else None
    )
    chosen, components = await routing.quest_route(db, settings, engine, llm, user, quest_id, origin)  # type: ignore[arg-type]
    return routing.route_out(chosen, components)


@router.get("/{quest_id}/ways", response_model=QuestWaysOut)
async def ways(
    quest_id: uuid.UUID,
    user: CurrentUser,
    db: DBDep,
    settings: SettingsDep,
    engine: Annotated[object, Depends(get_router_client)],
    llm: Annotated[object, Depends(get_llm)],
    latitude: float | None = Query(default=None, ge=-90, le=90),
    longitude: float | None = Query(default=None, ge=-180, le=180),
) -> QuestWaysOut:
    """The ways to ride the quest from where the player is (a loop, one way, quiet
    roads, new ground, the long way), the chosen one marked, and why any is missing."""
    origin = (
        Coordinate(latitude=latitude, longitude=longitude) if latitude is not None and longitude is not None else None
    )
    found = await quest_ways.quest_ways(db, settings, engine, llm, user, quest_id, origin)  # type: ignore[arg-type]
    return QuestWaysOut(**found)


@router.post("/{quest_id}/way", response_model=QuestOut)
async def choose_way(quest_id: uuid.UUID, payload: QuestWayChoice, user: CurrentUser, db: DBDep) -> QuestOut:
    """One of the quest's ways becomes its route: the board, the planner and the
    Watch follow it."""
    return service.quest_out(await quest_ways.choose(db, user, quest_id, payload.routeId))


@router.post("/{quest_id}/accept", response_model=QuestOut)
async def accept(quest_id: uuid.UUID, user: CurrentUser, db: DBDep) -> QuestOut:
    return service.quest_out(await service.accept(db, user, quest_id))


@router.post("/{quest_id}/start", response_model=QuestOut)
async def start(quest_id: uuid.UUID, payload: QuestStartRequest | None, user: CurrentUser, db: DBDep) -> QuestOut:
    return service.quest_out(await service.start(db, user, quest_id, payload.rideId if payload else None))


@router.post("/{quest_id}/progress", response_model=QuestOut)
async def progress(quest_id: uuid.UUID, payload: QuestProgressRequest, user: CurrentUser, db: DBDep) -> QuestOut:
    return service.quest_out(await service.record_progress(db, user, quest_id, payload.events))


@router.post("/{quest_id}/complete", response_model=QuestCompletion)
async def complete(
    quest_id: uuid.UUID,
    payload: QuestCompleteRequest | None,
    user: CurrentUser,
    db: DBDep,
    settings: SettingsDep,
    jobs: Annotated[object, Depends(get_job_queue)],
) -> QuestCompletion:
    from app.rides.processing import complete_quest_with_ride, complete_quest_without_ride

    quest = await service.get_quest(db, user, quest_id)
    # Two taps are one completion: the second waits here and finds it done.
    await db.refresh(quest, ["status"], with_for_update=True)
    ride_id = payload.rideId if payload else None
    if ride_id is not None:
        result = await complete_quest_with_ride(db, settings, user, quest, ride_id)
    else:
        result = await complete_quest_without_ride(db, settings, user, quest)
    return QuestCompletion(**result)


@router.post("/{quest_id}/abandon", response_model=QuestOut)
async def abandon(quest_id: uuid.UUID, user: CurrentUser, db: DBDep) -> QuestOut:
    return service.quest_out(await service.abandon(db, user, quest_id))
