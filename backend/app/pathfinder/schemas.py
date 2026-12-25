from __future__ import annotations

import uuid
from datetime import datetime
from typing import Any

from pydantic import Field

from app.core.schemas import APIModel, Coordinate
from app.pathfinder.state import PlanState, Question
from app.routing.schemas import RouteOptionOut


class PlanCreate(APIModel):
    """A new plan. Only `state.here` is needed; the rest is whatever the rider set."""

    state: PlanState
    text: str | None = Field(default=None, max_length=1000)
    questId: uuid.UUID | None = None


class PlanChange(APIModel):
    """What the rider set by hand: every field present replaces the plan's, null clears it."""

    changes: dict[str, Any] = Field(default_factory=dict)
    selectedRouteId: uuid.UUID | None = None


class PlanMessage(APIModel):
    text: str = Field(min_length=1, max_length=1000)
    # The ride on screen: what "it" is in "make it shorter".
    selectedRouteId: uuid.UUID | None = None
    here: Coordinate | None = None


class PlanAnswer(APIModel):
    """One of a question's options, or a place tapped on the map; neither leaves it out."""

    questionId: str
    optionId: str | None = None
    place: Coordinate | None = None


class PlanSelect(APIModel):
    routeId: uuid.UUID


class Check(APIModel):
    kind: str
    met: bool
    text: str
    # Why it is not as asked, when that is known.
    why: str | None = None


class PlanOption(APIModel):
    route: RouteOptionOut
    name: str
    checks: list[Check]
    # What it rides on, as shares of the way: road, bikeLanes, gravel, offroad.
    shares: dict[str, float]
    # The tiles on it that are new to the rider (H3), for the map to show.
    newTiles: list[str] = []


class PlanMessageOut(APIModel):
    role: str
    text: str


class PlanOut(APIModel):
    id: uuid.UUID
    questId: uuid.UUID | None
    state: PlanState
    questions: list[Question]
    messages: list[PlanMessageOut]
    options: list[PlanOption]
    selectedRouteId: uuid.UUID | None
    canUndo: bool
    updatedAt: datetime
