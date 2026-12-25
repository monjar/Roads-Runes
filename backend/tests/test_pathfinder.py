"""The Pathfinder (0.10.0): plans where every input is optional, and changes to them by
talking. The roads are the synthetic router's and Claude's reading is scripted; what the
real ones do is scripts/pathfinder_benchmark.py's and the prompt suite's (evals/) to say."""

from __future__ import annotations

import itertools
import uuid

import httpx
import pytest

from app.core.geo import destination_point, haversine_m
from app.core.schemas import Coordinate
from app.db.session import get_session_factory
from app.discoveries.models import Discovery
from app.pathfinder import edits, places, shape
from app.pathfinder.shape import END, MUST, SHAPE, START, Node
from app.pathfinder.state import Avoided, Pin, PlanState, StopWish, SurfaceWish
from app.pathfinder.talk import SCHEMA, Change, checked

HOME = (51.4827, -0.0096)  # the Cutty Sark
HERE = {"latitude": HOME[0], "longitude": HOME[1]}


def at(bearing: float, metres: float) -> dict[str, float]:
    lat, lon = destination_point(*HOME, bearing, metres)
    return {"latitude": lat, "longitude": lon}


def says(op: str, **fields) -> dict:
    assert set(fields) <= set(SCHEMA["properties"]["changes"]["items"]["properties"])
    return {"op": op, **fields}


@pytest.fixture
def heard(app):
    """What Claude read, message by message."""

    def use(*readings: list[dict]) -> None:
        replies = iter(readings)

        class Reader:
            enabled = True

            async def extract(self, system, user, schema):
                return {"changes": next(replies)}

        app.state.pathfinder_llm = Reader()

    return use


@pytest.fixture
async def cafes(engine):
    """Twelve cafés around home, a kilometre and a half to four away."""
    async with get_session_factory()() as db:
        for i in range(12):
            lat, lon = destination_point(*HOME, i * 30, 1500 + 800 * (i % 4))
            db.add(Discovery(name=f"Café {i}", category="CAFE", latitude=lat, longitude=lon, source="osm"))
        await db.commit()


async def plan(client, text: str | None = None, status: int = 201, **state) -> dict:
    r = await client.post("/plans", json={"state": {"here": HERE, **state}, "text": text})
    assert r.status_code == status, r.text
    return r.json()


async def say(client, made: dict, text: str) -> dict:
    r = await client.post(
        f"/plans/{made['id']}/messages", json={"text": text, "selectedRouteId": made["selectedRouteId"]}
    )
    assert r.status_code == 200, r.text
    return r.json()


def ends(option: dict) -> tuple[tuple[float, float], tuple[float, float]]:
    line = option["route"]["coordinates"]
    return (line[0][1], line[0][0]), (line[-1][1], line[-1][0])


def km(option: dict) -> float:
    return option["route"]["distanceMeters"] / 1000


def passes(option: dict, place: dict, within_m: float = 300) -> bool:
    return any(
        haversine_m(place["latitude"], place["longitude"], c[1], c[0]) <= within_m
        for c in option["route"]["coordinates"]
    )


# --- every input is optional ----------------------------------------------------------

INPUTS = {
    "start": {"start": {**at(200, 1200), "name": "The Mill"}},
    "destination": {"destination": {**at(80, 4000), "name": "The Tower"}},
    "checkpoints": {"checkpoints": [{**at(140, 2500), "name": "The Oak"}]},
    "distance": {"distanceKm": 18},
    "loop": {"loop": True},
    "surface": {"surface": {"gravel": 0.5}},
}


@pytest.mark.parametrize(
    "given", [c for n in range(len(INPUTS) + 1) for c in itertools.combinations(INPUTS, n)], ids="+".join
)
async def test_any_subset_of_the_inputs_gives_rides_that_keep_every_must(explorer_client, given):
    wants = {k: v for name in given for k, v in INPUTS[name].items()}
    made = await plan(explorer_client, **wants)
    assert 1 <= len(made["options"]) <= 4, made["messages"]
    assert made["selectedRouteId"] == made["options"][0]["route"]["id"]
    assert len({o["name"] for o in made["options"]}) == len(made["options"])
    begins = wants.get("start", HERE)
    comes_home = wants.get("loop", "destination" not in wants)
    finish = begins if comes_home else wants["destination"]
    for option in made["options"]:
        first, last = ends(option)
        assert haversine_m(*first, begins["latitude"], begins["longitude"]) < 100
        assert haversine_m(*last, finish["latitude"], finish["longitude"]) < 100
        for must in [*wants.get("checkpoints", []), *([wants["destination"]] if "destination" in wants else [])]:
            assert passes(option, must)
    if "distance" in given:
        assert km(made["options"][0]) == pytest.approx(18, rel=0.1)
    # What was not asked for is not listed as if it had been.
    kinds = {c["kind"] for c in made["options"][0]["checks"]}
    assert ("distance" in kinds) == ("distance" in given)
    assert ("surface" in kinds) == ("surface" in given)


