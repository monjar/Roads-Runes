"""FastAPI application factory."""

from __future__ import annotations

import asyncio
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI

from app import __version__
from app.admin import flags as flag_overrides
from app.admin.router import router as admin_router
from app.api.v1.router import api_router
from app.core.config import Settings, get_settings
from app.core.errors import install_error_handlers
from app.core.limits import BodyLimitMiddleware
from app.core.llm import build_llm
from app.core.logging import configure_logging, get_logger
from app.core.rate_limit import RateLimiter
from app.db.session import get_session_factory
from app.discoveries import osm_import
from app.jobs.handlers import HANDLERS
from app.jobs.queue import InlineJobQueue, RedisJobQueue
from app.legends import service as legends
from app.quests import story
from app.routing.engine import SyntheticRouter, build_engine
from app.web.router import router as web_router

log = get_logger(__name__)


async def build_state(app: FastAPI, settings: Settings) -> None:
    app.state.settings = settings
    await flag_overrides.refresh(force=True)
    app.state.llm = build_llm(settings)
    app.state.pathfinder_llm = build_llm(settings, settings.pathfinder_model)
    redis_client = None
    if settings.job_queue == "redis":
        import redis.asyncio as redis

        redis_client = redis.from_url(settings.redis_url)
        app.state.jobs = RedisJobQueue(redis_client)
    else:
        app.state.jobs = InlineJobQueue(HANDLERS)
    app.state.rate_limiter = RateLimiter(settings.rate_limit_per_minute, redis_client)
    app.state.address_limiter = RateLimiter(settings.address_limit_per_minute, redis_client)
    if settings.environment == "test":
        app.state.router = SyntheticRouter()
    else:
        app.state.router = await build_engine(settings)
        if settings.is_production and app.state.router.name == "synthetic":
            raise RuntimeError("No routing engine is reachable; refusing to serve synthetic routes in production")
        legends.use_engine(app.state.router)


async def write_story() -> None:
    """The authored story in the database before anybody asks for it. Left to the first
    requests, two at once both wrote a chapter that was new in this version, and one of
    them failed. They still see to it when the database is not up yet."""
    try:
        async with asyncio.timeout(10), get_session_factory()() as db:
            await story.sync(db)
            await db.commit()
    except Exception as exc:  # noqa: BLE001 - the server starts all the same
        story.reset_sync_cache()
        log.warning("story_not_written", error=str(exc)[:200])


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()
    configure_logging(settings.log_level, json_output=settings.environment not in ("development", "test"))

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        await build_state(app, settings)
        await write_story()
        log.info(
            "app_started",
            environment=settings.environment,
            routing=app.state.router.name,
            flags=settings.flags,
        )
        yield
        osm_import.cancel_all()
        jobs = getattr(app.state, "jobs", None)
        if isinstance(jobs, InlineJobQueue):
            await jobs.drain()

    app = FastAPI(
        title=settings.app_name,
        version=__version__,
        lifespan=lifespan,
        docs_url=None if settings.is_production else "/docs",
        redoc_url=None if settings.is_production else "/redoc",
        openapi_url=None if settings.is_production else "/openapi.json",
    )
    install_error_handlers(app)
    app.add_middleware(flag_overrides.RefreshFlagsMiddleware)
    app.add_middleware(BodyLimitMiddleware, max_bytes=settings.max_body_bytes)
    app.include_router(api_router, prefix=settings.api_prefix)
    app.include_router(admin_router)
    app.include_router(web_router)
    return app


app = create_app()
