"""Quest stories. Every quest gets a line or two (docs/VOICE.md): the template's own when
no model is configured, written by the model when one is. Only text is replaced;
objectives and coordinates are untouched."""

from __future__ import annotations

import re
from typing import Any

from app.core.activity import noun
from app.core.llm import LLMClient
from app.lore.catalog import articled
from app.lore.voice import DONE_WORDS, STORY_WORDS, over_long, violations
from app.quests.generator import GeneratedQuest

SYSTEM = """You write short quest texts for Roads & Runes, a silly, simple fantasy game played by riding, running or walking in the player's real surroundings. It is an app first, not a novel.

Story: one or two short sentences, 25 words at most.
- Say what to do or where to go first, in plain everyday words.
- Then at most one joke. The joke is something daft a creature, goblin, troll or wizard does. If it is not funny, leave it out.
- No riddles, no wise sayings, no mood, no backstory, nothing mysterious or gloomy.
- Second person, present tense. Match the activity: a run is a run, a walk is a walk.
- The player already sees the distance and the objectives, so don't list them.

Title: 2 to 5 plain words that say what the quest is. No quotation marks.
Completion: 12 words at most, said when the quest is done. Plain, with at most one joke.

Examples:
{"title": "A new way home", "story": "Go somewhere new, then take different roads home. The goblins are watching the old ones.", "completion": "Home by new roads! The goblins are still waiting."}
{"title": "Visit the old mill", "story": "Go and see the old mill. A troll says it's his, but he says that about everything.", "completion": "You found the mill. The troll wants it back."}

Use only the place, creature and object names you are given. Never invent names, history, dates, directions or speeds. No numbers: the player sees the distance and the climbing elsewhere. The place is real, so the joke is never about it, its food, its staff or its visitors: put the creature on the way there, or outside. Never mention racing, speed or other players. No exclamation mark except in the completion. No archaic words (thou, realm, destiny, hero, traveller), no gore, no emoji."""

SCHEMA = '{"title": string, "story": string, "completion": string}'


def is_puzzle(quest: GeneratedQuest) -> bool:
    """A riddle withholds its place: nothing written about the quest may name it."""
    return any((o.extra or {}).get("hidden") for o in quest.objectives)


def compose_story(quest: GeneratedQuest) -> str:
    """The template's own words, and how long a creature or chest they don't name will stay."""
    variables = quest.variables or {}
    sentences = [quest.description.strip()]
    thing, where = variables.get("objectName"), variables.get("objectPlace")
    if thing and where and str(thing) not in quest.description:
        sentences.append(articled(f"The {thing} at {where} leaves in a few days.", str(thing)))
    return " ".join(s if s.endswith((".", "!", "?")) else f"{s}." for s in sentences if s)


def with_story(quest: GeneratedQuest) -> GeneratedQuest:
    """The composed paragraph, for a quest the model did not write."""
    if (quest.narrative or {}).get("source") == "llm":
        return quest
    story = compose_story(quest)
    quest.description = story
    quest.narrative = {**(quest.narrative or {}), "hook": story, "source": "composed"}
    return quest


def _without(text: str | None, names: list[str]) -> str:
    """The words with the given names out: a real Box Hill is not a chest."""
    for name in names:
        text = (text or "").replace(name, "")
    return text or ""


async def enrich(llm: LLMClient, quest: GeneratedQuest, locality: str | None = None) -> GeneratedQuest:
    if not llm.enabled:
        return quest
    variables = quest.variables or {}
    facts: dict[str, Any] = {
        "class": quest.character_class,
        "activity": noun(quest.activity),
        "difficulty": quest.difficulty,
        "distanceKm": quest.recommended_distance_km,
        "premise": quest.description,
        "objectives": [o.title for o in quest.objectives],
        # A riddle's place is never named, not even to the model.
        "placeNames": []
        if is_puzzle(quest)
        else [o.extra.get("poiName") for o in quest.objectives if o.extra.get("poiName")],
        "whatTheMapSaysOfThePlace": None if is_puzzle(quest) else variables.get("poiFact"),
        "monsterOrObject": variables.get("objectName"),
        "monsterOrObjectIsAt": variables.get("objectPlace"),
        "locality": locality,
    }
    facts = {k: v for k, v in facts.items() if v not in (None, [], "")}
    result = await llm.complete_json(SYSTEM, f"Quest facts: {facts}", SCHEMA)
    if not result:
        return quest
    story = str(result.get("story") or result.get("hook") or "").strip()
    title = str(result.get("title") or quest.title).strip().strip('"')[:120]
    completion = str(result.get("completion") or "").strip() or None
    if len(story) < 20 or over_long(story, STORY_WORDS):
        return quest  # nothing much, or too much; keep the composed one
    named = [str(n) for n in (*facts.get("placeNames", []), facts.get("monsterOrObject")) if n]
    said = [_without(t, named) for t in (story, title)]
    # A number would be in kilometres, whatever the player counts in.
    if any(violations(t, glossary=True) or re.search(r"\d", t) for t in said):
        # A model line that breaks the voice is not used; the composed one is.
        return quest
    if completion and (
        over_long(completion, DONE_WORDS) or violations(_without(completion, named), glossary=True, celebration=True)
    ):
        completion = None  # only a line too many: the story can stay
    quest.title = title
    quest.description = story[:2000]
    narrative = dict(quest.narrative or {})
    # Merge, never replace: the giver, and an authored completion line, stay.
    narrative.update({"hook": quest.description, "source": "llm"})
    if not narrative.get("completion"):
        narrative["completion"] = completion
    quest.narrative = narrative
    return quest
