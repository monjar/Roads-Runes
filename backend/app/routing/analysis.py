"""Route analysis: elevation statistics, climbs, surface composition (spec §27, §29)."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from app.core.geo import haversine_m

SURFACE_BUCKETS = {
    "paved": {
        "paved",
        "asphalt",
        "concrete",
        "paving_stones",
        "sett",
        "cobblestone",
        "concrete:plates",
        "concrete:lanes",
        "wood",
        "metal",
    },
    "gravel": {
        "gravel",
        "fine_gravel",
        "compacted",
        "pebblestone",
        "unpaved",
        "unhewn_cobblestone",
    },
    "trail": {"dirt", "ground", "earth", "grass", "mud", "sand", "woodchips", "rock", "path"},
}

TRAFFIC_BY_ROAD_CLASS = {
    "motorway": 1.0,
    "trunk": 1.0,
    "primary": 0.85,
    "secondary": 0.6,
    "tertiary": 0.4,
    "unclassified": 0.25,
    "residential": 0.2,
    "living_street": 0.1,
    "service": 0.15,
    "road": 0.4,
    "track": 0.0,
    "path": 0.0,
    "cycleway": 0.0,
    "footway": 0.0,
    "pedestrian": 0.05,
    "bridleway": 0.0,
    "steps": 0.0,
    "other": 0.3,
}


@dataclass
class Climb:
    start_meters: float
    length_meters: float
    gain_meters: float
    average_gradient_percent: float

    def to_dict(self) -> dict[str, Any]:
        return {
            "startMeters": round(self.start_meters),
            "lengthMeters": round(self.length_meters),
            "gainMeters": round(self.gain_meters, 1),
            "averageGradientPercent": round(self.average_gradient_percent, 1),
        }


@dataclass
class ElevationStats:
    total_ascent: float = 0.0
    total_descent: float = 0.0
    highest_point: float = 0.0
    lowest_point: float = 0.0
    max_gradient_percent: float = 0.0
    average_climb_gradient_percent: float = 0.0
    longest_climb: Climb | None = None
    climbs: list[Climb] = field(default_factory=list)
    samples: list[dict[str, float]] = field(default_factory=list)


def elevation_samples_from_coordinates(coords: list[list[float]], step_m: float = 100.0) -> list[dict[str, float]]:
    """Resample [[lon, lat, ele], ...] into {distanceMeters, elevationMeters} every `step_m`."""
    if not coords or len(coords[0]) < 3:
        return []
    samples: list[dict[str, float]] = [{"distanceMeters": 0.0, "elevationMeters": float(coords[0][2])}]
    cumulative = 0.0
    next_mark = step_m
    for prev, cur in zip(coords, coords[1:], strict=False):
        seg = haversine_m(prev[1], prev[0], cur[1], cur[0])
        start = cumulative
        cumulative += seg
        while next_mark <= cumulative and seg > 0:
            t = (next_mark - start) / seg
            ele = float(prev[2]) + (float(cur[2]) - float(prev[2])) * t
            samples.append({"distanceMeters": round(next_mark, 1), "elevationMeters": round(ele, 1)})
            next_mark += step_m
    if samples[-1]["distanceMeters"] < cumulative:
        samples.append({"distanceMeters": round(cumulative, 1), "elevationMeters": float(coords[-1][2])})
    return samples


def smooth(samples: list[dict[str, float]], window: int = 3) -> list[dict[str, float]]:
    if len(samples) < window:
        return samples
    out = []
    half = window // 2
    for i in range(len(samples)):
        lo, hi = max(0, i - half), min(len(samples), i + half + 1)
        avg = sum(s["elevationMeters"] for s in samples[lo:hi]) / (hi - lo)
        out.append({"distanceMeters": samples[i]["distanceMeters"], "elevationMeters": round(avg, 1)})
    return out


def analyse_elevation(
    samples: list[dict[str, float]],
    min_climb_gain_m: float = 30.0,
    min_climb_gradient: float = 2.0,
    hysteresis_m: float = 3.0,
) -> ElevationStats:
    stats = ElevationStats(samples=samples)
    if len(samples) < 2:
        if samples:
            stats.highest_point = stats.lowest_point = samples[0]["elevationMeters"]
        return stats
    sm = smooth(samples)
    elevations = [s["elevationMeters"] for s in sm]
    distances = [s["distanceMeters"] for s in sm]
    stats.highest_point = max(elevations)
    stats.lowest_point = min(elevations)

    # Ascent/descent with hysteresis to ignore GPS/DEM noise.
    anchor = elevations[0]
    for ele in elevations[1:]:
        delta = ele - anchor
        if delta >= hysteresis_m:
            stats.total_ascent += delta
            anchor = ele
        elif delta <= -hysteresis_m:
            stats.total_descent += -delta
            anchor = ele

    # Max gradient over 100 m windows.
    for i in range(1, len(sm)):
        dd = distances[i] - distances[i - 1]
        if dd > 0:
            grad = (elevations[i] - elevations[i - 1]) / dd * 100
            stats.max_gradient_percent = max(stats.max_gradient_percent, grad)

    # Climb detection: contiguous rising stretches allowing short dips.
    climbs: list[Climb] = []
    i = 0
    n = len(sm)
    while i < n - 1:
        if elevations[i + 1] > elevations[i]:
            start = i
            j = i + 1
            peak = j
            while j < n - 1:
                if elevations[j + 1] >= elevations[peak]:
                    peak = j + 1
                elif elevations[peak] - elevations[j + 1] > 15:  # sustained descent ends the climb
                    break
                j += 1
            gain = elevations[peak] - elevations[start]
            length = distances[peak] - distances[start]
            if length > 0 and gain >= min_climb_gain_m and (gain / length * 100) >= min_climb_gradient:
                climbs.append(Climb(distances[start], length, gain, gain / length * 100))
            i = max(peak, i + 1)
        else:
            i += 1
    stats.climbs = climbs
    if climbs:
        stats.longest_climb = max(climbs, key=lambda c: c.length_meters)
        stats.average_climb_gradient_percent = sum(c.average_gradient_percent for c in climbs) / len(climbs)
    stats.total_ascent = round(stats.total_ascent, 1)
    stats.total_descent = round(stats.total_descent, 1)
    stats.max_gradient_percent = round(stats.max_gradient_percent, 1)
    stats.average_climb_gradient_percent = round(stats.average_climb_gradient_percent, 1)
    return stats


def _bucket(value: str | None) -> str:
    if not value or value == "missing":
        return "unknown"
    for bucket, values in SURFACE_BUCKETS.items():
        if value in values:
            return bucket
    if value.startswith("paved") or value.startswith("asphalt"):
        return "paved"
    return "unknown"


def _segment_lengths(coords: list[list[float]]) -> list[float]:
    return [haversine_m(a[1], a[0], b[1], b[0]) for a, b in zip(coords, coords[1:], strict=False)]


def _detail_fractions(coords: list[list[float]], detail: list[list[Any]], mapper) -> dict[str, float]:
    """GraphHopper `details` are [[fromIndex, toIndex, value], ...] over coordinate indices."""
    lengths = _segment_lengths(coords)
    total = sum(lengths) or 1.0
    acc: dict[str, float] = {}
    for entry in detail:
        start, end, value = int(entry[0]), int(entry[1]), entry[2]
        seg = sum(lengths[start:end])
        key = mapper(value)
        acc[key] = acc.get(key, 0.0) + seg
    return {k: round(v / total, 3) for k, v in acc.items()}


OFF_ROAD_CLASSES = ("track", "bridleway", "path")


def surface_kinds(
    coords: list[list[float]], surface_detail: list[list[Any]] | None, roads: list[list[Any]] | None = None
) -> list[str]:
    """What each segment is ridden on. A track or path nobody has written a surface down
    for is a trail: it is seldom tarmac, and the router's weights say the same."""
    kinds = _spread(surface_detail, max(0, len(coords) - 1))
    ways = _spread(roads, len(kinds))
    out = []
    for value, way in zip(kinds, ways, strict=True):
        bucket = "unknown" if value is None else _bucket(value)
        out.append("trail" if bucket == "unknown" and str(way).lower() in OFF_ROAD_CLASSES else bucket)
    return out


