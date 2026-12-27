"""Ride requests that name a place and a number of stops.

The case that prompted this: "a biker ride in notting hill with about 5 pubs"
used to parse to nothing but "pubs", so the ride stayed at the rider's door.
"""

from __future__ import annotations

import uuid

import httpx
import pytest

from app.core.geo import bearing_deg, destination_point, haversine_m
from app.core.schemas import Coordinate
from app.db.session import get_session_factory
from app.discoveries.models import Discovery
from app.routing import geocode, service
from app.routing.models import Route
from app.routing.preferences import RoutePreferences
from tests.conftest import comfortable_with

NOTTING_HILL = (51.5109, -0.2055)
HOME = (51.4906, -0.0316)  # Rotherhithe, ~11 km away


async def test_the_geocoder_ignores_answers_that_are_not_places(settings, monkeypatch):
    """A loose phrase must not turn into a shop or a street."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    def handler(request: httpx.Request) -> httpx.Response:
        if "photon" in str(request.url):
            return httpx.Response(
                200,
                json={
                    "features": [
                        {
                            "properties": {"name": "Quiet Street Cafe", "osm_key": "amenity", "osm_value": "cafe"},
                            "geometry": {"coordinates": [-0.02, 51.49]},
                        }
                    ]
                },
            )
        return httpx.Response(
            200, json=[{"lat": "51.49", "lon": "-0.02", "name": "Quiet Street", "category": "highway"}]
        )

    assert await geocode.resolve(settings, "quiet", *HOME, transport=httpx.MockTransport(handler)) is None


async def test_the_place_is_the_one_near_the_rider(settings, monkeypatch):
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()
    calls: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(str(request.url))
        # Photon offers Notting Hill, Melbourne first; it is 16,000 km away.
        return httpx.Response(
            200,
            json={
                "features": [
                    {
                        "properties": {"name": "Notting Hill", "osm_key": "place", "osm_value": "suburb"},
                        "geometry": {"coordinates": [145.13, -37.90]},
                    },
                    {
                        "properties": {"name": "Notting Hill", "osm_key": "place", "osm_value": "suburb"},
                        "geometry": {"coordinates": [-0.2055, 51.5109]},
                    },
                ]
            },
        )

    area = await geocode.resolve(settings, "notting hill", *HOME, transport=httpx.MockTransport(handler))
    assert area is not None
    assert (area.name, round(area.latitude, 3)) == ("Notting Hill", 51.511)

    # Asked once; the answer is cached.
    await geocode.resolve(settings, "notting hill", *HOME, transport=httpx.MockTransport(handler))
    assert len(calls) == 1


async def test_nominatim_answers_when_photon_is_down(settings, monkeypatch):
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    def handler(request: httpx.Request) -> httpx.Response:
        if "photon" in str(request.url):
            return httpx.Response(503, text="down")
        return httpx.Response(200, json=[{"lat": "51.5109", "lon": "-0.2055", "name": "Notting Hill"}])

    area = await geocode.resolve(settings, "notting hill", *HOME, transport=httpx.MockTransport(handler))
    assert area is not None and area.name == "Notting Hill"


async def test_a_phrase_that_is_not_a_place_resolves_to_nothing(settings, monkeypatch):
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    def handler(request: httpx.Request) -> httpx.Response:
        if "photon" in str(request.url):
            return httpx.Response(200, json={"features": []})
        return httpx.Response(200, json=[])

    assert await geocode.resolve(settings, "the scenic bit", *HOME, transport=httpx.MockTransport(handler)) is None


async def seed_pubs(centre: tuple[float, float], count: int = 8, radius_m: float = 3500) -> None:
    """Pubs spread around the compass, so a loop can thread them."""
    async with get_session_factory()() as db:
        for i in range(count):
            lat, lon = destination_point(centre[0], centre[1], i * (360 / count), radius_m)
            db.add(
                Discovery(
                    name=f"The Test Arms {i}",
                    category="PUB",
                    latitude=lat,
                    longitude=lon,
                    source="OSM",
                    osm_id=f"n{uuid.uuid4().int % 10**9}",
                    tags={"amenity": "pub"},
                    moderation_status="APPROVED",
                    cycling_accessible=True,
                )
            )
        await db.commit()


@pytest.mark.anyio
@pytest.mark.parametrize("shapes", [True, False], ids=["route_shapes", "as_0_9_1"])
async def test_a_ride_in_a_named_place_goes_there_with_the_stops_asked_for(
    explorer_client, settings, monkeypatch, shapes
):
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    if not shapes:
        monkeypatch.setattr(settings, "feature_flags", "!route_shapes")
    geocode.clear_cache()
    await seed_pubs(NOTTING_HILL)
    await comfortable_with(explorer_client, 25)

    async def resolve(_settings, query, lat, lon, transport=None, kind="area"):
        assert query == "notting hill"
        return geocode.Area("Notting Hill", *NOTTING_HILL)

    monkeypatch.setattr(geocode, "resolve", resolve)

    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "loop": True,
            "request": "a biker ride in notting hill with about 5 pubs",
        },
    )
    assert r.status_code == 200, r.text
    body = r.json()
    parsed = body["parsedRequest"]

    assert parsed["area"]["name"] == "Notting Hill"
    assert parsed["startsAt"]["latitude"] == pytest.approx(NOTTING_HILL[0])
    assert len(parsed["stops"]) == 5
    assert parsed["poi"]["count"] == 5

    asked = {stop["name"] for stop in parsed["stops"]}

    def carried(route: dict) -> set[str]:
        return {poi["name"] for poi in route["pois"] if poi.get("requested")}

    carrying = [r for r in body["alternatives"] if carried(r)]
    assert carrying, "no alternative honoured the request"
    if shapes:
        # As asked carries every pub, on the line; the plain card (Direct, renamed on a
        # loop for what it is) the nearer half of them; and "Other stops" a different
        # set, none of the first card's (0.9.2).
        by_label = {route["label"]: route for route in body["alternatives"]}
        assert "Direct" not in by_label
        plain = next(route for label, route in by_label.items() if label not in ("As asked", "Other stops"))
        assert carried(by_label["As asked"]) == asked
        assert carried(plain) < asked
        if "Other stops" in by_label:
            assert carried(by_label["Other stops"]) and not carried(by_label["Other stops"]) & asked
        carrying = [by_label["As asked"]]
    else:
        # One card is the honest cheap one: straight there, none of the stops. The rest
        # carry every pub the rider asked for, on the line rather than near it.
        for route in carrying:
            assert carried(route) == asked

    # The ride is in Notting Hill, not at the rider's door.
    for route in body["alternatives"]:
        longitude, latitude = route["coordinates"][0][:2]
        assert abs(latitude - NOTTING_HILL[0]) < 0.05
        assert abs(longitude - NOTTING_HILL[1]) < 0.05
    for route in carrying:
        longitude, latitude = route["coordinates"][0][:2]
        assert abs(latitude - NOTTING_HILL[0]) < 0.05
        assert abs(longitude - NOTTING_HILL[1]) < 0.05
        # Every requested pub is on the line.
        for stop in parsed["stops"]:
            assert any(
                abs(c[1] - stop["latitude"]) < 0.01 and abs(c[0] - stop["longitude"]) < 0.01
                for c in route["coordinates"]
            ), f"{stop['name']} is not on the {route['label']} route"


@pytest.mark.anyio
async def test_a_request_without_a_place_still_starts_where_the_rider_is(explorer_client, settings, monkeypatch):
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()
    r = await explorer_client.post(
        "/routes/generate",
        json={"origin": {"latitude": HOME[0], "longitude": HOME[1]}, "loop": True, "request": "a quiet 20 km loop"},
    )
    assert r.status_code == 200, r.text
    assert r.json()["parsedRequest"].get("startsAt") is None
    longitude, latitude = r.json()["alternatives"][0]["coordinates"][0][:2]
    assert abs(latitude - HOME[0]) < 0.02


TOWER_BRIDGE = (51.5055, -0.0754)  # ~3.5 km from HOME


async def seed_cafes_on_the_way(start: tuple[float, float], end: tuple[float, float], count: int = 6) -> None:
    """Cafés strung along the line from A to B, a little off it on alternate sides."""
    async with get_session_factory()() as db:
        for i in range(count):
            along = (i + 0.5) / count
            lat = start[0] + (end[0] - start[0]) * along
            lon = start[1] + (end[1] - start[1]) * along
            lat, lon = destination_point(lat, lon, 90 if i % 2 else 270, 150)
            db.add(
                Discovery(
                    name=f"Test Coffee {i}",
                    category="CAFE",
                    latitude=lat,
                    longitude=lon,
                    source="OSM",
                    osm_id=f"n{uuid.uuid4().int % 10**9}",
                    tags={"amenity": "cafe"},
                    moderation_status="APPROVED",
                    cycling_accessible=True,
                )
            )
        await db.commit()


@pytest.mark.anyio
async def test_a_ride_to_a_place_still_goes_through_the_stops_asked_for(explorer_client):
    """The rider searched for a place, then asked for cafés on the way there.

    A destination used to cancel the stops outright, so the typed request changed
    nothing and the same route came back.
    """
    await seed_cafes_on_the_way(HOME, TOWER_BRIDGE)

    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "destination": {"latitude": TOWER_BRIDGE[0], "longitude": TOWER_BRIDGE[1]},
            "request": "I want the ride to be through 3 top cafes or cultural",
        },
    )
    assert r.status_code == 200, r.text
    body = r.json()
    parsed = body["parsedRequest"]
    assert parsed["poi"]["count"] == 3
    assert parsed.get("area") is None
    assert len(parsed["stops"]) == 3

    # The stops are in the order they will be reached, not scattered back and forth.
    distances = [haversine_m(HOME[0], HOME[1], stop["latitude"], stop["longitude"]) for stop in parsed["stops"]]
    assert distances == sorted(distances)

    carrying = [r for r in body["alternatives"] if any(poi.get("requested") for poi in r["pois"])]
    assert carrying, "no alternative honoured the request"
    for route in carrying:
        requested = [poi for poi in route["pois"] if poi.get("requested")]
        assert {poi["name"] for poi in requested} == {stop["name"] for stop in parsed["stops"]}
        for stop in parsed["stops"]:
            assert any(
                abs(c[1] - stop["latitude"]) < 0.005 and abs(c[0] - stop["longitude"]) < 0.005
                for c in route["coordinates"]
            ), f"{stop['name']} is not on the {route['label']} route"
    # Every card, stops or not, still ends at the place the rider picked.
    for route in body["alternatives"]:
        longitude, latitude = route["coordinates"][-1][:2]
        assert abs(latitude - TOWER_BRIDGE[0]) < 0.01 and abs(longitude - TOWER_BRIDGE[1]) < 0.01


@pytest.mark.anyio
async def test_the_stops_are_shared_between_the_kinds_asked_for(explorer_client):
    """ "2 cafés or museums" is one of each, not two of whichever happens to sit
    nearest the line — the sculptures on a riverside path win that every time."""
    bearing = bearing_deg(HOME[0], HOME[1], TOWER_BRIDGE[0], TOWER_BRIDGE[1])
    async with get_session_factory()() as db:
        for name, category, along, offset in (
            ("Near Cafe", "CAFE", 0.25, 120),
            ("Near Museum", "CULTURAL", 0.25, 50),
            ("Far Cafe", "CAFE", 0.75, 400),
            ("Line Museum", "CULTURAL", 0.75, 20),
        ):
            lat = HOME[0] + (TOWER_BRIDGE[0] - HOME[0]) * along
            lon = HOME[1] + (TOWER_BRIDGE[1] - HOME[1]) * along
            lat, lon = destination_point(lat, lon, bearing + 90, offset)
            db.add(
                Discovery(
                    name=name,
                    category=category,
                    latitude=lat,
                    longitude=lon,
                    source="OSM",
                    osm_id=f"n{uuid.uuid4().int % 10**9}",
                    tags={},
                    moderation_status="APPROVED",
                    cycling_accessible=True,
                )
            )
        await db.commit()

    async with get_session_factory()() as db:
        stops = await service._pick_stops_between(
            db,
            Coordinate(latitude=HOME[0], longitude=HOME[1]),
            Coordinate(latitude=TOWER_BRIDGE[0], longitude=TOWER_BRIDGE[1]),
            ["CAFE", "CULTURAL"],
            2,
        )
    assert [stop.name for stop in stops] == ["Near Cafe", "Line Museum"]


@pytest.mark.anyio
async def test_a_distance_in_the_request_beats_the_slider(explorer_client):
    """The planner always sends the slider's value, so a slider left at 40 km used to
    answer "a 12 km loop" with a 22 km ride."""
    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "loop": True,
            "distanceTargetKm": 40,
            "request": "a 12 km loop",
        },
    )
    assert r.status_code == 200, r.text
    assert r.json()["parsedRequest"]["distanceKm"]["target"] == 12
    for route in r.json()["alternatives"]:
        assert route["distanceMeters"] < 25_000, f"{route['label']} is {route['distanceMeters'] / 1000:.1f} km"


@pytest.mark.anyio
async def test_a_short_ride_widens_its_corridor_rather_than_finding_nothing(explorer_client):
    """Three cafés within 600 m of a 1.2 km line is asking a lot of one neighbourhood;
    a café a minute off the way beats answering "none found nearby"."""
    near = destination_point(HOME[0], HOME[1], 45, 1200)
    bearing = bearing_deg(HOME[0], HOME[1], near[0], near[1])
    async with get_session_factory()() as db:
        for index, along in enumerate((0.3, 0.7)):
            lat = HOME[0] + (near[0] - HOME[0]) * along
            lon = HOME[1] + (near[1] - HOME[1]) * along
            lat, lon = destination_point(lat, lon, bearing + 90, 900)  # well outside 600 m
            db.add(
                Discovery(
                    name=f"Sidestreet Coffee {index}",
                    category="CAFE",
                    latitude=lat,
                    longitude=lon,
                    source="OSM",
                    osm_id=f"n{uuid.uuid4().int % 10**9}",
                    tags={},
                    moderation_status="APPROVED",
                    cycling_accessible=True,
                )
            )
        await db.commit()

    async with get_session_factory()() as db:
        stops = await service._pick_stops_between(
            db,
            Coordinate(latitude=HOME[0], longitude=HOME[1]),
            Coordinate(latitude=near[0], longitude=near[1]),
            ["CAFE"],
            2,
        )
    assert [stop.name for stop in stops] == ["Sidestreet Coffee 0", "Sidestreet Coffee 1"]


@pytest.mark.anyio
async def test_the_alternatives_are_a_trade_off_once_something_is_asked_for(explorer_client):
    """ "A gravel heavy ride with 1 nice cafe stop" should offer the ask, more of it,
    and the plain way there — not three presets with the gravel taken out."""
    await seed_cafes_on_the_way(HOME, TOWER_BRIDGE)
    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "destination": {"latitude": TOWER_BRIDGE[0], "longitude": TOWER_BRIDGE[1]},
            "request": "A gravel heavy ride with 1 nice cafe stop",
        },
    )
    assert r.status_code == 200, r.text
    body = r.json()
    labels = {route["label"] for route in body["alternatives"]}
    assert "As asked" in labels
    assert "Direct" in labels

    asked = next(route for route in body["alternatives"] if route["label"] == "As asked")
    direct = next(route for route in body["alternatives"] if route["label"] == "Direct")
    assert [poi for poi in asked["pois"] if poi.get("requested")], "the café was not threaded on"
    assert not [poi for poi in direct["pois"] if poi.get("requested")], "the direct way should carry nothing"
    # The gravel the rider asked for survives into the route it is asked of.
    assert asked["scoreComponents"] and body["parsedRequest"]["gravelPreference"] >= 0.7


def test_a_chain_by_the_road_loses_to_somewhere_worth_stopping():
    """OpenStreetMap has no ratings; how much of a place is recorded stands in."""
    nearest = Discovery(name="Costa Coffee", category="CAFE", latitude=0, longitude=0, tags={"brand": "Costa"})
    nicer = Discovery(
        name="The Watch House",
        category="CAFE",
        latitude=0,
        longitude=0,
        tags={"website": "https://example.com", "opening_hours": "Mo-Fr 07:00-17:00", "outdoor_seating": "yes"},
    )
    assert service._appeal_m(nicer) - service._appeal_m(nearest) >= 600


@pytest.mark.anyio
async def test_a_card_only_claims_what_the_roads_delivered():
    """Routing is not monotonic: asking for more gravel can hand back a longer way
    round with less of it, and the label has to stop saying "More gravel" then."""

    def route(label: str, gravel: float, distance_m: float) -> Route:
        return Route(
            label=label,
            surface={"paved": 1 - gravel, "gravel": gravel, "trail": 0.0, "unknown": 0.0},
            distance_meters=distance_m,
            elevation_gain_meters=100.0,
            traffic_exposure=0.3,
            cycleway_fraction=0.4,
        )

    asked = route(service.ASKED_LABEL, 0.40, 14_000)
    kept = route("More gravel", 0.55, 15_000)
    broken = route("More gravel", 0.20, 18_000)
    results = [(asked, {}), (kept, {}), (broken, {})]
    service._keep_labels_honest(results)

    assert kept.label == "More gravel"
    assert broken.label == "The long way"


@pytest.mark.anyio
async def test_the_planner_says_when_the_ground_cannot_give_what_was_asked(explorer_client):
    """Asking for gravel in Rotherhithe is not a bug; saying nothing about it is."""
    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "loop": True,
            "request": "a gravel heavy 10 km loop with 3 pubs",
        },
    )
    assert r.status_code == 200, r.text
    # There are no pubs in the test database, and the rider is told so rather than
    # being handed a publess "pub ride" without comment.
    assert "no stops like that nearby" in r.json()["parsedRequest"]["notes"]


def test_a_paved_answer_to_a_gravel_request_says_so():
    paved = Route(
        label="As asked",
        surface={"paved": 0.97, "gravel": 0.03, "trail": 0.0, "unknown": 0.0},
        distance_meters=10_000,
        elevation_gain_meters=40.0,
        traffic_exposure=0.3,
        cycleway_fraction=0.5,
    )
    asked = RoutePreferences(gravelPreference=0.9, hillTolerance=0.9)
    assert service._shortfalls(asked, [], 0, [paved]) == [
        "hardly any gravel around here",
        "not much to climb around here",
    ]

    gravelly = Route(
        label="As asked",
        surface={"paved": 0.5, "gravel": 0.4, "trail": 0.1, "unknown": 0.0},
        distance_meters=10_000,
        elevation_gain_meters=400.0,
        traffic_exposure=0.3,
        cycleway_fraction=0.5,
    )
    assert service._shortfalls(asked, [], 0, [gravelly]) == []


async def test_asking_for_stops_that_are_not_there_still_answers_as_asked(explorer_client):
    """Nothing imported yet and no cafés in the database: the request used to vanish.

    The three usual flavours came back, no "As asked" card, no line saying what was
    understood — byte for byte the screen from before the rider typed anything.
    """
    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "destination": {"latitude": TOWER_BRIDGE[0], "longitude": TOWER_BRIDGE[1]},
            "request": "through 3 cafes",
        },
    )
    assert r.status_code == 200, r.text
    body = r.json()
    assert "As asked" in [route["label"] for route in body["alternatives"]]
    parsed = body["parsedRequest"]
    assert parsed["understood"] == ["3 cafes"]
    assert "no stops like that nearby" in parsed["notes"]


async def test_a_preference_on_its_own_is_still_said_back(explorer_client):
    """ "Quiet roads" names no place and no stop; the app used to show nothing for it."""
    r = await explorer_client.post(
        "/routes/generate",
        json={"origin": {"latitude": HOME[0], "longitude": HOME[1]}, "loop": True, "request": "quiet roads"},
    )
    assert r.status_code == 200, r.text
    parsed = r.json()["parsedRequest"]
    assert parsed["understood"] == ["quieter"]
    assert service.CANNOT_READ not in parsed["notes"]


async def test_a_request_nobody_could_read_says_so(explorer_client):
    r = await explorer_client.post(
        "/routes/generate",
        json={"origin": {"latitude": HOME[0], "longitude": HOME[1]}, "loop": True, "request": "zxq blorp"},
    )
    assert r.status_code == 200, r.text
    parsed = r.json()["parsedRequest"]
    assert parsed["understood"] == []
    assert service.CANNOT_READ in parsed["notes"]


def test_the_understood_line_reads_like_the_request():
    usual = RoutePreferences()
    asked = RoutePreferences(gravelPreference=0.9, hillTolerance=0.1, distanceKm={"target": 20.0}, loop=True)
    asked.area = {"query": "richmond park", "name": "Richmond Park"}
    assert service._understood(asked, usual, 2, ["CAFE", "CULTURAL"]) == [
        "Richmond Park",
        "2 stops: cafes or cultural stops",
        "more gravel",
        "flatter",
        "20 km",
        "loop",
    ]
    assert service._understood(RoutePreferences(), usual, 1, ["PUB"]) == ["1 pub"]
    assert service._understood(RoutePreferences(), usual, 0, ["VIEWPOINT"]) == ["viewpoints"]


# Far enough from HOME that stops can string along the way. The name is the real
# one from the report; the coordinates are a stand-in, since what is being tested
# is the routing, not where the building is.
ARAGON_TOWER = (51.4906, 0.0234)


async def test_the_geocoder_finds_a_named_building_only_when_asked_for_a_point(settings, monkeypatch):
    """A tower is not a neighbourhood: it never passed the place filter, so
    "go to the Aragon Tower" resolved to nothing even once it was parsed."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    def handler(request: httpx.Request) -> httpx.Response:
        if "photon" in str(request.url):
            return httpx.Response(
                200,
                json={
                    "features": [
                        {
                            "properties": {"name": "Aragon Tower", "osm_key": "building", "osm_value": "apartments"},
                            "geometry": {"coordinates": [ARAGON_TOWER[1], ARAGON_TOWER[0]]},
                        }
                    ]
                },
            )
        return httpx.Response(200, json=[])

    transport = httpx.MockTransport(handler)
    assert await geocode.resolve(settings, "aragon tower", *HOME, transport=transport) is None
    geocode.clear_cache()
    found = await geocode.resolve(settings, "aragon tower", *HOME, transport=transport, kind="point")
    assert found is not None and found.name == "Aragon Tower"


