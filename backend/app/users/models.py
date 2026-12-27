from __future__ import annotations

import uuid
from datetime import date, datetime
from typing import Any

from sqlalchemy import Date, ForeignKey, Integer, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, JSONType, TimestampMixin, TZDateTime, UUIDPrimaryKeyMixin

DEFAULT_SETTINGS: dict[str, Any] = {
    "defaultRideVisibility": "PRIVATE",
    "batteryMode": "BALANCED",
    "mapStyle": "ADVENTURE",
    "stravaUploadMode": "NEVER",
    "units": "METRIC",
}


class User(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    __tablename__ = "users"
    __table_args__ = (UniqueConstraint("apple_subject", name="uq_users_apple_subject"),)

    # Immutable identity: internal UUID + Apple subject (never email).
    apple_subject: Mapped[str] = mapped_column(String(255), nullable=False, index=True)
    email: Mapped[str | None] = mapped_column(String(320), nullable=True)
    display_name: Mapped[str] = mapped_column(String(80), nullable=False)
    avatar_url: Mapped[str | None] = mapped_column(String(1024), nullable=True)
    settings: Mapped[dict[str, Any]] = mapped_column(JSONType, default=dict, nullable=False)
    is_admin: Mapped[bool] = mapped_column(default=False, nullable=False)
    deleted_at: Mapped[datetime | None] = mapped_column(TZDateTime, nullable=True)

    def effective_settings(self) -> dict[str, Any]:
        merged = dict(DEFAULT_SETTINGS)
        merged.update(self.settings or {})
        return merged

    @property
    def uuid(self) -> uuid.UUID:
        return self.id


class DailyUsage(Base):
    """How much of today's share a rider has used (core/limits.py): one row per kind."""

    __tablename__ = "daily_usage"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    day: Mapped[date] = mapped_column(Date, primary_key=True)
    kind: Mapped[str] = mapped_column(String(16), primary_key=True)
    count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
