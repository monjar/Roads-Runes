"""Quest lifecycle: generation, listing, state transitions, progress."""

from __future__ import annotations

import asyncio
import uuid
from datetime import datetime, timedelta
from typing import Any

from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.characters import catalog
from app.characters.models import Character
from app.characters.service import ability_map, default_bike, get_rider_profile
from app.core.activity import DISTANCE_SCALE, comfortable_distance_km, normalise
from app.core.config import Settings
from app.core.errors import NotFound, QuestGenerationFailed
from app.core.fit import utc
from app.core.geo import haversine_m
from app.core.llm import LLMClient
from app.core.logging import EVENT_QUEST_GENERATION_FAILED, get_logger
from app.core.schemas import Coordinate
from app.core.security import utcnow
from app.discoveries import osm_import
from app.discoveries.service import nearby as discoveries_nearby
from app.economy import service as economy
from app.economy.rules import quest_ac
from app.exploration.cells import cell_for
from app.exploration.service import known_cells, reveal
from app.lore.catalog import poster
from app.quests import narrative, story
from app.quests.generator import GeneratedQuest, GenerationContext, POICandidate, WorldObjectCandidate, generate
from app.quests.models import QuestInstance, QuestObjective, QuestProgressEvent
from app.quests.schemas import ObjectiveEventIn, ObjectiveOut, ObjectiveProgress, QuestOut
from app.quests.state_machine import assert_transition
from app.quests.templates import ANY_CLASS, all_templates
from app.users.models import User
from app.world_objects import lairs
from app.world_objects import service as world_objects
from app.world_objects.models import WorldObject

log = get_logger(__name__)

QUEST_TTL_DAYS = 14
NEARBY_RADIUS_M = 25_000.0
# How far a quest's furthest target may be from the player before the quest is not
# theirs to do from here: a little beyond the furthest the generator ever places one
# (15 km for a ride, scaled for feet), or most of an outing they call comfortable.
QUEST_REACH_KM = 18.0
QUEST_REACH_OF_COMFORTABLE = 0.6
# How long things rest (0.11.0, docs/BUGS.md Q2): a kind of quest after it was last put on
# the board round here or finished anywhere, and a place after a quest sent the player to it.
TEMPLATE_REST_DAYS = 14
PLACE_REST_DAYS = 30
REST_NEARBY_M = 10_000.0
# Places this close are the same place: a park and its gate, a church drawn twice.
SAME_PLACE_M = 120.0
# The fewest quests a board has, even if all that can be made here is resting.
BOARD_FLOOR = 2


HIDDEN_KEYS = ("poiName", "category", "objectName", "objectPlace")


def objective_out(o: QuestObjective) -> ObjectiveOut:
    # A puzzle objective keeps its coordinates until it is done: the planned route
    # still leads there, but the app cannot name the place or pin it on the map.
    hidden = bool((o.extra or {}).get("hidden")) and o.status != "COMPLETED"
    return ObjectiveOut(
        id=o.id,
        objectiveType=o.objective_type,
        title=o.title,
        latitude=None if hidden else o.latitude,
        longitude=None if hidden else o.longitude,
        radiusMeters=o.radius_meters,
        targetMeters=o.target_meters,
        targetCells=o.target_cells,
        targetElevationMeters=o.target_elevation_meters,
        targetCount=o.target_count,
        discoveryId=None if hidden else o.discovery_id,
        required=o.required,
        order=o.order,
        completionRule=o.completion_rule,
        status=o.status,
        completedAt=o.completed_at,
        provisional=o.provisional,
        progress=ObjectiveProgress(current=o.progress_current, target=o.progress_target),
        # Nor does the puzzle name it: the place's name and what it is stay back too.
        extra={k: v for k, v in (o.extra or {}).items() if not hidden or k not in HIDDEN_KEYS},
    )


def quest_extra(q: QuestInstance) -> dict[str, Any]:
    """A sealed quest's minutes and reveal point (kept in its narrative), and its goal
    (kept on its objective): quests/sealed.py. Nothing for any other quest."""
    sealed = (q.narrative or {}).get("sealed")
    if not isinstance(sealed, dict):
        return {}
    goal = next(((o.extra or {}).get("goal") for o in q.objectives if (o.extra or {}).get("goal")), None)
    return {"sealed": True, **sealed, **({"goal": goal} if goal else {})}


