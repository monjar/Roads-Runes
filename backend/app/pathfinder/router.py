from __future__ import annotations

import uuid
from typing import Annotated

from fastapi import APIRouter, Depends, status

from app.core.deps import CurrentUser, DBDep, SettingsDep, get_pathfinder_llm, get_router_client
from app.core.errors import NotFound
from app.core.feature_flags import is_enabled
from app.core.limits import spend
from app.pathfinder import service, words
from app.pathfinder.schemas import PlanAnswer, PlanChange, PlanCreate, PlanMessage, PlanOut, PlanSelect

router = APIRouter(prefix="/plans", tags=["plans"])


async def deps(
    user: CurrentUser,
    db: DBDep,
    settings: SettingsDep,
    engine: Annotated[object, Depends(get_router_client)],
    llm: Annotated[object, Depends(get_pathfinder_llm)],
) -> service.Deps:
    if not is_enabled(settings, "pathfinder"):
        raise NotFound("The Pathfinder is resting. Try again later, or ride a quest's own route.")
    words.miles.set((user.settings or {}).get("units") == "IMPERIAL")
    return service.Deps(db=db, settings=settings, engine=engine, llm=llm, user=user)  # type: ignore[arg-type]


PlanDeps = Annotated[service.Deps, Depends(deps)]


async def costed(d: PlanDeps) -> service.Deps:
    """For what may read a sentence with the model or draw new rides: counted per day."""
    await spend(d.settings, d.user, "pathfinder")
    return d


CostedDeps = Annotated[service.Deps, Depends(costed)]


@router.post("", response_model=PlanOut, status_code=status.HTTP_201_CREATED)
async def create(payload: PlanCreate, d: CostedDeps) -> PlanOut:
    """A new plan from any of: a sentence, places, a distance, a surface, a quest, or nothing."""
    return await service.out(d, await service.create(d, payload))


@router.get("/{plan_id}", response_model=PlanOut)
async def get(plan_id: uuid.UUID, d: PlanDeps) -> PlanOut:
    return await service.out(d, await service.get(d, plan_id))


@router.patch("/{plan_id}", response_model=PlanOut)
async def change(plan_id: uuid.UUID, payload: PlanChange, d: CostedDeps) -> PlanOut:
    return await service.out(d, await service.change(d, await service.get(d, plan_id), payload))


@router.post("/{plan_id}/messages", response_model=PlanOut)
async def message(plan_id: uuid.UUID, payload: PlanMessage, d: CostedDeps) -> PlanOut:
    """Something said to the Pathfinder about the ride on screen."""
    return await service.out(d, await service.message(d, await service.get(d, plan_id), payload))


@router.post("/{plan_id}/answers", response_model=PlanOut)
async def answer(plan_id: uuid.UUID, payload: PlanAnswer, d: CostedDeps) -> PlanOut:
    return await service.out(d, await service.answer(d, await service.get(d, plan_id), payload))


@router.post("/{plan_id}/undo", response_model=PlanOut)
async def undo(plan_id: uuid.UUID, d: PlanDeps) -> PlanOut:
    return await service.out(d, await service.undo(d, await service.get(d, plan_id)))


@router.post("/{plan_id}/select", response_model=PlanOut)
async def select(plan_id: uuid.UUID, payload: PlanSelect, d: PlanDeps) -> PlanOut:
    return await service.out(d, service.choose(await service.get(d, plan_id), payload.routeId))
