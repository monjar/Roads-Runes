import asyncio

from app.core.geo import decode_polyline, encode_polyline
from app.routing.analysis import (
    analyse_elevation,
    cycleway_fraction,
    elevation_samples_from_coordinates,
    surface_composition,
    traffic_exposure,
)
from app.routing.custom_models import build_custom_model
from app.routing.engine import EngineRequest, SyntheticRouter
from app.routing.preferences import RoutePreferences
from app.routing.scoring import RiderLimits, RouteMetrics, score_route


def test_polyline_roundtrip():
    pts = [(51.5, -0.1), (51.501, -0.102), (51.49, -0.09)]
    assert decode_polyline(encode_polyline(pts)) == pts


def test_elevation_analysis_finds_climb():
    coords = [[0.0, 51.0 + i * 0.001, 10 + (i * 4 if i < 30 else 130 - (i - 30) * 4)] for i in range(60)]
    stats = analyse_elevation(elevation_samples_from_coordinates(coords))
    assert stats.total_ascent > 100
    assert stats.longest_climb is not None and stats.longest_climb.gain_meters > 100
    assert stats.max_gradient_percent > 2


def test_surface_composition_from_details():
    coords = [[0.0, 51.0 + i * 0.001, 0] for i in range(11)]
    comp = surface_composition(coords, [[0, 5, "asphalt"], [5, 10, "gravel"]])
    assert abs(comp["paved"] - 0.5) < 0.01 and abs(comp["gravel"] - 0.5) < 0.01


def test_scoring_prefers_new_territory_and_penalises_traffic():
    prefs = RoutePreferences(trafficAversion=0.9)
    rider = RiderLimits(30, 400, 8, 0.5, 0.2, True, True)
    quiet_new = RouteMetrics(
        30000,
        200,
        5,
        {"paved": 0.8, "gravel": 0.2, "trail": 0, "unknown": 0},
        0.5,
        0.1,
        0.7,
        1.0,
        2,
    )
    busy_old = RouteMetrics(30000, 200, 5, {"paved": 1.0, "gravel": 0, "trail": 0, "unknown": 0}, 0.1, 0.8, 0.0, 1.0, 0)
    assert score_route(quiet_new, prefs, rider, 30000)[0] > score_route(busy_old, prefs, rider, 30000)[0]


def test_synthetic_router_loop_returns_home():
    route = asyncio.run(
        SyntheticRouter().route(EngineRequest([(51.5, -0.1)], "gravel", round_trip_distance_m=20000, seed=3))
    )[0]
    assert route.coordinates[0][:2] == route.coordinates[-1][:2]
    assert 15000 < route.distance_m < 30000
    assert route.instructions[-1]["sign"] == "FINISH"


def test_synthetic_router_chain_elevation_is_plausible():
    # Regression: the chain path once added the raw seed (~1e9) to every elevation.
    router = SyntheticRouter()
    request = EngineRequest(
        points=[(51.49, -0.04), (51.46, -0.02), (51.49, -0.04)], profile="gravel", seed=2_950_368_196
    )
    route = asyncio.run(router.route(request))[0]
    elevations = [c[2] for c in route.coordinates]
    assert max(elevations) < 100 and min(elevations) >= 0


def _worth(model: dict, **here) -> float:
    """What a stretch of road is worth under a custom model, read the way GraphHopper does."""
    here = {"road_class": "RESIDENTIAL", "surface": "ASPHALT", "bike_network": "MISSING", **here}
    here = {"horse_rating": 0, "mtb_rating": 0, "average_slope": 0, **here}
    names = {v: v for v in ("MISSING", "ASPHALT", "PAVED", "CONCRETE", "PAVING_STONES", "COBBLESTONE")}
    names |= {v: v for v in ("GRAVEL", "FINE_GRAVEL", "COMPACTED", "UNPAVED", "DIRT", "GROUND", "GRASS", "SAND")}
    names |= {v: v for v in ("PRIMARY", "SECONDARY", "TERTIARY", "UNCLASSIFIED", "RESIDENTIAL")}
    names |= {v: v for v in ("CYCLEWAY", "TRACK", "PATH", "BRIDLEWAY")}
    worth, matched = 1.0, False
    for rule in model["priority"]:
        when = next(rule[k] for k in ("if", "else_if", "else") if k in rule)
        python = when.replace("||", " or ").replace("&&", " and ").replace("!(", "not (")
        holds = "else" in rule or bool(eval(python, {}, {**names, **here}))  # noqa: S307 - our own rules
        if "if" in rule:
            matched = False
        if holds and not matched:
            worth *= float(rule["multiply_by"])
        matched = matched or holds
    return worth


BIKES = ("ROAD", "GRAVEL", "MOUNTAIN", "HYBRID")


