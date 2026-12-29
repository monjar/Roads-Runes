"""Deterministic quest generation (spec §20–21).

Stage 1 (this module) is purely geographic and rule based:
  inputs  -> location, class, levels, rider profile, bike, explored cells,
             completed templates, nearby POIs, unlocked templates, seed
  outputs -> `GeneratedQuest` objects with concrete objectives

Stage 2 (narrative.py) may replace titles/descriptions with LLM text but
never touches objectives or coordinates.

Safety: candidate destinations are POIs flagged `cycling_accessible` and
H3 cell centres; cell-centre objectives use a generous radius so the rider
never has to reach an exact point that might be off the road network.
"""

from __future__ import annotations

import hashlib
import random
from collections.abc import Iterable
from dataclasses import dataclass, field, replace
from datetime import datetime
from itertools import permutations
from typing import Any

import h3

from app.core.activity import ASSUMED_SPEED_KMH, DISTANCE_SCALE, noun, verb
from app.core.geo import destination_point, haversine_m
from app.core.logging import get_logger
from app.exploration.cells import cell_center, cell_for, frontier_cells
from app.lore.catalog import articled
from app.quests.pay import quest_pay
from app.quests.templates import ANY_CLASS, DIFFICULTIES, is_own, template_by_id, templates_for

REGION_RADIUS_M = 250.0  # radius around a cell centre that counts as "entered"
# The most a quest asks for, as a share of what the player calls comfortable: a hard
# day, never a 55 km quest for someone who rides 25 (docs/BUGS.md, Q10).
STRETCH = 1.5
# Nobody's first quests are a hard day. The road then taken is up to a fifth longer.
FIRST_QUESTS = 3
# A climb past what the player calls comfortable counts for this much more distance.
STEEP_EXTRA = 0.3
# Three or four places on all sides make a ride this much longer than the furthest alone.
SCATTERED = 1.6
# There and back by road, for a place this far off as the crow flies.
ROUND_TRIP = 2.2
# Roads are this much longer than the straight lines between places.
BY_ROAD = 1.25
REGION_DRAWS = 12
# Another class's quests are dealt, but the player's own come first.
LENT_WEIGHT = 0.6


log = get_logger(__name__)


@dataclass
class POICandidate:
    id: str
    name: str
    category: str
    latitude: float
    longitude: float
    tags: dict[str, Any] = field(default_factory=dict)
    h3_index: str | None = None
    # A quest sent the player here not long ago (0.11.0).
    rested: bool = False


@dataclass
class WorldObjectCandidate:
    """A chest, piece or monster already placed in this player's world (world_objects)."""

    id: str
    kind: str
    name: str
    anchor_name: str | None
    latitude: float
    longitude: float
    expires_at: datetime | None = None
    bounty: bool = False
    rested: bool = False


@dataclass
class GenerationContext:
    latitude: float
    longitude: float
    character_class: str
    overall_level: int
    class_level: int
    comfortable_distance_km: float
    comfortable_elevation_gain: float
    gravel_comfort: float
    bike_allows_gravel: bool
    bike_allows_trails: bool
    explored_cells: set[str]
    visited_cells: set[str]
    completed_template_ids: list[str]
    pois: list[POICandidate]
    unlocked_templates: set[str] = field(default_factory=set)
    resolution: int = 9
    seed: str | None = None
    requested_distance_km: float | None = None
    poi_visibility_bonus: float = 0.0
    activity: str = "RIDE"  # RIDE | RUN | WALK (core/activity.py)
    world_objects: list[WorldObjectCandidate] = field(default_factory=list)
    # The legend awake (0.8.0), kind LEGEND, for a step that asks for damage to it.
    legend: WorldObjectCandidate | None = None
    # The district with the most of the player's tiles (0.9.0), for Act IV's Home
    # Ground: {"id", "name", "latitude", "longitude"}.
    home_district: dict[str, Any] | None = None
    # What rests (0.11.0): kinds of quest dealt in the last fortnight, by how many days
    # ago, and the tiles quests pointed at in the last month. A story step may use a
    # resting place: it waits for its own reasons, not for this one.
    resting_templates: dict[str, float] = field(default_factory=dict)
    resting_cells: set[str] = field(default_factory=set)
    allow_rested: bool = False

    @property
    def furthest_km(self) -> float:
        """The longest outing a quest may ask for here."""
        stretch = STRETCH if len(self.completed_template_ids) >= FIRST_QUESTS else 1.0
        return max(self.requested_distance_km or 0.0, self.comfortable_distance_km * stretch)


