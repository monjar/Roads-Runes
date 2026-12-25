"""Asks the Pathfinder for forty rides and measures how near each answer comes.

Usage (against a running API with developer sign-in, never production):
    python scripts/pathfinder_benchmark.py [--api http://127.0.0.1:8000/api/v1] [--only loop] [--json out.json]
    python scripts/pathfinder_benchmark.py --old     (the planner before 0.10.0, POST /routes/generate)

Each case sets some inputs and leaves the rest out: every one is optional. What is
scored is the line that came back, not what the planner says of it:

* musts: it starts and ends where asked, passes each checkpoint, a loop closes, and
  the stops asked for are on it;
* distance: within 10% of what was asked;
* surface: asking for more gravel, bike lanes or quiet gives more than not asking.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import statistics
import sys
import time
import uuid
from pathlib import Path
from typing import Any

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.core.geo import haversine_m  # noqa: E402

CUTTY = (51.4827, -0.0096)
PLACES = {
    "cutty sark": CUTTY,
    "tower bridge": (51.5055, -0.0754),
    "greenwich park": (51.4769, 0.0005),
    "tate modern": (51.5076, -0.0994),
    "crystal palace park": (51.4218, -0.0705),
    "richmond park": (51.4425, -0.2752),
    "victoria park": (51.5363, -0.0386),
    "elephant and castle": (51.4946, -0.1005),
    "blackheath": (51.4720, 0.0090),
    "burgess park": (51.4828, -0.0800),
    "dulwich park": (51.4447, -0.0790),
    "london bridge station": (51.5050, -0.0865),
}


def case(name: str, **wants: Any) -> dict[str, Any]:
    return {"name": name, **wants}


# to/start/via name a place above; near is how close "passes it" is (a park is big).
CASES = [
    case("nothing at all"),
    case("distance 5", km=5, loop=True),
    case("distance 10", km=10, loop=True),
    case("distance 25", km=25, loop=True),
    case("distance 50", km=50, loop=True),
    case("distance only 15", km=15),
    case("loop only", loop=True),
    case("one way 12", km=12, loop=False),
    case("to a place", to="tower bridge"),
    case("to a far place", to="richmond park", near=1500),
    case("to a place, 15 km", to="tower bridge", km=15),
    case("to a place, 25 km", to="tower bridge", km=25),
    case("to a place and back", to="tower bridge", loop=True),
    case("to a place and back, 30 km", to="tower bridge", loop=True, km=30),
    case("one checkpoint", via=["burgess park"], loop=True, near=400),
    case("three checkpoints", via=["burgess park", "tate modern", "victoria park"], loop=True, near=500),
    case("checkpoint and 25 km", via=["dulwich park"], loop=True, km=25, near=500),
    case("checkpoints to a place", via=["burgess park"], to="tate modern", near=400),
    case("starts elsewhere", start="london bridge station", km=12, loop=True),
    case("elsewhere to elsewhere", start="london bridge station", to="victoria park", near=700),
    case("elsewhere, checkpoint, 20 km", start="london bridge station", via=["victoria park"], loop=True, km=20, near=700),
    case("gravel", km=20, loop=True, prefs={"gravelPreference": 1.0}, more="gravel"),
    case("bike lanes", km=20, loop=True, prefs={"cyclewayPreference": 1.0}, more="cycleway"),
    case("quiet", km=20, loop=True, prefs={"trafficAversion": 1.0}, more="quiet"),
    case("gravel to a place", to="crystal palace park", near=900, prefs={"gravelPreference": 1.0}, more="gravel"),
    case("say: distance", say="a 10 km loop", km=10, loop=True),
    case("say: 20 km loop", say="about 20 km, start and finish here", km=20, loop=True),
    case("say: a place", say="take me to Tower Bridge", to="tower bridge"),
    case("say: place with its area", say="ride to the Tate Modern museum London", to="tate modern"),
    case("say: place and distance", say="10 km ride to Elephant and Castle", to="elephant and castle", km=10, near=500),
    case("say: a cafe", say="a 15 km loop with a nice cafe halfway", km=15, loop=True, stops=("cafe", 1)),
    case("say: two cafes", say="20 km loop through 2 nice cafes", km=20, loop=True, stops=("cafe", 2)),
    case("say: a pub", say="to Tower Bridge with a pub on the way", to="tower bridge", stops=("pub", 1)),
    case("say: gravel", say="20 km mostly gravel and off road, loop", km=20, loop=True, more="gravel"),
    case("say: through a place", say="25 km loop through Dulwich Park", km=25, loop=True, via=["dulwich park"], near=500),
    case("say: no main roads", say="quiet 20 km loop, avoid main roads", km=20, loop=True, more="quiet"),
    case("say: starts elsewhere", say="12 km loop starting from London Bridge station", start_said="london bridge station", km=12, loop=True, near=400),
    case("say: nonsense place", say="ride to Zxqwv Castle", unclear=True),
    case("most of it", to="tate modern", via=["burgess park"], km=18, prefs={"trafficAversion": 1.0}, near=400),
    case("all of it", start="london bridge station", to="victoria park", via=["tower bridge"], km=20, say="one cafe on the way, bike lanes please", prefs={"cyclewayPreference": 1.0}, stops=("cafe", 1), near=700),
]  # fmt: skip


def body(c: dict[str, Any]) -> dict[str, Any]:
    def at(name: str) -> dict[str, float]:
        return {"latitude": PLACES[name][0], "longitude": PLACES[name][1]}

    out: dict[str, Any] = {"origin": at(c.get("start", "cutty sark")), "activity": "RIDE"}
    said = c.get("say")
    if said:
        out["request"] = said
    # What the words already say is left for the words: that is the thing being tested.
    if not said or c["name"] == "all of it":
        if "to" in c:
            out["destination"] = at(c["to"])
        if "via" in c:
            out["waypoints"] = [at(v) for v in c["via"]]
        if "km" in c:
            out["distanceTargetKm"] = c["km"]
        if "loop" in c:
            out["loop"] = c["loop"]
        if "prefs" in c:
            out["preferences"] = c["prefs"]
    return out


def plan_body(c: dict[str, Any]) -> dict[str, Any]:
    """The same wishes as a plan: `POST /plans`."""
    old = body(c)
    prefs = old.get("preferences", {})
    here = {"latitude": CUTTY[0], "longitude": CUTTY[1]}
    state: dict[str, Any] = {
        "here": here,
        "activity": "RIDE",
        "start": old["origin"] if "start" in c else None,
        "destination": old.get("destination"),
        "checkpoints": old.get("waypoints", []),
        "distanceKm": old.get("distanceTargetKm"),
        "loop": old.get("loop"),
        "surface": {
            "gravel": 0.7 if "gravelPreference" in prefs else None,
            "bikeLanes": 0.7 if "cyclewayPreference" in prefs else None,
        },
        "quiet": 1.0 if "trafficAversion" in prefs else None,
    }
    return {"state": state, "text": c.get("say")}


def closest(route: dict[str, Any], place: tuple[float, float]) -> float:
    return min(haversine_m(place[0], place[1], p[1], p[0]) for p in route["coordinates"])


def share(route: dict[str, Any], kind: str) -> float:
    if kind == "cycleway":
        return float(route["cyclewayFraction"])
    if kind == "quiet":
        return 1.0 - float(route["trafficExposure"])
    loose = (
        "gravel",
        "trail",
        "unpaved",
        "dirt",
        "ground",
        "grass",
        "compacted",
        "fine_gravel",
        "sand",
        "earth",
        "mud",
    )
    return sum(v for k, v in route["surface"].items() if k.lower() in loose)


def misses(c: dict[str, Any], route: dict[str, Any]) -> list[str]:
    """The musts this route breaks."""
    pts, near, out = route["coordinates"], float(c.get("near", 300)), []
    start, end = (pts[0][1], pts[0][0]), (pts[-1][1], pts[-1][0])
    begin = PLACES[c.get("start_said") or c.get("start") or "cutty sark"]
    if haversine_m(*start, *begin) > max(300, near if c.get("start_said") else 0):
        out.append(f"starts {haversine_m(*start, *begin) / 1000:.1f} km off")
    if c.get("loop") and haversine_m(*start, *end) > 300:
        out.append("loop left open")
    if "to" in c:
        off = closest(route, PLACES[c["to"]]) if c.get("loop") else haversine_m(*end, *PLACES[c["to"]])
        if off > near:
            out.append(f"{off / 1000:.1f} km from {c['to']}")
    for via in c.get("via", []):
        if (off := closest(route, PLACES[via])) > near:
            out.append(f"misses {via} by {off / 1000:.1f} km")
    if "stops" in c:
        kind, count = c["stops"]
        held = [p for p in route["pois"] if kind in str(p.get("category", "")).lower()]
        on_it = [p for p in held if closest(route, (p["latitude"], p["longitude"])) < 150]
        if len(on_it) < count:
            out.append(f"{len(on_it)} of {count} {kind}s")
    return out


async def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--api", default="http://127.0.0.1:8000/api/v1")
    parser.add_argument("--only", default="")
    parser.add_argument("--old", action="store_true", help="ask the planner before 0.10.0")
    parser.add_argument("--together", type=int, default=3, help="requests at once (1 for honest timings)")
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    cases = [c for c in CASES if args.only in c["name"]]
    limit = asyncio.Semaphore(args.together)
    async with httpx.AsyncClient(base_url=args.api, timeout=120) as http:
        token = (
            await http.post("/auth/dev", json={"subject": f"bench-{uuid.uuid4().hex[:8]}", "displayName": "Bench"})
        ).json()
        http.headers["Authorization"] = f"Bearer {token['accessToken']}"
        await http.post("/character", json={"name": "Bench", "characterClass": "EXPLORER"})
        await http.post("/character/bikes", json={"name": "Hybrid", "bikeType": "HYBRID"})

        async def ask(payload: dict[str, Any]) -> tuple[float, httpx.Response]:
            async with limit:
                began = time.monotonic()
                answer = await http.post("/routes/generate" if args.old else "/plans", json=payload)
                return time.monotonic() - began, answer

        async def run(c: dict[str, Any]) -> dict[str, Any]:
            row: dict[str, Any] = {"case": c["name"], "wantsKm": c.get("km")}
            wishes = body if args.old else plan_body
            row["seconds"], answer = await ask(wishes(c))
            row["seconds"] = round(row["seconds"], 1)
            row["status"] = answer.status_code
            if answer.status_code not in (200, 201):
                row["musts"] = [] if c.get("unclear") else [f"HTTP {answer.status_code} {answer.text[:80]}"]
                return row
            data = answer.json()
            routes = data["alternatives"] if args.old else [o["route"] for o in data["options"]]
            row["options"], row["engine"] = len(routes), routes[0]["engine"] if routes else None
            if not args.old:
                row["said"] = data["messages"][-1]["text"] if data["messages"] else ""
                row["unmet"] = [k["text"] for k in data["options"][0]["checks"] if not k["met"]] if routes else []
            if not routes:
                asked = "; ".join(q["text"] for q in data["questions"]) or row["said"]
                row["musts"] = [] if c.get("unclear") else [f"no ride: {asked}"]
                return row
            row["km"] = [round(r["distanceMeters"] / 1000, 1) for r in routes]
            row["musts"] = misses(c, routes[0])
            if c.get("unclear"):
                row["musts"] = ["planned something else without asking"]
            if c.get("km"):
                row["offBy"] = round(abs(row["km"][0] - c["km"]) / c["km"], 2)
            if "more" in c:
                _, other = await ask(wishes({k: v for k, v in c.items() if k not in ("say", "prefs")}))
                found = other.json()
                first = found["alternatives"][0] if args.old else found["options"][0]["route"]
                before = share(first, c["more"])
                row["surface"] = [c["more"], round(before, 2), round(share(routes[0], c["more"]), 2)]
            return row

        rows = await asyncio.gather(*(run(c) for c in cases))
    for r in rows:
        km = f"{r.get('km', ['-'])[0]}/{r['wantsKm'] or '-'}"
        print(
            f"{r['case']:32} {r['seconds']:5.1f}s {r.get('options', 0)} {km:>10} {r.get('surface', '')} {'; '.join(r['musts'])}"
        )
    aimed = [r["offBy"] for r in rows if "offBy" in r]
    surfaces = [r["surface"] for r in rows if "surface" in r]
    took = [r["seconds"] for r in rows]
    print(
        f"\nmusts met {sum(not r['musts'] for r in rows)}/{len(rows)}"
        f" | distance within 10% {sum(o <= 0.1 for o in aimed)}/{len(aimed)}"
        f" | more of the surface {sum(a > b + 0.02 for _, b, a in surfaces)}/{len(surfaces)}"
        f" | median {statistics.median(took):.1f}s, worst {max(took):.1f}s"
    )
    if args.json:
        args.json.write_text(json.dumps(rows, indent=1))


if __name__ == "__main__":
    asyncio.run(main())
