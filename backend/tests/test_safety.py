"""What keeps riders safe from each other, and the server safe from a flood (0.16.0)."""

from __future__ import annotations

import logging
import uuid

from httpx import ASGITransport, AsyncClient
from sqlalchemy import func, select, update

from app.core import names
from app.core.config import get_settings
from app.core.limits import BodyLimitMiddleware
from app.core.logging import NoQueryStrings, configure_logging
from app.db.session import get_session_factory
from app.rides.models import Ride, RidePoint, RideRoute
from app.social.models import FeedEvent, PlayerReport
from app.users.models import DailyUsage
from tests.conftest import sign_in
from tests.test_wallet import ride_out_and_back


async def rider(app, subject: str, character: str | None, name: str = "Real Person") -> tuple[AsyncClient, str]:
    c = AsyncClient(transport=ASGITransport(app=app), base_url="http://test/api/v1")
    user = (await sign_in(c, subject=subject, name=name))["user"]
    if character:
        assert (await c.post("/character", json={"name": character, "characterClass": "EXPLORER"})).status_code == 201
    return c, user["id"]


async def count(model, *where) -> int:
    async with get_session_factory()() as db:
        return await db.scalar(select(func.count()).select_from(model).where(*where))


# Names


async def test_other_riders_see_the_character_and_never_the_person(app, explorer_client):
    other, other_id = await rider(app, "oona", "Bramblewick", name="Oona Ferrier")
    found = (await explorer_client.get("/users/search", params={"q": "bramble"})).json()
    assert [p["displayName"] for p in found] == ["Bramblewick"]
    assert (await explorer_client.get("/users/search", params={"q": "ferrier"})).json() == []
    assert (await explorer_client.get(f"/users/{other_id}")).json()["displayName"] == "Bramblewick"
    assert (await explorer_client.post("/friends/requests", json={"userId": other_id})).status_code == 201
    assert "Ferrier" not in (await explorer_client.get("/friends/requests")).text
    assert (await other.get("/users/me")).json()["displayName"] == "Oona Ferrier", "their own screens may say it"


async def test_a_wildcard_is_not_a_way_to_list_everyone(app, explorer_client):
    await rider(app, "oona", "Bramblewick")
    for q in ("%%", "__", "%_"):
        assert (await explorer_client.get("/users/search", params={"q": q})).json() == []


def test_names_nobody_should_have_to_read_are_refused():
    bad = names.ANYWHERE[0]
    for name in (
        bad,
        bad.upper(),
        f"Sir {bad} the Bold",
        " ".join(bad),
        bad.replace("i", "1"),
        "Admin",
        "Adm1n",
        "Sup port",
    ):
        assert not names.acceptable(name), name
    for name in (
        "Rowan",
        "Scunthorpe",
        "Essex Ann",
        "Dickens",
        "Cassandra",
        "Zoë",
        "李雷",
        "Grape",
        "Assam",
        "Modred",
        "Staffa",
    ):
        assert names.acceptable(name), name
    assert names.clean("  Ro\u200bwan   of\nFen ") == "Ro wan of Fen"


async def test_a_refused_name_says_so(user_client):
    r = await user_client.post("/character", json={"name": names.ANYWHERE[0], "characterClass": "EXPLORER"})
    assert (r.status_code, r.json()["error"]["code"]) == (400, "NAME_REFUSED")
    r = await user_client.post("/character", json={"name": "   ", "characterClass": "EXPLORER"})
    assert (r.status_code, r.json()["error"]["code"]) == (400, "NAME_REFUSED")


# Blocking and reporting


async def test_blocking_and_taking_it_back(app, explorer_client):
    other, other_id = await rider(app, "oona", "Bramblewick")
    me = (await explorer_client.get("/users/me")).json()["id"]
    assert (await explorer_client.post(f"/friends/{other_id}/block")).status_code == 204
    assert [p["displayName"] for p in (await explorer_client.get("/friends/blocked")).json()] == ["Bramblewick"]
    # To the one blocked I am gone, however they look.
    assert (await other.get(f"/users/{me}")).status_code == 404
    assert (await other.post("/friends/requests", json={"userId": me})).status_code == 404
    assert (await other.get("/friends/blocked")).json() == []
    # They cannot lift it.
    assert (await other.delete(f"/friends/{me}/block")).status_code == 204
    assert (await other.get(f"/users/{me}")).status_code == 404
    # I still can see who it is, and I can lift it.
    assert (await explorer_client.get(f"/users/{other_id}")).json()["friendship"] == "BLOCKED"
    assert (await explorer_client.delete(f"/friends/{other_id}/block")).status_code == 204
    assert (await explorer_client.get("/friends/blocked")).json() == []
    assert (await other.get(f"/users/{me}")).json()["friendship"] == "NONE"


