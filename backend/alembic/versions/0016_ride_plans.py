"""Ride plans (app/pathfinder): what a rider asked for and the rides on offer.

No data is moved: the table starts empty, and routes stay where they are.

Revision ID: 0016
Revises: 0015
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

from app.db.base import JSONType

revision = "0016"
down_revision = "0015"
branch_labels = None
depends_on = None


def upgrade() -> None:
    if "ride_plans" in sa.inspect(op.get_bind()).get_table_names():
        return
    op.create_table(
        "ride_plans",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("quest_id", sa.Uuid(), nullable=True),
        *(sa.Column(name, JSONType, nullable=False) for name in ("state", "questions", "messages", "route_ids")),
        sa.Column("selected_route_id", sa.Uuid(), nullable=True),
        sa.Column("undo", JSONType, nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
    )
    op.create_index("ix_ride_plans_user_id", "ride_plans", ["user_id"])


def downgrade() -> None:
    if "ride_plans" in sa.inspect(op.get_bind()).get_table_names():
        op.drop_table("ride_plans")
