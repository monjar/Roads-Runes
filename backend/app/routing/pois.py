"""POI corridor search along a route (spec §32). The candidate list comes
from PostGIS (`ST_DWithin` on a buffered linestring in production, bbox in
tests); the per-candidate route position / detour maths is in-memory."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any

from app.core.geo import haversine_m


@dataclass
class POIOnRoute:
    discovery_id: str
    name: str
    category: str
    latitude: float
    longitude: float
    route_position_m: float
    detour_m: float
    detour_s: int
    eta_s: int
    relevance: float
    # Asked for by name ("with about 5 pubs"), rather than found along the way.
    requested: bool = False

    def to_dict(self) -> dict[str, Any]:
        return {
            "discoveryId": self.discovery_id,
            "name": self.name,
            "category": self.category,
            "latitude": self.latitude,
            "longitude": self.longitude,
            "routePositionMeters": round(self.route_position_m),
            "detourMeters": round(self.detour_m),
            "detourSeconds": self.detour_s,
            "estimatedArrivalSeconds": self.eta_s,
            "relevance": round(self.relevance, 2),
            "requested": self.requested,
        }


def cumulative_distances(coords: list[list[float]]) -> list[float]:
    out = [0.0]
    for a, b in zip(coords, coords[1:], strict=False):
        out.append(out[-1] + haversine_m(a[1], a[0], b[1], b[0]))
    return out


def attach_pois(
    coords: list[list[float]],
    candidates: list[Any],
    *,
    corridor_m: float = 400.0,
    speed_mps: float = 4.5,
    preferred_category: str | None = None,
    preferred_position: float | None = None,
    max_pois: int = 8,
    stride: int = 3,
    required_ids: set[str] | None = None,
) -> list[POIOnRoute]:
    """`candidates` need .id .name .category .latitude .longitude attributes.

    `required_ids` are stops the rider asked for by name; they are kept whatever
    their detour, because dropping one would break a promise. What is kept comes back in
    the order it is reached.
    """
    if len(coords) < 2:
        return []
    cumulative = cumulative_distances(coords)
    total = cumulative[-1] or 1.0
    results: list[POIOnRoute] = []
    required = required_ids or set()
    looked = coords[::stride]
    margin = corridor_m / 110_000
    south, north = min(c[1] for c in coords) - margin, max(c[1] for c in coords) + margin
    west, east = min(c[0] for c in coords), max(c[0] for c in coords)
    for poi in candidates:
        is_required = str(poi.id) in required
        lat, lon, scale = poi.latitude, poi.longitude, math.cos(math.radians(poi.latitude))
        if not is_required and not (
            south <= lat <= north
            and west - corridor_m / (111_000 * scale) <= lon <= east + corridor_m / (111_000 * scale)
        ):
            continue  # nowhere near any of it
        # Flat arithmetic finds the nearest point; how far it is, is measured properly.
        near = [((c[0] - lon) * scale) ** 2 + (c[1] - lat) ** 2 for c in looked]
        best_i = near.index(min(near)) * stride
        best_d = haversine_m(lat, lon, coords[best_i][1], coords[best_i][0])
        if best_d > corridor_m and not is_required:
            continue
        position = cumulative[best_i]
        detour = best_d * 2
        relevance = 1.0 if is_required else 0.5
        if not is_required and preferred_category and poi.category == preferred_category:
            relevance += 0.4
            if preferred_position is not None:
                relevance += 0.3 * (1 - abs(position / total - preferred_position))
        if not is_required:
            # How far off the line it sits only matters for stops nobody asked for.
            relevance -= best_d / corridor_m * 0.2
        results.append(
            POIOnRoute(
                discovery_id=str(poi.id),
                name=poi.name,
                category=poi.category,
                latitude=poi.latitude,
                longitude=poi.longitude,
                route_position_m=position,
                detour_m=detour,
                detour_s=int(detour / speed_mps),
                eta_s=int(position / speed_mps),
                relevance=max(0.0, min(1.0, relevance)),
                requested=is_required,
            )
        )
    results.sort(key=lambda p: (-p.relevance, p.route_position_m))
    # A stop the rider asked for is never crowded out by one they did not.
    kept = [p for p in results if p.requested]
    for poi in results:
        if len(kept) >= max_pois:
            break
        if not poi.requested and not any(_one_place(poi, other) for other in kept):
            kept.append(poi)
    return sorted(kept, key=lambda p: p.route_position_m)


def _one_place(a: POIOnRoute, b: POIOnRoute) -> bool:
    """The map often has a memorial twice: as a point, and as the ground it stands on."""
    return a.name == b.name and haversine_m(a.latitude, a.longitude, b.latitude, b.longitude) < 150
