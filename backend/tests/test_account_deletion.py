"""Deleting an account (App Store guideline 5.1.1(v)): everything of the rider's goes, and
nothing of anyone else's."""

from __future__ import annotations

import uuid

from sqlalchemy import func, select

from app.db.base import Base
from app.db.session import get_engine, get_session_factory
from app.discoveries.models import Discovery
from app.users.models import User
from tests.conftest import sign_in
from tests.test_first_playable_journey import ORIGIN, seed_discoveries

HERE = {"latitude": ORIGIN[0], "longitude": ORIGIN[1]}


def test_every_table_with_a_rider_in_it_goes_with_the_rider():
    """A new table that forgot this would leave a deleted rider's rows behind."""
    kept = {("discoveries", "created_by_user_id")}  # deleted by hand: `delete_account`
    for table in Base.metadata.sorted_tables:
        for column in table.columns:
            for key in column.foreign_keys:
                if key.column.table.name == "users" and (table.name, column.name) not in kept:
                    assert key.ondelete == "CASCADE", f"{table.name}.{column.name}"


async def rows_of(user_id: uuid.UUID) -> dict[str, int]:
    found = {}
    async with get_session_factory()() as db:
        for table in Base.metadata.sorted_tables:
            for column in table.columns:
                if any(key.column.table.name == "users" for key in column.foreign_keys):
                    n = await db.scalar(select(func.count()).select_from(table).where(column == user_id))
                    if n:
                        found[f"{table.name}.{column.name}"] = n
    return found


async def test_a_deleted_account_leaves_nothing_and_its_sign_in_starts_afresh(client):
    await sign_in(client, subject="stays", name="Sable")
    r = await client.post("/character", json={"name": "Sable", "characterClass": "SCRIBE"})
    assert r.status_code == 201, r.text
    stays = uuid.UUID((await client.get("/users/me")).json()["id"])

    tokens = await sign_in(client, subject="goes", name="Rowan")
    r = await client.post("/character", json={"name": "Rowan", "characterClass": "EXPLORER"})
    assert r.status_code == 201, r.text
    goes = uuid.UUID((await client.get("/users/me")).json()["id"])
    await seed_discoveries()
    assert (await client.get("/quests", params=HERE)).status_code == 200
    ride = {"clientRideId": str(uuid.uuid4()), "startedAt": "2026-12-20T10:00:00Z", "activity": "RIDE"}
    r = await client.post("/rides", json=ride)
    assert r.status_code in (200, 201), r.text
    assert (await client.post("/friends/requests", json={"userId": str(stays)})).status_code < 300
    async with get_session_factory()() as db:
        db.add(
            Discovery(
                name="My bench",
                category="CUSTOM",
                source="USER",
                created_by_user_id=goes,
                latitude=51.5,
                longitude=0.0,
            )
        )
        await db.commit()
    before = await rows_of(goes)
    assert {"characters.user_id", "quest_instances.user_id", "rides.user_id", "friends.requester_id"} <= set(before)
    others = await rows_of(stays)

    assert (await client.delete("/users/me")).status_code == 204

    assert (await client.get("/users/me")).status_code == 401
    assert (await client.post("/auth/refresh", json={"refreshToken": tokens["refreshToken"]})).status_code == 401
    async with get_session_factory()() as db:
        assert await db.get(User, goes) is None and await db.get(User, stays) is not None
        assert await db.scalar(select(func.count()).select_from(Discovery).where(Discovery.name == "My bench")) == 0
    # The database's own rule does the rest, and SQLite does not enforce it.
    if get_engine().dialect.name == "postgresql":
        assert await rows_of(goes) == {}
        left = await rows_of(stays)
        assert left == {k: n for k, n in others.items() if not k.startswith("friends.")}

    await sign_in(client, subject="goes", name="Rowan")
    me = (await client.get("/users/me")).json()
    assert me["id"] != str(goes) and me["hasCharacter"] is False


async def test_deleting_needs_a_sign_in(client):
    assert (await client.delete("/users/me")).status_code == 401