async def test_a_plan_keeps_what_was_asked_and_nothing_that_was_not(explorer_client):
    made = await plan(explorer_client, loop=True)
    assert made["state"]["distanceKm"] is None, "no hidden 25 km"
    again = (await explorer_client.get(f"/plans/{made['id']}")).json()
    assert again["state"] == made["state"] and len(again["options"]) == len(made["options"])


async def test_somebody_elses_plan_is_not_there(explorer_client, client):
    from tests.conftest import sign_in

    made = await plan(explorer_client)
    await sign_in(client, "somebody-else")
    assert (await client.get(f"/plans/{made['id']}")).status_code == 404
    assert (await client.get(f"/plans/{uuid.uuid4()}")).status_code == 404


# --- talking to it --------------------------------------------------------------------


async def test_make_it_go_through_two_nice_cafes(explorer_client, heard, cafes):
    heard([says("set_stops", kind="CAFE", number=2, nice=True)], [says("other_stops", kind="CAFE")])
    first = await plan(explorer_client, distanceKm=18, loop=True)
    second = await say(explorer_client, first, "Make it go through 2 nice cafes")

    ride = second["options"][0]
    on_it = [p for p in ride["route"]["pois"] if p["requested"]]
    assert len(on_it) == 2 and all(passes(ride, p, 100) for p in on_it)
    assert km(ride) == pytest.approx(18, rel=0.1), "the length asked for still stands"
    reply = second["messages"][-1]
    assert reply["role"] == "pathfinder"
    assert all(p["name"] in reply["text"] for p in on_it), "it names the cafés that are on the ride"

    third = await say(explorer_client, second, "different cafes")
    names = {p["name"] for p in third["options"][0]["route"]["pois"] if p["requested"]}
    assert len(names) == 2 and not names & {p["name"] for p in on_it}


async def test_a_stop_nobody_can_find_is_said_and_not_claimed(explorer_client, heard):
    heard([says("set_stops", kind="PUB", number=1)])
    first = await plan(explorer_client, distanceKm=12, loop=True)
    second = await say(explorer_client, first, "past a pub")
    check = next(c for c in second["options"][0]["checks"] if c["kind"] == "stop")
    assert not check["met"] and "No pub" in second["messages"][-1]["text"]


async def test_shorter_is_shorter_and_undo_brings_it_back(explorer_client, heard):
    heard([says("scale_distance", number=0.8)], [says("undo")])
    first = await plan(explorer_client, distanceKm=20, loop=True)
    second = await say(explorer_client, first, "shorter")
    assert km(second["options"][0]) == pytest.approx(0.8 * km(first["options"][0]), rel=0.1)
    assert second["canUndo"] and "shorter" in second["messages"][-1]["text"]
    third = await say(explorer_client, second, "undo that")
    assert [o["route"]["id"] for o in third["options"]] == [o["route"]["id"] for o in first["options"]]
    assert third["state"] == first["state"]
    r = await explorer_client.post(f"/plans/{first['id']}/undo")
    assert r.status_code == 200 and "nothing to undo" in r.json()["messages"][-1]["text"]


