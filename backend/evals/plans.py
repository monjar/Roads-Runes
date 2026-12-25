"""The plans that messages are said to, and the rides on screen."""

from __future__ import annotations

from app.core.schemas import Coordinate
from app.pathfinder.state import Around, Avoided, Pin, PlanState, Spot, StopWish, SurfaceWish

HERE = Coordinate(latitude=51.4827, longitude=-0.0096)  # the Cutty Sark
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
# A creature to be ridden past: its place stays whatever is said.
QUEST = PlanState(
    here=HERE,
    checkpoints=[Pin(id="quest", latitude=51.50, longitude=-0.03, name="Reach Mudchute Hill", quest=True)],
    distanceKm=15,
)
# Everything set at once.
FULL = PlanState(
    here=HERE,
    start=Pin(latitude=51.504, longitude=-0.086, name="London Bridge station"),
    destination=Pin(latitude=51.403, longitude=-0.337, name="Hampton Court"),
    checkpoints=[
        Pin(id="battersea", latitude=51.479, longitude=-0.156, name="Battersea Park"),
        Pin(id="wimbledon", latitude=51.434, longitude=-0.232, name="Wimbledon Common"),
    ],
    distanceKm=40,
    stops=[StopWish(kind="CAFE", count=1, nice=True, at=Spot(after="battersea")), StopWish(kind="PUB", count=2)],
    surface=SurfaceWish(gravel=0.4),
    quiet=0.9,
    hills=0.2,
    avoid=[Avoided(name="A3")],
)
RUN = PlanState(here=HERE, activity="RUN", distanceKm=8, loop=True)

ROUTES = [
    {"number": 1, "name": "North loop", "km": 20.4, "road": 0.8, "bikeLanes": 0.4, "gravel": 0.1, "offroad": 0.05, "selected": True},
    {"number": 2, "name": "Most gravel", "km": 21.7, "road": 0.6, "bikeLanes": 0.2, "gravel": 0.3, "offroad": 0.1, "selected": False},
]  # fmt: skip
