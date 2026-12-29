"""Authored quest chains: the spine under the daily board (spec §21, §85–96 phase 9).

The board is generated — a different three quests every time, none of them going
anywhere. A story arc is the opposite: a fixed order of steps, written by hand,
where finishing one is what unlocks the next. The arcs live in
`config/story_arcs.json` (the spec asks for JSON "initially") and are synced into
`story_arcs` / `story_quests` so a quest can point at the step it belongs to.

Each step still *generates*: it names a template, and the rider's own position,
profile and explored ground decide where it actually sends them. Only the title
and description are authored, so an arc reads the same in London and in Lisbon
while sending each rider somewhere real near them.

Progress is derived, never stored: a step is done when a quest carrying its id is
COMPLETED. There is no second source of truth to drift.
"""

from __future__ import annotations

import hashlib
import json
import uuid
from dataclasses import replace
from datetime import datetime
from functools import lru_cache
from pathlib import Path
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.characters.models import Character
from app.core.config import Settings
from app.core.llm import LLMClient
from app.core.logging import get_logger
from app.lore.catalog import articled
from app.quests.models import QuestInstance, StoryArc, StoryQuest
from app.quests.templates import ANY_CLASS, template_by_id
from app.users.models import User

log = get_logger(__name__)

CONFIG_DIR = Path(__file__).parent / "config"

# A step the rider has open, accepted or is riding. One at a time: a chain read
# three-at-once is not a chain.
LIVE_STATES = ("AVAILABLE", "ACCEPTED", "ACTIVE")

COMPLETED = "COMPLETED"
OPEN = "OPEN"
READY = "READY"
LOCKED = "LOCKED"
# Next up, but it cannot be set where the player is; the reason is authored on
# its template (`waitingReason`).
WAITING = "WAITING"

# MAIN is the campaign, one chapter after another; SIDE is the classes' own arcs;
# SEASON (0.9.0) the festivals' arcs, each offered only in its festival's 14 days.
# One live step per track.
TRACKS = ("MAIN", "SIDE", "SEASON")
DEFAULT_WAITING = "Waiting for a good spot near you."


@lru_cache
def load_arcs() -> list[dict[str, Any]]:
    """The authored arcs, checked against the templates they are built on.

    An arc that names a template nobody has, or one belonging to another class,
    would generate nothing and show the rider a step they can never take — so it
    fails here, at import, rather than silently on the board.
    """
    from app.lore.catalog import cast_by_id

    data = json.loads((CONFIG_DIR / "story_arcs.json").read_text())
    arcs = data["arcs"]
    templates = template_by_id()
    seen_arcs: set[str] = set()
    seen_quests: set[str] = set()
    acts = {a["id"] for a in data.get("acts", [])}
    flags_set: set[str] = set()
    for arc in arcs:
        assert arc["slug"] not in seen_arcs, f"duplicate arc slug {arc['slug']}"
        seen_arcs.add(arc["slug"])
        character_class = arc.get("characterClass")
        assert arc["quests"], f"{arc['slug']} has no steps"
        arc.setdefault("track", "SIDE" if character_class else "MAIN")
        assert arc["track"] in TRACKS, f"{arc['slug']} is on no track"
        from app.quests.seasons import SEASONS

        assert (arc["track"] == "SEASON") == (arc.get("season") in SEASONS), f"{arc['slug']} needs a season, or none"
        assert arc.get("act") is None or arc["act"] in acts, f"{arc['slug']} is in an act nobody wrote"
        assert arc.get("giver") is None or arc["giver"] in cast_by_id(), f"{arc['slug']} is posted by a stranger"
        if arc.get("after"):
            assert arc["after"] in seen_arcs, f"{arc['slug']} comes after an arc not written before it"
        for index, step in enumerate(arc["quests"]):
            assert step["slug"] not in seen_quests, f"duplicate step slug {step['slug']}"
            seen_quests.add(step["slug"])
            template = templates.get(step["templateId"])
            assert template, f"{step['slug']} names a template nobody has: {step['templateId']}"
            assert not template.get("retired"), f"{step['slug']} is built on a retired template"
            # Speed is never asked for: no step may rest on an average-speed objective.
            assert not any(o.get("type") == "SUSTAIN_SPEED" for o in template.get("objectives", [])), (
                f"{step['slug']} asks for a speed"
            )
            owner = template["characterClass"]
            assert owner in (ANY_CLASS, character_class), (
                f"{step['slug']} is in a {character_class or 'open'} arc but its template is {owner}'s"
            )
            assert step.get("completion"), f"{step['slug']} says nothing when it is done"
            if step.get("flag"):
                flags_set.add(step["flag"])
            for variant in step.get("variants", []):
                # A notice may remember something the player did, never something they could not have.
                assert variant["ifFlag"] in flags_set, f"{step['slug']} reads a flag no earlier step sets"
            # The step before it, unless the author named something else.
            step.setdefault("prerequisiteSlug", arc["quests"][index - 1]["slug"] if index else None)
            step["sequence"] = index + 1
    return arcs