async def test_a_point_search_still_has_to_be_the_thing_that_was_named(settings, monkeypatch):
    """A point search answers almost anything, so the name is the guard."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    def handler(request: httpx.Request) -> httpx.Response:
        if "photon" in str(request.url):
            return httpx.Response(
                200,
                json={
                    "features": [
                        {
                            "properties": {"name": "Greggs", "osm_key": "shop", "osm_value": "bakery"},
                            "geometry": {"coordinates": [HOME[1], HOME[0]]},
                        }
                    ]
                },
            )
        return httpx.Response(200, json=[])

    assert (
        await geocode.resolve(settings, "the way home", *HOME, transport=httpx.MockTransport(handler), kind="point")
        is None
    )


@pytest.mark.anyio
async def test_a_ride_to_a_named_place_ends_there_with_the_stops_on_the_way(explorer_client, settings, monkeypatch):
    """The whole report, end to end: the tower is the finish and the pubs are on
    the line to it, from nothing but the sentence the rider typed."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()
    await seed_cafes_on_the_way(HOME, ARAGON_TOWER)  # cafés are ignored; pubs are what was asked for
    bearing = bearing_deg(HOME[0], HOME[1], ARAGON_TOWER[0], ARAGON_TOWER[1])
    async with get_session_factory()() as db:
        for i, along in enumerate((0.3, 0.65)):
            lat = HOME[0] + (ARAGON_TOWER[0] - HOME[0]) * along
            lon = HOME[1] + (ARAGON_TOWER[1] - HOME[1]) * along
            lat, lon = destination_point(lat, lon, bearing + 90, 120)
            db.add(
                Discovery(
                    name=f"The Waypoint Arms {i}",
                    category="PUB",
                    latitude=lat,
                    longitude=lon,
                    source="OSM",
                    osm_id=f"n{uuid.uuid4().int % 10**9}",
                    tags={"amenity": "pub"},
                    moderation_status="APPROVED",
                    cycling_accessible=True,
                )
            )
        await db.commit()

    async def resolve(_settings, query, lat, lon, transport=None, kind="area"):
        assert kind == "point", "a tower is a place to ride to"
        assert query == "aragon tower"
        return geocode.Area("Aragon Tower", *ARAGON_TOWER)

    monkeypatch.setattr(geocode, "resolve", resolve)

    r = await explorer_client.post(
        "/routes/generate",
        json={
            # The shape the app really sends: its distance slider always has a value,
            # and it must not turn a trip to the tower into a 25 km wander.
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "distanceTargetKm": 25,
            "request": "I want to go to the Aragon Tower and 2 pubs on the way",
        },
    )
    assert r.status_code == 200, r.text
    body = r.json()
    parsed = body["parsedRequest"]

    assert parsed["destination"]["name"] == "Aragon Tower"
    assert parsed["area"] is None
    assert len(parsed["stops"]) == 2
    assert all("Arms" in stop["name"] for stop in parsed["stops"]), parsed["stops"]
    assert "to Aragon Tower" in parsed["understood"]

    # The stops come in the order they are reached, not scattered back and forth.
    distances = [haversine_m(HOME[0], HOME[1], stop["latitude"], stop["longitude"]) for stop in parsed["stops"]]
    assert distances == sorted(distances)

    # A 3 km trip, not the slider's 25 km: the sentence set the length.
    for route in body["alternatives"]:
        assert route["distanceMeters"] < 12000, f"{route['label']} wandered: {route['distanceMeters']} m"

    # Every card starts at the rider and finishes at the tower.
    for route in body["alternatives"]:
        start_lon, start_lat = route["coordinates"][0][:2]
        end_lon, end_lat = route["coordinates"][-1][:2]
        assert abs(start_lat - HOME[0]) < 0.01 and abs(start_lon - HOME[1]) < 0.01
        assert abs(end_lat - ARAGON_TOWER[0]) < 0.01 and abs(end_lon - ARAGON_TOWER[1]) < 0.01

    carrying = [alt for alt in body["alternatives"] if any(poi.get("requested") for poi in alt["pois"])]
    assert carrying, "no alternative went past the pubs"
    for route in carrying:
        for stop in parsed["stops"]:
            assert any(
                abs(c[1] - stop["latitude"]) < 0.005 and abs(c[0] - stop["longitude"]) < 0.005
                for c in route["coordinates"]
            ), f"{stop['name']} is not on the {route['label']} route"


