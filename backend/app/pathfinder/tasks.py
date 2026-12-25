"""Reads a quest's objectives and a creature's weaknesses as tasks for the planner."""

from __future__ import annotations

import math
import uuid
from typing import Any

from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.feature_flags import is_enabled
from app.core.geo import haversine_m
from app.pathfinder.goals import CLIMB, EDGE, FORM, NEW_ROADS, NOTE, PASS, TILES, Task, Way
from app.pathfinder.shape import Point
from app.quests.models import QuestInstance, QuestObjective
from app.world_objects import fight
from app.world_objects.models import WorldObject


async def of_creature(
    db: AsyncSession, settings: Settings, user_id: uuid.UUID, object_id: uuid.UUID, activity: str
) -> Task | None:
    obj = await db.get(WorldObject, object_id)
    if obj is None or obj.user_id != user_id or obj.kind != "MONSTER" or obj.status != "SPAWNED":
        return None
    from app.world_objects.variants import display_name

    at = (obj.latitude, obj.longitude)
    ways = _by_effort(obj, at, activity) if is_enabled(settings, "effort_combat") else _by_method(obj, at)
    if not ways:
        return None
    # What a road can do comes first; a note is what is left when no road will.
    ways.sort(key=lambda w: w.kind == NOTE)
    name = display_name(obj.payload or {}) or str((obj.payload or {}).get("name") or "creature")
    return Task(name, tuple(ways), at=at, creature=True)


def _by_method(obj: WorldObject, at: Point) -> list[Way]:
    out = []
    for method in (obj.payload or {}).get("killMethods", []):
        kind, p = method.get("method"), method.get("params", {})
        if kind == "EXPLORE":
            out.append(Way(TILES, int(p["cells"]), at, float(p.get("withinMeters", 1500))))
        elif kind == "CLIMB":
            out.append(Way(CLIMB, float(p["gainMeters"]), at, float(p.get("withinMeters", 2000))))
        elif kind == "RUNE":
            threshold, within = float(p.get("scoreThreshold", 0.22)), float(p.get("searchRadiusMeters", 1000))
            out.append(Way(FORM, 1, at, within, form=str(p.get("shape")), threshold=threshold))
        elif kind == "LORE":
            out.append(Way(NOTE, 1, at, float(p.get("radiusMeters", 120)), hint="write a note"))
    return out


def _by_effort(obj: WorldObject, at: Point, activity: str) -> list[Way]:
    """Effort is damage: the least of each kind it is weak to that finishes it alone."""
    from app.world_objects.service import combat_config, foe_of

    cfg, foe = combat_config(), foe_of(obj)
    within, out = float(cfg["groundMeters"]), []
    for kind in foe.wants:
        need = foe.hold_before / max(0.01, fight.per_unit(kind, foe, activity, {}, cfg))
        if kind == "GROUND":
            out.append(Way(TILES, math.ceil(need), at, within))
        elif kind == "CLIMB":
            out.append(Way(CLIMB, need, at, within))
        elif kind == "RUNE" and foe.road_form and need <= 1 and not foe.rune_today:
            out.append(Way(FORM, 1, at, float(cfg["runeReachMeters"]), form=foe.road_form))
        elif kind == "WORD" and need <= 1 and not foe.word_today:
            out.append(Way(NOTE, 1, at, float(cfg["wordRadiusMeters"]), hint="write a note"))
    return out


async def of_quest(db: AsyncSession, settings: Settings, quest: QuestInstance, activity: str) -> list[Task]:
    out: list[Task] = []
    for o in quest.objectives:
        if o.status == "COMPLETED" or (o.extra or {}).get("hidden"):
            continue
        task = await _of_objective(db, settings, quest, o, activity)
        if task is not None:
            out.append(task)
    # What must be done first, so that a bonus never costs it.
    return sorted(out, key=lambda t: not t.required)