@lru_cache
def acts() -> list[dict[str, Any]]:
    return list(json.loads((CONFIG_DIR / "story_arcs.json").read_text()).get("acts", []))


def authored_arc(slug: str) -> dict[str, Any]:
    return next((a for a in load_arcs() if a["slug"] == slug), {})


def authored_step(slug: str) -> dict[str, Any]:
    return next((q for a in load_arcs() for q in a["quests"] if q["slug"] == slug), {})


def season_of(slug: str) -> str | None:
    """The festival a SEASON arc belongs to, or None for any other arc."""
    return authored_arc(slug).get("season")


async def south_for(db: AsyncSession, user_id: uuid.UUID) -> bool:
    """The festivals flip south of the equator: where the player usually starts."""
    from app.inventory.deeds import usual_start
    from app.quests.seasons import is_south

    start = await usual_start(db, user_id)
    return is_south(start[0] if start else None)


def window_of(season: str, when: datetime, south: bool) -> Any:
    """The festival window of this season that `when` falls in, or None."""
    from app.quests.seasons import festivals_near

    day = when.date()
    return next((f for f in festivals_near(day, south=south) if f.season == season and f.open_on(day)), None)


def _scope_seasons(
    arcs: list[StoryArc], by_step: dict[uuid.UUID, QuestInstance], festival: Any
) -> dict[uuid.UUID, QuestInstance]:
    """A SEASON arc's steps count only the quests made in the festival window open
    now: last year's are not this year's, and a closed festival has none."""
    out = dict(by_step)
    for arc in arcs:
        season = season_of(arc.slug)
        if season is None:
            continue
        for step in arc.quests:
            quest = out.get(step.id)
            if quest is None:
                continue
            if (
                festival is None
                or festival.season != season
                or not (festival.starts_at <= quest.created_at < festival.ends_at)
            ):
                out.pop(step.id)
    return out


async def _festival_now(db: AsyncSession, user: User, now: datetime | None = None) -> Any:
    from app.core.security import utcnow
    from app.quests.seasons import current_festival

    today = (now or utcnow()).date()
    # Most of the year no festival is on in either hemisphere: no need to ask where they start.
    if current_festival(today) is None and current_festival(today, south=True) is None:
        return None
    return current_festival(today, south=await south_for(db, user.id))


_synced = False


async def sync(db: AsyncSession) -> None:
    """Put the authored arcs in the database, by slug. Idempotent, and cheap
    enough to run on the way past: fifteen rows, once per process."""
    global _synced
    if _synced:
        return
    arcs = {a.slug: a for a in (await db.execute(select(StoryArc))).scalars()}
    steps = {q.slug: q for q in (await db.execute(select(StoryQuest))).scalars()}
    for authored in load_arcs():
        arc = arcs.get(authored["slug"])
        if arc is None:
            arc = StoryArc(slug=authored["slug"])
            db.add(arc)
        arc.title = authored["title"]
        arc.description = authored["description"]
        arc.character_class = authored.get("characterClass")
        arc.min_level = int(authored.get("minLevel", 1))
        arc.enabled = bool(authored.get("enabled", True))
        await db.flush()
        for authored_step in authored["quests"]:
            step = steps.get(authored_step["slug"])
            if step is None:
                step = StoryQuest(slug=authored_step["slug"])
                db.add(step)
            step.arc_id = arc.id
            step.sequence = authored_step["sequence"]
            step.title = authored_step["title"]
            step.description = authored_step["description"]
            step.template_id = authored_step["templateId"]
            step.prerequisite_slug = authored_step["prerequisiteSlug"]
            step.definition = authored_step.get("definition") or {}
            steps[step.slug] = step
    await db.flush()
    await _reword_open(db, {step.id: slug for slug, step in steps.items()})
    await db.flush()
    _synced = True


