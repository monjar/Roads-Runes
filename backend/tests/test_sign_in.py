"""Signing in with Apple, and staying signed in (0.16.0)."""

from __future__ import annotations

import base64
import hashlib
import hmac
import importlib.util
import json
import time
from datetime import timedelta
from pathlib import Path

import jwt
import pytest
import sqlalchemy as sa
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

from app.auth import apple
from app.auth.models import RefreshToken
from app.core.config import Settings
from app.core.errors import Unauthenticated
from app.core.security import create_access_token, decode_access_token
from app.db.session import get_session_factory
from tests.conftest import sign_in
from tests.test_migration_0012 import run


async def renew(client, key: str):
    return await client.post("/auth/refresh", json={"refreshToken": key})


async def later(seconds: int) -> None:
    """As if every renewal so far had been that long ago."""
    async with get_session_factory()() as db:
        for row in (await db.execute(sa.select(RefreshToken).where(RefreshToken.rotated_at.is_not(None)))).scalars():
            row.rotated_at -= timedelta(seconds=seconds)
        await db.commit()


async def test_a_renewal_lost_on_its_way_can_be_asked_for_again(client):
    first = (await sign_in(client))["refreshToken"]
    lost = (await renew(client, first)).json()["refreshToken"]
    await later(7200)
    again = await renew(client, first)
    assert again.status_code == 200, "the phone never got the answer, and has only the old key"
    # The one that never arrived is no use to whoever finds it.
    assert (await renew(client, lost)).status_code == 401
    assert (await renew(client, again.json()["refreshToken"])).status_code == 200


async def test_two_renewals_at_once_both_work(client):
    first = (await sign_in(client))["refreshToken"]
    one, two = (await renew(client, first)).json(), (await renew(client, first)).json()
    for answer in (one, two):
        assert (await renew(client, answer["refreshToken"])).status_code == 200


async def test_an_old_key_used_by_someone_else_ends_the_sign_in_for_both(client):
    first = (await sign_in(client))["refreshToken"]
    other_phone = (await sign_in(client))["refreshToken"]
    second = (await renew(client, first)).json()["refreshToken"]
    third = (await renew(client, second)).json()["refreshToken"]
    await later(7200)
    assert (await renew(client, first)).status_code == 401
    assert (await renew(client, third)).status_code == 401
    assert (await renew(client, other_phone)).status_code == 200, "another sign-in is another matter"


async def test_signing_out_is_signing_out(client):
    first = (await sign_in(client))["refreshToken"]
    second = (await renew(client, first)).json()["refreshToken"]
    assert (await client.post("/auth/logout")).status_code == 204
    for key in (first, second):
        assert (await renew(client, key)).status_code == 401


async def test_a_key_past_its_time_is_refused_and_cleared_away(client):
    data = await sign_in(client)
    old = data["refreshToken"]
    async with get_session_factory()() as db:
        for row in (await db.execute(sa.select(RefreshToken))).scalars():
            row.expires_at -= timedelta(days=400)
        await db.commit()
    assert (await renew(client, old)).status_code == 401
    fresh = (await sign_in(client))["refreshToken"]
    assert (await renew(client, fresh)).status_code == 200
    async with get_session_factory()() as db:
        assert await db.scalar(sa.select(sa.func.count(RefreshToken.id))) == 2


# Apple's own word


@pytest.fixture
def apples_key(monkeypatch):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    public = json.loads(jwt.algorithms.RSAAlgorithm.to_jwk(key.public_key())) | {
        "kid": "K1",
        "alg": "RS256",
        "use": "sig",
    }

    async def keys(self):
        return [public]

    monkeypatch.setattr(apple.AppleKeyCache, "keys", keys)
    return key


def claims(**over) -> dict:
    s, now = Settings(), int(time.time())
    said = {"iss": s.apple_issuer, "aud": s.apple_client_id, "sub": "001.abc", "iat": now, "exp": now + 600} | over
    return {k: v for k, v in said.items() if v is not None}


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


