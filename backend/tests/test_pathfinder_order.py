"""Where on a ride its stops go, and rides that fall short: told, and why (0.13.0)."""

from __future__ import annotations

import re
from dataclasses import replace

import httpx
import pytest

from app.core.config import get_settings
from app.core.geo import destination_point, haversine_m
from app.db.session import get_session_factory
from app.discoveries.models import Discovery
from app.pathfinder import area, edits, live, places
from app.pathfinder.state import DESTINATION, Around, Follow, Pin, PlanState, Spot, StopWish
from app.pathfinder.talk import Change, checked, described
from app.routing.engine import RoutingUnavailable, SyntheticRouter
from tests.test_pathfinder import (  # noqa: F401
    BLANK,
    HOME,
    applied,
    at,
    ends,
    finds,
    heard,
    km,
    passes,
    plan,
    say,
    says,
)

PARK = {"id": "park", "name": "Oak Park", **at(90, 6000)}
STATION = {"id": "end", "name": "Oak station", **at(90, 11_000)}


async def put(*rows: tuple[str, str, dict], **tags) -> None:
    async with get_session_factory()() as db:
        for name, category, where in rows:
            db.add(Discovery(name=name, category=category, source="osm", tags=tags, **where))
        await db.commit()


def destination(centre: dict, bearing: float, metres: float) -> dict:
    lat, lon = destination_point(centre["latitude"], centre["longitude"], bearing, metres)
    return {"latitude": lat, "longitude": lon}


def edge(centre: dict, radius: float) -> list[dict]:
    middle = centre["latitude"], centre["longitude"]
    points = [destination_point(*middle, i * 30, radius) for i in range(12)]
    return [{"latitude": lat, "longitude": lon} for lat, lon in points]


def met_at(option: dict) -> dict[str, float]:
    """How far along the ride each stop asked for is."""
    return {p["name"]: p["routePositionMeters"] for p in option["route"]["pois"] if p["requested"]}


def reached(option: dict, place: dict) -> float:
    from app.routing.pois import cumulative_distances

    line = option["route"]["coordinates"]
    along = cumulative_distances(line)
    near = [haversine_m(place["latitude"], place["longitude"], c[1], c[0]) for c in line]
    return along[min(range(len(line)), key=near.__getitem__)]


def check(option: dict, kind: str) -> dict:
    return next(c for c in option["checks"] if c["kind"] == kind)


async def test_a_pub_after_the_loop_in_the_park_is_after_it(explorer_client, engine):
    """The one that came back wrong: the pub was on the way out."""
    await put(("The Early Bird", "PUB", at(90, 2500)), ("The Last Drop", "PUB", at(92, 9000)))
    made = await plan(
        explorer_client,
        checkpoints=[{**PARK, "around": {"laps": 1, "outline": edge(PARK, 900)}}],
        destination=STATION,
        stops=[{"kind": "PUB", "at": {"after": "park"}}],
    )
    assert made["options"]
    for option in made["options"]:
        assert set(met_at(option)) == {"The Last Drop"}
        assert met_at(option)["The Last Drop"] > reached(option, PARK)
        assert check(option, "stop") == {
            "kind": "stop", "met": True, "text": "1 pub after Oak Park: The Last Drop", "why": None,
        }  # fmt: skip
    assert "1 pub after Oak Park: The Last Drop." in made["messages"][-1]["text"]
    assert made["state"]["stops"][0]["says"] == "after Oak Park"


async def test_a_pub_that_is_only_before_it_is_offered_and_said_to_be(explorer_client, engine):
    await put(("The Early Bird", "PUB", at(90, 2500)))
    made = await plan(
        explorer_client, checkpoints=[PARK], destination=STATION, stops=[{"kind": "PUB", "at": {"after": "park"}}]
    )
    told = check(made["options"][0], "stop")
    assert not told["met"] and told["text"] == "1 pub, but not after Oak Park: The Early Bird"
    assert told["why"] == "There is none nearer to where you wanted it"
    assert told["text"] in made["messages"][-1]["text"] and told["why"] in made["messages"][-1]["text"]