def reset_sync_cache() -> None:
    """Tests build a fresh database per case; the process-wide memo must not
    outlive it."""
    global _synced
    _synced = False


def _unlocked(arc: StoryArc, character: Character, finished: set[str] | None = None) -> bool:
    """A class arc is that class's, and measured against their class level; an
    open arc is anyone's, measured against how far they have come overall. A
    chapter of the campaign waits for the one before it."""
    if not arc.enabled:
        return False
    after = authored_arc(arc.slug).get("after")
    if after and after not in (finished or set()):
        return False
    if arc.character_class and arc.character_class != character.character_class:
        return False
    level = character.class_level if arc.character_class else character.overall_level
    return level >= arc.min_level


async def _quests_by_step(db: AsyncSession, user: User) -> dict[uuid.UUID, QuestInstance]:
    """The rider's quest for each story step, latest first — a step abandoned and
    offered again is the one they have now."""
    rows = (
        await db.execute(
            select(QuestInstance)
            .where(QuestInstance.user_id == user.id, QuestInstance.story_quest_id.is_not(None))
            .order_by(QuestInstance.created_at.desc())
        )
    ).scalars()
    out: dict[uuid.UUID, QuestInstance] = {}
    for quest in rows:
        # A completed attempt outranks a later abandoned one: the step is done.
        current = out.get(quest.story_quest_id)  # type: ignore[arg-type]
        if current is None or (quest.status == COMPLETED and current.status != COMPLETED):
            out[quest.story_quest_id] = quest  # type: ignore[index]
    return out


def _state(step: StoryQuest, quest: QuestInstance | None, done: set[str]) -> str:
    if quest is not None and quest.status == COMPLETED:
        return COMPLETED
    if quest is not None and quest.status in LIVE_STATES:
        return OPEN
    if step.prerequisite_slug and step.prerequisite_slug not in done:
        return LOCKED
    return READY


async def _arcs(db: AsyncSession) -> list[StoryArc]:
    await sync(db)
    return list((await db.execute(select(StoryArc).order_by(StoryArc.min_level, StoryArc.slug))).scalars())


def _finished_arcs(arcs: list[StoryArc], by_step: dict[uuid.UUID, QuestInstance]) -> set[str]:
    return {
        arc.slug
        for arc in arcs
        if arc.quests and all((q := by_step.get(s.id)) is not None and q.status == COMPLETED for s in arc.quests)
    }


def _order(arcs: list[StoryArc]) -> list[StoryArc]:
    """The campaign in act and chapter order, then the trades' arcs."""

    def key(arc: StoryArc) -> tuple[int, int, int, str]:
        meta = authored_arc(arc.slug)
        main = meta.get("track") == "MAIN"
        return (0 if main else 1, int(meta.get("act") or 0), int(meta.get("chapter") or 0), arc.slug)

    return sorted(arcs, key=key)


async def progress(db: AsyncSession, user: User, character: Character) -> list[dict[str, Any]]:
    """Every arc and where the rider stands in it, for the Story tab: the
    campaign's chapters in order, then the trades' arcs."""
    arcs = _order(await _arcs(db))
    raw = await _quests_by_step(db, user)
    finished = _finished_arcs(arcs, raw)
    festival = await _festival_now(db, user)
    by_step = _scope_seasons(arcs, raw, festival)
    done = {
        step.slug
        for arc in arcs
        for step in arc.quests
        if (quest := by_step.get(step.id)) is not None and quest.status == COMPLETED
    }
    waiting = dict(character.story_waiting or {})
    out = []
    for arc in arcs:
        meta = authored_arc(arc.slug)
        season = meta.get("season")
        # A festival's arc is shown while its festival is on, and not otherwise.
        if season is not None and (festival is None or festival.season != season):
            continue
        steps = []
        for step in arc.quests:
            quest = by_step.get(step.id)
            state = _state(step, quest, done)
            reason = None
            if state == READY and step.slug in waiting:
                state, reason = WAITING, str(waiting[step.slug].get("reason") or DEFAULT_WAITING)
            steps.append(
                {
                    "slug": step.slug,
                    "sequence": step.sequence,
                    "title": step.title,
                    "description": _shown(step, quest),
                    "state": state,
                    "waitingReason": reason,
                    "questId": quest.id if quest is not None and quest.status != COMPLETED else None,
                }
            )
        out.append(
            {
                "slug": arc.slug,
                "title": arc.title,
                "description": arc.description,
                "characterClass": arc.character_class,
                "minLevel": arc.min_level,
                "unlocked": _unlocked(arc, character, finished),
                "quests": steps,
                "track": meta.get("track"),
                "act": meta.get("act"),
                "actTitle": next((a["title"] for a in acts() if a["id"] == meta.get("act")), None),
                "chapter": meta.get("chapter"),
                "after": meta.get("after"),
                "giver": meta.get("giver"),
                "reward": dict(meta.get("reward") or {}) or None,
                "season": season,
                "startsAt": festival.starts_at if season is not None else None,
                "endsAt": festival.ends_at if season is not None else None,
            }
        )
    return out


