"""The public server: production settings, one machine, no Redis (backend/fly.toml)."""

from types import SimpleNamespace

from fastapi import FastAPI

from app import main
from app.core.config import Settings
from app.jobs import handlers
from app.jobs.queue import InlineJobQueue


def production() -> Settings:
    return Settings(
        environment="production",
        job_queue="inline",
        jwt_secret="a-secret-made-for-this-test-alone",
        dev_auth_enabled=False,
        routing_engine="valhalla",
    )


async def test_production_without_redis_still_runs_its_jobs(client, monkeypatch):
    async def engine(_):
        return SimpleNamespace(name="valhalla")

    monkeypatch.setattr(main, "build_engine", engine)
    app = FastAPI()
    await main.build_state(app, production())
    assert isinstance(app.state.jobs, InlineJobQueue)

    ran = []

    async def job(payload):
        ran.append(payload)

    monkeypatch.setattr(handlers, "get_settings", production)
    monkeypatch.setitem(handlers.HANDLERS, "a_job", job)
    await handlers.enqueue("a_job", {"ride": 1})
    assert ran == [{"ride": 1}]
