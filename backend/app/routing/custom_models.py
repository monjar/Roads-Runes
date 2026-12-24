"""What a rider asks for, as weights the routers understand (spec §25).

GraphHopper's graph holds one profile for bikes and one for feet
(`routing/custom_models/`), and they only say where each may go. The kind of bike and the
rider's wishes come with the request, from here. A request may lower a road's priority and
never raise it, so more of one thing is always less of everything else, and nothing here
can open a road the graph keeps shut (motorways, trunk roads, steps).

The weights are strong on purpose. The first ones took a quarter off tarmac at most, which
no road noticed: "more gravel" came back on the same streets.
"""

from __future__ import annotations

import math
from typing import Any

from app.core.activity import WALKING_SPEED_KMH, is_foot, normalise
from app.routing.preferences import RoutePreferences

LOOSE = "surface == GRAVEL || surface == FINE_GRAVEL || surface == COMPACTED || surface == UNPAVED"
RAW = "surface == DIRT || surface == GROUND || surface == GRASS || surface == SAND"
OFF_ROAD = "road_class == TRACK || road_class == BRIDLEWAY || road_class == PATH"
# A track or path with no surface written down is seldom tarmac; a street always is.
PAVED = (
    "surface == ASPHALT || surface == PAVED || surface == CONCRETE || surface == PAVING_STONES || "
    f"(surface == MISSING && !({OFF_ROAD}))"
)
# `routing/prepare_osm.py` keeps cycle lanes here: 2 a track beside the road, 1 a painted lane.
BESIDE_THE_ROAD = "horse_rating == 2"
PAINTED_LANE = "horse_rating == 1"

# What each busy road is worth to a rider who does not mind cars, and to one who does.
BUSY = {"PRIMARY": (0.8, 0.05), "SECONDARY": (0.9, 0.12), "TERTIARY": (0.95, 0.4)}


def _between(low: float, high: float, share: float) -> float:
    return low + (high - low) * min(1.0, max(0.0, share))


def _rule(when: str, factor: float, *, otherwise: bool = False) -> dict[str, Any]:
    return {"else_if" if otherwise else "if": when, "multiply_by": str(round(min(1.0, factor), 2))}


def build_custom_model(
    prefs: RoutePreferences, bike_type: str, allow_gravel: bool, allow_trails: bool, activity: str = "RIDE"
) -> dict[str, Any]:
    foot = is_foot(activity)
    priority = _busy_roads(prefs.trafficAversion, foot)
    if not foot:
        priority += _cycle_ways(prefs.cyclewayPreference)
    priority += _surfaces(prefs.gravelPreference, bike_type, allow_gravel or foot, allow_trails or foot)
    priority += _hills(prefs.hillTolerance)

    # Prefer parks and the waterside: everything a car may use loses a little.
    if prefs.scenicPreference > 0.5:
        cars = (
            "road_class == PRIMARY || road_class == SECONDARY || road_class == TERTIARY || road_class == UNCLASSIFIED"
        )
        priority.append(_rule(cars, 1 - (prefs.scenicPreference - 0.5) * 0.6))

    # How far out of the way a wish is worth going. The graph's own is 25, and a request
    # may only ask for more than that.
    wish = max(prefs.trafficAversion, 0 if foot else prefs.cyclewayPreference, prefs.gravelPreference)
    return {
        "priority": priority,
        "speed": [],
        "distance_influence": round(_between(100, 30, wish)),
        # A hint for the synthetic router only: strip it before asking GraphHopper.
        "_gravel": prefs.gravelPreference,
    }


def _busy_roads(aversion: float, foot: bool) -> list[dict[str, Any]]:
    rules: list[dict[str, Any]] = []
    if not foot:
        # A kerb between the rider and the cars makes a main road a good one.
        rules.append(_rule(BESIDE_THE_ROAD, 1.0))
    for road, (calm, averse) in BUSY.items():
        worth = _between(calm, averse, aversion)
        if foot:
            worth = math.sqrt(worth)  # there is a pavement
        else:
            rules.append(_rule(f"road_class == {road} && {PAINTED_LANE}", math.sqrt(worth), otherwise=True))
        rules.append(_rule(f"road_class == {road}", worth, otherwise=bool(rules)))
    return rules


def _cycle_ways(wish: float) -> list[dict[str, Any]]:
    if wish <= 0:
        return []
    return [
        _rule(f"road_class == CYCLEWAY || {BESIDE_THE_ROAD}", 1.0),
        _rule(PAINTED_LANE, _between(1.0, 0.7, wish), otherwise=True),
        _rule("bike_network != MISSING", _between(1.0, 0.65, wish), otherwise=True),
        {"else": "", "multiply_by": str(round(_between(1.0, 0.25, wish), 2))},
    ]