def _told(q: QuestInstance) -> dict[str, Any]:
    """The quest's words, with the one plain sentence it is told in. A quest from before
    0.11.0 has none, so it says its first objective. Who posted it is kept for the
    titles that count it (story.cast_titles) and never shown (docs/VOICE.md)."""
    words = {k: v for k, v in (q.narrative or {}).items() if k not in ("poster", "told")}
    if not words.get("summary"):
        asked = [o for o in sorted(q.objectives, key=lambda o: o.order) if o.required] or list(q.objectives)
        words["summary"] = asked[0].title if asked else q.title
    return words


def quest_out(q: QuestInstance) -> QuestOut:
    return QuestOut(
        id=q.id,
        questType=q.quest_type,
        characterClass=q.character_class,
        activity=normalise(q.activity),
        templateId=q.template_id,
        title=q.title,
        description=q.description,
        narrative=_told(q),
        difficulty=q.difficulty,
        recommendedDistanceKm=q.recommended_distance_km,
        estimatedDurationMinutes=q.estimated_duration_minutes,
        baseXP=q.base_xp,
        status=q.status,
        expiresAt=q.expires_at,
        storyQuestId=q.story_quest_id,
        partyId=q.party_id,
        origin=Coordinate(latitude=q.latitude, longitude=q.longitude),
        objectives=[objective_out(o) for o in q.objectives],
        # Always with its coins: a quest from before it said them pays by difficulty.
        rewards={**(q.rewards or {}), "ac": coins_for(q)},
        suggestedRouteId=q.suggested_route_id,
        rideId=q.ride_id,
        acceptedAt=q.accepted_at,
        startedAt=q.started_at,
        completedAt=q.completed_at,
        createdAt=q.created_at,
        extra=quest_extra(q),
    )


async def get_quest(db: AsyncSession, user: User, quest_id: uuid.UUID) -> QuestInstance:
    quest = await db.get(QuestInstance, quest_id)
    if quest is None or quest.user_id != user.id:
        raise NotFound("We couldn't find that quest. It may have ended, so check the quest board.")
    return quest


async def expire_stale(db: AsyncSession, user_id: uuid.UUID) -> None:
    now = utcnow()
    rows = (
        (
            await db.execute(
                select(QuestInstance).where(
                    QuestInstance.user_id == user_id,
                    QuestInstance.status.in_(["AVAILABLE", "ACCEPTED"]),
                    QuestInstance.expires_at.is_not(None),
                    QuestInstance.expires_at < now,
                )
            )
        )
        .scalars()
        .all()
    )
    for row in rows:
        row.status = "EXPIRED"


async def list_quests(
    db: AsyncSession,
    user: User,
    status: str | None,
    latitude: float | None,
    longitude: float | None,
    limit: int,
) -> list[QuestInstance]:
    await expire_stale(db, user.id)
    stmt = select(QuestInstance).where(QuestInstance.user_id == user.id)
    if status:
        stmt = stmt.where(QuestInstance.status == status)
    stmt = stmt.order_by(QuestInstance.created_at.desc()).limit(limit * 3)
    # One that left the board before anyone saw it (`settle_quest_routes`) was never on it.
    rows = [r for r in (await db.execute(stmt)).scalars() if not (r.narrative or {}).get("unseen")]
    if latitude is not None and longitude is not None:
        rows = [
            r
            for r in rows
            if haversine_m(latitude, longitude, r.latitude, r.longitude) <= NEARBY_RADIUS_M
            or r.status in ("ACCEPTED", "ACTIVE")
        ]
    return rows[:limit]


