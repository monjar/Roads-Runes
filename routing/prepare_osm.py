"""Makes an OpenStreetMap extract smaller, and says two things GraphHopper cannot read.

    uv run --no-project --with osmium python routing/prepare_osm.py IN.osm.pbf OUT.osm.pbf

Kept: ways a rider or walker may use with the points on them, and the cycle and walking
routes over them. Buildings, shops and the rest go, which is most of the file.

GraphHopper 10 has no field for a cycle lane on a road, and none of its own can be added
without building it from source. `horse_scale` is one it reads and we have no use for, so
that is where the lane goes (`horse_rating` in a custom model):

    horse_rating == 2   a track beside the road, apart from the cars
    horse_rating == 1   a painted lane

A track with no surface written down gets the one its `tracktype` means.
"""

from __future__ import annotations

import sys
import time

import osmium

# Never routed on here; `import.osm.ignored_highways` in config.yml drops them too.
SKIPPED = {"motorway", "motorway_link", "proposed", "construction", "abandoned", "razed", "raceway", "platform",
           "corridor", "elevator", "bus_stop", "rest_area", "services", "escape"}
KEPT_TAGS = {"highway", "name", "ref", "surface", "smoothness", "tracktype", "oneway", "junction", "access", "bicycle",
             "foot", "vehicle", "motor_vehicle", "horse", "designation", "service", "segregated", "sidewalk", "tunnel",
             "bridge", "layer", "ford", "maxspeed", "sac_scale", "mtb:scale", "mtb:scale:uphill", "mtb:scale:imba",
             "class:bicycle", "bicycle_road", "cyclestreet", "footway", "incline", "conveying", "motorroad",
             "bicycle:conditional", "access:conditional", "foot:conditional", "lcn", "rcn", "ncn"}
KEPT_PREFIXES = ("cycleway", "oneway:")
SIDES = ("cycleway", "cycleway:both", "cycleway:left", "cycleway:right")
TRACK_VALUES = {"track", "opposite_track"}
LANE_VALUES = {"lane", "opposite_lane"}
TRACK_SURFACE = {"grade1": "compacted", "grade2": "gravel", "grade3": "compacted", "grade4": "ground",
                 "grade5": "ground"}


def cycle_lane(tags: dict[str, str]) -> str | None:
    """What a road has for bikes, as the `horse_scale` value that carries it."""
    values = {tags.get(key) for key in SIDES}
    if values & TRACK_VALUES:
        return "demanding"
    if values & LANE_VALUES:
        # "lane" is also written for a sliver of paint cars may cross; that is no lane.
        kinds = {tags.get(f"{key}:lane") for key in SIDES}
        return None if kinds & {"advisory"} and not kinds & {"exclusive"} else "common"
    return None


def rewritten(tags: dict[str, str]) -> dict[str, str]:
    kept = {k: v for k, v in tags.items() if k in KEPT_TAGS or k.startswith(KEPT_PREFIXES)}
    if lane := cycle_lane(tags):
        kept["horse_scale"] = lane
    if tags["highway"] == "track" and "surface" not in tags and (surface := TRACK_SURFACE.get(tags.get("tracktype", ""))):
        kept["surface"] = surface
    return kept


def main(source: str, target: str) -> None:
    started = time.time()
    used = osmium.IdTracker()
    ways = 0
    roads = osmium.filter.KeyFilter("highway")
    for way in osmium.FileProcessor(source, osmium.osm.WAY).with_filter(roads):
        if way.tags["highway"] in SKIPPED or way.tags.get("area") == "yes":
            continue
        ways += 1
        for node in way.nodes:
            used.add_node(node.ref)
    print(f"{ways:,} ways  {time.time() - started:.0f} s", flush=True)

    nodes = lanes = 0
    with osmium.SimpleWriter(target, overwrite=True) as out:
        for node in osmium.FileProcessor(source, osmium.osm.NODE).with_filter(used.id_filter()):
            nodes += 1
            out.add_node(node)
        print(f"{nodes:,} points  {time.time() - started:.0f} s", flush=True)
        for way in osmium.FileProcessor(source, osmium.osm.WAY).with_filter(roads):
            if way.tags["highway"] in SKIPPED or way.tags.get("area") == "yes":
                continue
            tags = rewritten(dict(way.tags))
            lanes += "horse_scale" in tags
            out.add_way(way.replace(tags=tags))
        routes = osmium.filter.TagFilter(("route", "bicycle"), ("route", "mtb"), ("route", "foot"), ("route", "hiking"))
        for relation in osmium.FileProcessor(source, osmium.osm.RELATION).with_filter(routes):
            out.add_relation(relation)
    print(f"{lanes:,} roads with a cycle lane  {time.time() - started:.0f} s", flush=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
