from __future__ import annotations

import uuid
from datetime import datetime

from sqlalchemy import ForeignKey, String, Uuid
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, TimestampMixin, TZDateTime, UUIDPrimaryKeyMixin


class RefreshToken(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    __tablename__ = "refresh_tokens"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True, nullable=False)
    expires_at: Mapped[datetime] = mapped_column(TZDateTime, nullable=False)
    revoked_at: Mapped[datetime | None] = mapped_column(TZDateTime, nullable=True)
    # Which key this one was renewed from, and the first of its line. A line is one sign-in.
    parent_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, nullable=True, index=True)
    family: Mapped[uuid.UUID | None] = mapped_column(Uuid, nullable=True, index=True)
    # Renewed, which is not the same as ended (`revoked_at`): see auth/service.py.
    rotated_at: Mapped[datetime | None] = mapped_column(TZDateTime, nullable=True)
    device_label: Mapped[str | None] = mapped_column(String(120), nullable=True)
