"""What a quest is worth: more the further it goes, measured against how far this
player calls comfortable. Pure.

It used to be one of four sums by difficulty, so an errand of 200 metres paid the
same as a 24 km ride (docs/BUGS.md, Q9).
"""

from __future__ import annotations

from dataclasses import dataclass

from app.economy.rules import load_ac_rules

# (km as a share of comfortable, the difficulty whose pay that distance earns in full).
STEPS = ((0.35, "EASY"), (0.9, "MODERATE"), (1.4, "HARD"), (2.0, "EPIC"))
# What stepping out of the door is worth, as a share of an easy quest.
FLOOR_SHARE = 0.4
# How far into the next difficulty a quest must be to be called that.
BOUNDS = ((0.7, "EASY"), (1.15, "MODERATE"), (1.7, "HARD"))


@dataclass(frozen=True)
class QuestPay:
    difficulty: str
    xp: int
    ac: int


def _along(ratio: float, table: dict[str, int]) -> float:
    points = [(0.0, table["EASY"] * FLOOR_SHARE), *((r, float(table[d])) for r, d in STEPS)]
    for (r0, v0), (r1, v1) in zip(points, points[1:], strict=False):
        if ratio <= r1:
            return v0 + (v1 - v0) * (ratio - r0) / (r1 - r0)
    return points[-1][1]


def difficulty_at(ratio: float) -> str:
    return next((name for bound, name in BOUNDS if ratio < bound), "EPIC")


def quest_pay(km: float, comfortable_km: float, extra: float = 0.0) -> QuestPay:
    """`extra` is what a hard climb adds, in the same share."""
    from app.progression.engine import load_xp_rules

    ratio = max(0.0, km) / max(comfortable_km, 1.0) + extra
    return QuestPay(
        difficulty_at(ratio),
        int(round(_along(ratio, load_xp_rules()["questBase"]) / 10) * 10),
        max(1, int(round(_along(ratio, load_ac_rules()["questCompleted"])))),
    )