async def test_no_pub_at_all_still_gives_rides_and_the_reason(explorer_client, engine):
    made = await plan(
        explorer_client, checkpoints=[PARK], destination=STATION, stops=[{"kind": "PUB", "at": {"after": "park"}}]
    )
    told = check(made["options"][0], "stop")
    assert (told["met"], told["text"], told["why"]) == (False, "No pub after Oak Park", "The map shows no pub there")


@pytest.mark.parametrize(
    ("spot", "low", "high"),
    [
        ({"part": "start"}, 0.0, 0.4),
        ({"part": "halfway"}, 0.3, 0.7),
        ({"part": "end"}, 0.6, 1.0),
        ({"fromKm": 0, "toKm": 4}, 0.0, 0.42),
        ({"fromKm": -4}, 0.55, 1.0),
        ({"before": "park"}, 0.0, 0.6),
        ({"before": "destination", "after": "park"}, 0.5, 1.0),
    ],
)
async def test_a_stop_goes_on_the_part_of_the_ride_it_was_asked_for(explorer_client, engine, spot, low, high):
    await put(*((f"Café {i}", "CAFE", at(90, 700 + 800 * i)) for i in range(13)))
    made = await plan(explorer_client, checkpoints=[PARK], destination=STATION, stops=[{"kind": "CAFE", "at": spot}])
    ride = made["options"][0]
    [where] = met_at(ride).values()
    assert check(ride, "stop")["met"]
    assert low <= where / ride["route"]["distanceMeters"] <= high


async def test_two_kinds_in_the_order_they_were_said(explorer_client, engine):
    await put(*((f"Café {i}", "CAFE", at(90, 1000 + 1500 * i)) for i in range(7)))
    await put(*((f"Pub {i}", "PUB", at(91, 800 + 1500 * i)) for i in range(7)))
    made = await plan(
        explorer_client, destination=STATION, stops=[{"kind": "PUB", "at": {"after": "CAFE"}}, {"kind": "CAFE"}]
    )
    ride = made["options"][0]
    where = {name.split()[0]: metres for name, metres in met_at(ride).items()}
    assert where["Café"] < where["Pub"]
    assert "1 pub after the café" in " ".join(c["text"] for c in ride["checks"])


async def test_lunch_near_a_place_the_ride_need_not_visit(explorer_client, engine):
    village = {"id": "village", "name": "Elm Village", **at(0, 4000)}
    await put(("Elm Kitchen", "FOOD", at(2, 4200)), ("Roadside", "FOOD", at(90, 2000)))
    made = await plan(explorer_client, distanceKm=20, loop=True, stops=[{"kind": "FOOD", "at": {"near": village}}])
    ride = made["options"][0]
    assert set(met_at(ride)) == {"Elm Kitchen"} and passes(ride, at(2, 4200))
    assert check(ride, "stop")["text"] == "1 place to eat near Elm Village: Elm Kitchen"
    assert km(ride) == pytest.approx(20, rel=0.12)


async def test_a_ride_can_end_at_any_pub(explorer_client, engine):
    await put(*((f"Pub {i}", "PUB", at(i * 30, 7000)) for i in range(12)))
    made = await plan(explorer_client, distanceKm=10, loop=False, stops=[{"kind": "PUB", "at": {"part": "finish"}}])
    for option in made["options"]:
        [stop] = [p for p in option["route"]["pois"] if p["requested"]]
        assert haversine_m(*ends(option)[1], stop["latitude"], stop["longitude"]) < 150
    assert check(made["options"][0], "stop")["met"]