def _surfaces(gravel: float, bike_type: str, allow_gravel: bool, allow_trails: bool) -> list[dict[str, Any]]:
    if not allow_gravel:
        rules = [_rule(LOOSE, 0.12), _rule(RAW, 0.04, otherwise=True)]
    elif gravel < 0.5:
        rules = [
            _rule(LOOSE, _between(0.25, 1.0, gravel * 2)),
            _rule(RAW, _between(0.08, 0.6, gravel * 2), otherwise=True),
        ]
    else:
        asked = (gravel - 0.5) * 2
        raw = 1.0 if allow_trails else 0.9
        rules = [_rule(PAVED, _between(1.0, 0.15, asked)), _rule(RAW, _between(0.6, raw, asked), otherwise=True)]
    if bike_type == "ROAD":
        rules.append(_rule("surface == COBBLESTONE", 0.4))
    if not allow_trails:
        # A gravelled towpath is a gravel ride; it is the mud and roots this bike is kept off.
        smooth = f"surface == ASPHALT || surface == PAVED || surface == CONCRETE || {LOOSE}"
        rules.append(_rule(f"({OFF_ROAD}) && !({smooth})", 0.3))
    if bike_type != "MOUNTAIN":
        rules.append(_rule("mtb_rating > 1", 0.15))
    return rules


def _hills(tolerance: float) -> list[dict[str, Any]]:
    if tolerance < 0.5:
        return [
            _rule("average_slope >= 7", _between(0.2, 0.8, tolerance * 2)),
            _rule("average_slope >= 4", _between(0.45, 0.95, tolerance * 2), otherwise=True),
        ]
    if tolerance > 0.6:
        return [_rule("average_slope < 2 && average_slope > -2", _between(1.0, 0.5, (tolerance - 0.6) * 2.5))]
    return []


def strip_internal(model: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in model.items() if not k.startswith("_")}


VALHALLA_BICYCLE_TYPE = {
    "ROAD": "Road",
    "GRAVEL": "Cross",
    "MOUNTAIN": "Mountain",
    "HYBRID": "Hybrid",
    "FOLDING": "Hybrid",
    "OTHER": "Hybrid",
}


def valhalla_costing(
    prefs: RoutePreferences,
    bike_type: str,
    allow_gravel: bool,
    allow_trails: bool,
    activity: str = "RIDE",
    *,
    living_streets: bool = False,
) -> dict[str, Any]:
    """The same preferences as Valhalla costing, for rides outside GraphHopper's graph.

    Valhalla has fewer knobs: quiet roads and cycleways both lower `use_roads`,
    gravel appetite lowers `avoid_bad_surfaces` (bikes that cannot take gravel
    avoid it strongly), and hill tolerance is `use_hills`. On foot the costing is
    pedestrian: quiet means footways and pavements, gravel means tracks.

    `living_streets` (0.9.2, the "As asked" card) also sets `use_living_streets`,
    one more knob that tells the asked-for way from the plain one.
    """
    quiet = max(prefs.trafficAversion, prefs.cyclewayPreference * 0.8)
    if is_foot(activity):
        return {
            "walking_speed": WALKING_SPEED_KMH.get(normalise(activity), 5.0),
            "walkway_factor": _unit(1.0 - 0.6 * quiet) or 0.1,
            "sidewalk_factor": _unit(1.0 - 0.5 * quiet) or 0.1,
            "use_hills": _unit(prefs.hillTolerance),
            "use_tracks": _unit(prefs.gravelPreference),
            "use_ferry": 0,
        }
    # The whole range, not the bottom half of it: at 0.6 Valhalla still takes the
    # gravel, so "tarmac only" used to come back on the same towpath as "gravel
    # heavy". Verified against valhalla1.openstreetmap.de across Richmond Park,
    # where 0.6 and 0.0 give the same 7.2 km and 1.0 gives a 7.9 km way round.
    avoid_rough = 1.0 - prefs.gravelPreference if allow_gravel else 0.9
    if bike_type == "ROAD":
        avoid_rough = max(avoid_rough, 0.7)
    if allow_trails and bike_type == "MOUNTAIN":
        avoid_rough = min(avoid_rough, 0.1)
    costing = {
        "bicycle_type": VALHALLA_BICYCLE_TYPE.get(bike_type, "Hybrid"),
        "use_roads": _unit(1 - quiet),
        "use_hills": _unit(prefs.hillTolerance),
        "avoid_bad_surfaces": _unit(avoid_rough),
    }
    if living_streets:
        costing["use_living_streets"] = _unit(0.5 + 0.4 * quiet)
    return costing


def _unit(value: float) -> float:
    return round(min(1.0, max(0.0, value)), 2)
