"""Migration 0017: up, down and up again, and what it clears out on the way."""

from __future__ import annotations

import importlib.util
import json
from pathlib import Path

import sqlalchemy as sa

from app.db.models import Base
from app.social.models import PlayerReport
from app.users.models import DailyUsage
from tests.test_migration_0012 import run, widths
from tests.test_migration_0014 import model_widths

VERSIONS = Path(__file__).parent.parent / "alembic" / "versions"


def migration():
    spec = importlib.util.spec_from_file_location("m0017", VERSIONS / "0017_safety.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_0017_makes_its_tables_and_clears_what_should_not_have_been_kept(tmp_path):
    m = migration()
    assert (m.revision, m.down_revision) == ("0017", "0016")
    engine = sa.create_engine(f"sqlite:///{tmp_path / 'm.db'}")
    new = ("player_reports", "daily_usage")
    Base.metadata.create_all(engine, tables=[t for t in Base.metadata.sorted_tables if t.name not in new])
    with engine.begin() as conn:
        run(conn, m.downgrade)  # the database as 0016 left it
        for user, subject, name in (
            ("a", "001.x", "Oona Mary Ferrier"),
            ("b", "dev:t", "Test Rider"),
            ("c", "002", "Tam"),
        ):
            conn.exec_driver_sql(
                "INSERT INTO users (id, apple_subject, display_name, settings, is_admin) VALUES (?,?,?,'{}',0)",
                (user * 32, subject, name),
            )
        for ride, status in (("1", "DISCARDED"), ("2", "PROCESSED")):
            conn.exec_driver_sql(
                "INSERT INTO rides (id, user_id, client_ride_id, status, notes, started_at, distance_meters, "
                "duration_seconds, moving_seconds, elevation_gain_meters, visibility, point_count, client_cells, "
                "objective_events, encounter_events, flags, processing_result) "
                "VALUES (?,?,?,?,'a note','2026-07-01',10,1,1,0,'PRIVATE',1,'[\"8a\"]','[]','[]','[]','{\"x\": 1}')",
                (ride * 32, "a" * 32, ride * 32, status),
            )
            conn.exec_driver_sql(
                "INSERT INTO ride_points (id, ride_id, sequence, latitude, longitude, timestamp) "
                "VALUES (?,?,0,51.5,0,'2026-07-01')",
                (ride * 32, ride * 32),
            )
        conn.exec_driver_sql(
            "INSERT INTO feed_events (id, user_id, event_type, visibility, payload) VALUES (?,?,'X','FRIENDS','{}')",
            ("f" * 32, "a" * 32),
        )
    with engine.begin() as conn:
        run(conn, m.upgrade)
        run(conn, m.upgrade)  # guarded: a second run changes nothing
    with engine.connect() as conn:
        assert [r[0] for r in conn.exec_driver_sql("SELECT display_name FROM users ORDER BY id")] == [
            "Oona",
            "Test Rider",
            "Tam",
        ]
        gone, kept = conn.exec_driver_sql(
            "SELECT notes, client_cells, processing_result, point_count FROM rides ORDER BY id"
        ).all()
        assert (gone[0], json.loads(gone[1]), gone[2], gone[3]) == (None, [], None, 0)
        assert (kept[0], json.loads(kept[1]), json.loads(kept[2]), kept[3]) == ("a note", ["8a"], {"x": 1}, 1)
        assert conn.exec_driver_sql("SELECT ride_id FROM ride_points").scalars().all() == ["2" * 32]
        assert conn.exec_driver_sql("SELECT count(*) FROM feed_events").scalar() == 0
    inspector = sa.inspect(engine)
    for model in (PlayerReport, DailyUsage):
        table = model.__tablename__
        assert {c["name"] for c in inspector.get_columns(table)} == {c.name for c in model.__table__.c}
        assert widths(inspector, table) == model_widths(model)
    assert "ix_feed_events_ride_id" in {i["name"] for i in inspector.get_indexes("feed_events")}
    with engine.begin() as conn:
        run(conn, m.downgrade)
        run(conn, m.downgrade)
    assert not set(new) & set(sa.inspect(engine).get_table_names())
    with engine.begin() as conn:
        run(conn, m.upgrade)
    assert set(new) <= set(sa.inspect(engine).get_table_names())