@dataclass
class GeneratedObjective:
    objective_type: str
    title: str
    required: bool
    order: int
    latitude: float | None = None
    longitude: float | None = None
    radius_meters: float | None = None
    target_meters: float | None = None
    target_cells: list[str] | None = None
    target_elevation_meters: float | None = None
    target_count: int | None = None
    # Targets that are neither a distance nor a count: km/h to hold, minutes to ride.
    target_value: float | None = None
    discovery_id: str | None = None
    extra: dict[str, Any] = field(default_factory=dict)

    @property
    def progress_target(self) -> float:
        if self.target_value:
            return float(self.target_value)
        if self.target_count:
            return float(self.target_count)
        if self.target_meters:
            return float(self.target_meters)
        if self.target_elevation_meters:
            return float(self.target_elevation_meters)
        return 1.0


@dataclass
class GeneratedQuest:
    template_id: str
    quest_type: str
    character_class: str
    title: str
    description: str
    difficulty: str
    recommended_distance_km: float
    estimated_duration_minutes: int
    base_xp: int
    objectives: list[GeneratedObjective]
    narrative: dict[str, Any]
    seed: str
    latitude: float
    longitude: float
    rewards: dict[str, Any]
    variables: dict[str, Any]
    activity: str = "RIDE"


def _rng(ctx: GenerationContext, template_id: str, salt: int) -> random.Random:
    base = ctx.seed or f"{round(ctx.latitude, 3)}:{round(ctx.longitude, 3)}"
    digest = hashlib.sha256(f"{base}|{template_id}|{salt}".encode()).hexdigest()
    return random.Random(int(digest[:16], 16))


def _scale_range(rng: random.Random, rng_range: list[float], scale: float) -> float:
    lo, hi = rng_range
    value = rng.uniform(lo, hi) * scale
    return round(max(lo * 0.6, value), 1)


def _distance_scale(ctx: GenerationContext) -> float:
    # The comfortable distance is already the activity's own (run or walk), so it
    # is measured against that activity's idea of a middling outing, not a ride's.
    base = ctx.requested_distance_km or ctx.comfortable_distance_km
    middling = 25.0 * DISTANCE_SCALE.get(ctx.activity, 1.0)
    return max(0.5, min(2.0, base / middling))


# Rules that are distances: written for bikes, scaled for feet.
DISTANCE_RULES = ("distanceKm", "newTerritoryKm", "regionDistanceKm", "poiDistanceKm")


def _rules_for(rules: dict[str, Any], activity: str) -> dict[str, Any]:
    """A template's rules for this activity.

    A rule may be one value (written for bikes; feet get distances scaled) or a
    dict keyed by activity, for numbers that do not scale, like a tempo.
    """
    scale = DISTANCE_SCALE.get(activity, 1.0)
    out: dict[str, Any] = {}
    for key, value in rules.items():
        if isinstance(value, dict) and any(k in value for k in DISTANCE_SCALE):
            value = value.get(activity, value.get("RIDE"))
            if value is None:
                continue
        elif key in DISTANCE_RULES and scale != 1.0:
            value = [v * scale for v in value] if isinstance(value, list) else value * scale
        out[key] = value
    return out


def _unexplored_cell_at(
    ctx: GenerationContext, rng: random.Random, distance_km_range: list[float], exclude: set[str]
) -> str | None:
    """Pick an unexplored cell roughly `distance` away in a random bearing."""
    for _ in range(24):
        distance_m = rng.uniform(*distance_km_range) * 1000
        bearing = rng.uniform(0, 360)
        lat, lon = destination_point(ctx.latitude, ctx.longitude, bearing, distance_m)
        cell = cell_for(lat, lon, ctx.resolution)
        if cell in ctx.visited_cells or cell in ctx.explored_cells or cell in exclude:
            continue
        return cell
    return None