async def _resting(
    db: AsyncSession, user_id: uuid.UUID, latitude: float, longitude: float
) -> tuple[dict[str, float], list[tuple[float, float]], set[str]]:
    """What rests: kinds of quest (and days since each was last seen), places, and tiles.

    A quest counts from the day it was offered, taken or not: seeing the same three
    again is what made the board feel small. A story step counts too: the board need
    not ask for a creature the day after the campaign did.
    """
    now = utcnow()
    rows = (
        await db.execute(
            select(QuestInstance).where(
                QuestInstance.user_id == user_id,
                or_(
                    QuestInstance.created_at >= now - timedelta(days=PLACE_REST_DAYS),
                    QuestInstance.completed_at >= now - timedelta(days=PLACE_REST_DAYS),
                ),
            )
        )
    ).scalars()
    kinds: dict[str, float] = {}
    places: list[tuple[float, float]] = []
    tiles: set[str] = set()
    for quest in rows:
        if (quest.narrative or {}).get("unseen"):
            continue
        seen = max(utc(t) for t in (quest.created_at, quest.completed_at) if t is not None)
        days = max(0.0, (now - seen).total_seconds() / 86_400)
        # A board dealt in another town, never finished, is no reason to rest it here.
        here = haversine_m(latitude, longitude, quest.latitude, quest.longitude) <= REST_NEARBY_M
        if days < TEMPLATE_REST_DAYS and (here or quest.status == "COMPLETED"):
            kinds[quest.template_id] = min(days, kinds.get(quest.template_id, days))
        for o in quest.objectives:
            if o.objective_type == "RETURN_TO_START":
                continue
            tiles.update(o.target_cells or [])
            if o.latitude is not None and o.longitude is not None:
                places.append((o.latitude, o.longitude))
            to = (o.extra or {}).get("to")
            if isinstance(to, dict):
                places.append((float(to["latitude"]), float(to["longitude"])))
    return kinds, places, tiles


async def _too_far_today(db: AsyncSession, user_id: uuid.UUID, latitude: float, longitude: float) -> set[str]:
    """Kinds of quest dropped unseen near here in the last day (`settle_quest_routes`)."""
    rows = (
        await db.execute(
            select(QuestInstance).where(
                QuestInstance.user_id == user_id,
                QuestInstance.status == "EXPIRED",
                QuestInstance.created_at >= utcnow() - timedelta(days=1),
            )
        )
    ).scalars()
    return {
        q.template_id
        for q in rows
        if (q.narrative or {}).get("unseen")
        and haversine_m(latitude, longitude, q.latitude, q.longitude) <= REST_NEARBY_M
    }


def _among(latitude: float, longitude: float, places: list[tuple[float, float]]) -> bool:
    # The cheap test first: this runs for every place within 30 km.
    return any(
        abs(latitude - lat) < 0.002 and haversine_m(latitude, longitude, lat, lon) <= SAME_PLACE_M
        for lat, lon in places
    )


async def build_context(
    db: AsyncSession,
    settings: Settings,
    user: User,
    character: Character,
    latitude: float,
    longitude: float,
    requested_distance_km: float | None = None,
    activity: str | None = None,
) -> GenerationContext:
    profile = await get_rider_profile(db, user.id)
    # Asked for, or however this player usually moves.
    activity = normalise(activity or profile.default_activity)
    bike = await default_bike(db, user.id)
    cells = await known_cells(db, user.id)
    explored = {h for h, s in cells.items() if s == "EXPLORED"}
    visited = {h for h, s in cells.items() if s in ("VISITED", "EXPLORED")}
    abilities = ability_map(character)
    poi_bonus = catalog.effect_total(abilities, "QUEST_POI_VISIBILITY")
    # Places come from OpenStreetMap the first time an area is used, so quests work anywhere.
    await osm_import.ensure_pois(settings, latitude, longitude)
    pois = await discoveries_nearby(db, latitude, longitude, 30_000 * (1 + poi_bonus), limit=800)
    # A lair, from level 8 (0.8.0), for the step that sends the player to one.
    try:
        async with db.begin_nested():
            await lairs.ensure_offered(db, settings, character, near=(latitude, longitude))
    except Exception as exc:  # noqa: BLE001 - a board without a lair, never no board
        log.error("lair_offer_failed", error=str(exc)[:200])
    # And the chests, pieces and monsters already placed here, for the quests that point at them.
    placed = await world_objects.ensure_spawned(
        db, settings, user.id, latitude, longitude, 6000, character_class=character.character_class, activity=activity
    )
    # The legend awake (0.8.0), for the step that asks for damage to it.
    from app.legends.models import AWAKE, OldOne

    awake = await db.scalar(select(OldOne).where(OldOne.character_id == character.id, OldOne.status == AWAKE))
    # The player's home district (0.9.0), for Act IV.
    from app.districts.service import most_visited

    home = await most_visited(db, user.id)
    resting_kinds, resting_places, resting_cells = await _resting(db, user.id, latitude, longitude)
    completed = [
        r
        for (r,) in (
            await db.execute(
                select(QuestInstance.template_id)
                .where(QuestInstance.user_id == user.id, QuestInstance.status == "COMPLETED")
                .order_by(QuestInstance.completed_at)
            )
        ).all()
    ]
    return GenerationContext(
        latitude=latitude,
        longitude=longitude,
        character_class=character.character_class,
        overall_level=character.overall_level,
        class_level=character.class_level,
        comfortable_distance_km=comfortable_distance_km(profile, activity),
        comfortable_elevation_gain=profile.comfortable_elevation_gain,
        gravel_comfort=profile.gravel_comfort,
        bike_allows_gravel=bike.allow_gravel if bike else True,
        bike_allows_trails=bike.allow_trails if bike else False,
        explored_cells=explored,
        visited_cells=visited,
        completed_template_ids=completed,
        pois=[
            POICandidate(
                str(p.id),
                p.name,
                p.category,
                p.latitude,
                p.longitude,
                p.tags or {},
                p.h3_index,
                rested=_among(p.latitude, p.longitude, resting_places),
            )
            for p in pois
        ],
        resting_templates=resting_kinds,
        resting_cells=resting_cells,
        unlocked_templates=catalog.unlocked_templates(abilities),
        resolution=settings.h3_resolution,
        seed=f"{user.id}:{utcnow().date().isoformat()}",
        requested_distance_km=requested_distance_km,
        poi_visibility_bonus=poi_bonus,
        activity=activity,
        world_objects=[
            WorldObjectCandidate(
                str(o.id),
                o.kind,
                str(o.payload.get("name", o.kind.title())),
                o.payload.get("anchorName"),
                o.latitude,
                o.longitude,
                o.expires_at,
                bounty=bool(o.bounty),
                rested=_among(o.latitude, o.longitude, resting_places),
            )
            for o in placed
        ],
        legend=(
            WorldObjectCandidate(
                str(awake.id), "LEGEND", awake.name, awake.anchor_name, awake.latitude, awake.longitude, None
            )
            if awake is not None
            else None
        ),
        home_district=(
            {"id": str(home.id), "name": home.name, "latitude": home.latitude, "longitude": home.longitude}
            if home is not None
            else None
        ),
    )