async def due(db: AsyncSession, user: User, character: Character, track: str | None = None) -> list[StoryQuest]:
    """Every step the rider could be given next on a track: the first unridden
    one of each unlocked arc, in order. Empty when that track already has a step
    open, or when everything unlocked on it is finished.

    A list rather than one step, because a step can turn out to be unplaceable
    *here* — "Somewhere to Look From" needs high ground, and a flat city has none.
    One arc waiting on suitable ground must not stop every other arc: the caller
    takes the first that can actually be built, and the waiting one comes back the
    day the rider is somewhere it works.
    """
    arcs = _order(await _arcs(db))
    raw = await _quests_by_step(db, user)
    festival = await _festival_now(db, user)
    by_step = _scope_seasons(arcs, raw, festival)
    arc_track = {arc.id: authored_arc(arc.slug).get("track", "MAIN") for arc in arcs}
    step_arc = {step.id: arc.id for arc in arcs for step in arc.quests}
    live_tracks = {
        arc_track.get(step_arc.get(sid))  # type: ignore[arg-type]
        for sid, q in by_step.items()
        if q.status in LIVE_STATES
    }
    if track is None and live_tracks:
        return []
    if track is not None and track in live_tracks:
        return []
    finished = _finished_arcs(arcs, raw)
    done = {step.slug for arc in arcs for step in arc.quests if (q := by_step.get(step.id)) and q.status == COMPLETED}
    candidates: list[StoryQuest] = []
    for arc in arcs:
        if track is not None and arc_track[arc.id] != track:
            continue
        season = season_of(arc.slug)
        if season is not None and (festival is None or festival.season != season):
            continue
        if not _unlocked(arc, character, finished):
            continue
        for step in arc.quests:
            if step.slug in done:
                continue
            if step.prerequisite_slug and step.prerequisite_slug not in done:
                break  # the chain stops here; later steps of this arc are not due either
            candidates.append(step)
            break
    return candidates


def arc_reward(slug: str) -> dict[str, Any]:
    """What finishing an arc gives: a title to wear and a purse."""
    for arc in load_arcs():
        if arc["slug"] == slug:
            return dict(arc.get("reward") or {})
    return {}


async def standing(db: AsyncSession, user: User, quest: QuestInstance) -> dict[str, Any] | None:
    """Where finishing this step leaves the rider in its arc.

    An arc had no ending: the third step paid like the first and the arc simply
    stopped. This says how far along they are, what comes next, and — when this
    was the last step — that the arc is done and what it gave.
    """
    if quest.story_quest_id is None:
        return None
    step = await db.get(StoryQuest, quest.story_quest_id)
    arc = await db.get(StoryArc, step.arc_id) if step is not None else None
    if step is None or arc is None:
        return None
    by_step = await _quests_by_step(db, user)
    season = season_of(arc.slug)
    festival = window_of(season, quest.created_at, await south_for(db, user.id)) if season is not None else None
    if season is not None:
        # A festival's arc counts this year's steps only: those of this quest's window.
        by_step = _scope_seasons([arc], by_step, festival)
    done = {s.id for s in arc.quests if (q := by_step.get(s.id)) is not None and q.status == COMPLETED}
    done.add(step.id)
    completed = len(done) == len(arc.quests)
    upcoming = next((s for s in arc.quests if s.id not in done), None)
    return {
        "arcSlug": arc.slug,
        "arcTitle": arc.title,
        # A festival's arc is paid once a year: keyed by its festival's day.
        **({"window": festival.day.isoformat()} if festival is not None else {}),
        "stepTitle": step.title,
        "stepsDone": len(done),
        "stepsTotal": len(arc.quests),
        "arcCompleted": completed,
        "nextTitle": upcoming.title if upcoming is not None else None,
        "reward": arc_reward(arc.slug) if completed else None,
    }