def _line_cells(
    ctx: GenerationContext, rng: random.Random, count: int, distance_km_range: list[float], exclude: set[str]
) -> list[str] | None:
    """`count` unexplored cells on one bearing from the rider, nearest first.

    Each takes its own band of the range, nudged along the line when it lands on
    ground already seen; a bearing that cannot seat them all is given up for
    another.
    """
    lo, hi = distance_km_range
    step = (hi - lo) / count
    for _ in range(16):
        bearing = rng.uniform(0, 360)
        cells: list[str] = []
        for i in range(count):
            for nudge in (0.0, 0.25, -0.25, 0.4, -0.4):
                distance_m = (lo + step * (i + 0.5 + nudge)) * 1000
                lat, lon = destination_point(ctx.latitude, ctx.longitude, bearing, distance_m)
                cell = cell_for(lat, lon, ctx.resolution)
                if cell in ctx.visited_cells or cell in ctx.explored_cells or cell in exclude or cell in cells:
                    continue
                cells.append(cell)
                break
            else:
                break
        if len(cells) == count:
            return cells
    return None


def _frontier_cell(ctx: GenerationContext, rng: random.Random, exclude: set[str], max_km: float) -> str | None:
    origin = cell_for(ctx.latitude, ctx.longitude, ctx.resolution)
    edge_m = h3.average_hexagon_edge_length(ctx.resolution, unit="m")
    k = max(2, int(max_km * 1000 / (edge_m * 1.7)))
    known = ctx.explored_cells | ctx.visited_cells
    candidates = [c for c in frontier_cells(known, ctx.resolution, origin, k) if c not in exclude]
    if not candidates:
        return _unexplored_cell_at(ctx, rng, [1.5, max_km], exclude)
    rng.shuffle(candidates)
    return candidates[0]


def _round_km(ctx: GenerationContext, places: list[tuple[float, float]]) -> float:
    """About how far it is by road from the player through all of these and home again."""
    home = (ctx.latitude, ctx.longitude)

    def straight(order: Iterable[tuple[float, float]]) -> float:
        stops = [home, *order, home]
        return sum(haversine_m(*a, *b) for a, b in zip(stops, stops[1:], strict=False))

    # In the best order while that is quick to find, and as given past that.
    orders = permutations(places) if len(places) <= 5 else [tuple(places)]
    return min(straight(order) for order in orders) * BY_ROAD / 1000


def _awake(ctx: GenerationContext, found: list[Any]) -> list[Any]:
    """The places no quest used lately; for a story step, any if there are none."""
    fresh = [p for p in found if not p.rested]
    return fresh or (found if ctx.allow_rested else [])


def _poi_candidates(ctx: GenerationContext, rules: dict[str, Any]) -> list[POICandidate]:
    default_reach = DISTANCE_SCALE.get(ctx.activity, 1.0)
    lo, hi = rules.get("poiDistanceKm", [3 * default_reach, 15 * default_reach])
    lo_m = lo * 1000
    hi_m = min(hi * (1 + ctx.poi_visibility_bonus), ctx.furthest_km / ROUND_TRIP) * 1000
    category = rules.get("poiCategory")
    # One category, or any of several.
    categories = set(category) if isinstance(category, list) else ({category} if category else set())
    tag_any = rules.get("poiTagAny")
    out = []
    for poi in ctx.pois:
        if categories and poi.category not in categories:
            continue
        if tag_any and not any(t in " ".join(str(v) for v in poi.tags.values()).lower() for t in tag_any):
            continue
        d = haversine_m(ctx.latitude, ctx.longitude, poi.latitude, poi.longitude)
        if not lo_m <= d <= hi_m:
            continue
        if rules.get("requireUnexplored"):
            cell = poi.h3_index or cell_for(poi.latitude, poi.longitude, ctx.resolution)
            if cell in ctx.explored_cells:
                continue
        out.append(poi)
    return _awake(ctx, out)


def _fact_for(poi: POICandidate) -> str:
    """What a place is, from its OpenStreetMap tags, for a model that writes a story.
    Never invented, and empty when the map doesn't say."""
    tags = poi.tags or {}
    for key in ("historic", "tourism", "leisure", "natural", "amenity", "shop"):
        value = tags.get(key)
        if value and value not in ("yes", "no"):
            return str(value).replace("_", " ").replace(";", ", ")
    return ""


def _fill(text: str, variables: dict[str, Any]) -> str:
    """A template line with its variables in, and the article before a world
    object's name made to fit it ("an Old chest", "the Long Cold")."""
    return articled(text.format(**variables), str(variables.get("objectName") or ""))


