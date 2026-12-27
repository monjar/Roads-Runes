from __future__ import annotations

import uuid
from datetime import timedelta

from sqlalchemy import delete, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.apple import verify_identity_token
from app.auth.models import RefreshToken
from app.auth.schemas import AppleSignInRequest, TokenResponse
from app.core.config import Settings
from app.core.errors import Forbidden, Unauthenticated
from app.core.logging import get_logger
from app.core.security import create_access_token, generate_refresh_token, hash_token, utcnow
from app.users.models import User
from app.users.service import to_user_out

log = get_logger(__name__)


# Asked for twice within this, a renewal is the same phone in a hurry.
ROTATION_GRACE = timedelta(seconds=60)


async def _issue_tokens(
    db: AsyncSession, settings: Settings, user: User, is_new: bool, parent: RefreshToken | None = None
) -> TokenResponse:
    access, ttl = create_access_token(settings, user.id)
    refresh = generate_refresh_token()
    db.add(
        RefreshToken(
            user_id=user.id,
            token_hash=hash_token(refresh),
            expires_at=utcnow() + timedelta(days=settings.refresh_token_ttl_days),
            parent_id=parent.id if parent else None,
            family=(parent.family or parent.id) if parent else None,
        )
    )
    await db.flush()
    return TokenResponse(
        accessToken=access,
        refreshToken=refresh,
        expiresIn=ttl,
        isNewUser=is_new,
        user=await to_user_out(db, user),
    )


async def _get_or_create_user(
    db: AsyncSession, subject: str, display_name: str, email: str | None
) -> tuple[User, bool]:
    user = await db.scalar(select(User).where(User.apple_subject == subject))
    if user is not None:
        if user.deleted_at is not None:
            user.deleted_at = None
        return user, False
    user = User(apple_subject=subject, display_name=display_name[:80] or "Rider", email=email, settings={})
    db.add(user)
    await db.flush()
    return user, True


async def sign_in_with_apple(db: AsyncSession, settings: Settings, payload: AppleSignInRequest) -> TokenResponse:
    claims = await verify_identity_token(settings, payload.identityToken)
    # The first name only, for the rider's own screens. Apple offers the surname as well;
    # nothing here needs it, so it is not kept.
    display = ((payload.fullName.givenName if payload.fullName else None) or "").strip() or "Rider"
    user, is_new = await _get_or_create_user(db, claims["sub"], display, claims.get("email"))
    return await _issue_tokens(db, settings, user, is_new)


async def dev_sign_in(db: AsyncSession, settings: Settings, subject: str, display_name: str) -> TokenResponse:
    if not settings.dev_auth_enabled or settings.is_production:
        raise Forbidden("Developer sign-in is off on this server. Sign in with Apple instead.")
    user, is_new = await _get_or_create_user(db, f"dev:{subject}", display_name, None)
    return await _issue_tokens(db, settings, user, is_new)


async def refresh_tokens(db: AsyncSession, settings: Settings, refresh_token: str) -> TokenResponse:
    """Renews a sign-in. Each key is replaced when it is used, but the answer can be lost on
    its way (a tunnel, a dead battery), and the phone then has only the old one. So the old key
    still works until its replacement has been used, which only a phone that got it can do.
    After that, seeing the old one again means two people hold it, and the sign-in ends.
    """
    ended = Unauthenticated("Your sign-in has run out. Please sign in again.")
    now = utcnow()
    row = await db.scalar(
        select(RefreshToken).where(RefreshToken.token_hash == hash_token(refresh_token)).with_for_update()
    )
    if row is None or row.expires_at < now or row.revoked_at is not None:
        raise ended
    user = await db.get(User, row.user_id)
    if user is None or user.deleted_at is not None:
        raise Unauthenticated("We couldn't find your account. Please sign in again.")
    # A developer sign-in ends with developer sign-in, not ninety days after it.
    if user.apple_subject.startswith("dev:") and (settings.is_production or not settings.dev_auth_enabled):
        raise Unauthenticated("Please sign in with Apple.")
    if row.rotated_at is not None and row.rotated_at < now - ROTATION_GRACE:
        children = (await db.execute(select(RefreshToken).where(RefreshToken.parent_id == row.id))).scalars().all()
        if any(c.rotated_at is not None or c.revoked_at is not None for c in children):
            await _end_family(db, row.family or row.id)
            await db.commit()  # the refusal below would take it back
            log.warning("refresh_token_reused")
            raise ended
        for child in children:  # never arrived
            child.revoked_at = now
    row.rotated_at = now
    await db.execute(delete(RefreshToken).where(RefreshToken.user_id == user.id, RefreshToken.expires_at < now))
    return await _issue_tokens(db, settings, user, False, parent=row)


async def _end_family(db: AsyncSession, family: uuid.UUID) -> None:
    await db.execute(
        update(RefreshToken)
        .where(or_(RefreshToken.family == family, RefreshToken.id == family), RefreshToken.revoked_at.is_(None))
        .values(revoked_at=utcnow())
    )


async def revoke_all(db: AsyncSession, user: User) -> None:
    rows = (
        await db.execute(select(RefreshToken).where(RefreshToken.user_id == user.id, RefreshToken.revoked_at.is_(None)))
    ).scalars()
    for row in rows:
        row.revoked_at = utcnow()
