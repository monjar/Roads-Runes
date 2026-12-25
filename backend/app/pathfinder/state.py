"""What a rider wants from a ride, with everything optional.

A `PlanState` is the whole of a plan. Unset means unset: nothing here is filled in with a
default on the way, because "25 km" nobody asked for is how a ride to a pub came back as a
tour. What the rider left open, the rider's profile and the roads decide, and the answer
says so.
"""

from __future__ import annotations

import uuid
from typing import Literal

from pydantic import Field

from app.core.activity import Activity
from app.core.schemas import APIModel, Coordinate

StopKind = Literal[
    "PUB", "CAFE", "FOOD", "VIEWPOINT", "NATURE", "HISTORICAL", "CULTURAL", "LANDMARK", "TRAIL",
    "BAKERY", "ICE_CREAM", "BIKE_SHOP", "STATION", "WATER", "TOILETS", "SHOP",
]  # fmt: skip
Part = Literal["start", "halfway", "end", "finish"]
SurfaceKind = Literal["road", "bikeLanes", "gravel", "offroad"]
SURFACES: tuple[SurfaceKind, ...] = ("road", "bikeLanes", "gravel", "offroad")
MAX_CHECKPOINTS = 10
MAX_STOPS = 8
MAX_WISHES = 6
# What a stop's place in the ride calls the end of it: it stays when another end is chosen.
DESTINATION = "destination"


def _pin_id() -> str:
    return uuid.uuid4().hex[:8]


class Around(APIModel):
    """How far to ride inside a place rather than through it ("20-30 km around the park").

    With neither a distance nor laps it is once round, or as often as the plan's own
    distance leaves room for.
    """

    km: float | None = Field(default=None, ge=0.5, le=200)
    # The far end of a range; None when one distance was named.
    kmMax: float | None = Field(default=None, ge=0.5, le=200)
    laps: int | None = Field(default=None, ge=1, le=20)
    # The place's edge, found when the plan is searched; empty when the map has none.
    outline: list[Coordinate] | None = Field(default=None, max_length=80)


class Follow(APIModel):
    """A way to keep to for a while: "along the Thames Path", "down the canal"."""

    km: float | None = Field(default=None, ge=0.5, le=200)
    # Where it runs, found when the plan is searched; empty when the map has no such line.
    line: list[Coordinate] | None = Field(default=None, max_length=200)
    water: bool = False


class Pin(APIModel):
    """A place on the map: tapped, found by name, or an objective of a quest."""

    id: str = Field(default_factory=_pin_id, max_length=40)
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    name: str | None = Field(default=None, max_length=120)
    # A quest's objective: it stays whatever the rider says, or the quest cannot be done.
    quest: bool = False
    radiusMeters: float | None = None
    around: Around | None = None
    follow: Follow | None = None
    # What it is on OpenStreetMap ("W51260440"), which is how its edge is found.
    osm: str | None = Field(default=None, max_length=24)

    @property
    def point(self) -> tuple[float, float]:
        return self.latitude, self.longitude


class Spot(APIModel):
    """Whereabouts on the ride a stop is wanted. All of it that is set has to hold.

    `after` and `before` name a pin of the plan by its id, "destination", or another kind of
    stop ("CAFE"). Kilometres count from the start, and from the finish when negative.
    """

    after: str | None = Field(default=None, max_length=40)
    before: str | None = Field(default=None, max_length=40)
    near: Pin | None = None
    part: Part | None = None
    fromKm: float | None = Field(default=None, ge=-300, le=300)
    toKm: float | None = Field(default=None, ge=-300, le=300)


class StopWish(APIModel):
    """Some places of a kind, whichever suit the ride ("2 nice cafes")."""

    kind: StopKind
    count: int = Field(default=1, ge=1, le=MAX_STOPS)
    nice: bool = False
    # Something about them the map may know: "pizza", "outdoor seating".
    like: str | None = Field(default=None, max_length=40)
    at: Spot | None = None
    # `at` in words ("after Richmond Park"), for the app to show. Written here, never read.
    says: str | None = Field(default=None, max_length=160)