def surface_composition(
    coords: list[list[float]], surface_detail: list[list[Any]] | None, roads: list[list[Any]] | None = None
) -> dict[str, float]:
    base = {"paved": 0.0, "gravel": 0.0, "trail": 0.0, "unknown": 1.0}
    if not surface_detail or len(coords) < 2:
        return base
    lengths = _segment_lengths(coords)
    total = sum(lengths) or 1.0
    base["unknown"] = 0.0
    for kind, length in zip(surface_kinds(coords, surface_detail, roads), lengths, strict=True):
        base[kind] = base.get(kind, 0.0) + length / total
    return {k: round(v, 3) for k, v in base.items()}


# `cycle_lane` in an engine's details: a painted lane, and a track with a kerb of its own.
PAINTED_LANE = 1
TRACK_BESIDE_ROAD = 2


def _spread(detail: list[list[Any]] | None, segments: int) -> list[Any]:
    """A detail's value for each segment, None where it says nothing."""
    out: list[Any] = [None] * segments
    for start, end, value in detail or []:
        for index in range(max(0, int(start)), min(segments, int(end))):
            out[index] = value
    return out


def cycleway_fraction(
    coords: list[list[float]],
    road_class_detail: list[list[Any]] | None,
    bike_network_detail: list[list[Any]] | None,
    cycle_lane_detail: list[list[Any]] | None = None,
) -> float:
    """The share ridden on cycleways, signed cycle routes and cycle lanes."""
    if len(coords) < 2:
        return 0.0
    lengths = _segment_lengths(coords)
    roads, networks, lanes = (
        _spread(detail, len(lengths)) for detail in (road_class_detail, bike_network_detail, cycle_lane_detail)
    )
    on_one = sum(
        length
        for length, road, network, lane in zip(lengths, roads, networks, lanes, strict=True)
        if road == "cycleway" or (network and network != "missing") or lane
    )
    return round(min(1.0, on_one / (sum(lengths) or 1.0)), 3)


def traffic_exposure(
    coords: list[list[float]],
    road_class_detail: list[list[Any]] | None,
    cycle_lane_detail: list[list[Any]] | None = None,
) -> float:
    """0 = no traffic (paths/cycleways), 1 = all on major roads."""
    if not road_class_detail or len(coords) < 2:
        return 0.35
    lengths = _segment_lengths(coords)
    weighted = 0.0
    for length, road, lane in zip(
        lengths, _spread(road_class_detail, len(lengths)), _spread(cycle_lane_detail, len(lengths)), strict=True
    ):
        if road is None:
            continue
        exposure = TRAFFIC_BY_ROAD_CLASS.get(str(road), 0.3)
        weighted += length * (min(exposure, 0.1) if lane == TRACK_BESIDE_ROAD else exposure)
    return round(weighted / (sum(lengths) or 1.0), 3)


def bounding_box(coords: list[list[float]]) -> tuple[float, float, float, float]:
    lats = [c[1] for c in coords]
    lons = [c[0] for c in coords]
    return min(lats), min(lons), max(lats), max(lons)
