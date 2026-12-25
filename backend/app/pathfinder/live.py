"""What the map is asked for only when a rider wants it: a station to finish at, a tap, a
toilet, a shop, and the line of a path or canal to ride along.

None of these are places in the game (no name, or no story), so they are never stored with
the ones that are. Overpass is a shared, public service: each question is small, kept for a
day, and given up on after a few seconds. Then the place search is asked for the same, which
knows fewer but is seldom busy at the same time. With no answer from either the rider is told.
"""

from __future__ import annotations

import asyncio
import math
import re
import time
import uuid
from collections.abc import Sequence
from typing import Any

import httpx

from app.core.config import Settings
from app.core.geo import haversine_m
from app.core.logging import get_logger
from app.discoveries.models import Discovery
from app.discoveries.osm_import import BBox, _fetcher
from app.pathfinder.shape import Point
from app.routing.geocode import TIMEOUT_SECONDS, USER_AGENT

log = get_logger(__name__)

PATIENCE_S = 9.0
KEPT_S = 24 * 3600.0
REACH_M = 15_000.0
ASKED = {
    "STATION": 'node[railway~"^(station|halt)$"][name]',
    "WATER": 'node[amenity=drinking_water][access!~"^(private|no)$"]',
    "TOILETS": 'nwr[amenity=toilets][access!~"^(private|customers|no)$"]',
    "SHOP": 'nwr[shop~"^(supermarket|convenience)$"][name]',
    # Kept, but only some of them: asked for when those are not enough.
    "PUB": 'nwr[amenity~"^(pub|bar|biergarten)$"][name]',
    "CAFE": "nwr[amenity=cafe][name]",
    "FOOD": 'nwr[amenity~"^(restaurant|fast_food|food_court)$"][name]',
    "BAKERY": "nwr[shop=bakery][name]",
    "ICE_CREAM": "nwr[amenity=ice_cream][name]",
    "BIKE_SHOP": "nwr[shop=bicycle][name]",
    "VIEWPOINT": "nwr[tourism=viewpoint][name]",
    "CULTURAL": 'nwr[tourism~"^(museum|gallery)$"][name]',
}
# The same in the words the place search has for kinds of places.
SEARCHED = {
    "STATION": "railway station", "WATER": "drinking water", "TOILETS": "toilets", "SHOP": "convenience store",
    "PUB": "pub", "CAFE": "cafe", "FOOD": "restaurant", "BAKERY": "bakery", "ICE_CREAM": "ice cream",
    "BIKE_SHOP": "bicycle shop", "VIEWPOINT": "viewpoint", "CULTURAL": "museum",
}  # fmt: skip
SEARCH_LIMIT = 40
SEARCH_EVERY_S = 1.0  # what the place search asks of everybody
REST_S = 60.0  # how long a map server that would not answer is left alone
CLOSED_TO = {"private", "customers", "no"}
UNNAMED = {"WATER": "Drinking water", "TOILETS": "Toilets"}
# Two ends of a line's pieces this near to each other are joined.
JOIN_M = 250.0

_kept: dict[tuple[Any, ...], tuple[float, Any]] = {}
# The places given out, by id: they are in no table to be read back from.
_given: dict[uuid.UUID, Discovery] = {}
_resting_until = 0.0
_searched_at = 0.0


def box(middle: Point, reach_m: float) -> BBox:
    """Around a point, to a hundredth of a degree so that the same question is asked again."""
    lat = reach_m / 111_000
    lon = lat / max(0.2, math.cos(math.radians(middle[0])))
    low = (math.floor((middle[0] - lat) * 50) / 50, math.floor((middle[1] - lon) * 50) / 50)
    high = (math.ceil((middle[0] + lat) * 50) / 50, math.ceil((middle[1] + lon) * 50) / 50)
    return (round(low[0], 2), round(low[1], 2), round(high[0], 2), round(high[1], 2))


async def _ask(settings: Settings, key: tuple[Any, ...], where: BBox, query: str) -> list[dict[str, Any]] | None:
    """The map's answer, or None when it gave none in time."""
    if not settings.poi_import_enabled:
        return None
    hit = _kept.get(key)
    if hit and time.time() - hit[0] < KEPT_S:
        return hit[1]
    global _resting_until
    if time.time() < _resting_until:
        return None
    try:
        found = await asyncio.wait_for(_fetcher(settings, lambda _: query)(where), PATIENCE_S)
    except (TimeoutError, RuntimeError) as exc:
        log.warning("live_lookup_failed", what=str(key[0]), error=str(exc)[:120] or type(exc).__name__)
        _resting_until = time.time() + REST_S
        return None
    if len(_kept) > 400:
        _kept.clear()
    _kept[key] = (time.time(), found)
    return found


async def _search(settings: Settings, kind: str, where: BBox) -> list[dict[str, Any]] | None:
    """The same question put to the place search, its answer in the map's own form."""
    global _searched_at
    if not settings.geocoding_enabled:
        return None
    hit = _kept.get(("search", kind, where))
    if hit and time.time() - hit[0] < KEPT_S:
        return hit[1]
    wait = _searched_at + SEARCH_EVERY_S - time.time()
    _searched_at = time.time() + max(0.0, wait)
    await asyncio.sleep(max(0.0, wait))
    south, west, north, east = where
    params: dict[str, Any] = {
        "q": f"[{SEARCHED[kind]}]", "format": "jsonv2", "limit": SEARCH_LIMIT, "extratags": 1,
        "bounded": 1, "viewbox": f"{west},{north},{east},{south}",
    }  # fmt: skip
    try:
        async with httpx.AsyncClient(timeout=TIMEOUT_SECONDS, headers={"User-Agent": USER_AGENT}) as client:
            answer = await client.get(settings.nominatim_url, params=params)
            answer.raise_for_status()
            found = [_as_mapped(r) for r in answer.json()]
    except (httpx.HTTPError, ValueError, KeyError, TypeError, AttributeError) as exc:
        log.warning("live_search_failed", what=kind, error=str(exc)[:120] or type(exc).__name__)
        return None
    found = [r for r in found if r["tags"].get("access") not in CLOSED_TO]
    _kept[("search", kind, where)] = (time.time(), found)
    return found


