"""JWT issuing/verification and opaque refresh tokens."""

from __future__ import annotations

import hashlib
import secrets
import uuid
from datetime import UTC, datetime, timedelta

import jwt

from app.core.config import Settings
from app.core.errors import Unauthenticated


def utcnow() -> datetime:
    return datetime.now(UTC)


def create_access_token(settings: Settings, user_id: uuid.UUID) -> tuple[str, int]:
    expires = utcnow() + timedelta(seconds=settings.access_token_ttl_seconds)
    payload = {
        "sub": str(user_id),
        "exp": expires,
        "iat": utcnow(),
        "type": "access",
        "jti": uuid.uuid4().hex,
    }
    token = jwt.encode(payload, settings.jwt_secret, algorithm=settings.jwt_algorithm)
    return token, settings.access_token_ttl_seconds


def decode_access_token(settings: Settings, token: str) -> uuid.UUID:
    try:
        payload = jwt.decode(
            token, settings.jwt_secret, algorithms=[settings.jwt_algorithm], options={"require": ["exp", "sub"]}
        )
    except jwt.PyJWTError as exc:
        raise Unauthenticated("Your sign-in has run out. Please sign in again.") from exc
    if payload.get("type") != "access":
        raise Unauthenticated("Your sign-in couldn't be used here. Please sign in again.")
    try:
        return uuid.UUID(payload["sub"])
    except (KeyError, ValueError) as exc:
        raise Unauthenticated("Your sign-in couldn't be read. Please sign in again.") from exc


def generate_refresh_token() -> str:
    return secrets.token_urlsafe(48)


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()