def _persist(user: User, generated: GeneratedQuest, now: datetime) -> QuestInstance:
    from app.inventory.service import quest_reward_items

    # The id is made here, not at the flush, so the item a hard quest offers can be
    # seeded by it (0.7.2): the same quest always offers the same thing.
    quest_id = uuid.uuid4()
    rewards = dict(generated.rewards or {})
    if not rewards.get("items"):
        rewards["items"] = quest_reward_items(quest_id, generated.difficulty)
    quest = QuestInstance(
        id=quest_id,
        user_id=user.id,
        template_id=generated.template_id,
        quest_type=generated.quest_type,
        character_class=generated.character_class,
        activity=generated.activity,
        # A place's name can be long; Postgres holds a string to its column.
        title=generated.title[:120],
        description=generated.description,
        narrative=generated.narrative,
        difficulty=generated.difficulty,
        recommended_distance_km=generated.recommended_distance_km,
        estimated_duration_minutes=generated.estimated_duration_minutes,
        base_xp=generated.base_xp,
        status="AVAILABLE",
        expires_at=now + timedelta(days=QUEST_TTL_DAYS),
        latitude=generated.latitude,
        longitude=generated.longitude,
        rewards=rewards,
        generation_seed=generated.seed,
    )
    for o in generated.objectives:
        quest.objectives.append(
            QuestObjective(
                objective_type=o.objective_type,
                title=o.title[:160],
                latitude=o.latitude,
                longitude=o.longitude,
                radius_meters=o.radius_meters,
                target_meters=o.target_meters,
                target_cells=o.target_cells,
                target_elevation_meters=o.target_elevation_meters,
                target_count=o.target_count,
                discovery_id=uuid.UUID(o.discovery_id) if o.discovery_id else None,
                required=o.required,
                order=o.order,
                progress_target=o.progress_target,
                extra=o.extra,
            )
        )
    return quest


async def _made_today(db: AsyncSession, user_id: uuid.UUID, now: datetime) -> int:
    since = now.replace(hour=0, minute=0, second=0, microsecond=0)
    made = select(func.count(QuestInstance.id)).where(
        QuestInstance.user_id == user_id, QuestInstance.created_at >= since
    )
    return int(await db.scalar(made) or 0)