async def test_a_station_is_looked_up_and_not_kept(explorer_client, engine, monkeypatch):
    async def found(settings, kind, middle, reach):
        return [Discovery(id=live.uuid.uuid4(), name="Elm station", category=kind, tags={}, **at(90, 5000))]

    monkeypatch.setattr("app.pathfinder.service.live.places", found)
    stops = [{"kind": "STATION", "at": {"part": "finish"}}]
    made = await plan(explorer_client, distanceKm=7, loop=False, stops=stops)
    assert "Elm station" in str(made["options"][0]["checks"])
    async with get_session_factory()() as db:
        from sqlalchemy import func, select

        assert (await db.execute(select(func.count()).where(Discovery.category == "STATION"))).scalar() == 0

    async def silent(settings, kind, middle, reach):
        return None

    monkeypatch.setattr("app.pathfinder.service.live.places", silent)
    made = await plan(explorer_client, distanceKm=7, stops=[{"kind": "WATER"}])
    told = check(made["options"][0], "stop")
    assert not told["met"] and "couldn't look up water taps just now" in told["why"]


async def test_what_it_should_serve_is_looked_for_and_owned_up_to(explorer_client, engine):
    await put(("Luigi's", "FOOD", at(20, 2500)), cuisine="pizza")
    await put(("Plain Plates", "FOOD", at(60, 1500)))
    made = await plan(explorer_client, distanceKm=12, loop=True, stops=[{"kind": "FOOD", "like": "pizza"}])
    assert set(met_at(made["options"][0])) == {"Luigi's"} and check(made["options"][0], "stop")["met"]
    made = await plan(explorer_client, distanceKm=12, loop=True, stops=[{"kind": "FOOD", "like": "ramen"}])
    told = check(made["options"][0], "stop")
    assert not told["met"] and "doesn't say if it has ramen" in told["why"]


# --- rides that fall short are still rides ------------------------------------------------


async def test_a_place_nobody_can_find_is_left_out_and_said_so(explorer_client, heard, monkeypatch):  # noqa: F811
    finds(monkeypatch, {})
    heard([says("add_checkpoint", place="Zxqwv Castle"), says("set_distance", number=15), says("set_loop", yes=True)])
    made = await plan(explorer_client, "15 km loop past Zxqwv Castle")
    assert made["options"] and made["questions"]
    text = made["messages"][-1]["text"]
    assert "I can't find Zxqwv Castle, so these leave it out." in text and "Here" in text


async def test_saying_which_place_was_meant_swaps_it_in(explorer_client, heard, monkeypatch, engine):  # noqa: F811
    await put(*((f"Pub {i}", "PUB", at(180, 800 + 500 * i)) for i in range(9)))
    options = [Pin(name="Oak Park, North", **at(0, 3000)), Pin(name="Oak Park, South", **at(180, 3000))]
    finds(monkeypatch, {"Oak Park": places.Answer(options=options)})
    heard([
        says("ride_around", place="Oak Park"), says("set_stops", kind="PUB", after="Oak Park"), says("set_loop", yes=True),
    ])  # fmt: skip
    made = await plan(explorer_client, "a loop of Oak Park then a pub")
    [question] = made["questions"]
    assert made["options"] and made["state"]["checkpoints"][0]["name"] == "Oak Park, North"
    south = {"questionId": question["id"], "optionId": question["options"][1]["id"]}
    answered = (await explorer_client.post(f"/plans/{made['id']}/answers", json=south)).json()
    assert answered["state"]["checkpoints"][0]["name"] == "Oak Park, South" and answered["questions"] == []
    assert answered["state"]["checkpoints"][0]["around"], "still to be ridden round"
    assert answered["state"]["stops"][0]["says"] == "after Oak Park"
    assert passes(answered["options"][0], at(180, 3000), 1500)


class Island(SyntheticRouter):
    """No road reaches anywhere north of here."""

    name = "graphhopper"
    silent = False

    async def route(self, request):
        if self.silent:
            raise RoutingUnavailable("down")
        if any(lat > at(0, 6000)["latitude"] for lat, _ in request.points):
            raise RoutingUnavailable("no path", no_path=True)
        return await super().route(request)