@pytest.mark.anyio
async def test_a_destination_nobody_can_find_says_so(explorer_client, settings, monkeypatch):
    """Better than quietly riding somewhere else, which is what it used to do."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    async def resolve(_settings, query, lat, lon, transport=None, kind="area"):
        return None

    monkeypatch.setattr(geocode, "resolve", resolve)

    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "request": "go to the Emerald Spire of Deptford",
        },
    )
    assert r.status_code == 200, r.text
    parsed = r.json()["parsedRequest"]
    assert parsed["destination"] is None
    assert any("emerald spire" in note.lower() for note in parsed["notes"]), parsed["notes"]


MOBY_DICK = (51.4930, -0.0100)  # off the straight line from HOME to the tower


@pytest.mark.anyio
async def test_a_named_place_on_the_way_is_that_place_and_no_other(explorer_client, settings, monkeypatch):
    """ "Visit the moby dick pub then to aragon tower" used to plan a ride past
    whichever pub scored best, because the name was thrown away and only "1 pub"
    survived. A named place is a waypoint, not a preference."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()
    # A rival pub, nearer the straight line: the one that used to get picked.
    async with get_session_factory()() as db:
        db.add(
            Discovery(
                name="The White Haus",
                category="PUB",
                latitude=(HOME[0] + ARAGON_TOWER[0]) / 2,
                longitude=(HOME[1] + ARAGON_TOWER[1]) / 2,
                source="OSM",
                osm_id=f"n{uuid.uuid4().int % 10**9}",
                tags={"amenity": "pub"},
                moderation_status="APPROVED",
                cycling_accessible=True,
            )
        )
        await db.commit()

    asked: list[tuple[str, str]] = []

    async def resolve(_settings, query, lat, lon, transport=None, kind="area"):
        asked.append((query, kind))
        if "moby" in query.lower():
            return geocode.Area("The Moby Dick", *MOBY_DICK)
        return geocode.Area("Aragon Tower", *ARAGON_TOWER)

    monkeypatch.setattr(geocode, "resolve", resolve)

    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "distanceTargetKm": 25,
            "request": "Visit the moby dick pub then to aragon tower",
        },
    )
    assert r.status_code == 200, r.text
    body = r.json()
    parsed = body["parsedRequest"]

    # Looked up as a point, like the destination — a pub is a thing you arrive at.
    assert ("the moby dick", "point") in asked, asked
    assert [place["name"] for place in parsed["via"]] == ["The Moby Dick"]
    assert parsed["destination"]["name"] == "Aragon Tower"
    # No category stop was invented from the word "pub", so no rival was chosen.
    assert not parsed.get("stops")
    assert "via The Moby Dick" in parsed["understood"]
    assert "to Aragon Tower" in parsed["understood"]

    # Every route goes through the pub that was named and finishes at the tower.
    for route in body["alternatives"]:
        assert any(
            abs(c[1] - MOBY_DICK[0]) < 0.005 and abs(c[0] - MOBY_DICK[1]) < 0.005 for c in route["coordinates"]
        ), f"{route['label']} skipped the Moby Dick"
        end_lon, end_lat = route["coordinates"][-1][:2]
        assert abs(end_lat - ARAGON_TOWER[0]) < 0.01 and abs(end_lon - ARAGON_TOWER[1]) < 0.01