async def test_blocking_nobody_or_oneself(explorer_client):
    me = (await explorer_client.get("/users/me")).json()["id"]
    assert (await explorer_client.post(f"/friends/{me}/block")).status_code == 409
    assert (await explorer_client.post(f"/friends/{uuid.uuid4()}/block")).status_code == 404


async def test_a_report_is_kept_for_the_admin_page(app, explorer_client, settings, monkeypatch):
    other, other_id = await rider(app, "oona", "Bramblewick")
    said = {"reason": "HARASSMENT", "note": "<b>Shouted</b> at me"}
    # Even from someone they have blocked first.
    me = (await explorer_client.get("/users/me")).json()["id"]
    await other.post(f"/friends/{me}/block")
    assert (await explorer_client.post(f"/users/{other_id}/report", json=said)).status_code == 204
    assert await count(PlayerReport, PlayerReport.reported_name == "Bramblewick") == 1
    assert (await explorer_client.post(f"/users/{me}/report", json=said)).status_code == 409
    assert (await explorer_client.post(f"/users/{uuid.uuid4()}/report", json=said)).status_code == 404
    assert (await explorer_client.post(f"/users/{other_id}/report", json={"reason": "RUDE"})).status_code == 400
    monkeypatch.setattr(settings, "admin_token", "t" * 24)
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test", auth=("a", "t" * 24)) as admin:
        page = (await admin.get("/admin")).text
    assert "Bramblewick" in page and "&lt;b&gt;Shouted" in page and "<b>Shouted" not in page


# Private and deleted journeys


async def test_a_private_journey_is_nobody_elses_news(explorer_client):
    await ride_out_and_back(explorer_client)
    assert await count(FeedEvent) == 0


async def test_a_shared_journeys_news_goes_when_it_is_made_private(explorer_client):
    await explorer_client.patch("/users/me", json={"settings": {"defaultRideVisibility": "FRIENDS"}})
    await ride_out_and_back(explorer_client)
    assert await count(FeedEvent, FeedEvent.visibility == "FRIENDS", FeedEvent.ride_id.is_not(None)) > 0
    ride = (await explorer_client.get("/rides")).json()["items"][0]
    await explorer_client.patch(f"/rides/{ride['id']}", json={"visibility": "PRIVATE"})
    assert await count(FeedEvent) == 0


async def test_a_deleted_journey_leaves_nothing_of_itself(explorer_client):
    await ride_out_and_back(explorer_client)
    ride = (await explorer_client.get("/rides")).json()["items"][0]
    await explorer_client.patch(f"/rides/{ride['id']}", json={"notes": "By the old well"})
    assert await count(RidePoint) > 0
    assert (await explorer_client.delete(f"/rides/{ride['id']}")).status_code == 204
    assert await count(RidePoint) == await count(RideRoute) == await count(FeedEvent) == 0
    async with get_session_factory()() as db:
        row = await db.get(Ride, uuid.UUID(ride["id"]))
        assert (row.status, row.notes, row.title, row.processing_result) == ("DISCARDED", None, None, None)
        assert row.client_cells == row.objective_events == row.encounter_events == []
    # A phone that sends it again late does not bring it back.
    again = {"clientRideId": ride["clientRideId"], "startedAt": ride["startedAt"]}
    assert (await explorer_client.post("/rides", json=again)).json()["status"] == "DISCARDED"
    assert (await explorer_client.get("/rides")).json()["items"] == []


async def test_a_journey_keeps_only_its_riders_own_quest_bike_and_route(app, explorer_client):
    other, _ = await rider(app, "oona", "Bramblewick")
    here = {"latitude": 51.4816, "longitude": -0.0277}
    quest = (await explorer_client.get("/quests", params=here)).json()["items"][0]
    bike = (await explorer_client.get("/character/bikes")).json()[0]
    body = {
        "clientRideId": str(uuid.uuid4()),
        "startedAt": "2026-07-01T09:00:00Z",
        "questId": quest["id"],
        "bikeId": bike["id"],
        "routeId": str(uuid.uuid4()),
    }
    r = await other.post("/rides", json=body)
    assert r.status_code == 201, r.text
    assert (r.json()["questId"], r.json()["bikeId"], r.json()["routeId"]) == (None, None, None)


# Sign-in


async def test_a_developer_sign_in_ends_with_developer_sign_in(client, settings, monkeypatch):
    data = await sign_in(client)
    monkeypatch.setattr(settings, "dev_auth_enabled", False)
    r = await client.post("/auth/refresh", json={"refreshToken": data["refreshToken"]})
    assert r.status_code == 401
    monkeypatch.setattr(settings, "dev_auth_enabled", True)
    assert (await client.post("/auth/refresh", json={"refreshToken": data["refreshToken"]})).status_code == 200