async def test_a_place_no_road_reaches_is_left_out_with_the_reason(explorer_client, app):
    app.state.router = Island()
    far = {"id": "isle", "name": "The Isle", **at(0, 8000)}
    mill = {"id": "mill", "name": "The Mill", **at(90, 3000)}
    made = await plan(explorer_client, checkpoints=[mill, far], distanceKm=15)
    assert made["options"] and "I know no road that gets to The Isle, so these leave it out." in str(made["messages"])
    told = check(made["options"][0], "place")
    assert told == {
        "kind": "place",
        "met": False,
        "text": "Leaves out The Isle",
        "why": "I know no road that gets there",
    }
    assert passes(made["options"][0], mill)
    assert [p["id"] for p in made["state"]["checkpoints"]] == ["mill", "isle"], "it is still what they asked for"


class Public(SyntheticRouter):
    """The backup: it may be asked ten times for a whole plan, and holds a ride loosely."""

    name = "valhalla"

    async def details(self, route, request):
        return route


async def test_stops_added_to_a_ride_are_reached_on_the_backup_router_too(explorer_client, app, heard):  # noqa: F811
    """The ten asks went on keeping to the ride, and the cafés beside it were called missing."""
    app.state.router = Public()
    made = await plan(explorer_client, distanceKm=20, loop=True)
    line = made["options"][0]["route"]["coordinates"]
    for i, name in ((len(line) // 3, "First Café"), (2 * len(line) // 3, "Second Café")):
        lat, lon = destination_point(line[i][1], line[i][0], 45, 60)
        await put((name, "CAFE", {"latitude": lat, "longitude": lon}))
    heard([says("set_stops", kind="CAFE", number=2)])
    after = await say(explorer_client, made, "Make it go through 2 nice cafes")
    assert set(met_at(after["options"][0])) == {"First Café", "Second Café"}, after["messages"]


async def test_silent_maps_are_not_said_to_be_missing_roads(explorer_client, app):
    app.state.router = Island()
    app.state.router.silent = True
    made = await plan(explorer_client, checkpoints=[PARK])
    assert made["options"] == [] and "aren't answering right now" in made["messages"][-1]["text"]


async def test_too_far_for_the_distance_says_what_the_places_need(explorer_client):
    made = await plan(explorer_client, checkpoints=[PARK], distanceKm=5, loop=True)
    told = check(made["options"][0], "distance")
    assert not told["met"] and told["why"].startswith("Your places alone need")
    assert told["why"] in made["messages"][-1]["text"]


async def test_what_was_set_by_hand_is_ridden_when_nothing_can_be_read(explorer_client, app):
    from app.core.llm import NullLLM

    app.state.pathfinder_llm = app.state.llm = NullLLM()
    r = await explorer_client.post(
        "/plans",
        json={"state": {"here": {"latitude": HOME[0], "longitude": HOME[1]}, "distanceKm": 12}, "text": "quiet"},
    )
    made = r.json()
    assert made["options"] and "can't read messages" in made["messages"][-1]["text"]


# --- lengths ---------------------------------------------------------------------------


async def test_a_range_and_a_limit_are_kept_to(explorer_client, heard):  # noqa: F811
    heard([says("set_distance", number=20, limit="most")], [says("set_distance", number=12, number_to=16)])
    first = await plan(explorer_client, "no more than 20 km")
    assert first["state"]["distanceMaxKm"] == 20 and km(first["options"][0]) <= 20.4
    second = await say(explorer_client, first, "12 to 16")
    assert 11.7 <= km(second["options"][0]) <= 16.4 and second["state"]["distanceMaxKm"] == 16
    assert check(second["options"][0], "distance")["met"]
    r = await explorer_client.patch(f"/plans/{first['id']}", json={"changes": {"distanceKm": 25}})
    assert r.json()["state"]["distanceMaxKm"] is None, "the slider says one number"


async def test_time_is_what_this_rider_covers_in_it(explorer_client, heard):  # noqa: F811
    heard([says("set_time", number=120)])
    made = await plan(explorer_client, "I have two hours")
    hours = made["options"][0]["route"]["estimatedDurationSeconds"] / 3600
    assert made["state"]["minutes"] == 120 and hours == pytest.approx(2, rel=0.12)


# --- along a path ------------------------------------------------------------------------


async def test_a_canal_is_ridden_along(explorer_client, heard, monkeypatch):  # noqa: F811
    canal = [tuple(at(60 + i, 2000 + 250 * i).values()) for i in range(30)]

    async def line(settings, name, middle, reach):
        return (canal, True) if name == "Oak Canal" else ([], False)

    monkeypatch.setattr("app.pathfinder.service.live.line", line)
    finds(monkeypatch, {})
    heard(
        [says("ride_along", place="Oak Canal", number=4), says("set_loop", yes=True)],
        [says("ride_along", place="Lost Canal")],
    )
    made = await plan(explorer_client, "4 km along the Oak Canal and home")
    told = check(made["options"][0], "around")
    assert told["met"] and told["text"].endswith("along Oak Canal")
    lost = await say(explorer_client, made, "and along the Lost Canal")
    assert lost["options"] and "I can't keep to Lost Canal" in lost["messages"][-1]["text"]


def test_a_line_in_pieces_is_put_together():
    whole = [destination_point(*HOME, 90, 200.0 * i) for i in range(20)]
    pieces = [whole[12:], whole[6:13][::-1], whole[:7], [destination_point(*HOME, 0, 9000.0 + i) for i in (0, 50)]]
    joined = live.longest(pieces, HOME)
    assert live._length(joined) == pytest.approx(3800, rel=0.01)
    [part] = area.parts_of(joined, whole[2], whole[15], None, 5000)
    assert haversine_m(*part[0], *whole[2]) < 5 and haversine_m(*part[-1], *whole[15]) < 5


# --- what is said, applied -----------------------------------------------------------------


def planned(**update) -> PlanState:
    park = Pin(around=Around(laps=1), **PARK)
    return BLANK.model_copy(update={"checkpoints": [park], "destination": Pin(**STATION), **update})


async def test_moving_the_pub_moves_it():
    state = planned(stops=[StopWish(kind="PUB", nice=True), StopWish(kind="CAFE")])
    out = await applied(state, Change("set_stops", kind="PUB", number=1, after="the park"))
    assert [(w.kind, w.count, w.nice, w.says) for w in out.state.stops] == [
        ("PUB", 1, True, "after Oak Park"), ("CAFE", 1, False, None),
    ]  # fmt: skip
    # Two of them now: where they go was not in question.
    out = await applied(out.state, Change("set_stops", kind="PUB", number=2))
    assert out.state.stops[0].count == 2 and out.state.stops[0].at == Spot(after="park")


async def test_two_of_a_kind_in_two_places():
    out = await applied(
        planned(),
        Change("set_stops", kind="PUB", number=1, after="Oak Park"),
        Change("set_stops", kind="PUB", number=1, part="end"),
    )
    assert [w.says for w in out.state.stops] == ["after Oak Park", "near the end"]
    out = await applied(
        out.state, Change("set_destination", place="Nowhere"), Change("remove_checkpoint", place="Oak Park")
    )
    assert [w.says for w in out.state.stops] == [None, "near the end"], "after nothing is anywhere"


async def test_a_stop_said_before_its_place_still_finds_it():
    async def find(said: str) -> places.Answer:
        return places.Answer(place=Pin(name=said, **at(10, 2000)))

    changes = [
        Change("set_stops", kind="PUB", number=1, after="Elm Park", before="Elm Halt"),
        Change("ride_around", place="Elm Park"),
        Change("set_destination", place="Elm Halt"),
        Change("add_checkpoint", place="The Mill", after="Elm Park"),
    ]
    out = await edits.apply(BLANK, changes, find, None)
    assert out.state.stops[0].at.before == DESTINATION
    assert out.state.stops[0].says == "between Elm Park and Elm Halt"
    assert [p.name for p in out.state.checkpoints] == ["Elm Park", "The Mill"]


async def test_on_the_way_home_is_after_where_the_ride_went():
    async def find(said: str) -> places.Answer:
        return places.Answer(place=Pin(name=said, **at(10, 2000)))

    state = planned(loop=True, stops=[StopWish(kind="PUB", at=Spot(after=DESTINATION))])
    out = await edits.apply(state, [Change("add_checkpoint", place="The Mill", after="Oak station")], find, None)
    assert [p.name for p in out.state.checkpoints] == ["Oak Park", "Oak station", "The Mill"]
    assert out.state.destination is None and out.state.is_loop and out.state.stops[0].says == "after Oak station"


async def test_ending_at_a_kind_of_place_is_not_a_loop():
    out = await applied(BLANK, Change("set_stops", kind="STATION", number=1, part="finish"))
    assert out.state.is_loop is False
    out = await applied(BLANK, Change("set_loop", yes=True), Change("set_stops", kind="PUB", part="finish"))
    assert out.state.is_loop is True


def test_the_reader_sees_where_stops_are():
    state = planned(stops=[StopWish(kind="PUB", at=Spot(after="park", before=DESTINATION))])
    assert described(state, [])["plan"]["stops"] == [
        {"kind": "PUB", "number": 1, "after": "Oak Park", "before": "Oak station"}
    ]
    along = state.model_copy(update={"checkpoints": [Pin(follow=Follow(km=4), **PARK)]})
    assert described(along, [])["plan"]["checkpoints"] == ["Oak Park (ridden along for 4 km)"]


@pytest.mark.parametrize("raw", [says("ask"), says("ride_along"), says("set_time"), says("ask", topic="lunch")])
def test_new_changes_need_what_they_need(raw):
    assert checked(raw) is None


async def test_an_app_from_before_places_in_the_ride_does_not_lose_them(explorer_client, engine):
    await put(("The Last Drop", "PUB", at(92, 9000)))
    stop = {"kind": "PUB", "at": {"after": "park"}}
    made = await plan(explorer_client, checkpoints=[PARK], destination=STATION, stops=[stop])
    old = [{"kind": "PUB", "count": 1, "nice": False}, {"kind": "CAFE", "count": 1, "nice": False}]
    r = await explorer_client.patch(f"/plans/{made['id']}", json={"changes": {"stops": old}})
    assert [w["says"] for w in r.json()["state"]["stops"]] == ["after Oak Park", None]


async def test_questions_about_the_ride_are_answered_from_it(explorer_client, heard):  # noqa: F811
    heard([says("ask", topic="length")], [says("ask", topic="stops")], [says("ask", topic="thanks")])
    made = await plan(explorer_client, distanceKm=15, loop=True)
    told = await say(explorer_client, made, "how long will it take?")
    assert " km, about " in told["messages"][-1]["text"] and told["options"] == made["options"]
    assert "no stops yet" in (await say(explorer_client, made, "where do I stop?"))["messages"][-1]["text"]
    assert not (await say(explorer_client, made, "thanks"))["canUndo"]


async def test_what_is_left_out_is_on_the_card_too(explorer_client, heard, monkeypatch):  # noqa: F811
    finds(monkeypatch, {})
    heard([says("add_checkpoint", place="Zxqwv Castle"), says("set_distance", number=15), says("set_loop", yes=True)])
    made = await plan(explorer_client, "15 km loop past Zxqwv Castle")
    for option in made["options"]:
        left = check(option, "place")
        assert left == {
            "kind": "place", "met": False, "text": "Leaves out Zxqwv Castle", "why": "I can't find it on the map",
        }  # fmt: skip


@pytest.mark.parametrize(
    ("said", "rows", "meant"),
    [
        # The palace, before a cycle path that is nearer and the station named after it.
        (
            "Hampton Court",
            [
                ("Hampton Court", "highway", "cycleway", 9),
                ("Hampton Court", "railway", "station", 24.8),
                ("Hampton Court Palace", "building", "palace", 24.5),
                ("Hampton Court Park", "leisure", "park", 23.7),
            ],
            "Hampton Court Palace",
        ),
        ("Abbey Road", [("Abbey Road", "highway", "secondary", 9), ("Abbey Road", "railway", "station", 7)], "Abbey Road"),
        ("Elm station", [("Elm Station", "railway", "station", 9), ("Elm Station Parking", "amenity", "parking", 8.9)], "Elm Station"),
        (
            "Richmond station",
            [
                ("Richmond Fire Station", "amenity", "fire_station", 19),
                ("Richmond Station Parking", "amenity", "parking", 20),
                ("Richmond", "railway", "station", 20.4),
            ],
            "Richmond",
        ),
        ("Greenwich", [("Greenwich", "place", "suburb", 3), ("Greenwich Palace", "historic", "palace", 2)], "Greenwich"),
    ],
)  # fmt: skip
async def test_the_place_people_mean(said, rows, meant, monkeypatch):
    async def found(settings, phrase, near, transport):
        return [
            places._Place(n, 51.5, -0.05 - km / 69.2, k, v, "", "", km * 1000.0, f"N{i}")
            for i, (n, k, v, km) in enumerate(rows)
        ]

    monkeypatch.setattr(places, "_look_up", found)
    settings = get_settings().model_copy(update={"geocoding_enabled": True})
    answer = await places.find(settings, said, (51.5, -0.05))
    assert answer.place is not None and answer.place.name == meant


async def test_the_reason_never_asks_for_more_than_the_ride_is(explorer_client, engine):
    far = {"id": "c", "name": "Oak Park", **at(90, 14000)}
    made = await plan(explorer_client, distanceKm=8, loop=True, checkpoints=[far])
    assert made["options"]
    for option in made["options"]:
        why = check(option, "distance").get("why") or ""
        needs = re.search(r"need ([\d.]+) km", why)
        assert needs is None or float(needs[1]) <= option["route"]["distanceMeters"] / 1000 + 0.06


async def test_a_map_that_did_not_answer_is_not_said_to_be_empty(explorer_client, engine, monkeypatch):
    async def silent(settings, kind, middle, reach):
        return None

    monkeypatch.setattr("app.pathfinder.service.live.places", silent)
    stops = [{"kind": "PUB", "at": {"after": "park"}}]
    made = await plan(explorer_client, checkpoints=[PARK], loop=True, stops=stops)
    told = check(made["options"][0], "stop")
    assert not told["met"] and "couldn't look up pubs just now" in told["why"]


async def test_after_the_park_is_soon_after_it(explorer_client, engine):
    # One on the way home but close to home, one a little off the way just past the park.
    await put(("By Home", "PUB", at(90, 900)), ("Park Gate", "PUB", destination(PARK, 250, 700)))
    stops = [{"kind": "PUB", "at": {"after": "park"}}]
    made = await plan(explorer_client, checkpoints=[PARK], loop=True, stops=stops)
    assert set(met_at(made["options"][0])) == {"Park Gate"}


async def test_a_pub_far_past_home_is_not_after_the_park(explorer_client, engine):
    await put(("Over the River", "PUB", at(270, 4500)))
    stops = [{"kind": "PUB", "at": {"after": "park"}}]
    made = await plan(explorer_client, checkpoints=[PARK], loop=True, stops=stops)
    assert not met_at(made["options"][0]) and not check(made["options"][0], "stop")["met"]


async def test_later_after_the_park_is_better_than_before_it(explorer_client, engine):
    # The way out and home are far apart only near home, so the one before is by the start.
    far = {**PARK, **at(90, 12_000)}
    await put(("On The Way Home", "PUB", at(90, 2500)))
    stops = [{"kind": "PUB", "at": {"after": "park"}}]
    made = await plan(explorer_client, checkpoints=[far], loop=True, stops=stops)
    told = check(made["options"][0], "stop")
    assert told["met"] and "after Oak Park: On The Way Home" in told["text"]


async def test_the_map_is_asked_before_settling_for_a_pub_much_later(explorer_client, engine, monkeypatch):
    far = {**PARK, **at(90, 14_000)}
    await put(("Near Home", "PUB", at(90, 1500)))

    async def found(settings, kind, middle, reach):
        where = destination(far, 268, 1200)
        return [Discovery(id=live.uuid.uuid4(), name="Park Gate", category=kind, tags={}, **where)]

    monkeypatch.setattr("app.pathfinder.service.live.places", found)
    stops = [{"kind": "PUB", "at": {"after": "park"}}]
    made = await plan(explorer_client, checkpoints=[far], loop=True, stops=stops)
    assert set(met_at(made["options"][0])) == {"Park Gate"}


async def test_when_the_map_is_busy_the_place_search_is_asked(monkeypatch):
    asked = []

    async def busy(where):
        asked.append(where)
        raise RuntimeError("HTTP 429")

    async def get(self, url, params):
        rows = [
            {"category": "amenity", "type": "pub", "osm_type": "node", "osm_id": 7, "lat": "51.5", "lon": "-0.05", "name": "The Elm"},
            {"category": "amenity", "type": "pub", "osm_type": "way", "osm_id": 8, "lat": "51.5", "lon": "-0.06", "name": "Members",
             "extratags": {"access": "private"}},
        ]  # fmt: skip
        assert params["q"] == "[pub]"
        return httpx.Response(200, json=rows, request=httpx.Request("GET", url))

    monkeypatch.setattr(live, "_fetcher", lambda settings, query: busy)
    monkeypatch.setattr(httpx.AsyncClient, "get", get)
    settings = get_settings().model_copy(update={"geocoding_enabled": True, "poi_import_enabled": True})
    live.clear()
    [found] = await live.places(settings, "PUB", (51.5, -0.05), 2000) or []
    assert found.name == "The Elm" and found.tags["amenity"] == "pub"
    assert await live.places(settings, "PUB", (51.6, -0.05), 2000) and len(asked) == 1, "a busy server is left alone"
    live.clear()


async def test_a_place_is_found_without_the_word_for_what_it_is(monkeypatch):
    async def none(client, settings, phrase, near):
        return []

    async def by_name(client, settings, phrase, near):
        found = places._Place("Tate Modern", 51.5, -0.1, "tourism", "museum", "Bankside London", "", 3000.0, "W1")
        return [found] if phrase == "Tate Modern London" else []

    monkeypatch.setattr(places, "_photon", none)
    monkeypatch.setattr(places, "_nominatim", by_name)
    places.clear_cache()
    settings = get_settings().model_copy(update={"geocoding_enabled": True})
    answer = await places.find(settings, "Tate Modern museum London", (51.5, -0.05))
    assert answer.place is not None and answer.place.name == "Tate Modern"
    places.clear_cache()


async def test_a_place_taken_out_and_ridden_round_in_one_message_stays():
    """ "Two laps of the park instead": the pub after the park must not lose its park."""
    park = Pin(id="park", name="Oak Park", **at(10, 2000), around=Around(km=20))
    state = planned(checkpoints=[park], stops=[StopWish(kind="PUB", at=Spot(after="park"))])
    laps, gone = Change("laps_around", place="Oak Park", number=2), Change("remove_checkpoint", place="the Oak Park")
    for said in ([laps, gone], [gone, laps]):
        out = await applied(state, *said)
        assert [(p.id, p.around.laps) for p in out.state.checkpoints] == [("park", 2)]
        assert out.state.stops[0].at.after == "park" and not out.cannot


async def test_out_to_a_park_round_it_and_home_goes_there_once():
    async def find(said: str) -> places.Answer:
        return places.Answer(place=Pin(name=said, **at(10, 2000)))

    out_and_home = [
        Change("set_destination", place="Elm Park"),
        Change("laps_around", place="Elm Park", number=1),
        Change("set_stops", kind="PUB", number=1, after="Elm Park"),
        Change("set_loop", yes=True),
    ]
    out = await edits.apply(BLANK, out_and_home, find, None)
    assert out.state.destination is None and [p.name for p in out.state.checkpoints] == ["Elm Park"]
    assert out.state.is_loop and out.state.stops[0].says == "after Elm Park"
    # One that ends somewhere else still does.
    on = [replace(out_and_home[0], place="Elm Halt"), out_and_home[1]]
    assert (await edits.apply(BLANK, on, find, None)).state.destination.name == "Elm Halt"