async def test_undo_said_with_something_else_does_both(explorer_client, heard, cafes):
    """ "Never mind that, a cafe instead": the café was thrown away with the undo."""
    heard(
        [says("set_distance", number=30)],
        [says("undo"), says("set_stops", kind="CAFE", number=1)],
        [says("undo")],
        [says("undo"), says("cannot", place="avoid traffic lights")],
        [says("undo"), says("set_distance", number=12)],
    )
    first = await plan(explorer_client, distanceKm=18, loop=True)
    longer = await say(explorer_client, first, "30 km")
    both = await say(explorer_client, longer, "undo that and add a cafe")
    assert both["state"]["distanceKm"] == 18 and km(both["options"][0]) == pytest.approx(18, rel=0.1)
    assert [s["kind"] for s in both["state"]["stops"]] == ["CAFE"]
    back = await say(explorer_client, both, "undo")
    assert back["state"] == first["state"] and back["messages"][-1]["text"] == "Back to how it was."
    assert not back["canUndo"]
    # With nothing to go back to, the rest is still done or answered.
    told = await say(explorer_client, back, "undo that, and no traffic lights")
    assert told["messages"][-1]["text"] == "I can't avoid traffic lights."
    shorter = await say(explorer_client, told, "undo that, 12 km")
    assert km(shorter["options"][0]) == pytest.approx(12, rel=0.1)


async def test_asking_about_a_stop_that_was_not_found_gives_the_reason(explorer_client, heard):
    heard([says("ask", topic="stops")])
    first = await plan(explorer_client, distanceKm=12, loop=True, stops=[{"kind": "PUB"}])
    told = await say(explorer_client, first, "where is my pub?")
    assert "No pub" in told["messages"][-1]["text"] and "Ask me for one" not in told["messages"][-1]["text"]


@pytest.mark.parametrize(
    ("like", "kept"),
    [("lunch", None), ("a pint", None), ("Coffee", None), ("pizza", "pizza"), ("vegan lunch", "vegan lunch"), (None, None)],
)  # fmt: skip
def test_the_meal_itself_is_nothing_a_place_must_have(like, kept):
    read = checked({"op": "set_stops", "kind": "FOOD", "number": 1, **({"like": like} if like else {})})
    assert read is not None and read.like == kept


def test_near_the_start_is_not_a_place():
    read = checked({"op": "set_stops", "kind": "BAKERY", "near": "the start"})
    assert read is not None and (read.near, read.part) == (None, "start")
    read = checked({"op": "set_stops", "kind": "PUB", "after": "start", "before": "the end"})
    assert read is not None and (read.after, read.before) == (None, None)
    kept = checked({"op": "set_stops", "kind": "BAKERY", "near": "Mile End"})
    assert kept is not None and (kept.near, kept.part) == ("Mile End", None)


async def test_thanks_changes_nothing(explorer_client, heard):
    heard([])
    first = await plan(explorer_client, distanceKm=10)
    second = await say(explorer_client, first, "thanks!")
    assert second["options"] == first["options"] and not second["canUndo"]


async def test_what_it_cannot_do_it_says(explorer_client, heard):
    heard([says("cannot", place="avoid traffic lights")])
    first = await plan(explorer_client, distanceKm=10)
    second = await say(explorer_client, first, "avoid traffic lights")
    assert second["messages"][-1]["text"] == "I can't avoid traffic lights."


async def test_without_claude_the_plan_stays_and_it_says_so(explorer_client, app):
    from app.core.llm import NullLLM

    app.state.pathfinder_llm = app.state.llm = NullLLM()
    made = await plan(explorer_client, "a 20 km loop")
    assert made["options"] == [] and "can't read messages" in made["messages"][-1]["text"]
    r = await explorer_client.patch(f"/plans/{made['id']}", json={"changes": {"distanceKm": 20, "loop": True}})
    assert km(r.json()["options"][0]) == pytest.approx(20, rel=0.1), "the buttons still work"


# --- places ---------------------------------------------------------------------------


def finds(monkeypatch, answers: dict[str, places.Answer]) -> None:
    async def find(settings, said, near, transport=None):
        return answers.get(said, places.Answer())

    monkeypatch.setattr("app.pathfinder.service.places.find", find)


async def test_an_unclear_place_is_asked_about_with_rides_to_the_likeliest_meanwhile(
    explorer_client, heard, monkeypatch
):
    north, south = at(0, 3000), at(180, 3000)
    options = [Pin(name="The Red Lion, North Road", **north), Pin(name="The Red Lion, South Road", **south)]
    finds(monkeypatch, {"Red Lion": places.Answer(options=options)})
    heard([says("set_destination", place="Red Lion")])
    made = await plan(explorer_client, "take me to the Red Lion")
    [question] = made["questions"]
    assert len(question["options"]) == 2 and "Red Lion, North Road" in made["messages"][-1]["text"]
    assert haversine_m(*ends(made["options"][0])[1], *north.values()) < 100

    r = await explorer_client.post(
        f"/plans/{made['id']}/answers", json={"questionId": question["id"], "optionId": question["options"][1]["id"]}
    )
    answered = r.json()
    assert answered["questions"] == [] and haversine_m(*ends(answered["options"][0])[1], *south.values()) < 100


