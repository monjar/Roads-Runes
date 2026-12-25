"""The place a rider means by a name, or the question to ask when it is not clear.

`app/routing/geocode.py` answers with one place or none, and a plan built on "none" went
somewhere else without saying so. Here there are three answers: this place; one of these;
or no such place. The last two are questions, and the plan waits for them.
"""

from __future__ import annotations

import difflib
import math
import re
import time
from dataclasses import dataclass, field
from typing import Any

import httpx

from app.core.config import Settings
from app.core.geo import haversine_m
from app.core.logging import get_logger
from app.pathfinder.state import Pin
from app.routing.geocode import FILLER, POINT_KEYS, TIMEOUT_SECONDS, USER_AGENT

log = get_logger(__name__)

MAX_OPTIONS = 4
CACHE_TTL_S = 24 * 3600.0
# A long day's ride away; further than that is another place of the same name.
REACH_KM = 160.0
# Two places of one name nearer to each other than this are one place mapped twice. A park
# or a street is mapped in pieces, some of them far apart.
SAME_PLACE_M = 400.0
SAME_GROUND_M = 2000.0
GROUND_KEYS = {"leisure", "highway", "place", "natural", "boundary", "landuse"}
# The nearest of several with the same name is the one meant when the next is this much further.
CLEARLY_NEARER = 2.5
AT_HAND_M = 1500.0
# What a place is called when its kind says more than its name: "Victoria station".
KIND_WORDS = {
    "station": {"station", "stop", "halt"},
    "pub": {"pub", "bar", "biergarten"},
    "cafe": {"cafe"},
    "park": {"park", "garden", "nature_reserve", "common"},
    "museum": {"museum", "gallery"},
    "church": {"place_of_worship", "church"},
    "bridge": {"bridge"},
    "school": {"school", "university", "college"},
}
SPELLED = {"café": "cafe", "gallery": "museum", "gardens": "park", "railway": "station", "tube": "station"}
# A road is somewhere to ride to only when nothing else has the name.
KEYS = POINT_KEYS | {"highway"}

_cache: dict[str, tuple[float, list[_Place]]] = {}


@dataclass(frozen=True)
class _Place:
    name: str
    latitude: float
    longitude: float
    key: str
    value: str
    around: str  # the street, district and town it is in
    where: str  # how to tell it from another of the same name
    away_m: float
    osm: str | None = None  # "W51260440"

    def pin(self, *, told_apart: bool = False) -> Pin:
        name = f"{self.name}, {self.where}" if told_apart and self.where else self.name
        return Pin(latitude=self.latitude, longitude=self.longitude, name=name[:120], osm=self.osm)


@dataclass
class Answer:
    place: Pin | None = None
    options: list[Pin] = field(default_factory=list)


def words(text: str) -> list[str]:
    plain = [SPELLED.get(w, w) for w in re.findall(r"[\w'’]+", text.lower())]
    return [w.replace("’", "'").removesuffix("'s") for w in plain if w not in FILLER]


def _same(a: str, b: str) -> bool:
    return a == b or (min(len(a), len(b)) > 3 and difflib.SequenceMatcher(None, a, b).ratio() >= 0.82)


def fit(said: str, place: _Place) -> float:
    """How well a place answers to what was said, 0 to 1.

    Every word said has to be the place's own name, its kind ("the Mayflower pub") or
    where it is ("Tate Modern museum London"); at least one must be its name.
    """
    asked, own, around = words(said), words(place.name), words(place.around)
    if not asked or not own:
        return 0.0
    if all(w in KIND_WORDS for w in asked):
        # "The station" names a kind and no name: one close by, whatever it is called, or
        # the rider has to say which.
        return 1.0 if place.away_m < 3000 and all(place.value in KIND_WORDS[w] for w in asked) else 0.0
    named = [w for w in asked if any(_same(w, o) for o in own)]
    if not named:
        return 0.0
    explained = 0.0
    for w in asked:
        if w in named:
            explained += 1.0
        elif place.value in KIND_WORDS.get(w, ()) or place.key == w or any(_same(w, a) for a in around):
            explained += 0.95
    # "Greenwich" is less well answered by "Greenwich Kitchen & Bar" than by Greenwich.
    spare = sum(1 for o in own if not any(_same(o, w) for w in asked))
    return explained / len(asked) - 0.08 * min(spare, 5) + (0.15 if _is_what_it_says(place, own) and not spare else 0.0)


def _is_what_it_says(place: _Place, own: list[str]) -> bool:
    """Brighton the city before the street, Windsor Castle the castle before the pub."""
    if (place.key, place.value) in {("place", "city"), ("place", "town"), ("place", "village")}:
        return True
    return any(place.value == w or place.value in KIND_WORDS.get(w, ()) for w in own)


def _one_place(a: _Place, b: _Place) -> bool:
    apart = haversine_m(a.latitude, a.longitude, b.latitude, b.longitude)
    ground = a.key in GROUND_KEYS and a.key == b.key and words(a.name) == words(b.name)
    return apart < (SAME_GROUND_M if ground else SAME_PLACE_M)


