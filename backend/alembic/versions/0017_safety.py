"""Reports about players, a day's use of the costly calls, and which journey a piece of
news is about. Then three things kept that should not have been:

- surnames, from before the sign-in kept only the first name;
- the tracks, heart rate and notes of journeys their riders had deleted;
- news for friends made from private journeys. Old news does not say which journey it
  came from, so all of it goes.

None of the three comes back with a downgrade.

Revision ID: 0017
Revises: 0016
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

from app.db.base import JSONType

revision = "0017"
down_revision = "0016"
branch_labels = None
depends_on = None


def _tables() -> set[str]:
    return set(sa.inspect(op.get_bind()).get_table_names())


def _user(name: str, **kw) -> sa.Column:
    return sa.Column(name, sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False, **kw)


def upgrade() -> None:
    bind = op.get_bind()
    tables = _tables()
    if "player_reports" not in tables:
        op.create_table(
            "player_reports",
            sa.Column("id", sa.Uuid(), primary_key=True),
            _user("reporter_id"),
            _user("reported_id"),
            sa.Column("reason", sa.String(12), nullable=False),
            sa.Column("note", sa.String(500), nullable=True),
            sa.Column("reported_name", sa.String(80), nullable=False),
            sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
            sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        )
        op.create_index("ix_player_reports_reporter_id", "player_reports", ["reporter_id"])
        op.create_index("ix_player_reports_reported_id", "player_reports", ["reported_id"])
    if "daily_usage" not in tables:
        op.create_table(
            "daily_usage",
            _user("user_id", primary_key=True),
            sa.Column("day", sa.Date(), primary_key=True),
            sa.Column("kind", sa.String(16), primary_key=True),
            sa.Column("count", sa.Integer(), nullable=False),
        )
    if "ride_id" not in {c["name"] for c in sa.inspect(bind).get_columns("feed_events")}:
        with op.batch_alter_table("feed_events") as batch:
            batch.add_column(sa.Column("ride_id", sa.Uuid(), nullable=True))
            batch.create_foreign_key("fk_feed_events_ride_id_rides", "rides", ["ride_id"], ["id"], ondelete="CASCADE")
            batch.create_index("ix_feed_events_ride_id", ["ride_id"])
        op.execute(sa.text("DELETE FROM feed_events"))

    users = sa.table("users", sa.column("id"), sa.column("apple_subject"), sa.column("display_name"))
    named = sa.select(users.c.id, users.c.display_name).where(
        users.c.apple_subject.not_like("dev:%"), users.c.display_name.like("% %")
    )
    for user_id, name in bind.execute(named).all():
        first = (name.split() or ["Rider"])[0]
        bind.execute(users.update().where(users.c.id == user_id).values(display_name=first))

    gone = "(SELECT id FROM rides WHERE status = 'DISCARDED')"
    op.execute(sa.text(f"DELETE FROM ride_points WHERE ride_id IN {gone}"))
    op.execute(sa.text(f"DELETE FROM ride_routes WHERE ride_id IN {gone}"))
    empty = ("client_cells", "objective_events", "encounter_events", "flags")
    nothing = ("processing_result", "loadout_snapshot")
    rides = sa.table(
        "rides",
        sa.column("status"),
        *(sa.column(c) for c in ("title", "notes", "healthkit_workout_id", "strava_error", "active_calories")),
        sa.column("point_count"),
        *(sa.column(c, JSONType) for c in (*empty, *nothing)),
    )
    bind.execute(
        rides.update()
        .where(rides.c.status == "DISCARDED")
        .values(
            title=None,
            notes=None,
            healthkit_workout_id=None,
            strava_error=None,
            active_calories=None,
            point_count=0,
            **{c: [] for c in empty},
            **{c: sa.null() for c in nothing},
        )
    )


def downgrade() -> None:
    if "ride_id" in {c["name"] for c in sa.inspect(op.get_bind()).get_columns("feed_events")}:
        with op.batch_alter_table("feed_events") as batch:
            batch.drop_index("ix_feed_events_ride_id")
            batch.drop_column("ride_id")
    for table in ("daily_usage", "player_reports"):
        if table in _tables():
            op.drop_table(table)