async def test_a_place_that_is_not_there_is_not_ridden_past(explorer_client, heard, monkeypatch):
    finds(monkeypatch, {})
    heard([says("set_destination", place="Zxqwv Castle")])
    made = await plan(explorer_client, "ride to Zxqwv Castle")
    assert made["options"] == [] and "can't find Zxqwv Castle" in made["messages"][-1]["text"]
    # Tapped on the map instead.
    r = await explorer_client.post(
        f"/plans/{made['id']}/answers", json={"questionId": made["questions"][0]["id"], "place": at(90, 2000)}
    )
    assert r.json()["state"]["destination"]["name"] == "Zxqwv Castle" and r.json()["options"]


def photon(*rows: tuple) -> httpx.MockTransport:
    features = [
        {
            "properties": {"name": n, "osm_key": k, "osm_value": v, "street": s, "city": "London"},
            "geometry": {"coordinates": [p["longitude"], p["latitude"]]},
        }
        for n, k, v, s, p in rows
    ]
    return httpx.MockTransport(
        lambda r: httpx.Response(200, json={"features": features} if "photon" in str(r.url) else [])
    )


@pytest.mark.parametrize(
    ("said", "rows", "found"),
    [
        ("Tate Modern museum London", [("Tate Modern", "tourism", "museum", "Bankside", at(300, 5000))], "Tate Modern"),
        ("the Mayflower pub", [("The Mayflower", "amenity", "pub", "Quay St", at(0, 900))], "The Mayflower"),
        (
            "Windsor Castle",
            [
                ("Windsor Castle", "amenity", "pub", "Park Road", at(0, 8000)),
                ("Windsor Castle", "historic", "castle", "High St", at(270, 35000)),
            ],
            "35",
        ),
        (
            "Red Lion",
            [
                ("Red Lion", "amenity", "pub", "A St", at(0, 5000)),
                ("The Red Lion", "amenity", "pub", "B St", at(180, 6000)),
            ],
            None,
        ),
        (
            "Red Lion",
            [
                ("Red Lion", "amenity", "pub", "A St", at(0, 500)),
                ("The Red Lion", "amenity", "pub", "B St", at(180, 6000)),
            ],
            "Red Lion",
        ),
        (
            "Oak Common",
            [
                ("Oak Common", "railway", "station", "High St", at(0, 4900)),
                ("Oak Common", "leisure", "park", "The Drive", at(0, 5600)),
                ("Oak Common Gardens", "leisure", "garden", "The Drive", at(0, 5000)),
            ],
            "Oak Common",
        ),
        (
            "Isle of Elm",
            [
                ("Isle of Elm", "place", "locality", "Little Oak", at(270, 33_000)),
                ("Isle of Elm", "place", "island", "", at(200, 120_000)),
            ],
            "35",
        ),
        ("Zxqwv Castle", [("Quiet Cafe", "amenity", "cafe", "A St", at(0, 500))], None),
    ],
)
async def test_which_place_a_name_means(settings, monkeypatch, said, rows, found):
    monkeypatch.setattr(settings, "geocoding_enabled", True)
    places.clear_cache()
    answer = await places.find(settings, said, HOME, photon(*rows))
    if found == "35":
        assert answer.place and haversine_m(*HOME, *answer.place.point) > 30_000, "the castle, not the pub"
        if said == "Isle of Elm":
            assert haversine_m(*HOME, *answer.place.point) > 100_000, "the island, not a corner of a field"
    else:
        assert (answer.place.name if answer.place else None) == found


# --- changes to a plan ----------------------------------------------------------------


async def nowhere(said: str) -> places.Answer:
    return places.Answer()


async def applied(state: PlanState, *changes: Change, screen: edits.OnScreen | None = None) -> edits.Outcome:
    return await edits.apply(state, list(changes), nowhere, screen)


BLANK = PlanState(here=Coordinate(**HERE))