async def find(settings: Settings, said: str, near: tuple[float, float], transport: Any = None) -> Answer:
    phrase = " ".join(said.split()).strip(" ,.!?")[:80]
    if not settings.geocoding_enabled or len(phrase) < 2:
        return Answer()
    places = await _look_up(settings, phrase, near, transport)
    scored = sorted(((fit(phrase, p), p) for p in places), key=lambda s: (-round(s[0], 1), s[1].away_m))
    distinct: list[tuple[float, _Place]] = []
    for score, place in scored:
        if score >= max(0.5, scored[0][0] - 0.35) and not any(_one_place(place, o) for _, o in distinct):
            distinct.append((score, place))
    if not distinct:
        return Answer()
    best, first = distinct[0]
    rivals = [p for score, p in distinct[1:] if score >= best - 0.05]
    sure = best >= 0.85 and all(p.away_m > max(AT_HAND_M, CLEARLY_NEARER * first.away_m) for p in rivals)
    if sure or (best >= 0.85 and first.key == "place"):
        return Answer(place=first.pin())
    return Answer(options=[p.pin(told_apart=True) for _, p in distinct[:MAX_OPTIONS]])


async def _look_up(settings: Settings, phrase: str, near: tuple[float, float], transport: Any) -> list[_Place]:
    key = f"{phrase.lower()}|{near[0]:.1f},{near[1]:.1f}"
    hit = _cache.get(key)
    if hit and time.time() - hit[0] < CACHE_TTL_S:
        return hit[1]
    out: list[_Place] = []
    answered = False
    async with httpx.AsyncClient(
        timeout=TIMEOUT_SECONDS, headers={"User-Agent": USER_AGENT}, transport=transport
    ) as client:
        for service in (_photon, _nominatim):
            try:
                out += await service(client, settings, phrase, near)
                answered = True
            except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError) as exc:
                log.warning("place_lookup_failed", service=service.__name__, error=str(exc)[:120])
                continue
            if any(fit(phrase, p) >= 0.85 for p in out):
                break
    if answered:
        _cache[key] = (time.time(), out)
    return out


async def _photon(
    client: httpx.AsyncClient, settings: Settings, phrase: str, near: tuple[float, float]
) -> list[_Place]:
    answer = await client.get(settings.photon_url, params={"q": phrase, "limit": 15, "lat": near[0], "lon": near[1]})
    answer.raise_for_status()
    out = []
    for feature in answer.json().get("features", []):
        p = feature.get("properties", {})
        lon, lat = feature["geometry"]["coordinates"][:2]
        parts = [p.get(k) for k in ("street", "locality", "district", "city", "county", "state")]
        osm = _osm(p.get("osm_type"), p.get("osm_id"))
        out += _kept(p.get("name"), lat, lon, p.get("osm_key"), p.get("osm_value"), parts, near, osm)
    return out


async def _nominatim(
    client: httpx.AsyncClient, settings: Settings, phrase: str, near: tuple[float, float]
) -> list[_Place]:
    span = REACH_KM / 111.0
    box = f"{near[1] - span * 1.6},{near[0] + span},{near[1] + span * 1.6},{near[0] - span}"
    params = {"q": phrase, "format": "jsonv2", "limit": 10, "bounded": 1, "viewbox": box}
    answer = await client.get(settings.nominatim_url, params=params)
    answer.raise_for_status()
    rows = answer.json()
    out = []
    for row in rows if isinstance(rows, list) else []:
        parts = str(row.get("display_name", "")).split(", ")
        name = row.get("name") or parts[0]
        osm = _osm(row.get("osm_type"), row.get("osm_id"))
        out += _kept(name, row["lat"], row["lon"], row.get("category"), row.get("type"), parts[1:5], near, osm)
    return out


def _osm(kind: Any, number: Any) -> str | None:
    letter = str(kind or "")[:1].upper()
    return f"{letter}{number}" if letter in ("N", "W", "R") and str(number).isdigit() else None


def _kept(
    name: Any,
    lat: Any,
    lon: Any,
    key: Any,
    value: Any,
    parts: list[Any],
    near: tuple[float, float],
    osm: str | None = None,
) -> list[_Place]:
    away = haversine_m(*near, float(lat), float(lon))
    if not name or key not in KEYS or away > REACH_KM * 1000:
        return []
    around = [str(p) for p in parts if p and str(p) != name]
    where = ", ".join(dict.fromkeys(around[:2]))
    return [_Place(str(name), float(lat), float(lon), str(key), str(value or ""), " ".join(around), where, away, osm)]


async def outline(settings: Settings, osm: str | None, transport: Any = None) -> list[tuple[float, float]]:
    """The edge of a place as (lat, lon) points, or nothing when the map draws none."""
    if not settings.geocoding_enabled or not osm or osm[0] not in "WR":
        return []
    params = {"osm_ids": osm, "format": "jsonv2", "polygon_geojson": 1, "polygon_threshold": 0.0004}
    url = settings.nominatim_url.rsplit("/", 1)[0] + "/lookup"
    async with httpx.AsyncClient(
        timeout=TIMEOUT_SECONDS, headers={"User-Agent": USER_AGENT}, transport=transport
    ) as client:
        try:
            answer = await client.get(url, params=params)
            answer.raise_for_status()
            shape = answer.json()[0]["geojson"]
            pieces = shape["coordinates"] if shape["type"] == "MultiPolygon" else [shape["coordinates"]]
            if shape["type"] not in ("Polygon", "MultiPolygon"):
                return []
            # The largest piece: a park in two halves is ridden round in the bigger one.
            edge = max((piece[0] for piece in pieces), key=_extent)
        except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError) as exc:
            log.warning("place_edge_failed", error=str(exc)[:120])
            return []
    every = math.ceil(len(edge) / 80)
    return [(float(lat), float(lon)) for lon, lat in edge[::every]]


def _extent(ring: list[list[float]]) -> float:
    return abs(sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:], strict=False)))


def clear_cache() -> None:
    _cache.clear()