async def generate_quests(
    db: AsyncSession,
    settings: Settings,
    llm: LLMClient,
    user: User,
    character: Character,
    latitude: float,
    longitude: float,
    count: int,
    request: str | None = None,
    activity: str | None = None,
    only_any: bool = False,
    at_least: int = 0,
) -> list[QuestInstance]:
    requested_km = None
    if request:
        from app.routing.preferences import parse_request

        parsed = await parse_request(request, llm)
        if parsed.preferences.distanceKm:
            requested_km = parsed.preferences.distanceKm["target"]
    ctx = await build_context(db, settings, user, character, latitude, longitude, requested_km, activity)
    existing = (
        await db.execute(
            select(QuestInstance.template_id, QuestInstance.character_class, QuestInstance.story_quest_id).where(
                QuestInstance.user_id == user.id,
                QuestInstance.status.in_(["AVAILABLE", "ACCEPTED", "ACTIVE"]),
            )
        )
    ).all()
    # Story steps are excluded from this: one sits on the board until it is ridden,
    # and counting its template as "already dealt" would retire that template from
    # the ordinary board for as long as the arc waits.
    open_templates = {template for (template, _, story_id) in existing if story_id is None}
    # Nor one whose road here was just found far too long: it would be again.
    off_board = open_templates | await _too_far_today(db, user.id, latitude, longitude)
    try:
        generated = generate(
            ctx,
            count,
            exclude_template_ids=off_board,
            only_any=only_any,
            board_classes={character_class for (_, character_class, _story) in existing},
            at_least=at_least,
        )
    except Exception as exc:  # noqa: BLE001
        log.error(EVENT_QUEST_GENERATION_FAILED, error=str(exc))
        raise QuestGenerationFailed("We couldn't make quests here just now. Try again in a moment.") from exc
    # A quest the rider already has open is never dealt twice. This used to fall
    # back to generating without the exclusions "rather than returning nothing",
    # and a rider who had been offered every template got the whole board again:
    # The Old Stones twice, a street apart. A full board is full.
    generated = [g for g in generated if g.template_id not in off_board]
    now = utcnow()
    quests: list[QuestInstance] = []
    if settings.flags.get("llm_narrative") and await _made_today(db, user.id, now) < settings.daily_told_quests:
        # All at once: three stories in the time of one.
        generated = list(await asyncio.gather(*(narrative.enrich(llm, g) for g in generated)))
    object_expiry = {o.id: o.expires_at for o in ctx.world_objects if o.expires_at is not None}
    for g in generated:
        g = narrative.with_story(g)
        # Whose it is, for the titles that count them: attached after the story is
        # written, so neither the model nor the composed line can drop it.
        g.narrative = {**(g.narrative or {}), "poster": poster(g.character_class)}
        quest = _persist(user, g, now)
        # A quest about something in the world is over when that thing is.
        for o in g.objectives:
            gone_at = object_expiry.get(str(o.extra.get("objectId") or ""))
            if gone_at is not None and quest.expires_at is not None:
                quest.expires_at = min(quest.expires_at, gone_at)
        db.add(quest)
        quests.append(quest)
    await db.flush()
    # Reveal target regions on the map (DISCOVERED state) so the fog shows where to go.
    reveal_cells: list[str] = []
    for quest in quests:
        for o in quest.objectives:
            if o.target_cells:
                reveal_cells.extend(o.target_cells)
            elif (
                o.latitude is not None
                and o.longitude is not None
                and o.objective_type in ("VISIT_POI", "VISIT_LOCATION", "SLAY_MONSTER", "OPEN_CHEST", "COLLECT")
            ):
                reveal_cells.append(cell_for(o.latitude, o.longitude, settings.h3_resolution))
    await reveal(db, user.id, list(dict.fromkeys(reveal_cells)), settings.h3_resolution, "QUEST")
    for quest in quests:
        await db.refresh(quest)
    return quests


async def retire_duplicates(db: AsyncSession, user: User, latitude: float, longitude: float) -> int:
    """One open quest per template; the nearer one stays.

    Boards made a street apart used to repeat each other once the rider had been
    offered every template, so an existing board can hold The Old Stones twice.
    This is the rider's board being tidied, not a quest being taken away: the same
    quest, from the same template, is still on it.
    """
    rows = (
        await db.execute(
            select(QuestInstance).where(
                QuestInstance.user_id == user.id,
                QuestInstance.status == "AVAILABLE",
                # A story step is the one quest on the board that is *supposed* to be
                # there; two arcs may even be built on the same template.
                QuestInstance.story_quest_id.is_(None),
            )
        )
    ).scalars()
    by_template: dict[str, list[QuestInstance]] = {}
    for quest in rows:
        by_template.setdefault(quest.template_id, []).append(quest)
    retired = 0
    for quests in by_template.values():
        if len(quests) < 2:
            continue
        quests.sort(key=lambda q: haversine_m(latitude, longitude, q.latitude, q.longitude))
        for quest in quests[1:]:
            quest.status = "EXPIRED"
            retired += 1
    if retired:
        await db.flush()
    return retired