async def test_changes_leave_the_rest_of_the_plan_alone():
    state = BLANK.model_copy(update={"distanceKm": 20.0, "stops": [StopWish(kind="PUB", count=1)]})
    out = await applied(state, Change("set_stops", kind="CAFE", number=2, nice=True))
    assert out.state.distanceKm == 20 and [(w.kind, w.count) for w in out.state.stops] == [("PUB", 1), ("CAFE", 2)]
    assert state.stops == [StopWish(kind="PUB", count=1)], "the plan before is untouched, or undo has nothing to go to"
    out = await applied(out.state, Change("remove_stops", kind="PUB"))
    assert [w.kind for w in out.state.stops] == ["CAFE"]


async def test_length_is_changed_from_the_ride_on_screen():
    screen = edits.OnScreen(distance_m=24_000)
    assert (await applied(BLANK, Change("change_distance", number=5), screen=screen)).state.distanceKm == 29
    assert (await applied(BLANK, Change("scale_distance", number=0.5), screen=screen)).state.distanceKm == 12
    out = await applied(BLANK, Change("scale_distance", number=0.5))
    assert out.state.distanceKm is None and out.cannot


async def test_surfaces_never_come_to_more_than_the_ride():
    state = BLANK.model_copy(update={"surface": SurfaceWish(gravel=0.6, bikeLanes=0.5)})
    out = await applied(state, Change("set_surface", surface="offroad", share=0.7))
    assert out.state.surface.asked() == {"bikeLanes": 0.5, "gravel": 0.3, "offroad": 0.7}


async def test_a_quests_spotsstay():
    quest = Pin(id="quest0", name="The Old Mill", quest=True, **at(0, 1000))
    state = BLANK.model_copy(update={"checkpoints": [quest], "distanceKm": 20.0})
    out = await applied(state, Change("remove_checkpoint", place="old mill"))
    assert out.state.checkpoints == [quest] and "quest needs it" in out.cannot[0]
    out = await applied(state, Change("start_over"))
    assert out.state.checkpoints == [quest] and out.state.distanceKm is None


async def test_avoiding_a_road_on_screen_marks_where_it_runs():
    screen = edits.OnScreen(distance_m=9000, roads={"A2": [(51.48, -0.03), (51.47, -0.01)]})
    out = await applied(BLANK, Change("avoid", place="the A2"), screen=screen)
    assert [len(a.points) for a in out.state.avoid] == [2]
    # Not on this ride, but a road all the same: kept in mind for the next one.
    out = await applied(BLANK, Change("avoid", place="A102"))
    assert [a.name for a in out.state.avoid] == ["A102"] and not out.cannot
    out = await applied(BLANK, Change("avoid", place="Nowhere Lane"))
    assert out.state.avoid == [] and out.cannot


@pytest.mark.parametrize(
    "raw",
    [
        None,
        {},
        {"op": "fly"},
        says("set_distance"),
        says("set_stops", number=2),
        says("set_surface", surface="lava", share=1),
        says("set_destination", place="  "),
        says("set_loop", yes="maybe"),
    ],
)
def test_a_change_with_something_missing_is_dropped(raw):
    assert checked(raw) is None


def test_numbers_are_kept_in_range():
    assert checked(says("set_distance", number=5000)).number == 300
    assert checked(says("set_stops", kind="PUB", number=99)).number == 8


# --- shapes ---------------------------------------------------------------------------


def test_a_ring_is_as_long_as_asked_and_comes_home():
    for squash in (1.0, 0.5):
        nodes = shape.ring(HOME, 20_000, 45, squash)
        assert shape.crow_m(nodes) * shape.WINDING == pytest.approx(20_000, rel=0.02)
        assert (nodes[0].role, nodes[-1].role) == (START, END) and nodes[0].point == nodes[-1].point


def test_scaling_moves_only_our_own_points():
    far = destination_point(*HOME, 90, 5000)
    nodes = shape.bulge([Node(*HOME, START), Node(*far, MUST), Node(*HOME, END)], 1, 4000, 1)
    bigger = shape.scaled(nodes, 1.5)
    assert [n for n in bigger if n.role != SHAPE] == [n for n in nodes if n.role != SHAPE]
    assert shape.crow_m(bigger) > shape.crow_m(nodes) > 10_000


