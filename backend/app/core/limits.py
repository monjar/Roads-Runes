"""What one request, one address and one rider may ask of the server.

- `BodyLimitMiddleware`: a body over `max_body_bytes` is refused before it is read into
  memory. The largest honest one is a long ride finished without signal, sent whole.
- `limit_address`: sign-in has no rider to count by, so it is counted by address.
- `spend`: the calls that cost money or a lot of work are counted per rider per day, in the
  database, so a restart does not start the count again.
"""

from __future__ import annotations

import json
from datetime import UTC, datetime

from fastapi import Request
from sqlalchemy import delete, select
from sqlalchemy.dialects import postgresql, sqlite

from app.core.config import Settings
from app.core.errors import AppError, RateLimited
from app.core.logging import get_logger
from app.db.session import get_session_factory, is_postgres
from app.users.models import DailyUsage, User

log = get_logger(__name__)

TOO_BIG = AppError("That was too much to send at once. Try again with less.", code="TOO_LARGE", status_code=413)
# What to say when the day's share is used up.
SPENT = {
    "pathfinder": "The Pathfinder has drawn all the rides it can for you today. Come back tomorrow.",
    "quests": "The quest board has given you all it can today. Come back tomorrow.",
    "report": "You've sent a lot of reports today. Come back tomorrow if there is more.",
}


class _TooBig(Exception):
    pass


class BodyLimitMiddleware:
    """Pure ASGI: believes Content-Length when there is one, and counts the bytes anyway."""

    def __init__(self, app, max_bytes: int) -> None:
        self.app = app
        self.max_bytes = max_bytes

    async def __call__(self, scope, receive, send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        declared = dict(scope["headers"]).get(b"content-length", b"")
        if declared.isdigit() and int(declared) > self.max_bytes:
            await self._refuse(send)
            return
        seen = 0
        started = False

        async def counted():
            nonlocal seen
            message = await receive()
            seen += len(message.get("body", b""))
            if seen > self.max_bytes:
                raise _TooBig
            return message

        async def watched(message):
            nonlocal started
            started = True
            await send(message)

        try:
            await self.app(scope, counted, watched)
        except _TooBig:
            if not started:
                await self._refuse(send)

    async def _refuse(self, send) -> None:
        log.warning("body_too_large")
        body = json.dumps(
            {"error": {"code": TOO_BIG.code, "message": TOO_BIG.message, "details": {"maxBytes": self.max_bytes}}}
        ).encode()
        headers = [(b"content-type", b"application/json"), (b"connection", b"close")]
        await send({"type": "http.response.start", "status": 413, "headers": headers})
        await send({"type": "http.response.body", "body": body})


def address(request: Request) -> str:
    """Who is calling, as Fly's proxy saw it. The proxy sets the header itself, so a caller
    cannot; anywhere else it is the connection's own address."""
    return request.headers.get("fly-client-ip") or (request.client.host if request.client else "unknown")


async def limit_address(request: Request) -> None:
    """Dependency for the endpoints that answer before anyone is signed in."""
    limiter = getattr(request.app.state, "address_limiter", None)
    if limiter is not None:
        await limiter.check(f"address:{address(request)}")


async def spend(settings: Settings, user: User, kind: str) -> None:
    """Counts one `kind` against today's share, or 429 `DAILY_LIMIT` when it is used up.

    In its own transaction: a call that costs money costs it whether or not the request
    around it works out, and no row stays locked while a model thinks.
    """
    limit = getattr(settings, f"daily_{kind}_limit")
    today = datetime.now(UTC).date()
    insert = postgresql.insert if is_postgres() else sqlite.insert
    async with get_session_factory()() as db:
        row = (
            insert(DailyUsage)
            .values(user_id=user.id, day=today, kind=kind, count=1)
            .on_conflict_do_update(index_elements=["user_id", "day", "kind"], set_={"count": DailyUsage.count + 1})
        )
        await db.execute(row)
        used = await db.scalar(
            select(DailyUsage.count).where(
                DailyUsage.user_id == user.id, DailyUsage.day == today, DailyUsage.kind == kind
            )
        )
        if used == 1:  # the first of the day clears the days before it
            await db.execute(delete(DailyUsage).where(DailyUsage.user_id == user.id, DailyUsage.day < today))
        await db.commit()
    if used > limit:
        log.warning("daily_limit_reached", kind=kind, used=used)
        raise RateLimited(SPENT[kind], code="DAILY_LIMIT", details={"kind": kind, "limit": limit})