def _wish(bike: str = "HYBRID", activity: str = "RIDE", gravel_ok: bool = True, trails_ok: bool = True, **prefs):
    return build_custom_model(RoutePreferences(**prefs), bike, gravel_ok, trails_ok, activity)


def test_a_request_only_ever_tightens_the_graph():
    """GraphHopper's landmarks refuse a request that raises a priority above 1 or lowers
    distance_influence below the graph's own 25: the whole plan would come back a 400."""
    ends = (0.0, 0.3, 0.5, 0.8, 1.0)
    for value in ends:
        for bike in BIKES:
            for activity in ("RIDE", "RUN", "WALK"):
                for allowed in (True, False):
                    model = _wish(
                        bike,
                        activity,
                        allowed,
                        allowed,
                        gravelPreference=value,
                        trafficAversion=value,
                        cyclewayPreference=value,
                        hillTolerance=value,
                        scenicPreference=value,
                    )
                    assert all(0 < float(rule["multiply_by"]) <= 1 for rule in model["priority"])
                    assert model["distance_influence"] >= 25


def test_asking_for_gravel_makes_tarmac_the_worse_road():
    gravel = _wish(gravelPreference=0.9)
    assert _worth(gravel, surface="GRAVEL", road_class="TRACK") > 3 * _worth(gravel, surface="ASPHALT")
    # A track nobody wrote a surface for is not taken for tarmac; a street is.
    assert _worth(gravel, surface="MISSING", road_class="TRACK") > 3 * _worth(gravel, surface="MISSING")

    tarmac = _wish(gravelPreference=0.0)
    assert _worth(tarmac, surface="ASPHALT") > 3 * _worth(tarmac, surface="GRAVEL")
    refused = _wish("ROAD", gravel_ok=False, trails_ok=False, gravelPreference=0.9)
    assert _worth(refused, surface="ASPHALT") > 5 * _worth(refused, surface="GRAVEL"), "the bike cannot take it"


def test_quiet_roads_and_cycle_lanes_carry_real_weight():
    quiet = _wish(trafficAversion=0.95, cyclewayPreference=0)
    direct = _wish(trafficAversion=0.05, cyclewayPreference=0)
    assert _worth(quiet, road_class="PRIMARY") < 0.15 < 0.5 < _worth(direct, road_class="PRIMARY")

    # A track with a kerb makes the main road good, a painted lane makes it better than nothing.
    bare, painted, beside = (_worth(quiet, road_class="PRIMARY", horse_rating=lane) for lane in (0, 1, 2))
    assert bare < painted < beside

    lanes = _wish(cyclewayPreference=0.95)
    assert _worth(lanes, road_class="CYCLEWAY") > 3 * _worth(lanes)
    assert _worth(lanes, horse_rating=2) > _worth(lanes, horse_rating=1) > _worth(lanes)


def test_hills_follow_the_rider():
    flat, hilly = _wish(hillTolerance=0.0), _wish(hillTolerance=1.0)
    assert _worth(flat, average_slope=8) < _worth(flat, average_slope=5) < _worth(flat)
    assert _worth(hilly) < _worth(hilly, average_slope=6)


def test_a_track_beside_the_road_is_a_cycle_way_with_little_traffic():
    coords = [[0.0, 51.5, 0.0], [0.01, 51.5, 0.0], [0.02, 51.5, 0.0]]
    roads, networks = [[0, 2, "primary"]], [[0, 2, "missing"]]
    assert cycleway_fraction(coords, roads, networks) == 0.0
    assert cycleway_fraction(coords, roads, networks, [[0, 1, 0], [1, 2, 2]]) == 0.5
    assert traffic_exposure(coords, roads, [[0, 1, 0], [1, 2, 2]]) < traffic_exposure(coords, roads)


def test_stops_the_rider_asked_for_survive_a_crowd_of_better_placed_ones():
    """The Notting Hill case: a pub asked for by name sits 900 m off the line while
    eight other pubs sit right on it. The rider still gets the pub they named."""
    from app.routing.pois import attach_pois

    class Candidate:
        def __init__(self, ident: str, lat: float, lon: float) -> None:
            self.id, self.name, self.category = ident, ident, "PUB"
            self.latitude, self.longitude = lat, lon

    # A straight line east along 51.50.
    coords = [[-0.20 + i * 0.002, 51.50, 10.0] for i in range(60)]
    on_the_line = [Candidate(f"near-{i}", 51.50, -0.19 + i * 0.004) for i in range(8)]
    asked_for = Candidate("asked", 51.508, -0.19)  # ~900 m north of the route

    stops = attach_pois(
        coords,
        [*on_the_line, asked_for],
        preferred_category="PUB",
        preferred_position=0.5,
        required_ids={"asked"},
    )

    names = [s.name for s in stops]
    assert "asked" in names, names
    assert stops[0].name == "asked"  # listed first, whatever its detour
    assert stops[0].requested is True
    assert sum(1 for s in stops if not s.requested) <= 7
