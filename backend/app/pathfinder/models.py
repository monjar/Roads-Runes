from __future__ import annotations

import uuid
from typing import Any

from sqlalchemy import ForeignKey, Uuid
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, JSONType, TimestampMixin, UUIDPrimaryKeyMixin


class RidePlan(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """A ride being planned: what was asked, what was said, and the rides on offer."""

    __tablename__ = "ride_plans"

    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    quest_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, nullable=True)
    state: Mapped[dict[str, Any]] = mapped_column(JSONType, default=dict, nullable=False)
    # Places the plan is waiting to be told about (`state.Question`).
    questions: Mapped[list[Any]] = mapped_column(JSONType, default=list, nullable=False)
    # [{"role": "rider" | "pathfinder", "text"}], oldest first.
    messages: Mapped[list[Any]] = mapped_column(JSONType, default=list, nullable=False)
    route_ids: Mapped[list[Any]] = mapped_column(JSONType, default=list, nullable=False)
    selected_route_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, nullable=True)
    # What to go back to: [{"state", "routeIds", "selected"}], latest last.
    undo: Mapped[list[Any]] = mapped_column(JSONType, default=list, nullable=False)