def test_a_dead_end_is_found_from_its_tip():
    line = [[0.0, 51.5], [0.001, 51.5], [0.002, 51.5], [0.002, 51.501], [0.002, 51.502]]
    there_and_back = [*line, line[3], line[2], [0.003, 51.5], [0.004, 51.5]]
    assert shape.spur_base(there_and_back, 4) == (2, 6)
    assert shape.spur_base(line, 2) == (2, 2)


def test_new_stops_go_where_the_ride_passes_them():
    ends_ = [Node(51.5, 0.0, START), Node(51.5, 0.01, MUST, "a"), Node(51.5, 0.02, END)]
    line = [[i / 1000, 51.5] for i in range(21)]
    out = shape.insert_along(ends_, line, [Node(51.5001, 0.015, "stop", "s"), Node(51.5001, 0.004, "stop", "t")])
    assert [n.ref for n in out] == [None, "t", "a", "s", None]


def test_avoided_ground_reaches_the_router(settings):
    from app.pathfinder.search import Rider, Roads
    from app.routing.engine import SyntheticRouter
    from app.routing.preferences import RoutePreferences

    state = BLANK.model_copy(update={"avoid": [Avoided(name="Peckham", around=Pin(**at(180, 3000)), radiusMeters=900)]})
    rider = Rider("RIDE", "HYBRID", True, True, RoutePreferences(), 4.0, 20.0)
    assert Roads(SyntheticRouter(), rider, state).around[0][2] == 900


async def test_a_quest_opens_on_the_route_its_card_shows(explorer_client):
    c = explorer_client
    board = (await c.post("/quests/generate", json={**HERE, "count": 6})).json()["items"]
    quest = next(q for q in board if q["objectives"][0]["latitude"])
    own = (await c.get(f"/quests/{quest['id']}/route", params=HERE)).json()
    made = (await c.post("/plans", json={"state": {"here": HERE}, "questId": quest["id"]})).json()
    assert made["selectedRouteId"] == own["id"] == made["options"][0]["route"]["id"]
    assert "your quest's route" in made["messages"][0]["text"] and len(made["options"]) <= 4
    assert any(p["quest"] for p in made["state"]["checkpoints"])
    # Asking for something else is not asking for that route.
    longer = await c.post("/plans", json={"state": {"here": HERE, "distanceKm": 40}, "questId": quest["id"]})
    assert own["id"] not in [o["route"]["id"] for o in longer.json()["options"]]


async def test_a_sealed_quest_is_not_laid_out_on_the_map(explorer_client):
    sealed = (await explorer_client.post("/quests/sealed", json={"minutes": 40, **HERE})).json()
    r = await explorer_client.post("/plans", json={"state": {"here": HERE}, "questId": sealed["id"]})
    assert r.status_code == 409 and r.json()["error"]["code"] == "ROUTE_SEALED"


async def test_a_rider_who_counts_in_miles_is_told_in_miles(explorer_client, heard):
    client = explorer_client
    me = (await client.get("/users/me")).json()
    r = await client.patch("/users/me", json={"settings": {**me["settings"], "units": "IMPERIAL"}})
    assert r.status_code == 200, r.text
    made = (await client.post("/plans", json={"state": {"here": HERE, "distanceKm": 20}})).json()
    heard([says("scale_distance", number=0.6)])
    told = (await client.post(f"/plans/{made['id']}/messages", json={"text": "shorter"})).json()["messages"][-1]["text"]
    assert " mi" in told and " km" not in told


# --- what a change is answered with -------------------------------------------------


def test_moving_the_start_is_what_the_reply_talks_about():
    from app.pathfinder import words

    here = Coordinate(**HERE)
    before = PlanState(here=here, distanceKm=10, loop=True)
    there = at(90, 3000)
    after = before.model_copy(update={"start": Pin(id="s", name="London Bridge station", **there)})
    said = words.answer(before, after, [], 10_000, 10_050, 4, [])
    assert said == "Starts from London Bridge station. Still 10 km."


def test_flatter_says_how_much_flatter():
    from app.pathfinder import words

    before = PlanState(here=Coordinate(**HERE), loop=True)
    after = before.model_copy(update={"hills": 0.1})
    checks = [{"kind": "hills", "met": True, "text": "240 m of climbing"}]
    said = words.answer(before, after, checks, 30_000, 30_050, 4, [], climb_change=-48.0)
    assert said == "240 m of climbing, 48 m less. Still 30 km."