async def settle_arc(
    db: AsyncSession,
    user: User,
    character: Character | None,
    quest: QuestInstance,
    *,
    ride_id: uuid.UUID | None = None,
) -> dict[str, Any] | None:
    """Pays an arc's ending once, whichever way its last step was finished: on a
    ride, by a tap at a chest, or by the complete button. It used to be paid only
    on a ride, so an arc whose last step was a chest opened by hand ended unpaid.

    The ending is its title, its purse (outside the per-ride cap) and its XP, and
    is keyed by arc: a second completion of the same arc pays nothing. Returns
    where the step leaves the rider (`standing`), with `reward` only when this
    call paid it.
    """
    from app.economy import service as economy
    from app.progression.engine import XPLine, load_xp_rules
    from app.progression.models import RewardEvent
    from app.progression.service import award_title, grant
    from app.progression.titles import arc_title

    if character is not None:
        await note_flags(db, character, quest)
        await cast_titles(db, character, ride_id=ride_id)
    arc = await standing(db, user, quest)
    if arc is None or not arc["arcCompleted"] or character is None:
        return arc
    settled = (
        await db.execute(
            select(RewardEvent).where(
                RewardEvent.character_id == character.id, RewardEvent.reward_type == "ARC_SETTLED"
            )
        )
    ).scalars()
    window = arc.get("window")
    if any(
        (r.payload or {}).get("arc") == arc["arcSlug"] and (r.payload or {}).get("window") == window for r in settled
    ):
        return {**arc, "reward": None}
    reward = arc_reward(arc["arcSlug"])
    db.add(
        RewardEvent(
            user_id=user.id,
            character_id=character.id,
            reward_type="ARC_SETTLED",
            ride_id=ride_id,
            payload={"arc": arc["arcSlug"], **reward, **({"window": window} if window else {})},
        )
    )
    if reward.get("ac"):
        await economy.credit(
            db, user.id, int(reward["ac"]), "STORY_ARC", ride_id=ride_id, payload={"arc": arc["arcTitle"]}
        )
    bonus = int(load_xp_rules()["storyArcBonus"])
    outcome = await grant(
        db, character, [XPLine("STORY_ARC_COMPLETED", bonus, {"arc": arc["arcSlug"]})], ride_id=ride_id
    )
    # The arc's title last, so it is the one worn even when its XP brought a level title too.
    entry = arc_title(arc["arcSlug"])
    title = await award_title(db, character, entry["slug"], ride_id=ride_id) if entry else None
    # A chapter of Act II teaches its rune: held at rank I, or a stone towards the next.
    if reward.get("rune"):
        from app.inventory.service import give_rune

        key = f"arc:{arc['arcSlug']}" + (f":{window}" if window else "")
        await give_rune(db, character, str(reward["rune"]), key=key, ride_id=ride_id)
    await db.flush()
    return {
        **arc,
        "reward": {**reward, **({"title": title} if title else {})},
        "_xp": outcome.to_dict(),
    }


async def cast_titles(db: AsyncSession, character: Character, *, ride_id: uuid.UUID | None = None) -> list[str]:
    """Standing with the cast, folded into titles (0.7.0): enough of one person's
    notices finished earns their title. Nothing else is tracked."""
    from app.progression.service import award_title
    from app.progression.titles import catalogue

    wanted = [t for t in catalogue() if t["source"] == "CAST"]
    if not wanted:
        return []
    rows = await db.execute(
        select(QuestInstance.narrative).where(
            QuestInstance.user_id == character.user_id, QuestInstance.status == COMPLETED
        )
    )
    done: dict[str, int] = {}
    for (narrative,) in rows:
        cast_id = ((narrative or {}).get("poster") or {}).get("castId")
        if cast_id:
            done[cast_id] = done.get(cast_id, 0) + 1
    earned = []
    for title in wanted:
        if done.get(title["cast"], 0) >= int(title["count"]):
            name = await award_title(db, character, title["slug"], ride_id=ride_id)
            if name:
                earned.append(name)
    return earned


