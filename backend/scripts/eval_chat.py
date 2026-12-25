"""Checks what the Pathfinder understands: messages with the changes each should make.

Usage (needs ANTHROPIC_API_KEY, spends a few cents):
    python scripts/eval_chat.py [--model claude-haiku-5-5] [--effort low] [--only cafe]

Each case is a message to a plan and the changes a careful reader would make. A change is
right when its op and every field named here match; numbers and shares have some room.
"""

from __future__ import annotations

import argparse
import asyncio
import statistics
import sys
import time
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.core.config import get_settings  # noqa: E402
from app.core.llm import AnthropicLLM  # noqa: E402
from app.core.schemas import Coordinate  # noqa: E402
from app.pathfinder.state import Pin, PlanState, StopWish, SurfaceWish  # noqa: E402
from app.pathfinder.talk import Change, read  # noqa: E402

HERE = Coordinate(latitude=51.48, longitude=-0.01)
EMPTY = PlanState(here=HERE)
LOOP = PlanState(here=HERE, distanceKm=20, loop=True)
CAFES = PlanState(
    here=HERE, distanceKm=25, loop=True, stops=[StopWish(kind="CAFE", count=1), StopWish(kind="PUB", count=1)]
)
TOWER = PlanState(
    here=HERE,
    destination=Pin(latitude=51.505, longitude=-0.075, name="Tower Bridge"),
    checkpoints=[Pin(latitude=51.48, longitude=-0.08, name="Burgess Park")],
    surface=SurfaceWish(gravel=0.3),
)
ROUTES = [
    {"number": 1, "name": "North loop", "km": 20.4, "road": 0.8, "bikeLanes": 0.4, "gravel": 0.1, "offroad": 0.05, "selected": True},
    {"number": 2, "name": "Most gravel", "km": 21.7, "road": 0.6, "bikeLanes": 0.2, "gravel": 0.3, "offroad": 0.1, "selected": False},
]  # fmt: skip


def c(op: str, **wants: Any) -> dict[str, Any]:
    return {"op": op, **wants}


CASES: list[tuple[PlanState, str, list[dict[str, Any]]]] = [
    (LOOP, "Make it go through 2 nice cafes", [c("set_stops", kind="CAFE", number=2, nice=True)]),
    (LOOP, "add a pub near the end", [c("set_stops", kind="PUB", number=1)]),
    (CAFES, "one more cafe please", [c("set_stops", kind="CAFE", number=2)]),
    (CAFES, "no cafes", [c("remove_stops", kind="CAFE")]),
    (CAFES, "take out the pub and make it shorter", [c("remove_stops", kind="PUB"), c("scale_distance", number=0.8)]),
    (CAFES, "can we go to a different cafe", [c("other_stops", kind="CAFE")]),
    (LOOP, "a bit longer", [c("scale_distance", number=1.1)]),
    (LOOP, "5 km longer", [c("change_distance", number=5)]),
    (LOOP, "actually make it 35k", [c("set_distance", number=35)]),
    (LOOP, "10 miles", [c("set_distance", number=16.1)]),
    (EMPTY, "I've got about two hours", [c("set_distance", number=30)]),
    (LOOP, "avoid main roads", [c("set_quiet", share=0.9)]),
    (LOOP, "avoid the A2", [c("avoid", place="A2")]),
    (LOOP, "not through Peckham please", [c("avoid", place="Peckham")]),
    (LOOP, "more gravel", [c("set_surface", surface="gravel", share=0.3)]),
    (LOOP, "no gravel, I'm on my road bike", [c("set_surface", surface="gravel", share=0)]),
    (LOOP, "keep it on bike lanes as much as possible", [c("set_surface", surface="bikeLanes", share=0.9)]),
    (LOOP, "make it muddy", [c("set_surface", surface="offroad", share=0.6)]),
    (LOOP, "too hilly, can you flatten it", [c("set_hills", share=0.15)]),
    (LOOP, "I want some proper climbs", [c("set_hills", share=0.9)]),
    (LOOP, "start from the station", [c("set_start", place="station")]),
    (LOOP, "start from Clapham Junction instead", [c("set_start", place="Clapham Junction")]),
    (TOWER, "actually go to Greenwich Park", [c("set_destination", place="Greenwich Park")]),
    (TOWER, "and come back again", [c("set_loop", yes=True)]),
    (TOWER, "skip Burgess Park", [c("remove_checkpoint", place="Burgess Park")]),
    (TOWER, "go past the Imperial War Museum on the way", [c("add_checkpoint", place="Imperial War Museum")]),
    (LOOP, "go through Dulwich Park first", [c("add_checkpoint", place="Dulwich Park", position=1)]),
    (LOOP, "I like the second one", [c("choose_option", number=2)]),
    (LOOP, "the gravelly one but 5k shorter", [c("choose_option", number=2), c("change_distance", number=-5)]),
    (LOOP, "show me something else", [c("different_routes")]),
    (LOOP, "undo that", [c("undo")]),
    (LOOP, "can I ride it the other way round", [c("reverse")]),
    (LOOP, "swap the direction round", [c("reverse")]),
    (TOWER, "forget all that, just a 15 km loop", [c("start_over"), c("set_distance", number=15), c("set_loop", yes=True)]),
    (LOOP, "thanks, looks great", []),
    (LOOP, "how long will it take?", []),
    (LOOP, "avoid traffic lights", [c("cannot")]),
    (EMPTY, "take me to Tower Bridge", [c("set_destination", place="Tower Bridge")]),
    (EMPTY, "ride to the Tate Modern museum London and back", [c("set_destination", place="Tate Modern museum London"), c("set_loop", yes=True)]),
    (EMPTY, "20 km loop through 2 nice cafes", [c("set_distance", number=20), c("set_loop", yes=True), c("set_stops", kind="CAFE", number=2, nice=True)]),
    (EMPTY, "20 km mostly gravel and off road, loop", [c("set_distance", number=20), c("set_surface", surface="gravel"), c("set_surface", surface="offroad"), c("set_loop", yes=True)]),
    (EMPTY, "quiet 20 km loop, avoid main roads", [c("set_distance", number=20), c("set_loop", yes=True), c("set_quiet", share=0.9)]),
    (EMPTY, "12 km loop starting from London Bridge station", [c("set_distance", number=12), c("set_loop", yes=True), c("set_start", place="London Bridge station")]),
    (EMPTY, "from Aragon Tower to Westminster with a pub on the way", [c("set_start", place="Aragon Tower"), c("set_destination", place="Westminster"), c("set_stops", kind="PUB", number=1)]),
    (EMPTY, "a loop around Richmond Park", [c("ride_around", place="Richmond Park"), c("set_loop", yes=True)]),
    (EMPTY, "A ride from here to Richmond park a nice 20-30 k around the park and end at the Richmond station",
     [c("ride_around", place="Richmond Park", number=20, number_to=30), c("set_destination", place="Richmond station")]),
    (EMPTY, "3 laps of Regent's Park", [c("laps_around", place="Regent's Park", number=3)]),
    (EMPTY, "40 km with a lap of Hyde Park on the way", [c("set_distance", number=40), c("laps_around", place="Hyde Park", number=1)]),
    (EMPTY, "go through Hyde Park and finish at Paddington", [c("add_checkpoint", place="Hyde Park"), c("set_destination", place="Paddington")]),
    (EMPTY, "20 to 30 km, flat, home again", [c("set_distance", number=25), c("set_hills"), c("set_loop", yes=True)]),
    (EMPTY, "ride to the Mayflower pub then the Cutty Sark", [c("add_checkpoint", place="Mayflower"), c("set_destination", place="Cutty Sark")]),
    (LOOP, "make it shorter but also 40 km", [c("set_distance", number=40)]),
    (LOOP, "asdf qwer", []),
]  # fmt: skip