async def test_apples_surname_is_not_kept(client, settings, monkeypatch):
    from app.auth import service

    async def verified(_settings, _token):
        return {"sub": "001.apple"}

    monkeypatch.setattr(service, "verify_identity_token", verified)
    body = {"identityToken": "t", "fullName": {"givenName": "Oona", "familyName": "Ferrier"}}
    assert (await client.post("/auth/apple", json=body)).json()["user"]["displayName"] == "Oona"


async def test_sign_in_is_counted_by_address(app, client):
    app.state.address_limiter.per_minute = 3
    body = {"refreshToken": "nothing"}
    hers, his = {"Fly-Client-IP": "203.0.113.1"}, {"Fly-Client-IP": "203.0.113.2"}
    codes = [(await client.post("/auth/refresh", json=body, headers=hers)).status_code for _ in range(4)]
    assert codes == [401, 401, 401, 429]
    assert (await client.post("/auth/refresh", json=body, headers=his)).status_code == 401


# Size and share


async def test_a_body_too_large_is_refused_however_it_is_sent():
    reached = []

    async def app(scope, receive, send):
        while (await receive()).get("more_body"):
            pass
        reached.append(True)
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b"ok"})

    async def pieces(n):
        for _ in range(n):
            yield b"x" * 40

    async with AsyncClient(transport=ASGITransport(BodyLimitMiddleware(app, 100)), base_url="http://t") as c:
        assert (await c.post("/", content=b"x" * 100)).status_code == 200
        r = await c.post("/", content=b"x" * 101)
        assert (r.status_code, r.json()["error"]["code"]) == (413, "TOO_LARGE")
        assert (await c.post("/", content=pieces(2))).status_code == 200
        assert (await c.post("/", content=pieces(3))).status_code == 413
    assert len(reached) == 2


async def test_the_longest_ride_fits(settings):
    """20,000 fixes, written as the phone writes them: every digit of a Swift Double."""
    fix = (
        '{"latitude":51.481612345678902,"longitude":-0.027712345678901234,"timestamp":"2026-07-01T09:00:00.123Z",'
        '"altitudeMeters":12.345678901234567,"horizontalAccuracyMeters":4.7343217632474819,'
        '"speedMps":6.1234567890123456,"heartRateBpm":142},'
    )
    assert len(fix) * 20_000 < settings.max_body_bytes


async def test_the_days_share_runs_out_and_says_so(explorer_client, settings, monkeypatch):
    monkeypatch.setattr(settings, "daily_quests_limit", 2)
    here = {"latitude": 51.4816, "longitude": -0.0277, "count": 1}
    codes = [(await explorer_client.post("/quests/generate", json=here)).status_code for _ in range(2)]
    assert codes == [200, 200]
    r = await explorer_client.post("/quests/generate", json=here)
    assert (r.status_code, r.json()["error"]["code"]) == (429, "DAILY_LIMIT")
    # Looking at the board is not asking for more.
    assert (await explorer_client.get("/quests", params={k: here[k] for k in ("latitude", "longitude")})).is_success
    # Yesterday's share is not today's, and does not pile up.
    async with get_session_factory()() as db:
        from datetime import date

        await db.execute(update(DailyUsage).values(day=date(2026, 1, 1)))
        await db.commit()
    assert (await explorer_client.post("/quests/generate", json=here)).status_code == 200
    assert await count(DailyUsage) == 1


async def test_planning_is_counted(explorer_client, settings, monkeypatch):
    monkeypatch.setattr(settings, "daily_pathfinder_limit", 1)
    body = {"state": {"here": {"latitude": 51.4816, "longitude": -0.0277}}}
    first = await explorer_client.post("/plans", json=body)
    assert first.status_code == 201, first.text
    plan = first.json()["id"]
    r = await explorer_client.post(f"/plans/{plan}/messages", json={"text": "shorter"})
    assert (r.status_code, r.json()["error"]["code"]) == (429, "DAILY_LIMIT")
    assert (await explorer_client.get(f"/plans/{plan}")).status_code == 200


# Logs


def test_logs_do_not_say_where_anyone_is(caplog):
    configure_logging("INFO")
    assert logging.getLogger("httpx").getEffectiveLevel() == logging.WARNING
    line = logging.LogRecord(
        "uvicorn.access",
        20,
        "",
        0,
        '%s - "%s %s HTTP/%s" %d',
        ("1.2.3.4:5", "GET", "/q?latitude=51.4", "1.1", 200),
        None,
    )
    assert NoQueryStrings().filter(line)
    assert "latitude" not in line.getMessage() and "/q" in line.getMessage()


def test_the_admin_page_and_docs_are_off_in_production():
    from app.main import create_app

    live = get_settings().model_copy(update={"environment": "production"})
    paths = {getattr(r, "path", "") for r in create_app(live).routes}
    assert not paths & {"/docs", "/redoc", "/openapi.json"}
