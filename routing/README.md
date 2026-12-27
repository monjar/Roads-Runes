# Routing (GraphHopper + Valhalla + OpenStreetMap)

## Coverage: GraphHopper where it has a graph, Valhalla everywhere else

GraphHopper routes only inside the extract it imported (Greater London by
default). With `ROUTING_ENGINE=auto` (the default) the API builds a
`RegionalRouter` (`app/routing/engine.py`): a request goes to GraphHopper when
all its points, and for a loop the circle it may sweep, lie inside the graph's
bounding box (`GET /info`), and to Valhalla (`app/routing/valhalla.py`)
otherwise, or when GraphHopper fails. One that is down is left alone for 30 seconds
and then tried again, also when it was down as the API started. Valhalla defaults to the public FOSSGIS
server (`https://valhalla1.openstreetmap.de`: no key, fair use, development
only); production points `VALHALLA_URL` at a self-hosted Valhalla built from
planet tiles (`VALHALLA_API_KEY` is sent as `api_key` if the host needs one).

| `ROUTING_ENGINE` | behaviour |
|---|---|
| `auto` | GraphHopper inside its graph, Valhalla elsewhere; Valhalla alone if GraphHopper is down |
| `graphhopper` | GraphHopper only (synthetic fallback in development) |
| `valhalla` | Valhalla only |
| `synthetic` | geometric test routes |

The rider's preferences drive both engines: GraphHopper gets the custom-model
overlay below, Valhalla the bicycle costing from `valhalla_costing()` (bike
type Road/Cross/Mountain/Hybrid; `use_roads` from traffic and cycleway
preference; `use_hills` from hill tolerance; `avoid_bad_surfaces` from gravel
appetite and what the bike can ride). Valhalla has no round-trip algorithm, so
a loop runs through three waypoints on a circle through the origin (the seed
picks its side and direction) and is rescaled once toward the target
distance. Surface, road class and cycle network come from a
`trace_attributes` call over the route (exact walk, or map matching when a
loop doubles back), laid onto the route by distance and translated into
GraphHopper's detail format, so the analysis and scoring below do not care
which engine answered. `RouteOption.engine` records which one did.

Google's Routes API was considered and rejected: its terms do not allow its
results on a non-Google map (the apps draw MapLibre with OpenFreeMap tiles),
and its cycling mode has no bike types, surfaces or round trips.

## The graph

`config.yml` configures a GraphHopper 10 instance (image pinned to
`israelhikingmap/graphhopper:10.2`) with two profiles:

| profile | for | says |
|---|---|---|
| `bike` | rides, whatever the bike | no motorways, trunk roads or steps; `bike_access`; private roads all but shut |
| `foot` | runs and walks | the same for `foot_access` |

They say only where each may go. The kind of bike and what the rider asked for come with
every request (below). Four bike profiles used to do part of that work, and each kept its
own landmarks, three quarters of the graph: too much memory for all of England, and still
nothing for feet.

There are no landmarks at all now. On all of England, with two CPUs, plans of 20 km rides
took 0.7 to 2.9 s without them and 0.8 to 6.6 s with twelve for bikes, and came back with
the same rides. They cost another nine minutes to build and half as much disk again.
Landmarks help on journeys across a country; a ride's legs are a few kilometres long.

A request can lower a road's priority and never raise it, so nothing a rider asks for can
open a road these profiles shut (spec §75).

### The map it is built from

`prepare_osm.py` goes over a Geofabrik extract before GraphHopper sees it. It keeps roads,
paths and signed cycling and walking routes, a quarter of the file, and does two things
GraphHopper cannot:

* **Cycle lanes.** GraphHopper 10 has no field for them. They are written into one the app
  has no other use for, `horse_rating`: 1 a painted lane, 2 a track beside the road. The API
  calls it `cycle_lane` from there on.
* **Tracks with no surface** take one from their `tracktype`.

```bash
make osm                                          # Greater London
make osm REGION=europe/united-kingdom             # or all of it, given 11 GB (.github/workflows/router-map.yml)
make routing
```

`make osm` needs `uv`. The first start builds `data/graph-cache`, and SRTM elevation tiles
under `data/elevation-cache`; both are git-ignored. A graph from before 0.10 has the old
profiles: the API logs `graphhopper_graph_out_of_date` and uses Valhalla until it is rebuilt.

## What the backend sends

`app/routing/engine.py` posts to `POST /route`:

```json
{
  "profile": "bike",
  "points": [[lon, lat], ...],
  "elevation": true,
  "points_encoded": false,
  "instructions": true,
  "details": ["surface", "road_class", "road_environment", "bike_network", "average_slope", "horse_rating"],
  "ch.disable": true,
  "custom_model": { "priority": [...], "speed": [...], "distance_influence": 100 },
  "algorithm": "round_trip",
  "round_trip.distance": 30000,
  "round_trip.seed": 42,
  "heading": 135
}
```

* **Loops** use `algorithm=round_trip` with `round_trip.distance` and a seed
  derived from the user and origin, so the three alternatives (Relaxed,
  Adventure, Gravel/Scenic/Challenge) differ in shape and preference overlay.
  When a quest has a destination, `heading` points the loop towards it and the
  destination is added as a via-point instead.
* **Point-to-point** requests use `algorithm=alternative_route` with
  `alternative_route.max_paths=3`.
* The request-time `custom_model` is generated from the rider's wishes
  (`app/routing/custom_models.py`, which says what each is worth).
* A request-time `distance_influence` is 30 for a strong wish, worth a long way round, up
  to 100 for none. Priorities stay at 1 or below, so a graph with landmarks would take them.
* Enum values in custom models must exist in GraphHopper 10 (e.g. there is no
  `surface == MUD`); an unknown value stops the server at startup.

## On Fly (`infra/fly/router`)

Measured on 2026-12-24 from a Mac over Fly's private network, about 40 ms away, on a
performance-2x with 4 GB:

| | |
|---|---|
| Waking from suspend | 0.7 to 3.8 s |
| Waking from stop | 27 s: it reads the whole map from disk |
| A ride of 12 to 60 km | 0.1 to 0.25 s, once warm |
| Ten loops at once | 0.6 s |
| The Pathfinder's 40 requests | median 4.0 s, worst 11.1 s, every must kept, 26 of 26 distances within 10% |

## How the backend uses the response

* `points.coordinates` (with elevation) → resampled every 100 m into
  `elevationSamples`; ascent/descent, highest point, max gradient, climbs
  (`app/routing/analysis.py`).
* `details.surface` → surface composition buckets (paved / gravel / trail).
* `details.road_class`, `details.bike_network` and the cycle lanes → cycleway fraction and
  traffic exposure (weighted by road class; a track beside the road takes the traffic away).
* `instructions` → turn-by-turn with GraphHopper `sign` mapped to
  `LEFT/RIGHT/...` (`SIGN_MAP`).

Route scoring weights live in `backend/app/routing/config/scoring.json`.