def matches(want: dict[str, Any], got: Change) -> bool:
    for key, value in want.items():
        have = getattr(got, key)
        if key == "place":
            if have is None or not (value.lower() in have.lower() or have.lower() in value.lower()):
                return False
        elif key in ("number", "share") and value:
            if have is None or abs(have - value) > max(0.26 if key == "share" else 0.0, abs(value) * 0.12):
                return False
        elif have != value:
            return False
    return True


async def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--model", default=None)
    parser.add_argument("--effort", default="low")
    parser.add_argument("--only", default="")
    args = parser.parse_args()
    settings = get_settings()
    llm = AnthropicLLM(settings.anthropic_api_key, args.model or settings.pathfinder_model)
    llm._effort = None if args.effort == "none" else args.effort
    turns = asyncio.Semaphore(4)
    took: list[float] = []

    async def one(state: PlanState, said: str, wants: list[dict[str, Any]]) -> str | None:
        async with turns:
            began = time.monotonic()
            reading = await read(llm, said, state, ROUTES if state is not EMPTY else [], [])
            took.append(time.monotonic() - began)
        left = list(reading.changes)
        missed = []
        for want in wants:
            hit = next((g for g in left if matches(want, g)), None)
            if hit is None:
                missed.append(want)
            else:
                left.remove(hit)
        # A ride to a place is one way unless they say otherwise: saying so changes nothing.
        if any(w["op"] == "set_destination" for w in wants):
            left = [g for g in left if not (g.op == "set_loop" and g.yes is False)]
        if not missed and not left and reading.source == "read":
            return None
        extra = [{k: v for k, v in vars(g).items() if v not in (None, False)} for g in left]
        return f"  {said!r}: {reading.source} missed {missed} extra {extra}"

    wrong = [w for w in await asyncio.gather(*(one(*case) for case in CASES if args.only in case[1])) if w]
    total = len(took)
    print(
        f"{args.model or settings.pathfinder_model} effort={args.effort}: {total - len(wrong)}/{total} right,"
        f" median {statistics.median(took):.1f}s, worst {max(took):.1f}s"
    )
    print("\n".join(wrong))


if __name__ == "__main__":
    asyncio.run(main())