def _targets_of(quest: QuestInstance) -> list[tuple[float, float]]:
    """The places a quest still sends the player to; coming home is not one of them."""
    points: list[tuple[float, float]] = []
    for o in quest.objectives:
        if o.status == "COMPLETED" or o.objective_type == "RETURN_TO_START":
            continue
        cells = (o.extra or {}).get("cells")
        if o.objective_type == "VISIT_MULTIPLE_LOCATIONS" and cells:
            points.extend((float(c["latitude"]), float(c["longitude"])) for c in cells)
        elif o.latitude is not None and o.longitude is not None:
            points.append((o.latitude, o.longitude))
    return points


async def _generated_on_offer(db: AsyncSession, user: User) -> list[QuestInstance]:
    """The board's own quests: not a story step, which waits, and not a party's."""
    return list(
        (
            await db.execute(
                select(QuestInstance).where(
                    QuestInstance.user_id == user.id,
                    QuestInstance.status == "AVAILABLE",
                    QuestInstance.story_quest_id.is_(None),
                    QuestInstance.party_id.is_(None),
                )
            )
        ).scalars()
    )


async def retire_unreachable(db: AsyncSession, user: User, latitude: float, longitude: float) -> int:
    """A quest drawn up at home is no use from another town.

    A quest starts where the player is, so one whose targets are a day's ride from
    here is retired and the board is dealt again around them. Nearer than that it
    stays: the same quest, routed from where they stand.
    """
    profile = await get_rider_profile(db, user.id)
    retired = 0
    for quest in await _generated_on_offer(db, user):
        points = _targets_of(quest)
        if not points:
            continue
        activity = normalise(quest.activity)
        reach_km = max(
            QUEST_REACH_KM * DISTANCE_SCALE.get(activity, 1.0),
            QUEST_REACH_OF_COMFORTABLE * comfortable_distance_km(profile, activity),
        )
        furthest_m = max(haversine_m(latitude, longitude, lat, lon) for lat, lon in points)
        if furthest_m > reach_km * 1000:
            quest.status = "EXPIRED"
            retired += 1
    if retired:
        await db.flush()
    return retired


async def retire_orphaned(db: AsyncSession, user: User) -> int:
    """A quest to open a chest that has gone, or beat a monster that has left.

    Quests last a fortnight and what they point at lasts days, so an old one could
    sit on the board with nothing at the end of it.
    """
    now = utcnow()
    retired = 0
    for quest in await _generated_on_offer(db, user):
        for o in quest.objectives:
            wanted = (o.extra or {}).get("objectId")
            if not wanted or o.status == "COMPLETED":
                continue
            obj = await db.get(WorldObject, uuid.UUID(str(wanted)))
            if obj is None or obj.status != "SPAWNED" or obj.expires_at < now:
                quest.status = "EXPIRED"
                retired += 1
                break
    if retired:
        await db.flush()
    return retired


async def retire_retired_templates(db: AsyncSession, user: User) -> int:
    """A quest from a template that is no longer dealt (the Tempo, which asked for a
    speed) leaves the board; one already being ridden still resolves."""
    retired_ids = {t["id"] for t in all_templates() if t.get("retired")}
    if not retired_ids:
        return 0
    rows = (
        await db.execute(
            select(QuestInstance).where(
                QuestInstance.user_id == user.id,
                QuestInstance.status.in_(["AVAILABLE", "ACCEPTED"]),
                QuestInstance.template_id.in_(retired_ids),
            )
        )
    ).scalars()
    retired = 0
    for quest in rows:
        quest.status = "EXPIRED"
        retired += 1
    if retired:
        await db.flush()
    return retired