async def _of_objective(
    db: AsyncSession, settings: Settings, quest: QuestInstance, o: QuestObjective, activity: str
) -> Task | None:
    kind, extra = o.objective_type, o.extra or {}
    at = (o.latitude, o.longitude) if o.latitude is not None and o.longitude is not None else None

    def task(*ways: Way) -> Task:
        return Task(o.title, ways, required=o.required)

    if kind in ("EXPLORE_NEW_ROADS", "EXPLORE_DISTANCE") and o.target_meters:
        return task(Way(NEW_ROADS, float(o.target_meters)))
    if kind in ("REACH_ELEVATION", "COMPLETE_CLIMB") and o.target_elevation_meters:
        return task(Way(CLIMB, float(o.target_elevation_meters)))
    if kind == "INSCRIBE_RUNE" and at is not None:
        form = str(extra.get("roadForm") or "LOOP")
        if form in ("NOTE", "STOP"):
            return None  # its place is on the map and the rest is the rider's
        return task(Way(FORM, 1, at, float(o.radius_meters or 1500), form=form, threshold=0.25))
    if kind == "SLAY_MONSTER" and extra.get("objectId"):
        found = await of_creature(db, settings, quest.user_id, uuid.UUID(str(extra["objectId"])), activity)
        return None if found is None else Task(found.name, found.ways, found.at, True, o.required)
    if kind == "COLLECT" and at is not None and (o.target_count or 1) > 1:
        return await _pieces(db, quest, o, at)
    if kind == "LAIR_VISIT" and extra.get("objectId"):
        return await _lair(db, o, uuid.UUID(str(extra["objectId"])))
    if kind == "DISTRICT_TILES":
        return await _district_tiles(db, settings, quest, o)
    if kind == "DISTRICT_LOOP":
        return await _district_edge(db, settings, quest, o)
    return None


async def _pieces(db: AsyncSession, quest: QuestInstance, o: QuestObjective, at: Point) -> Task:
    from app.world_objects.service import live_objects

    live = await live_objects(db, quest.user_id, *at, 6000.0)
    pieces = sorted(
        ((x.latitude, x.longitude) for x in live if x.kind == "COLLECTABLE" and x.status == "SPAWNED"),
        key=lambda p: haversine_m(*at, *p),
    )
    return Task(o.title, (Way(PASS, float(o.target_count or 1), within_m=30.0, points=tuple(pieces[:8])),))


async def _lair(db: AsyncSession, o: QuestObjective, lair_id: uuid.UUID) -> Task | None:
    obj = await db.get(WorldObject, lair_id)
    if obj is None or obj.status != "SPAWNED":
        return None
    payload: dict[str, Any] = obj.payload or {}
    visited = set(payload.get("visited") or [])
    left = frozenset(c for c in payload.get("cells") or [] if c not in visited)
    need = int(payload.get("need") or o.target_count or 5) - len(visited)
    return Task(o.title, (Way(TILES, need, cells=left, fresh=False),)) if left and need > 0 else None


async def _district_tiles(db: AsyncSession, settings: Settings, quest: QuestInstance, o: QuestObjective) -> Task | None:
    from app.districts import service as districts
    from app.districts.models import Region

    extra = o.extra or {}
    left = float(o.progress_target or o.target_count or 0) - float(o.progress_current or 0)
    if extra.get("district") == "home" and extra.get("districtId"):
        region = await db.get(Region, uuid.UUID(str(extra["districtId"])))
        if region is None:
            return None
        cells = frozenset(region.way_cells or await districts.catchment(db, region, settings.h3_resolution))
        return Task(o.title, (Way(TILES, max(1.0, left), cells=cells),), required=o.required)
    if extra.get("district") != "new":
        return Task(o.title, (Way(TILES, max(1.0, left)),), required=o.required)
    # Somewhere never been to: the nearest district that is still blank.
    been = {str(region.id) for region, _ in await districts.passed(db, quest.user_id)}
    for region in await _districts_near(db, quest):
        if str(region.id) in been:
            continue
        cells = frozenset(region.way_cells or await districts.catchment(db, region, settings.h3_resolution))
        if cells:
            need = math.ceil(len(cells) * float(o.progress_target or 25) / 100)
            return Task(o.title, (Way(TILES, need, cells=cells),), required=o.required)
    return None


async def _district_edge(db: AsyncSession, settings: Settings, quest: QuestInstance, o: QuestObjective) -> Task | None:
    from app.districts import geo
    from app.districts import service as districts

    best: tuple[int, frozenset[str]] | None = None
    for region in (await _districts_near(db, quest))[:4]:
        edge = geo.edge_cells(await districts.catchment(db, region, settings.h3_resolution))
        edge = (edge & set(region.way_cells or ())) or edge
        # The smallest of those near by: its edge is the shortest way to go round.
        if len(edge) >= 6 and (best is None or len(edge) < best[0]):
            best = (len(edge), frozenset(edge))
    return Task(o.title, (Way(EDGE, float(o.progress_target or 60), cells=best[1]),)) if best else None


async def _districts_near(db: AsyncSession, quest: QuestInstance) -> list[Any]:
    from app.districts import service as districts

    _, regions = await districts.assigner_for(db, [(quest.latitude, quest.longitude)])
    return sorted(regions.values(), key=lambda r: haversine_m(quest.latitude, quest.longitude, r.latitude, r.longitude))