class SurfaceWish(APIModel):
    """How much of the ride should be each, as a share of it; None is "any"."""

    road: float | None = Field(default=None, ge=0, le=1)
    bikeLanes: float | None = Field(default=None, ge=0, le=1)
    gravel: float | None = Field(default=None, ge=0, le=1)
    offroad: float | None = Field(default=None, ge=0, le=1)

    def asked(self) -> dict[str, float]:
        return {kind: share for kind in SURFACES if (share := getattr(self, kind)) is not None}


class Avoided(APIModel):
    """A road or place to stay off: points on it that a route must miss, or a middle and
    how far around it. A road known only by its number has neither until a route takes it."""

    name: str = Field(max_length=120)
    points: list[Coordinate] = Field(default_factory=list, max_length=40)
    around: Pin | None = None
    radiusMeters: float | None = Field(default=None, ge=50, le=3000)


class PlanState(APIModel):
    # Where the rider is. Not a wish: it is where the ride starts when nothing says otherwise.
    here: Coordinate
    activity: Activity | None = None
    bikeId: uuid.UUID | None = None

    start: Pin | None = None
    destination: Pin | None = None
    checkpoints: list[Pin] = Field(default_factory=list, max_length=MAX_CHECKPOINTS)
    distanceKm: float | None = Field(default=None, ge=1, le=300)
    # The ends of "20 to 30 km", "at most 40", "at least 25"; `distanceKm` is what is aimed for.
    distanceMinKm: float | None = Field(default=None, ge=1, le=300)
    distanceMaxKm: float | None = Field(default=None, ge=1, le=300)
    # Asked for as a time ("two hours"): `distanceKm` is what this rider covers in it.
    minutes: float | None = Field(default=None, ge=5, le=1440)
    loop: bool | None = None
    surface: SurfaceWish = Field(default_factory=SurfaceWish)

    stops: list[StopWish] = Field(default_factory=list, max_length=MAX_WISHES)
    # Places offered as stops and turned down ("a different cafe").
    refusedStops: list[str] = Field(default_factory=list, max_length=60)
    # 0 to 1, None when nothing was said.
    quiet: float | None = Field(default=None, ge=0, le=1)
    hills: float | None = Field(default=None, ge=0, le=1)
    scenic: float | None = Field(default=None, ge=0, le=1)
    avoid: list[Avoided] = Field(default_factory=list, max_length=8)
    # The creature this ride is for: the rides found are ones that can defeat it.
    quarryId: uuid.UUID | None = None

    @property
    def is_loop(self) -> bool:
        """Said, or else a ride with somewhere to go goes there and any other comes home."""
        return self.loop if self.loop is not None else self.destination is None

    @property
    def begins(self) -> Pin:
        return self.start or Pin(id="here", latitude=self.here.latitude, longitude=self.here.longitude)

    @property
    def length_m(self) -> tuple[float, float] | None:
        """The lengths that are what was asked for, in metres; None when none was."""
        if self.distanceMinKm or self.distanceMaxKm:
            high = self.distanceMaxKm * 1000 if self.distanceMaxKm else float("inf")
            return (self.distanceMinKm or 0.0) * 1000, high
        if self.distanceKm:
            return self.distanceKm * 900, self.distanceKm * 1100
        return None

    @property
    def empty(self) -> bool:
        """Nothing asked at all: a ride from here, whatever suits this rider."""
        return self == PlanState(here=self.here, activity=self.activity, bikeId=self.bikeId)


class Question(APIModel):
    """A place the rider named that could be several, or none we can find.

    Rides are found meanwhile wherever there is something to go on: to the likeliest of
    several (`assumed`), or without the place when there is none.
    """

    id: str = Field(default_factory=_pin_id)
    slot: Literal["start", "destination", "checkpoint"]
    said: str
    text: str
    options: list[Pin] = Field(default_factory=list)
    # Where among the checkpoints it goes; None is last.
    position: int | None = None
    # It was to be ridden round, not only through.
    around: Around | None = None
    # The pin that stands in for it until the rider says which.
    assumed: str | None = None