async def test_spotsfurther_apart_than_the_distance_are_said_to_be(explorer_client):
    far = {"id": "a", **at(90, 9000), "name": "The far mill"}
    made = await plan(explorer_client, distanceKm=10, checkpoints=[far], loop=True)
    assert "Your places alone need" in made["messages"][-1]["text"]
    assert not any("alone" in c["text"] for o in made["options"] for c in o["checks"])


async def test_no_ride_is_called_way_1(explorer_client):
    made = await plan(explorer_client, distanceKm=20, loop=True)
    names = [o["name"] for o in made["options"]]
    assert len(set(names)) == len(names)
    assert not [n for n in names if n.startswith("Way ")]


async def test_a_loop_can_be_ridden_the_other_way_round(explorer_client, heard):
    heard([says("reverse")], [says("reverse")])
    a = {"id": "a", **at(20, 2500), "name": "The mill"}
    b = {"id": "b", **at(100, 2500), "name": "The lock"}
    made = await plan(explorer_client, checkpoints=[a, b], loop=True)
    turned = await say(explorer_client, made, "the other way round")
    assert [p["name"] for p in turned["state"]["checkpoints"]] == ["The lock", "The mill"]
    assert turned["messages"][-1]["text"].startswith("The other way round now.")

    def first_met(p: dict) -> str:
        line = p["options"][0]["route"]["coordinates"]
        near = {
            n: min(range(len(line)), key=lambda i: haversine_m(line[i][1], line[i][0], *q)) for n, q in spots.items()
        }
        return min(near, key=near.get)

    spots = {"mill": (a["latitude"], a["longitude"]), "lock": (b["latitude"], b["longitude"])}
    assert (first_met(made), first_met(turned)) == ("mill", "lock")

    one_way = await plan(explorer_client, destination=a, loop=False)
    refused = await say(explorer_client, one_way, "the other way round")
    assert "Swap its start and end" in refused["messages"][-1]["text"]


async def test_the_way_home_is_not_the_way_out(explorer_client, app):
    """Across a river a guess to one side finds no other bridge; closing the first one does."""
    from app.pathfinder import search as finder
    from app.routing.engine import SyntheticRouter

    class OneBridge(SyntheticRouter):
        """Every way over goes by one bridge until it is closed, and then by another."""

        name = "graphhopper"
        near, far = (at(90, 1000), at(18.4, 3160))

        async def route(self, request):
            points = [request.points[0]]
            for a, b in itertools.pairwise(request.points):
                if (a[1] - over) * (b[1] - over) < 0:
                    bridge = self.far if request.exclude_points or a[0] > high or b[0] > high else self.near
                    points.append((bridge["latitude"], bridge["longitude"]))
                points.append(b)
            types = ["break", *["through"] * (len(points) - 2), "break"]
            return await super().route(finder.replace(request, points=points, location_types=types))

    over, high = at(90, 1000)["longitude"], at(0, 1500)["latitude"]
    app.state.router = OneBridge()
    made = await plan(explorer_client, checkpoints=[{"id": "a", **at(90, 2000), "name": "The mill"}], loop=True)
    first = made["options"][0]
    assert first["route"]["selfOverlap"] is None or first["route"]["selfOverlap"] < 0.5
    assert not any(c["kind"] == "back" for c in first["checks"])
    shortest = made["options"][-1]
    assert shortest["route"]["distanceMeters"] < 0.8 * first["route"]["distanceMeters"]
    assert "Comes back the same way" in [c["text"] for c in shortest["checks"]]


def test_stops_are_listed_in_the_order_they_are_reached_and_once_each():
    from types import SimpleNamespace

    from app.routing.pois import attach_pois

    line = [[p["longitude"], p["latitude"]] for p in (at(90, m) for m in range(0, 5001, 50))]

    def place(name: str, metres: float) -> SimpleNamespace:
        return SimpleNamespace(id=uuid.uuid4(), name=name, category="LANDMARK", **at(90, metres))

    asked = place("The Mill", 4000)
    places = [asked, place("War Memorial", 2000), place("War Memorial", 2030), place("The Lock", 1000)]
    stops = attach_pois(line, places, required_ids={str(asked.id)})
    assert [s.name for s in stops] == ["The Lock", "War Memorial", "The Mill"]