def instantiate(template: dict[str, Any], ctx: GenerationContext, salt: int = 0) -> GeneratedQuest | None:
    rng = _rng(ctx, template["id"], salt)
    rules = _rules_for(template.get("objectiveRules", {}), ctx.activity)
    scale = _distance_scale(ctx)
    variables: dict[str, Any] = {}
    used_cells: set[str] = set() if ctx.allow_rested else set(ctx.resting_cells)
    objectives: list[GeneratedObjective] = []
    farthest_m = 0.0

    variables["activityVerb"] = verb(ctx.activity)
    variables["activityNoun"] = noun(ctx.activity)
    if "distanceKm" in rules:
        variables["distanceKm"] = round(min(_scale_range(rng, rules["distanceKm"], scale), ctx.furthest_km), 1)
    if "newTerritoryKm" in rules:
        variables["newTerritoryKm"] = round(
            min(_scale_range(rng, rules["newTerritoryKm"], scale), ctx.furthest_km * 0.6), 1
        )
    if "elevationMeters" in rules:
        climb = _scale_range(rng, rules["elevationMeters"], max(0.6, ctx.comfortable_elevation_gain / 300))
        variables["elevationMeters"] = int(min(climb, max(100.0, ctx.comfortable_elevation_gain * STRETCH)))
    if "durationMinutes" in rules:
        variables["durationMinutes"] = int(_scale_range(rng, rules["durationMinutes"], scale))
    if "speedKmh" in rules:
        # Pace is personal, not a function of how far the rider usually goes.
        variables["speedKmh"] = round(_scale_range(rng, rules["speedKmh"], 1.0), 1)

    poi: POICandidate | None = None
    if "poiCategory" in rules:
        if rules.get("requiresGravel") and not (ctx.bike_allows_gravel or ctx.bike_allows_trails):
            return None
        candidates = _poi_candidates(ctx, rules)
        if not candidates:
            return None
        poi = rng.choice(candidates)
        variables["poiName"] = poi.name
        variables["poiFact"] = _fact_for(poi)
        farthest_m = haversine_m(ctx.latitude, ctx.longitude, poi.latitude, poi.longitude)

    # Somewhere to take it to (CARRY): a second real place, a walk or a ride from the first.
    carry_to: POICandidate | None = None
    if "carryTo" in rules and poi is not None:
        to_rules = dict(rules["carryTo"])
        lo, hi = (float(x) * 1000 for x in to_rules.get("distanceKm", [1, 4]))
        wanted = to_rules.get("poiCategory")
        wanted = set(wanted) if isinstance(wanted, list) else ({wanted} if wanted else set())
        options = [
            p
            for p in ctx.pois
            if p.id != poi.id
            and (ctx.allow_rested or not p.rested)
            and (not wanted or p.category in wanted)
            and lo <= haversine_m(poi.latitude, poi.longitude, p.latitude, p.longitude) <= hi
        ]
        if not options:
            return None
        carry_to = rng.choice(options)
        variables["carryToName"] = carry_to.name
        farthest_m = max(farthest_m, haversine_m(ctx.latitude, ctx.longitude, carry_to.latitude, carry_to.longitude))

    region_cells: list[str] = []
    if "regionCount" in rules:
        count = int(rules["regionCount"])
        dist_range = rules.get(
            "regionDistanceKm", [3 * DISTANCE_SCALE.get(ctx.activity, 1.0), 12 * DISTANCE_SCALE.get(ctx.activity, 1.0)]
        )
        furthest = ctx.furthest_km / ROUND_TRIP
        if count > 2 and rules.get("regionLayout") != "line":
            # Places all round the player, not one after another: the way between them adds up.
            furthest /= SCATTERED
        dist_range = [min(dist_range[0] * scale, furthest * 0.7), min(dist_range[1] * scale, furthest)]
        if rules.get("regionLayout") == "line":
            # "Three points, one straight idea": all on one bearing from the rider,
            # nearest first. Picked one random bearing at a time they made a
            # triangle across the city, and a quest called a line was a 50 km lie.
            region_cells = _line_cells(ctx, rng, count, dist_range, used_cells) or []
            used_cells.update(region_cells)
        else:
            # Drawn again while the way round them all is longer than the player goes; the
            # shortest draw if none fits.
            shortest = float("inf")
            for _ in range(REGION_DRAWS):
                drawn: list[str] = []
                for _ in range(count):
                    taken = used_cells.union(drawn)
                    cell = (
                        _frontier_cell(ctx, rng, taken, dist_range[1])
                        if rules.get("frontier")
                        else _unexplored_cell_at(ctx, rng, dist_range, taken)
                    )
                    if cell is None:
                        break
                    drawn.append(cell)
                if len(drawn) < count:
                    region_cells = region_cells or drawn
                    continue
                around = _round_km(ctx, [cell_center(c) for c in drawn])
                if around < shortest:
                    shortest, region_cells = around, drawn
                if around <= ctx.furthest_km:
                    break
            used_cells.update(region_cells)
        for cell in region_cells:
            lat, lon = cell_center(cell)
            farthest_m = max(farthest_m, haversine_m(ctx.latitude, ctx.longitude, lat, lon))
        if len(region_cells) < count:
            return None

    # A quest about the world points at something already in it: the nearest few, one at random.
    target_object: WorldObjectCandidate | None = None
    if "worldObject" in rules:
        kind = str(rules["worldObject"].get("kind", "MONSTER"))
        # A bounty step (0.8.0) points only at the day's bounty.
        bounty_only = bool(rules["worldObject"].get("bounty"))
        pool = sorted(
            _awake(ctx, [o for o in ctx.world_objects if o.kind == kind and (o.bounty or not bounty_only)]),
            key=lambda o: haversine_m(ctx.latitude, ctx.longitude, o.latitude, o.longitude),
        )
        if not ctx.allow_rested:
            # Not a chest further than this player goes, nor three pieces on three sides of town.
            wanted_here = int(rules["worldObject"].get("count", 1)) if kind == "COLLECTABLE" else 1
            if wanted_here > 1:
                near = [(o.latitude, o.longitude) for o in pool[:wanted_here]]
                pool = pool if _round_km(ctx, near) <= ctx.furthest_km else []
            else:
                pool = [o for o in pool if _round_km(ctx, [(o.latitude, o.longitude)]) <= ctx.furthest_km]
        if not pool:
            return None
        target_object = rng.choice(pool[:3])
        variables["objectName"] = target_object.name
        variables["objectPlace"] = target_object.anchor_name or "a spot near you"
        farthest_m = max(
            farthest_m, haversine_m(ctx.latitude, ctx.longitude, target_object.latitude, target_object.longitude)
        )

    # The legend awake (0.8.0): a step that asks for damage to it needs one.
    legend = ctx.legend if "legendDamage" in rules else None
    if "legendDamage" in rules:
        if legend is None:
            return None
        variables["legendName"] = legend.name
        variables["legendDamage"] = int(rules["legendDamage"])
        farthest_m = max(farthest_m, haversine_m(ctx.latitude, ctx.longitude, legend.latitude, legend.longitude))

    # A district step (0.9.0): "home" needs a district the player has been in.
    home = ctx.home_district if rules.get("district") == "home" else None
    if rules.get("district") == "home":
        if home is None:
            return None
        variables["districtName"] = home["name"]
    if "districtTiles" in rules:
        variables["districtTiles"] = int(rules["districtTiles"])
    if "districtPercent" in rules:
        variables["districtPercent"] = int(rules["districtPercent"])
    if "walkKm" in rules:
        variables["walkKm"] = rules["walkKm"]

    explored_region_cells: list[str] = []
    order = 0
    for spec in template["objectives"]:
        order += 1
        otype = spec["type"]
        title = _fill(spec["title"], variables) if variables else spec["title"]
        obj = GeneratedObjective(objective_type=otype, title=title, required=spec.get("required", True), order=order)

        if otype == "VISIT_POI" and poi is not None:
            obj.latitude, obj.longitude = poi.latitude, poi.longitude
            obj.radius_meters = float(spec.get("radiusMeters", 60))
            obj.discovery_id = poi.id
            obj.extra = {"poiName": poi.name, "category": poi.category}
        elif otype == "VISIT_REGION":
            cell = region_cells[0] if region_cells else None
            if cell is None:
                return None
            lat, lon = cell_center(cell)
            obj.latitude, obj.longitude, obj.radius_meters = lat, lon, REGION_RADIUS_M
            obj.target_cells = [cell]
        elif otype == "VISIT_MULTIPLE_LOCATIONS":
            if spec.get("explored"):
                # Places close enough to pass on one outing, not any the player ever saw.
                within = ctx.furthest_km / ROUND_TRIP * 1000
                known = sorted(
                    c
                    for c in (ctx.explored_cells or ctx.visited_cells)
                    if c not in used_cells and haversine_m(ctx.latitude, ctx.longitude, *cell_center(c)) <= within
                )
                if len(known) < spec.get("count", 2):
                    return None
                rng.shuffle(known)
                explored_region_cells = known[: spec.get("count", 2)]
                cells = explored_region_cells
            else:
                cells = region_cells
            obj.target_cells = cells
            obj.target_count = len(cells)
            lat, lon = cell_center(cells[0])
            obj.latitude, obj.longitude, obj.radius_meters = lat, lon, REGION_RADIUS_M
            obj.extra = {
                "cells": [{"h3": c, "latitude": cell_center(c)[0], "longitude": cell_center(c)[1]} for c in cells]
            }
        elif otype == "EXPLORE_NEW_ROADS":
            km = variables.get("newTerritoryKm") or 2.0
            obj.target_meters = km * 1000
        elif otype == "EXPLORE_DISTANCE":
            fraction = rules.get("newTerritoryFraction", 0.5)
            obj.target_meters = variables.get("distanceKm", 15) * 1000 * fraction
            obj.extra = {"fraction": fraction}
        elif otype == "COMPLETE_DISTANCE":
            obj.target_meters = float(variables.get("walkKm") or variables.get("distanceKm", 15)) * 1000
            if spec.get("activity"):
                # Only this kind of journey counts (a walk, for Going Quiet).
                obj.extra = {"activity": str(spec["activity"])}
        elif otype == "DISTRICT_TILES":
            mode = str(rules.get("district") or "any")
            obj.extra = {"district": mode}
            if mode == "new":
                obj.target_value = float(rules.get("districtPercent", 25))
            else:
                obj.target_count = int(rules.get("districtTiles", 10))
            if home is not None:
                obj.latitude, obj.longitude = float(home["latitude"]), float(home["longitude"])
                obj.extra = {**obj.extra, "districtId": str(home["id"]), "districtName": home["name"]}
        elif otype == "DISTRICT_LOOP":
            obj.target_value = round(float(rules.get("edgeShare", 0.6)) * 100)
            obj.extra = {"edgeShare": float(rules.get("edgeShare", 0.6))}
        elif otype == "REACH_ELEVATION":
            obj.target_elevation_meters = float(
                variables.get("elevationMeters") or max(150, ctx.comfortable_elevation_gain * 0.6)
            )
        elif otype == "RETURN_TO_START":
            obj.latitude, obj.longitude = ctx.latitude, ctx.longitude
            obj.radius_meters = float(spec.get("radiusMeters", 300))
        elif otype in ("PHOTO_LOCATION", "WRITE_NOTE"):
            if poi is not None:
                obj.latitude, obj.longitude, obj.radius_meters = poi.latitude, poi.longitude, 120.0
                obj.discovery_id = poi.id
            obj.extra = {"safety": "Stop safely before completing this objective."}
        elif otype == "COMPLETE_CLIMB":
            obj.target_elevation_meters = float(variables.get("elevationMeters", 300))
        elif otype == "RIDE_DURATION":
            obj.target_value = float(variables.get("durationMinutes", 60))
        elif otype == "SUSTAIN_SPEED":
            obj.target_value = float(variables.get("speedKmh", 20))
            # A fast two kilometres is not a tempo ride.
            obj.extra = {"minDistanceMeters": float(variables.get("distanceKm", 10)) * 1000 * 0.8}
        elif otype == "INSCRIBE_RUNE":
            if poi is None:
                return None
            form = str(spec.get("roadForm") or rules.get("roadForm") or "LOOP")
            obj.latitude, obj.longitude = poi.latitude, poi.longitude
            # A shape may be cut anywhere within reach of the place; a note or a stop at it.
            obj.radius_meters = float(spec.get("radiusMeters", 1500 if form not in ("NOTE", "STOP") else 120))
            obj.discovery_id = poi.id
            obj.extra = {"roadForm": form, "rune": spec.get("rune"), "poiName": poi.name, "category": poi.category}
            if form == "NOTE":
                obj.extra["safety"] = "Stop safely before completing this objective."
            if form == "STOP":
                obj.extra["stopSeconds"] = int(spec.get("stopSeconds", 300))
        elif otype == "CARRY":
            if poi is None or carry_to is None:
                return None
            obj.latitude, obj.longitude = poi.latitude, poi.longitude
            obj.radius_meters = float(spec.get("radiusMeters", 80))
            obj.discovery_id = poi.id
            obj.target_count = 2
            obj.extra = {
                "poiName": poi.name,
                "to": {
                    "latitude": carry_to.latitude,
                    "longitude": carry_to.longitude,
                    "name": carry_to.name,
                    "discoveryId": carry_to.id,
                },
            }
        elif otype == "LAIR_VISIT":
            if target_object is None or target_object.kind != "LAIR":
                return None
            obj.latitude, obj.longitude = target_object.latitude, target_object.longitude
            obj.radius_meters = 500.0
            obj.target_count = int(rules.get("lairNeed", 5))
            obj.extra = {"kind": "LAIR", "objectName": target_object.name, "objectId": target_object.id}
        elif otype == "WOUND_BOSS":
            if legend is None:
                return None
            obj.latitude, obj.longitude = legend.latitude, legend.longitude
            obj.radius_meters = 1000.0
            obj.target_value = float(rules["legendDamage"])
            obj.extra = {"kind": "LEGEND", "legendId": legend.id, "legendName": legend.name}
        elif otype in ("SLAY_MONSTER", "OPEN_CHEST", "COLLECT"):
            wanted = int(rules.get("worldObject", {}).get("count", 1))
            obj.target_count = 1 if otype == "SLAY_MONSTER" else wanted
            if target_object is not None:
                obj.latitude, obj.longitude = target_object.latitude, target_object.longitude
                obj.radius_meters = 150.0 if otype == "SLAY_MONSTER" else 60.0
                obj.extra = {
                    "kind": target_object.kind,
                    "objectName": target_object.name,
                    **({"objectId": target_object.id} if otype != "COLLECT" else {}),
                }
        if spec.get("hidden"):
            # A puzzle: the app is told there is a target, never where it is,
            # until the ride is processed (`objective_out`).
            obj.extra = {**obj.extra, "hidden": True}
        objectives.append(obj)

    # A puzzle hides the whole place: a photo or note objective on the same POI
    # would otherwise pin on the map exactly what the riddle withholds.
    if poi is not None and any(o.extra.get("hidden") for o in objectives):
        for o in objectives:
            if o.discovery_id == poi.id:
                o.extra = {**o.extra, "hidden": True}

    distance_km = variables.get("distanceKm")
    if distance_km is None:
        # A guess until its route is drawn (`routing.settle_quest_distance`).
        new_roads_km = float(variables.get("newTerritoryKm") or variables.get("walkKm") or 0.0)
        distance_km = round(max(1.0, new_roads_km * 1.3, farthest_m * ROUND_TRIP / 1000), 1)
    steep = float(variables.get("elevationMeters", 0)) > ctx.comfortable_elevation_gain
    pay = quest_pay(float(distance_km), ctx.comfortable_distance_km, STEEP_EXTRA if steep else 0.0)
    difficulty = pay.difficulty
    speed_kmh = ASSUMED_SPEED_KMH.get(ctx.activity, 15.0)
    duration = int(distance_km / speed_kmh * 60 + 10)
    narrative = rng.choice(template["narrative"])
    title = _fill(narrative["title"], variables)
    description = _fill(narrative["description"], variables)
    try:
        completion = _fill(str(template.get("completion") or ""), variables) or None
    except (KeyError, IndexError, ValueError):
        completion = None
    summary = _fill(str(template.get("summary") or objectives[0].title), variables)
    return GeneratedQuest(
        template_id=template["id"],
        quest_type=template["questType"],
        # A quest another class lends is a quest for anyone here.
        character_class=template["characterClass"] if is_own(template, ctx.character_class) else ANY_CLASS,
        title=title,
        description=description,
        difficulty=difficulty,
        recommended_distance_km=float(distance_km),
        estimated_duration_minutes=duration,
        base_xp=pay.xp,
        objectives=objectives,
        narrative={"summary": summary, "hook": description, "completion": completion, "source": "template"},
        seed=f"{template['id']}:{salt}",
        latitude=ctx.latitude,
        longitude=ctx.longitude,
        rewards={
            "xp": pay.xp,
            "ac": pay.ac,
            "items": [],
            "titles": [],
            # What its pay is measured against once its route says how far it goes.
            "scale": {"comfortableKm": ctx.comfortable_distance_km, "extra": STEEP_EXTRA if steep else 0.0},
        },
        variables=variables,
        activity=ctx.activity,
    )


