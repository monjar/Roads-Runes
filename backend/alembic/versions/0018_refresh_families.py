"""Which refresh key came from which, so that one whose replacement never arrived still
works and one used by two people ends the sign-in (app/auth/service.py).

Revision ID: 0018
Revises: 0017
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0018"
down_revision = "0017"
branch_labels = None
depends_on = None

COLUMNS = {"parent_id": sa.Uuid(), "family": sa.Uuid(), "rotated_at": sa.DateTime(timezone=True)}


def _has() -> set[str]:
    return {c["name"] for c in sa.inspect(op.get_bind()).get_columns("refresh_tokens")}


def upgrade() -> None:
    has = _has()
    for name, kind in COLUMNS.items():
        if name not in has:
            op.add_column("refresh_tokens", sa.Column(name, kind, nullable=True))
            if name != "rotated_at":
                op.create_index(f"ix_refresh_tokens_{name}", "refresh_tokens", [name])


def downgrade() -> None:
    has = _has()
    for name in COLUMNS:
        if name in has:
            if name != "rotated_at":
                op.drop_index(f"ix_refresh_tokens_{name}", "refresh_tokens")
            op.drop_column("refresh_tokens", name)