async def ensure_available(
    db: AsyncSession,
    settings: Settings,
    llm: LLMClient,
    user: User,
    character: Character,
    latitude: float,
    longitude: float,
    minimum: int = 3,
    activity: str | None = None,
) -> list[QuestInstance]:
    await retire_duplicates(db, user, latitude, longitude)
    await retire_unreachable(db, user, latitude, longitude)
    await retire_orphaned(db, user)
    await retire_retired_templates(db, user)
    # A Folded Map worn offers one more (BOARD_EXTRA), 0.7.2.
    from app.inventory.service import sheet_for

    minimum += int((await sheet_for(db, character)).rules.get("BOARD_EXTRA", 0))
    available = await list_quests(db, user, "AVAILABLE", latitude, longitude, 20)
    # A story step waits beside the board, not in one of its places.
    dealt = sum(1 for q in available if q.story_quest_id is None)
    if dealt < minimum:
        await generate_quests(
            db,
            settings,
            llm,
            user,
            character,
            latitude,
            longitude,
            minimum - dealt,
            activity=activity,
            at_least=max(0, BOARD_FLOOR - dealt),
        )
        available = await list_quests(db, user, "AVAILABLE", latitude, longitude, 20)
    # A board with nothing for anyone on it gets one open quest, whatever the class.
    if available and not any(q.character_class == ANY_CLASS for q in available):
        await generate_quests(
            db, settings, llm, user, character, latitude, longitude, 1, activity=activity, only_any=True
        )
        available = await list_quests(db, user, "AVAILABLE", latitude, longitude, 20)
    # The spine: one authored step per track (the campaign, and the trade's own
    # arc), waiting until it is done. Generated quests are a different three
    # every time and go nowhere; an arc is what the player is in the middle of.
    if settings.flags.get("story_quests"):
        offered = False
        for track in story.TRACKS:
            if await story.offer(db, settings, llm, user, character, latitude, longitude, utcnow(), activity, track):
                offered = True
        if offered:
            available = await list_quests(db, user, "AVAILABLE", latitude, longitude, 20)
    return available


# Transitions --------------------------------------------------------------


async def accept(db: AsyncSession, user: User, quest_id: uuid.UUID) -> QuestInstance:
    quest = await get_quest(db, user, quest_id)
    assert_transition(quest.status, "ACCEPTED")
    quest.status = "ACCEPTED"
    quest.accepted_at = utcnow()
    await db.flush()
    return quest


async def start(db: AsyncSession, user: User, quest_id: uuid.UUID, ride_id: uuid.UUID | None) -> QuestInstance:
    quest = await get_quest(db, user, quest_id)
    assert_transition(quest.status, "ACTIVE")
    # Only one active quest at a time keeps navigation simple (spec: "active quest").
    others = (
        (
            await db.execute(
                select(QuestInstance).where(
                    QuestInstance.user_id == user.id,
                    QuestInstance.status == "ACTIVE",
                    QuestInstance.id != quest.id,
                )
            )
        )
        .scalars()
        .all()
    )
    for other in others:
        other.status = "ACCEPTED"
        other.started_at = None
    quest.status = "ACTIVE"
    quest.started_at = utcnow()
    quest.ride_id = ride_id
    await db.flush()
    return quest


async def abandon(db: AsyncSession, user: User, quest_id: uuid.UUID) -> QuestInstance:
    quest = await get_quest(db, user, quest_id)
    assert_transition(quest.status, "ABANDONED")
    quest.status = "ABANDONED"
    await db.flush()
    return quest