def _as_mapped(row: dict[str, Any]) -> dict[str, Any]:
    tags = {**(row.get("extratags") or {}), str(row["category"]): str(row["type"]), "name": row.get("name") or ""}
    return {"type": row["osm_type"], "id": row["osm_id"], "lat": row["lat"], "lon": row["lon"], "tags": tags}


async def places(settings: Settings, kind: str, middle: Point, reach_m: float) -> list[Discovery] | None:
    if not settings.poi_import_enabled:
        return []  # a server that keeps to the places it has
    where = box(middle, min(reach_m, REACH_M))
    south, west, north, east = where
    query = f"[out:json][timeout:8][bbox:{south},{west},{north},{east}];{ASKED[kind]};out center tags 1500;"
    rows = await _ask(settings, (kind, where), where, query)
    if rows is None:
        rows = await _search(settings, kind, where)
    if rows is None:
        return None
    out = []
    for row in rows:
        at = row if "lat" in row else row.get("center") or {}
        if "lat" not in at:
            continue
        tags = row.get("tags") or {}
        name = str(tags.get("name") or UNNAMED.get(kind, "")).strip()[:160]
        if not name:
            continue
        if kind == "STATION" and "station" not in name.lower():
            name = f"{name} station"
        ref = uuid.uuid5(uuid.NAMESPACE_URL, f"osm:{row.get('type')}:{row.get('id')}")
        place = _given.get(ref) or Discovery(
            id=ref, name=name, category=kind, latitude=float(at["lat"]), longitude=float(at["lon"]), tags=tags
        )
        out.append(place)
    if len(_given) > 5000:
        _given.clear()
    _given.update({p.id: p for p in out})
    return sorted(out, key=lambda p: haversine_m(*middle, p.latitude, p.longitude))


def recalled(ids: Sequence[uuid.UUID]) -> list[Discovery]:
    return [_given[i] for i in ids if i in _given]


async def line(settings: Settings, name: str, middle: Point, reach_m: float) -> tuple[list[Point], bool] | None:
    """Where a named path, canal or river runs near here, as one line, and whether it is
    water. An empty line when the map has none of that name, None when it did not answer."""
    where = box(middle, min(reach_m, REACH_M))
    south, west, north, east = where
    said = re.sub(r"[^\w ]", ".?", " ".join(name.split()))[:60]
    said = re.sub(r"^(the|river) ", "", said, flags=re.IGNORECASE)
    named = f'[name~"^(the )?(river )?{said}$",i]'
    query = (
        f"[out:json][timeout:8][bbox:{south},{west},{north},{east}];"
        f'(way[highway]{named};rel[route~"^(bicycle|foot|hiking|mtb)$"]{named};'
        f'rel[route=bicycle][ref~"^{said}$",i];way[waterway~"^(river|canal)$"]{named};);'
        f"out geom({south},{west},{north},{east}) 400;"
    )
    rows = await _ask(settings, ("line", said.lower(), where), where, query)
    if rows is None:
        return None
    dry, wet = [], []
    for row in rows:
        water = "waterway" in (row.get("tags") or {})
        for part in [row, *(m for m in row.get("members") or [] if m.get("type") == "way")]:
            points = [(p["lat"], p["lon"]) for p in part.get("geometry") or [] if p]
            if len(points) > 1:
                (wet if water else dry).append(points)
    # A path is somewhere to ride and a river is not: the path beside it is the better line.
    best = longest(dry, middle)
    if _length(best) >= 1500 or not wet:
        return best, False
    return longest(wet, middle), True


def longest(pieces: list[list[Point]], near: Point) -> list[Point]:
    """The pieces of a line put end to end, and of what that makes the longest, nearest one."""
    left, chains = [p for p in pieces if len(p) > 1], []
    while left:
        chain = list(left.pop(0))
        joined = True
        while joined and left:
            joined = False
            for at_end in (True, False):
                tip = chain[-1] if at_end else chain[0]
                gaps = [
                    (haversine_m(*tip, *(piece[-1] if back else piece[0])), i, back)
                    for i, piece in enumerate(left)
                    for back in (False, True)
                ]
                gap, i, back = min(gaps, default=(math.inf, 0, False))
                if gap <= JOIN_M:
                    piece = left.pop(i)
                    piece = piece[::-1] if back else piece
                    chain = [*chain, *piece] if at_end else [*piece[::-1], *chain]
                    joined = True
                    break
        chains.append(chain)
    if not chains:
        return []
    return max(chains, key=lambda c: _length(c) - 0.5 * min(haversine_m(*near, *p) for p in c))


def _length(points: Sequence[Point]) -> float:
    return sum(haversine_m(*a, *b) for a, b in zip(points, points[1:], strict=False))


def clear() -> None:
    global _resting_until
    _resting_until = 0.0
    _kept.clear()
    _given.clear()
