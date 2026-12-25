"""What a rider is told at the points a route was planned through.

A router announces every one of them ("Waypoint 1"), and most are only there to give the
route its shape. The ones that are a quest's place or an asked-for stop are told by name,
and the rest are not told at all. The Pathfinder's own routes do the same (`_tidy`).
"""

from typing import Any

from app.core.geo import haversine_m

# A place is reached from its nearest road, which can be a little way off.
NEAR_M = 80.0


def tell_stops(instructions: list[dict[str, Any]], places: list[tuple[float, float, str]]) -> list[dict[str, Any]]:
    """`places`: latitude, longitude and the words for it."""
    out: list[dict[str, Any]] = []
    left = list(places)
    for ins in instructions:
        if ins.get("sign") != "WAYPOINT":
            out.append({**ins, "index": len(out)})
            continue
        near = [(haversine_m(ins["latitude"], ins["longitude"], p[0], p[1]), n) for n, p in enumerate(left)]
        away, n = min(near, default=(float("inf"), 0))
        if away <= NEAR_M:
            # Told once: a road back past the place is not another stop.
            out.append({**ins, "index": len(out), "text": left.pop(n)[2]})
        elif out:
            last = out[-1]
            last["distanceMeters"] = round(last["distanceMeters"] + ins["distanceMeters"], 1)
            last["durationSeconds"] += ins["durationSeconds"]
    return out