async def record_progress(
    db: AsyncSession, user: User, quest_id: uuid.UUID, events: list[ObjectiveEventIn]
) -> QuestInstance:
    """Client-observed objective completions. Marked provisional until ride processing validates them."""
    quest = await get_quest(db, user, quest_id)
    if quest.status != "ACTIVE":
        assert_transition(quest.status, "ACTIVE")  # raises with a clear message
    by_id = {o.id: o for o in quest.objectives}
    for event in events:
        objective = by_id.get(event.objectiveId)
        if objective is None:
            continue
        db.add(
            QuestProgressEvent(
                quest_id=quest.id,
                objective_id=objective.id,
                occurred_at=event.occurredAt,
                latitude=event.latitude,
                longitude=event.longitude,
                value=event.value,
                source="CLIENT",
            )
        )
        if objective.status == "COMPLETED":
            continue
        if objective.objective_type in (
            "VISIT_LOCATION",
            "VISIT_POI",
            "VISIT_REGION",
            "RETURN_TO_START",
            "PHOTO_LOCATION",
            "WRITE_NOTE",
        ):
            if objective.latitude is not None and event.latitude is not None and objective.radius_meters:
                if (
                    haversine_m(objective.latitude, objective.longitude, event.latitude, event.longitude)
                    > objective.radius_meters * 1.5
                ):
                    continue
            objective.progress_current = objective.progress_target
        elif objective.objective_type == "VISIT_MULTIPLE_LOCATIONS":
            if event.latitude is None:
                continue
            visited = list(objective.extra.get("visitedCells", []))
            for cell in objective.extra.get("cells", []):
                if cell["h3"] in visited:
                    continue
                radius = (objective.radius_meters or 250) * 1.5
                if (
                    haversine_m(float(cell["latitude"]), float(cell["longitude"]), event.latitude, event.longitude)
                    <= radius
                ):
                    visited.append(cell["h3"])
            objective.extra = {**objective.extra, "visitedCells": visited}
            objective.progress_current = float(len(visited))
        elif event.value is not None:
            objective.progress_current = min(
                objective.progress_target, max(objective.progress_current, float(event.value))
            )
        if objective.progress_current >= objective.progress_target:
            objective.status = "COMPLETED"
            objective.provisional = True
            objective.completed_at = event.occurredAt
    await db.flush()
    return quest


async def on_object_claimed(db: AsyncSession, settings: Settings, user: User, obj: WorldObject) -> QuestInstance | None:
    """A chest opened by hand is the chest a quest asked to be opened.

    The quest that points at it has that objective done, for good and not
    provisionally: the server itself just checked the player was there. When that
    was the last thing the quest asked, the quest is finished on the spot, whether
    or not it had been accepted: they went and did it. Returns the quest finished.
    """
    if obj.kind != "CHEST":
        return None
    from app.rides.processing import complete_quest_without_ride

    rows = (
        await db.execute(
            select(QuestInstance).where(
                QuestInstance.user_id == user.id,
                QuestInstance.status.in_(["AVAILABLE", "ACCEPTED", "ACTIVE"]),
            )
        )
    ).scalars()
    now = utcnow()
    finished: QuestInstance | None = None
    for quest in rows:
        asked = [
            o
            for o in quest.objectives
            if o.objective_type == "OPEN_CHEST"
            and o.status != "COMPLETED"
            and str((o.extra or {}).get("objectId") or "") == str(obj.id)
        ]
        if not asked:
            continue
        for o in asked:
            o.status = "COMPLETED"
            o.provisional = False
            o.completed_at = now
            o.progress_current = o.progress_target
        if not all_required_complete(quest) or any(o.provisional for o in quest.objectives if o.required):
            continue
        if quest.status == "AVAILABLE":
            quest.status, quest.accepted_at = "ACCEPTED", now
        if quest.status == "ACCEPTED":
            quest.status, quest.started_at = "ACTIVE", now
        await complete_quest_without_ride(db, settings, user, quest)
        # The ride that would have paid the quest's purse never happened.
        await economy.credit(
            db, user.id, coins_for(quest), "QUEST_COMPLETED", quest_id=quest.id, payload={"method": "TAP"}
        )
        finished = finished or quest
    await db.flush()
    return finished


def coins_for(quest: QuestInstance) -> int:
    """What the quest said it pays; by difficulty for one from before it said."""
    return int((quest.rewards or {}).get("ac") or quest_ac(quest.difficulty))


def all_required_complete(quest: QuestInstance) -> bool:
    return all(o.status == "COMPLETED" for o in quest.objectives if o.required)


async def active_quest(db: AsyncSession, user_id: uuid.UUID) -> QuestInstance | None:
    return await db.scalar(
        select(QuestInstance).where(QuestInstance.user_id == user_id, QuestInstance.status == "ACTIVE")
    )


def completion_payload(quest: QuestInstance, reward: dict[str, Any] | None) -> dict[str, Any]:
    reward = reward or {}
    return {
        "quest": quest_out(quest).model_dump(mode="json"),
        "xpAwarded": reward.get("xpAwarded", 0),
        "xpBreakdown": reward.get("xpBreakdown", []),
        "levelUps": reward.get("levelUps", []),
        "abilitiesUnlocked": reward.get("abilitiesUnlocked", []),
        "titlesUnlocked": reward.get("titlesUnlocked", []),
        "storyProgress": None,
    }