async def test_what_apple_signed_is_believed(apples_key):
    token = jwt.encode(claims(), apples_key, algorithm="RS256", headers={"kid": "K1"})
    assert (await apple.verify_identity_token(Settings(), token))["sub"] == "001.abc"


@pytest.mark.parametrize(
    "over",
    [
        {"aud": "com.someone.else"},
        {"iss": "https://example.com"},
        {"exp": 1},
        {"exp": None},
        {"sub": None},
        {"sub": ""},
    ],
)
async def test_what_apple_signed_for_something_else_is_not(apples_key, over):
    token = jwt.encode(claims(**over), apples_key, algorithm="RS256", headers={"kid": "K1"})
    with pytest.raises(Unauthenticated):
        await apple.verify_identity_token(Settings(), token)


async def test_what_apple_did_not_sign_is_not_believed(apples_key):
    someone = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    public = apples_key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    body = b64(json.dumps(claims()).encode())
    # Apple's public key, which anyone can read, used as if it were a shared secret.
    head = b64(json.dumps({"alg": "HS256", "kid": "K1"}).encode())
    mixed = f"{head}.{body}.{b64(hmac.new(public, f'{head}.{body}'.encode(), hashlib.sha256).digest())}"
    unsigned = b64(json.dumps({"alg": "none", "kid": "K1"}).encode()) + f".{body}."
    forged = jwt.encode(claims(), someone, algorithm="RS256", headers={"kid": "K1"})
    unknown = jwt.encode(claims(), apples_key, algorithm="RS256", headers={"kid": "K2"})
    for token in (mixed, unsigned, forged, unknown, "nonsense", "a.b.c", ""):
        with pytest.raises(Unauthenticated):
            await apple.verify_identity_token(Settings(), token)


def test_our_own_tokens(settings):
    import uuid

    me = uuid.uuid4()
    token, _ = create_access_token(settings, me)
    assert decode_access_token(settings, token) == me
    now = int(time.time())
    bad = [
        jwt.encode({"sub": str(me), "type": "access", "exp": now - 5}, settings.jwt_secret, algorithm="HS256"),
        jwt.encode({"sub": str(me), "type": "access"}, settings.jwt_secret, algorithm="HS256"),
        jwt.encode({"sub": str(me), "type": "other", "exp": now + 60}, settings.jwt_secret, algorithm="HS256"),
        jwt.encode({"sub": "me", "type": "access", "exp": now + 60}, settings.jwt_secret, algorithm="HS256"),
        jwt.encode({"sub": str(me), "type": "access", "exp": now + 60}, "someone else's", algorithm="HS256"),
        token[:-3],
    ]
    for t in bad:
        with pytest.raises(Unauthenticated):
            decode_access_token(settings, t)


def test_production_wants_a_long_secret():
    with pytest.raises(RuntimeError, match="32"):
        Settings(environment="production", dev_auth_enabled=False, jwt_secret="short").validate_for_environment()


def test_0018_up_down_and_up(tmp_path):
    path = Path(__file__).parent.parent / "alembic" / "versions" / "0018_refresh_families.py"
    spec = importlib.util.spec_from_file_location("m0018", path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    assert (m.revision, m.down_revision) == ("0018", "0017")
    engine = sa.create_engine(f"sqlite:///{tmp_path / 'm.db'}")
    with engine.begin() as conn:
        conn.exec_driver_sql("CREATE TABLE refresh_tokens (id CHAR(32) PRIMARY KEY, user_id CHAR(32))")
        run(conn, m.upgrade)
        run(conn, m.upgrade)
    assert {"parent_id", "family", "rotated_at"} <= {
        c["name"] for c in sa.inspect(engine).get_columns("refresh_tokens")
    }
    with engine.begin() as conn:
        run(conn, m.downgrade)
    assert {c["name"] for c in sa.inspect(engine).get_columns("refresh_tokens")} == {"id", "user_id"}
    with engine.begin() as conn:
        run(conn, m.upgrade)
