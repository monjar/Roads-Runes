"""Quest template catalog."""

from __future__ import annotations

import json
from functools import lru_cache
from pathlib import Path
from typing import Any

CONFIG_DIR = Path(__file__).parent / "config"

OBJECTIVE_TYPES = (
    "VISIT_LOCATION",
    "VISIT_REGION",
    "EXPLORE_DISTANCE",
    "EXPLORE_NEW_ROADS",
    "REACH_ELEVATION",
    "COMPLETE_DISTANCE",
    "COMPLETE_CLIMB",
    "VISIT_POI",
    "PHOTO_LOCATION",
    "WRITE_NOTE",
    "VISIT_MULTIPLE_LOCATIONS",
    "RETURN_TO_START",
    "COMPLETE_WITH_FRIEND",
    "COMPLETE_ROUTE",
    "RIDE_DURATION",
    "SUSTAIN_SPEED",
    # The world: something placed for this player to beat, open or gather (world_objects).
    "SLAY_MONSTER",
    "OPEN_CHEST",
    "COLLECT",
    # 0.7.0: a rune cut round a place (a road form, a note, or a stop), and something
    # taken from one place to another.
    "INSCRIBE_RUNE",
    "CARRY",
    # 0.8.0: a lair's great chest opened, and so much damage to the legend on one journey.
    "LAIR_VISIT",
    "WOUND_BOSS",
    # 0.9.0: new tiles in a district (home, any, or one never been to, to a %), and a
    # loop round a district's edge.
    "DISTRICT_TILES",
    "DISTRICT_LOOP",
)

DIFFICULTIES = ("EASY", "MODERATE", "HARD", "EPIC")
# Templates any class can take; every list of quests on offer keeps one of them.
ANY_CLASS = "ANY"


@lru_cache
def all_templates() -> list[dict[str, Any]]:
    data = json.loads((CONFIG_DIR / "templates.json").read_text())
    templates = data["templates"]
    for t in templates:
        for o in t["objectives"]:
            assert o["type"] in OBJECTIVE_TYPES, f"unknown objective type in {t['id']}"
        # Every notice says something when it is done (docs/ROADMAP.md, 0.6.2).
        assert t.get("completion"), f"{t['id']} has no completion line"
    return templates


@lru_cache
def template_by_id() -> dict[str, dict[str, Any]]:
    return {t["id"]: t for t in all_templates()}


def is_own(template: dict[str, Any], character_class: str) -> bool:
    """Whether a template is this class's own, not everyone's nor lent by another."""
    return template["characterClass"] == character_class.upper()


def templates_for(
    character_class: str, class_level: int, unlocked: set[str] | None = None, activity: str = "RIDE"
) -> list[dict[str, Any]]:
    unlocked = unlocked or set()
    out = []
    for t in all_templates():
        # A retired template is kept for quests already out, and never dealt again;
        # a story-only one is dealt by its arc and never on the board.
        if t.get("retired") or t.get("storyOnly"):
            continue
        # A quest for anyone is a quest for this class too, and so is one another class
        # lends out (`open`, 0.11.0): fifteen kinds could not fill a month without repeats.
        if not is_own(t, character_class) and t["characterClass"] != ANY_CLASS and not t.get("open"):
            continue
        # A template written for bikes stays a bike quest unless it says otherwise.
        if activity.upper() not in t.get("activities", ["RIDE"]):
            continue
        if t["minLevel"] > class_level and t["id"] not in unlocked:
            continue
        out.append(t)
    return out