async def note_flags(db: AsyncSession, character: Character, quest: QuestInstance) -> None:
    """A step that remembers something (`flag`): set when its quest is finished with
    every optional objective done too. Later notices read it; nothing is locked out."""
    if quest.story_quest_id is None:
        return
    step = await db.get(StoryQuest, quest.story_quest_id)
    flag = authored_step(step.slug).get("flag") if step is not None else None
    if not flag:
        return
    optional = [o for o in quest.objectives if not o.required]
    if optional and all(o.status == "COMPLETED" for o in optional):
        flags = list(character.story_flags or [])
        if flag not in flags:
            character.story_flags = [*flags, flag]
            await db.flush()


def _arc_slug_of(step: StoryQuest) -> str:
    return next((a["slug"] for a in load_arcs() if any(q["slug"] == step.slug for q in a["quests"])), "")


def _wording(step_slug: str, character: Character) -> str | None:
    """A later notice's other wording, when it remembers something the player did."""
    flags = set(character.story_flags or [])
    for variant in authored_step(step_slug).get("variants", []):
        if variant["ifFlag"] in flags:
            return str(variant["description"])
    return None


def _authored(text: str, variables: dict[str, Any]) -> str:
    """Authored text may name what the generator found ({poiName}); text that
    names nothing, or names something this template does not produce, is used as
    written rather than dropped."""
    try:
        return articled(text.format(**variables), str(variables.get("objectName") or ""))
    except (KeyError, IndexError, ValueError):
        return text


def _known(quest: QuestInstance) -> dict[str, Any]:
    """What a stored quest still knows of the names it was made with, from its objectives."""
    out: dict[str, Any] = {}
    for o in sorted(quest.objectives, key=lambda o: o.order):
        extra = o.extra or {}
        for key in ("poiName", "objectName", "objectPlace", "legendName"):
            if extra.get(key):
                out.setdefault(key, extra[key])
        if isinstance(extra.get("to"), dict) and extra["to"].get("name"):
            out.setdefault("carryToName", extra["to"]["name"])
    return out


def _filled(slug: str, text: str, quest: QuestInstance | None) -> str:
    """A step's words with its names in; with a name missing, the step's plain line
    without any (`before`). Never a bare {placeholder}."""
    text = _authored(text, _known(quest) if quest is not None else {})
    return str(authored_step(slug).get("before") or "") if "{" in text else text


def _shown(step: StoryQuest, quest: QuestInstance | None) -> str:
    """What the Story page says of a step: the open quest's own words, or the step's."""
    if quest is not None and quest.status in LIVE_STATES:
        return quest.description
    return _filled(step.slug, step.description, quest)


async def _reword_open(db: AsyncSession, steps: dict[uuid.UUID, str]) -> None:
    """An open story quest never expires, so it would keep the words it was offered
    with for good. When the authored words change, it is told in the new ones."""
    rows = (
        await db.execute(
            select(QuestInstance).where(
                QuestInstance.story_quest_id.in_(list(steps)), QuestInstance.status.in_(LIVE_STATES)
            )
        )
    ).scalars()
    for quest in rows:
        slug = steps[quest.story_quest_id]  # type: ignore[index]
        words = dict(quest.narrative or {})
        authored = authored_step(slug)
        if words.get("told") == _told_in(authored):
            continue
        quest.title = _filled(slug, authored["title"], quest)[:120]
        quest.description = _filled(slug, authored["description"], quest)
        done = _authored(authored["completion"], _known(quest))
        words.update(hook=quest.description, completion=None if "{" in done else done, told=_told_in(authored))
        # Reassigned, not edited in place: the JSON column does not see edits.
        quest.narrative = words


def _told_in(authored: dict[str, Any]) -> str:
    """Which wording a quest carries, so it is told again only when the wording changes."""
    words = "|".join(str(authored.get(k) or "") for k in ("title", "description", "completion"))
    return hashlib.sha256(words.encode()).hexdigest()[:12]


