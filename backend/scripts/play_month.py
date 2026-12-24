"""Plays a month of outings in about half a minute, and counts what comes back (0.9.3).

Usage:
    python scripts/play_month.py [--class WIZARD] [--days 30] [--level 15] [--seed 1] [--json out.json]

A rider opens the app every day at the same front door, opens the nearest chest and
finishes a quest. The places are real (the London tiles `route_diversity.py` imported
from OpenStreetMap), the roads are not (the synthetic router: this measures the board
and the map, not the routing), and the clock is moved a day at a time.

It answers what riding for two months found: how often is it the same chest, and how
often is it the same quest?
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import shutil
import sys
import tempfile
import uuid
from collections import Counter
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
PLACES = HERE / ".route_diversity_cache" / "places.db"
sys.path.insert(0, str(HERE.parent))

HOME = (51.4827, -0.0096)  # the Cutty Sark: nobody lives there


class Clock(datetime):
    """`datetime` whose now() is wherever the month has got to."""

    at: datetime = datetime(2026, 11, 2, 9, 0, tzinfo=UTC)

    @classmethod
    def now(cls, tz=None):  # noqa: ANN001
        return cls.at.astimezone(tz) if tz else cls.at.replace(tzinfo=None)


def trace(route: dict[str, Any], started: datetime, speed_mps: float = 5.0) -> list[dict[str, Any]]:
    """Fixes along a route's own line, every ten seconds or so."""
    from app.core.geo import haversine_m

    out: list[dict[str, Any]] = []
    along = 0.0
    last = None
    for lon, lat, *_ in route["coordinates"]:
        if last is not None:
            step = haversine_m(last[0], last[1], lat, lon)
            pieces = max(1, int(step // 50))
            for k in range(1, pieces + 1):
                f = k / pieces
                out.append((last[0] + (lat - last[0]) * f, last[1] + (lon - last[1]) * f, along + step * f))
            along += step
        else:
            out.append((lat, lon, 0.0))
        last = (lat, lon)
    return [
        {
            "latitude": a,
            "longitude": b,
            "timestamp": (started + timedelta(seconds=m / speed_mps)).isoformat(),
            "altitudeMeters": 10,
            "horizontalAccuracyMeters": 5,
            "speedMps": speed_mps,
        }
        for a, b, m in out
    ]


async def play(args: argparse.Namespace, folder: Path) -> dict[str, Any]:
    shutil.copy(PLACES, folder / "month.db")
    os.environ.update(
        ENVIRONMENT="test",
        DEV_AUTH_ENABLED="true",
        JWT_SECRET="play-month",
        JOB_QUEUE="inline",
        LLM_PROVIDER="none",
        POI_IMPORT_ENABLED="false",
        GEOCODING_ENABLED="false",
        ROUTING_ENGINE="synthetic",
        ACCESS_TOKEN_TTL_SECONDS=str(400 * 86_400),
        DATABASE_URL=f"sqlite+aiosqlite:///{folder / 'month.db'}",
        FEATURE_FLAGS="!fog_of_war,party_quests,story_quests",
        RATE_LIMIT_PER_MINUTE="1000000",  # a month goes by in half a minute
        LOG_LEVEL="CRITICAL",
    )
    from httpx import ASGITransport, AsyncClient
    from sqlalchemy import select

    from app.characters.models import Character
    from app.core import security
    from app.core.config import get_settings
    from app.db import base
    from app.db.models import Base
    from app.db.session import configure_engine, get_session_factory, make_engine
    from app.jobs.handlers import HANDLERS
    from app.jobs.queue import InlineJobQueue
    from app.main import build_state, create_app
    from app.world_objects import service as world

    security.datetime = Clock  # every utcnow() in the app is one of these two
    base.datetime = Clock
    get_settings.cache_clear()
    settings = get_settings()
    engine = make_engine(settings.database_url)
    async with engine.begin() as conn:
        # Its places are kept; everything a rider made in it is not this rider's.
        keep = {"discoveries", "poi_import_areas"}
        tables = [t for t in Base.metadata.sorted_tables if t.name not in keep]
        await conn.run_sync(lambda c: Base.metadata.drop_all(c, tables=tables))
        await conn.run_sync(Base.metadata.create_all)
    configure_engine(engine)
    app = create_app(settings)
    await build_state(app, settings)
    app.state.jobs = InlineJobQueue(HANDLERS, background=False)

    chests: list[str] = []
    offered: list[tuple[int, str, str]] = []  # (day, template, place)
    story: list[tuple[int, str]] = []  # the campaign's own steps: authored, and in order
    done: list[tuple[int, str]] = []
    problems: Counter[str] = Counter()
    chestless = 0
    seen_quests: set[str] = set()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://local/api/v1", timeout=120) as c:

        async def ask(method: str, path: str, **kw: Any) -> Any:
            r = await c.request(method, path, **kw)
            if r.status_code >= 400:
                code = (r.json().get("error") or {}).get("code") if "json" in r.headers.get("content-type", "") else ""
                problems[f"{method} {path.split('?')[0][:28]} {r.status_code} {code}"] += 1
                return None
            return r.json() if r.content else {}

        # The seed of a board is the rider's id: a fixed one makes two runs the same month.
        token = await ask("POST", "/auth/dev", json={"subject": f"month-{args.seed}", "displayName": "Month"})
        c.headers["Authorization"] = f"Bearer {token['accessToken']}"
        await ask("POST", "/character", json={"name": "Rowan", "characterClass": args.character_class})
        await ask("POST", "/character/bikes", json={"name": "Hybrid", "bikeType": "HYBRID"})
        async with get_session_factory()() as db:
            character = await db.scalar(select(Character))
            character.overall_level = character.class_level = args.level
            await db.commit()

        here = {"latitude": HOME[0], "longitude": HOME[1]}
        start = Clock.at
        for day in range(args.days):
            Clock.at = start + timedelta(days=day)
            world._checked.clear()  # the machine slept overnight, as Fly's does
            found = await ask("GET", "/world/objects", params={**here, "radiusMeters": 6000}) or []
            near = sorted(
                (o for o in found if o["kind"] == "CHEST" and o["status"] == "SPAWNED"),
                key=lambda o: (o["latitude"] - HOME[0]) ** 2 + ((o["longitude"] - HOME[1]) * 0.62) ** 2,
            )
            if near:
                box = near[0]
                spot = {"latitude": box["latitude"], "longitude": box["longitude"], "horizontalAccuracyMeters": 5}
                if await ask("POST", f"/world/objects/{box['id']}/claim", json=spot):
                    chests.append(str(box["anchorName"] or f"{box['latitude']:.4f},{box['longitude']:.4f}"))
            else:
                chestless += 1

            page = await ask("GET", "/quests", params={**here, "status": "AVAILABLE"}) or {"items": []}
            for q in page["items"]:
                if q["id"] not in seen_quests:
                    seen_quests.add(q["id"])
                    spots = [
                        o for o in q["objectives"] if o.get("latitude") and o["objectiveType"] != "RETURN_TO_START"
                    ]
                    place = f"{spots[0]['latitude']:.4f},{spots[0]['longitude']:.4f}" if spots else ""
                    if q.get("storyQuestId"):
                        story.append((day, q["templateId"]))
                    else:
                        offered.append((day, q["templateId"], place))
            if not page["items"]:
                problems["a day with an empty board"] += 1
                continue
            quest = page["items"][day % len(page["items"])]
            if not await ask("POST", f"/quests/{quest['id']}/accept"):
                continue
            route = await ask("GET", f"/quests/{quest['id']}/route", params=here)
            if route:
                Clock.at += timedelta(hours=1)
                pts = trace(route, Clock.at)
                Clock.at += timedelta(seconds=route["distanceMeters"] / 5 + 60)
                ride = await ask(
                    "POST",
                    "/rides",
                    json={"clientRideId": str(uuid.uuid4()), "startedAt": pts[0]["timestamp"], "questId": quest["id"]},
                )
                await ask(
                    "POST",
                    f"/rides/{ride['id']}/complete",
                    json={
                        "endedAt": pts[-1]["timestamp"],
                        "distanceMeters": route["distanceMeters"],
                        "durationSeconds": int(route["distanceMeters"] / 5),
                        "points": pts,
                    },
                )
            after = await ask("GET", f"/quests/{quest['id']}")
            done.append((day, f"{quest['templateId']}:{after['status'] if after else '?'}"))
            if after and after["status"] not in ("COMPLETED",):
                await ask("POST", f"/quests/{quest['id']}/abandon")

    def gaps(pairs: list[tuple[int, str]]) -> list[int]:
        last: dict[str, int] = {}
        out = []
        for day, key in pairs:
            if key and key in last:
                out.append(day - last[key])
            last[key] = day
        return out

    templates = gaps([(d, t) for d, t, _ in offered])
    places = gaps([(d, p) for d, _, p in offered])
    boxes = Counter(chests)
    return {
        "class": args.character_class,
        "days": args.days,
        "chestsOpened": len(chests),
        "differentPlaces": len(boxes),
        "mostOpened": boxes.most_common(3),
        "daysWithNoChest": chestless,
        "questsOffered": len(offered),
        "storySteps": len(story),
        "boardKindSoonAfterStory": sum(any(t == s and 0 <= day - d < 14 for d, s in story) for day, t, _ in offered),
        "differentTemplates": len({t for _, t, _ in offered}),
        "templateBackWithin14Days": sum(g < 14 for g in templates),
        "placeBackWithin30Days": sum(g < 30 for g in places),
        "topTemplates": Counter(t for _, t, _ in offered).most_common(5),
        "questsFinished": sum(k.endswith("COMPLETED") for _, k in done),
        "questsNotFinished": Counter(k for _, k in done if not k.endswith("COMPLETED")).most_common(8),
        "problems": dict(problems),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--class", dest="character_class", default="WIZARD")
    parser.add_argument("--days", type=int, default=30)
    parser.add_argument("--level", type=int, default=15)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    if not PLACES.exists():
        raise SystemExit("No places yet: run scripts/route_diversity.py once to import London.")
    with tempfile.TemporaryDirectory() as folder:
        result = asyncio.run(play(args, Path(folder)))
    text = json.dumps(result, indent=2, default=str)
    if args.json:
        args.json.write_text(text)
    print(text)


if __name__ == "__main__":
    main()