@pytest.mark.anyio
async def test_the_detour_counts_towards_how_far_the_ride_is(explorer_client, settings, monkeypatch):
    """The length of a trip to a named finish is measured from the trip, and the
    trip now bends. Measured straight, the only route that does what was asked
    for is marked down for being too long."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    far = destination_point(HOME[0], HOME[1], 0, 3000)  # 3 km north, well off the line east

    async def resolve(_settings, query, lat, lon, transport=None, kind="area"):
        return (
            geocode.Area("The Moby Dick", *far)
            if "moby" in query.lower()
            else geocode.Area("Aragon Tower", *ARAGON_TOWER)
        )

    monkeypatch.setattr(geocode, "resolve", resolve)

    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "request": "Visit the moby dick pub then to aragon tower",
        },
    )
    assert r.status_code == 200, r.text
    body = r.json()
    direct_km = haversine_m(HOME[0], HOME[1], *ARAGON_TOWER) / 1000
    # The detour is longer than the direct trip, so the plan has to be too.
    for route in body["alternatives"]:
        assert route["distanceMeters"] / 1000 > direct_km, route["label"]


@pytest.mark.anyio
async def test_a_place_on_the_way_nobody_can_find_is_said_out_loud(explorer_client, settings, monkeypatch):
    """The ride still happens; the rider is told it does not pass the chapel,
    rather than finding out on the road."""
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    geocode.clear_cache()

    async def resolve(_settings, query, lat, lon, transport=None, kind="area"):
        return None if "chapel" in query.lower() else geocode.Area("Aragon Tower", *ARAGON_TOWER)

    monkeypatch.setattr(geocode, "resolve", resolve)

    r = await explorer_client.post(
        "/routes/generate",
        json={
            "origin": {"latitude": HOME[0], "longitude": HOME[1]},
            "request": "ride past the Hidden Chapel of Deptford to the Aragon Tower",
        },
    )
    assert r.status_code == 200, r.text
    parsed = r.json()["parsedRequest"]
    assert parsed["via"] is None
    assert parsed["destination"]["name"] == "Aragon Tower"
    assert any("hidden chapel" in note.lower() for note in parsed["notes"]), parsed["notes"]
