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
from app.pathfinder.state import Around, Pin, PlanState, Spot, StopWish, SurfaceWish  # noqa: E402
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
PARK = PlanState(
    here=HERE,
    destination=Pin(latitude=51.463, longitude=-0.301, name="Richmond Station"),
    checkpoints=[
        Pin(id="park", latitude=51.44, longitude=-0.275, name="Richmond Park", around=Around(km=20, kmMax=30))
    ],
    stops=[StopWish(kind="PUB", at=Spot(after="park"))],
)
ROUTES = [
    {"number": 1, "name": "North loop", "km": 20.4, "road": 0.8, "bikeLanes": 0.4, "gravel": 0.1, "offroad": 0.05, "selected": True},
    {"number": 2, "name": "Most gravel", "km": 21.7, "road": 0.6, "bikeLanes": 0.2, "gravel": 0.3, "offroad": 0.1, "selected": False},
]  # fmt: skip


def c(op: str, **wants: Any) -> dict[str, Any]:
    return {"op": op, **wants}


CASES: list[tuple[PlanState, str, list[dict[str, Any]]]] = [
    (LOOP, "Make it go through 2 nice cafes", [c("set_stops", kind="CAFE", number=2, nice=True)]),
    (LOOP, "add a pub near the end", [c("set_stops", kind="PUB", number=1, part="end")]),
    (CAFES, "one more cafe please", [c("set_stops", kind="CAFE", number=2)]),
    (CAFES, "no cafes", [c("remove_stops", kind="CAFE")]),
    (CAFES, "take out the pub and make it shorter", [c("remove_stops", kind="PUB"), c("scale_distance", number=0.8)]),
    (CAFES, "can we go to a different cafe", [c("other_stops", kind="CAFE")]),
    (LOOP, "a bit longer", [c("scale_distance", number=1.1)]),
    (LOOP, "5 km longer", [c("change_distance", number=5)]),
    (LOOP, "actually make it 35k", [c("set_distance", number=35)]),
    (LOOP, "10 miles", [c("set_distance", number=16.1)]),
    (EMPTY, "I've got about two hours", [c("set_time", number=120)]),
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
    (LOOP, "thanks, looks great", [c("ask", topic="thanks")]),
    (LOOP, "how long will it take?", [c("ask", topic="length")]),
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
    (EMPTY, "20 to 30 km, flat, home again", [c("set_distance", number=20, number_to=30), c("set_hills"), c("set_loop", yes=True)]),
    (EMPTY, "ride to the Mayflower pub then the Cutty Sark", [c("add_checkpoint", place="Mayflower"), c("set_destination", place="Cutty Sark")]),
    (LOOP, "make it shorter but also 40 km", [c("set_distance", number=40)]),
    (LOOP, "asdf qwer", []),
    # Where on the ride a stop goes, and the order things are said in.
    (EMPTY, "A ride from here to Richmond park a nice 20-30 k around the park then a pub and end at the Richmond station",
     [c("ride_around", place="Richmond Park", number=20, number_to=30), c("set_stops", kind="PUB", number=1, after="Richmond Park"), c("set_destination", place="Richmond station")]),
    (EMPTY, "ride to Richmond Park, do a loop of the park, stop at a nice pub after the loop and finish at Richmond station",
     [c("ride_around", place="Richmond Park"), c("set_stops", kind="PUB", number=1, nice=True, after="Richmond Park"), c("set_destination", place="Richmond station")]),
    (PARK, "I asked for the pub to be after the park", [c("set_stops", kind="PUB", number=1, after="Richmond Park")]),
    (PARK, "can the pub be right at the end instead", [c("set_stops", kind="PUB", number=1, part="end")]),
    (PARK, "add another pub near the start", [c("set_stops", kind="PUB", number=1, after="Richmond Park"), c("set_stops", kind="PUB", number=1, part="start")]),
    (PARK, "a coffee before the park too", [c("set_stops", kind="CAFE", number=1, before="Richmond Park")]),
    (PARK, "make it two pubs", [c("set_stops", kind="PUB", number=2)]),
    (EMPTY, "40 km loop, coffee halfway and a pint at the end", [c("set_distance", number=40), c("set_loop", yes=True), c("set_stops", kind="CAFE", part="halfway"), c("set_stops", kind="PUB", part="end")]),
    (EMPTY, "loop to Greenwich Park with lunch in Deptford on the way back",
     [c("set_destination", place="Greenwich Park"), c("set_loop", yes=True), c("set_stops", kind="FOOD", near="Deptford")]),
    (EMPTY, "ride to Hampton Court and back, cafe on the way there and a pub on the way back",
     [c("set_destination", place="Hampton Court"), c("set_loop", yes=True), c("set_stops", kind="CAFE", before="Hampton Court"), c("set_stops", kind="PUB", after="Hampton Court")]),
    (LOOP, "coffee after about 10 km", [c("set_stops", kind="CAFE", km=10)]),
    (LOOP, "a cafe in the first 5 km", [c("set_stops", kind="CAFE", km_to=5)]),
    (LOOP, "bakery then a pub", [c("set_stops", kind="BAKERY"), c("set_stops", kind="PUB", after="BAKERY")]),
    (LOOP, "I'd like pizza at the end", [c("set_stops", kind="FOOD", like="pizza", part="end")]),
    (EMPTY, "pub crawl, 4 pubs, 15k", [c("set_stops", kind="PUB", number=4), c("set_distance", number=15)]),
    (EMPTY, "ride out about 30 km and finish somewhere I can get the train home", [c("set_distance", number=30), c("set_stops", kind="STATION", part="finish")]),
    (EMPTY, "20 km ending at a pub", [c("set_distance", number=20), c("set_stops", kind="PUB", part="finish")]),
    (LOOP, "somewhere to fill my bottle halfway", [c("set_stops", kind="WATER", part="halfway")]),
    (LOOP, "I need a bike shop early on", [c("set_stops", kind="BIKE_SHOP", part="start")]),
    # Lengths, and paths to keep to.
    (EMPTY, "no more than 40 km", [c("set_distance", number=40, limit="most")]),
    (EMPTY, "at least 50k, hilly", [c("set_distance", number=50, limit="least"), c("set_hills", share=0.9)]),
    (EMPTY, "an hour and a half on quiet roads", [c("set_time", number=90), c("set_quiet", share=0.9)]),
    (EMPTY, "follow the Regent's Canal to Victoria Park", [c("ride_along", place="Regent's Canal"), c("set_destination", place="Victoria Park")]),
    (EMPTY, "10 km along the Thames then home", [c("ride_along", place="Thames", number=10), c("set_loop", yes=True)]),
    (EMPTY, "use Cycleway 4 into town and end at Tower Bridge", [c("ride_along", place="C4"), c("set_destination", place="Tower Bridge")]),
    (PARK, "go past Ham House after the park", [c("add_checkpoint", place="Ham House", after="Richmond Park")]),
    (EMPTY, "Start at Waterloo, over to Battersea Park, two laps, coffee, then Clapham Common, then a pub near Brixton station and home. Quiet roads please, not too hilly, no more than 35 km",
     [c("set_start", place="Waterloo"), c("laps_around", place="Battersea Park", number=2), c("set_stops", kind="CAFE", after="Battersea Park"), c("add_checkpoint", place="Clapham Common"),
      c("set_stops", kind="PUB", near="Brixton station"), c("set_loop", yes=True), c("set_quiet", share=0.9), c("set_hills", share=0.2), c("set_distance", number=35, limit="most")]),
    # Wishes nobody can grant come out as such, and the rest still count.
    (EMPTY, "20 km with a tailwind home", [c("set_distance", number=20), c("cannot")]),
    (EMPTY, "loop, back by 6pm, past a cafe", [c("set_loop", yes=True), c("cannot"), c("set_stops", kind="CAFE")]),
    (PARK, "why is there no gravel?", [c("ask")]),
    (PARK, "which pub is it?", [c("ask", topic="stops")]),
    # Said in other words, to see that the prompt was not fitted to the ones above.
    (EMPTY, "25k loop, mostly gravel, with somewhere for lunch halfway", [c("set_distance", number=25), c("set_loop", yes=True), c("set_surface", surface="gravel", share=0.7), c("set_stops", kind="FOOD", part="halfway")]),
    (EMPTY, "Take me to Greenwich Park and then find a cosy pub afterwards", [c("set_destination", place="Greenwich Park"), c("set_stops", kind="PUB", number=1, nice=True, after="Greenwich Park")]),
    (EMPTY, "I'd like to do 4 laps of Regent's Park and finish at Euston station", [c("laps_around", place="Regent's Park", number=4), c("set_destination", place="Euston station")]),
    (EMPTY, "Go from Putney Bridge to Kew Gardens along the Thames Path", [c("set_start", place="Putney Bridge"), c("ride_along", place="Thames Path"), c("set_destination", place="Kew Gardens")]),
    (EMPTY, "5 to 8 k run round Hampstead Heath, avoid busy roads", [c("ride_around", place="Hampstead Heath", number=5, number_to=8), c("set_quiet", share=0.9)]),
    (EMPTY, "45 min walk past a bakery and home", [c("set_time", number=45), c("set_stops", kind="BAKERY", number=1), c("set_loop", yes=True)]),
    (EMPTY, "15 miles, flat, there and back to Epping Forest", [c("set_distance", number=24), c("set_hills", share=0.1), c("set_destination", place="Epping Forest"), c("set_loop", yes=True)]),
    (LOOP, "can we do 3 coffee stops", [c("set_stops", kind="CAFE", number=3)]),
    (LOOP, "make it 10k longer and hillier", [c("change_distance", number=10), c("set_hills", share=0.8)]),
    (LOOP, "use less tarmac", [c("set_surface", surface="road")]),
    (LOOP, "option 2 but a little shorter", [c("choose_option", number=2), c("scale_distance", number=0.9)]),
    (LOOP, "ride it backwards", [c("reverse")]),
    (LOOP, "cheers that's perfect", [c("ask", topic="thanks")]),
    (LOOP, "how long would this take me?", [c("ask", topic="length")]),
    (LOOP, "what's the weather in Tokyo", []),
    (LOOP, "one way please", [c("set_loop", yes=False)]),
    (LOOP, "ice cream in the last 3 km", [c("set_stops", kind="ICE_CREAM", km=-3)]),
    (LOOP, "skip Camden", [c("avoid", place="Camden")]),
    (CAFES, "ditch the cafe", [c("remove_stops", kind="CAFE")]),
    (CAFES, "another cafe please", [c("set_stops", kind="CAFE", number=2)]),
    (CAFES, "pub first, then the cafe", [c("set_stops", kind="PUB"), c("set_stops", kind="CAFE", after="PUB")]),
    (CAFES, "I don't like that pub, find another", [c("other_stops", kind="PUB")]),
    (CAFES, "no stops at all", [c("remove_stops")]),
    (TOWER, "don't bother with Burgess Park", [c("remove_checkpoint", place="Burgess Park")]),
    (TOWER, "finish at London Bridge instead", [c("set_destination", place="London Bridge")]),
    (TOWER, "go through Peckham Rye before Burgess Park", [c("add_checkpoint", place="Peckham Rye", before="Burgess Park")]),
    (TOWER, "and come home after", [c("set_loop", yes=True)]),
    (TOWER, "cake before the bridge", [c("set_stops", kind="CAFE", before="Tower Bridge")]),
    (PARK, "swap the pub for a cafe", [c("remove_stops", kind="PUB"), c("set_stops", kind="CAFE", after="Richmond Park")]),
    (PARK, "only 10 km in the park", [c("ride_around", place="Richmond Park", number=10)]),
    (PARK, "have the pub before the park instead", [c("set_stops", kind="PUB", before="Richmond Park")]),
    (PARK, "coffee on the way there", [c("set_stops", kind="CAFE", before="Richmond")]),
    (EMPTY, "A loop of Bushy Park then dinner in Kingston then home by quiet roads", [c("ride_around", place="Bushy Park"), c("set_stops", kind="FOOD", near="Kingston"), c("set_loop", yes=True), c("set_quiet", share=0.9)]),
    (EMPTY, "under 30k with at least some off road and a viewpoint", [c("set_distance", number=30, limit="most"), c("set_surface", surface="offroad", share=0.3), c("set_stops", kind="VIEWPOINT", number=1)]),
    (EMPTY, "20k with a view and well lit streets", [c("set_distance", number=20), c("set_stops", kind="VIEWPOINT"), c("cannot")]),
    (EMPTY, "ride to Windsor Castle, sandwich there, then get the train back", [c("set_destination", place="Windsor Castle"), c("set_stops", kind="FOOD"), c("set_stops", kind="STATION", part="finish")]),
    (EMPTY, "Out to Crystal Palace Park, once round it, a pint after, then home", [c("laps_around", place="Crystal Palace Park", number=1), c("set_stops", kind="PUB", after="Crystal Palace Park"), c("set_loop", yes=True)]),
    (EMPTY, "I fancy a gentle 12 km with a museum and somewhere for cake after it", [c("set_distance", number=12), c("set_hills", share=0.1), c("set_stops", kind="CULTURAL"), c("set_stops", kind="CAFE", after="CULTURAL")]),
    (EMPTY, "from Paddington follow the Grand Union Canal for 15 km and finish at a pub", [c("set_start", place="Paddington"), c("ride_along", place="Grand Union Canal", number=15), c("set_stops", kind="PUB", part="finish")]),
    (EMPTY, "two and a half hours, climbs, no gravel", [c("set_time", number=150), c("set_hills", share=0.9), c("set_surface", surface="gravel", share=0)]),
    (EMPTY, "to Hampton Court via Bushy Park, ending back at home", [c("set_destination", place="Hampton Court"), c("add_checkpoint", place="Bushy Park"), c("set_loop", yes=True)]),
    (EMPTY, "6 miles round Clapham Common with an ice cream", [c("ride_around", place="Clapham Common", number=9.7), c("set_stops", kind="ICE_CREAM")]),
    (EMPTY, "take me to Alexandra Palace on cycle paths, not through Holloway", [c("set_destination", place="Alexandra Palace"), c("set_surface", surface="bikeLanes", share=0.7), c("avoid", place="Holloway")]),
    (EMPTY, "start at Stratford station, 30 to 35k, two nice cafes, back to where I started", [c("set_start", place="Stratford station"), c("set_distance", number=30, number_to=35), c("set_stops", kind="CAFE", number=2, nice=True), c("set_loop", yes=True)]),
    (EMPTY, "hello", []),
    (EMPTY, "40k with smooth roads and no traffic lights", [c("set_distance", number=40), c("set_surface", surface="road"), c("cannot")]),
    (LOOP, "twice as long", [c("scale_distance", number=2)]),
    (LOOP, "keep me away from busy streets", [c("set_quiet", share=0.9)]),
    (LOOP, "drop it to 12", [c("set_distance", number=12)]),
    (LOOP, "put a toilet stop around halfway", [c("set_stops", kind="TOILETS", part="halfway")]),
    (LOOP, "why does it go that way?", [c("ask", topic="why")]),
    (LOOP, "write me a poem", []),
    (LOOP, "I'll take the first", [c("choose_option", number=1)]),
    (LOOP, "scrap everything", [c("start_over")]),
    (LOOP, "more off road", [c("set_surface", surface="offroad", share=0.25)]),
    (LOOP, "include the Cutty Sark and Greenwich Market", [c("add_checkpoint", place="Cutty Sark"), c("add_checkpoint", place="Greenwich Market")]),
    (CAFES, "cafe near the start, pub at the end", [c("set_stops", kind="CAFE", part="start"), c("set_stops", kind="PUB", part="end")]),
    (CAFES, "lose the pub, add a viewpoint", [c("remove_stops", kind="PUB"), c("set_stops", kind="VIEWPOINT", number=1)]),
    (CAFES, "different cafe, and 5 km less", [c("other_stops", kind="CAFE"), c("change_distance", number=-5)]),
    (TOWER, "stop for lunch just after Burgess Park", [c("set_stops", kind="FOOD", after="Burgess Park")]),
    (TOWER, "forget Tower Bridge, just bring me home", [c("clear_destination"), c("set_loop", yes=True)]),
    (TOWER, "start from Brixton and avoid the A3", [c("set_start", place="Brixton"), c("avoid", place="A3")]),
    (PARK, "two laps of the park instead", [c("laps_around", place="Richmond Park", number=2)]),
    (PARK, "a second pub at the very end", [c("set_stops", kind="PUB", after="Richmond Park"), c("set_stops", kind="PUB", part="end")]),
    (PARK, "end at Kingston station rather than Richmond", [c("set_destination", place="Kingston station")]),
    (PARK, "what time will I get there?", [c("ask", topic="length")]),
]  # fmt: skip


def matches(want: dict[str, Any], got: Change) -> bool:
    for key, value in want.items():
        have = getattr(got, key)
        if key in ("place", "after", "before", "near", "like"):
            if have is None or not (value.lower() in have.lower() or have.lower() in value.lower()):
                return False
        elif key in ("number", "share", "number_to", "km", "km_to") and value:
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
    turns = asyncio.Semaphore(8)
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
        if state.start is None:
            left = [g for g in left if g.op != "start_here"]  # it does already
        # What a change says beyond what was looked for is shown, for a person to judge.
        # A ride to a place is one way unless they say otherwise: saying so changes nothing.
        if any(w["op"] == "set_destination" or w.get("part") == "finish" for w in wants):
            left = [g for g in left if not (g.op == "set_loop" and g.yes is False)]
        if not missed and not left and reading.source == "read":
            return None
        extra = [{k: v for k, v in vars(g).items() if v is not None and v is not False} for g in left]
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