def _same_targets(a: GeneratedQuest, b: GeneratedQuest) -> bool:
    ta = [(o.latitude, o.longitude, o.target_cells) for o in a.objectives]
    tb = [(o.latitude, o.longitude, o.target_cells) for o in b.objectives]
    return ta == tb


def _try_instantiate(template: dict[str, Any], ctx: GenerationContext, salt: int) -> GeneratedQuest | None:
    """One malformed template must not cost the rider every quest."""
    try:
        return instantiate(template, ctx, salt=salt)
    except Exception as exc:  # noqa: BLE001
        log.warning("quest_template_failed", template=template["id"], error=str(exc)[:200])
        return None


def generate(
    ctx: GenerationContext,
    count: int = 3,
    exclude_template_ids: set[str] | None = None,
    *,
    only_any: bool = False,
    board_classes: Iterable[str] = (),
    at_least: int = 0,
) -> list[GeneratedQuest]:
    """Produce up to `count` distinct quests, weighted by template weight.

    A kind of quest rests a fortnight after it was last on the board, finished or
    not, so there may be fewer than `count`. `at_least` is how many must come back
    whatever is resting: the longest rested first, so a board is never bare.

    The board is the class's and everyone's: one open quest and one class quest,
    whenever such a template can be made here. `board_classes` are the classes of
    the quests the rider already has open — a batch tops up what the whole board
    lacks, not what it lacks itself, or a second board in the same town repeats a
    template to carry a class quest the first one already has. `only_any` asks
    for the open quests alone.
    """
    exclude = set(exclude_template_ids or ())

    def for_anyone(t: dict[str, Any]) -> bool:
        return not is_own(t, ctx.character_class)

    everything = [
        t
        for t in templates_for(ctx.character_class, ctx.class_level, ctx.unlocked_templates, activity=ctx.activity)
        if t["id"] not in exclude and (not only_any or for_anyone(t))
    ]
    candidates = [t for t in everything if t["id"] not in ctx.resting_templates]
    weights = [
        max(0.2, t.get("weight", 1) * (LENT_WEIGHT if for_anyone(t) and t["characterClass"] != ANY_CLASS else 1.0))
        for t in candidates
    ]
    rng = _rng(ctx, "selection", 0)
    generated: list[GeneratedQuest] = []
    attempts = 0
    pool = list(zip(candidates, weights, strict=True))
    while pool and len(generated) < count and attempts < 40:
        attempts += 1
        template = rng.choices([p[0] for p in pool], weights=[p[1] for p in pool], k=1)[0]
        quest = _try_instantiate(template, ctx, attempts)
        pool = [p for p in pool if p[0]["id"] != template["id"]]
        if quest is not None:
            generated.append(quest)
    # Second pass: sparse POI data can leave us short; re-roll region-based
    # templates with new salts so the player still gets `count` distinct quests.
    salt = 100
    while candidates and len(generated) < count and salt < 140:
        salt += 1
        template = rng.choice(candidates)
        quest = _try_instantiate(template, ctx, salt)
        if quest is None:
            continue
        # One of each template in a batch: the same quest under its other title is
        # still the same quest, and a short board is better than a repeated one.
        if any(q.template_id == quest.template_id for q in generated):
            continue
        generated.append(quest)
    # A board is the class's and everyone's: one open quest if the class picks
    # crowded them out, and one class quest if the open ones did — whichever is
    # missing, made here if it can be, in place of the lightest pick of the other kind.
    if generated and not only_any:
        on_board = set(board_classes)
        for wanted_open in (True, False):
            have = any((q.character_class == ANY_CLASS) == wanted_open for q in generated) or any(
                (c == ANY_CLASS) == wanted_open for c in on_board
            )
            if have:
                continue
            pool = [t for t in candidates if for_anyone(t) == wanted_open]
            if not pool:
                continue
            for salt in range(200, 220):
                quest = _try_instantiate(rng.choice(pool), ctx, salt)
                if quest is None:
                    continue
                if len(generated) >= count:
                    others = [i for i, q in enumerate(generated) if (q.character_class == ANY_CLASS) != wanted_open]
                    lightest = min(others, key=lambda i: template_by_id()[generated[i].template_id].get("weight", 1))
                    generated.pop(lightest)
                generated.append(quest)
                break
    # Everything that could be made here is resting: the longest rested, and then even
    # at a place that rests, rather than nothing to do.
    tired = sorted(
        (t for t in everything if t["id"] in ctx.resting_templates),
        key=lambda t: (-ctx.resting_templates[t["id"]], t["id"]),
    )
    for where in (ctx, replace(ctx, allow_rested=True)):
        for template in [*tired, *candidates]:
            if len(generated) >= at_least:
                break
            if any(q.template_id == template["id"] for q in generated):
                continue
            quest = _try_instantiate(template, where, 300)
            if quest is not None:
                generated.append(quest)
    assert DIFFICULTIES
    return generated