async def offer(
    db: AsyncSession,
    settings: Settings,
    llm: LLMClient,
    user: User,
    character: Character,
    latitude: float,
    longitude: float,
    now: datetime,
    activity: str | None = None,
    track: str | None = None,
) -> QuestInstance | None:
    """Put the rider's next story step on a track on the board, here, now.

    The step names a template; where it sends them is generated from their own
    position and explored ground like any other quest. Only the words are
    authored. Story steps never expire — an arc waits for the rider, not the
    other way round. A step that cannot be set here is remembered as WAITING,
    with the reason its template gives; a chapter's finale places its elder.
    """
    from app.core.activity import normalise
    from app.lore.catalog import poster
    from app.quests.generator import WorldObjectCandidate, instantiate
    from app.quests.service import _persist, build_context
    from app.world_objects import service as world_objects

    candidates = await due(db, user, character, track)
    if not candidates:
        return None
    ctx = await build_context(db, settings, user, character, latitude, longitude, None, activity)
    ctx = replace(ctx, allow_rested=True)
    waiting = dict(character.story_waiting or {})

    step: StoryQuest | None = None
    generated = None
    for candidate in candidates:
        template = template_by_id().get(candidate.template_id)
        if template is None:  # load_arcs asserts this, but a row can outlive a template
            log.warning("story_template_missing", step=candidate.slug, template=candidate.template_id)
            continue
        step_ctx = ctx
        if season_of(_arc_slug_of(candidate)) is not None:
            # A festival's steps are seeded by the year: next year's are somewhere else.
            step_ctx = replace(ctx, seed=f"{ctx.seed or ''}|{season_of(_arc_slug_of(candidate))}|{now.year}")
        elder_spec = (template.get("objectiveRules") or {}).get("elder")
        if elder_spec:
            # The finale's old one, placed for this step and no other.
            elder = await world_objects.place_elder(
                db,
                settings,
                user.id,
                latitude,
                longitude,
                step_slug=candidate.slug,
                spec=elder_spec,
                character_class=character.character_class,
                activity=normalise(activity or ctx.activity),
            )
            if elder is None:
                step_ctx = replace(ctx, world_objects=[])
            else:
                step_ctx = replace(
                    ctx,
                    world_objects=[
                        WorldObjectCandidate(
                            id=str(elder.id),
                            kind=elder.kind,
                            name=str(elder.payload.get("name")),
                            anchor_name=elder.payload.get("anchorName"),
                            latitude=elder.latitude,
                            longitude=elder.longitude,
                            expires_at=elder.expires_at,
                        )
                    ],
                )
        for salt in range(8):
            generated = instantiate(template, step_ctx, salt=salt)
            if generated is not None:
                step = candidate
                break
        if step is not None:
            break
        # Nothing here fits this step — no place of the kind it needs, no unread
        # ground within reach. That arc waits for better ground; try the next one.
        waiting[candidate.slug] = {
            "reason": template.get("waitingReason") or DEFAULT_WAITING,
            "at": now.isoformat(),
        }
        log.info("story_step_not_placeable", step=candidate.slug, template=candidate.template_id)
    if step is None or generated is None:
        character.story_waiting = waiting
        await db.flush()
        return None
    waiting.pop(step.slug, None)
    character.story_waiting = waiting

    authored = authored_step(step.slug)
    arc_meta = next((a for a in load_arcs() if any(q["slug"] == step.slug for q in a["quests"])), {})
    words = _wording(step.slug, character) or step.description
    generated = replace(
        generated,
        title=_authored(step.title, generated.variables),
        description=_authored(words, generated.variables),
        narrative={
            "summary": generated.narrative.get("summary"),
            "hook": _authored(words, generated.variables),
            "completion": _authored(authored.get("completion") or "", generated.variables) or None,
            "source": "story",
            "told": _told_in(authored),
            # Whose it is, for the titles that count them: attached last, so nothing drops it.
            "poster": poster(None, giver=arc_meta.get("giver")),
        },
    )
    quest = _persist(user, generated, now)
    quest.story_quest_id = step.id
    quest.expires_at = None
    season = season_of(_arc_slug_of(step))
    if season is not None:
        # A festival's step goes when its festival does.
        festival = window_of(season, now, await south_for(db, user.id))
        quest.expires_at = festival.ends_at if festival is not None else now
    db.add(quest)
    await db.flush()
    await db.refresh(quest)
    log.info("story_step_offered", step=step.slug, quest_id=str(quest.id))
    return quest
