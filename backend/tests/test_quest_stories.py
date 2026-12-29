"""Every quest has a story: a line or two, and at most one joke (docs/VOICE.md)."""

from __future__ import annotations

from app.quests import narrative
from tests.test_first_playable_journey import ORIGIN, seed_discoveries


async def test_a_quest_reads_like_a_story(explorer_client):
    c = explorer_client
    await seed_discoveries()
    r = await c.get("/quests", params={"latitude": ORIGIN[0], "longitude": ORIGIN[1]})
    assert r.status_code == 200, r.text
    quests = r.json()["items"]
    assert quests
    for quest in quests:
        story = quest["narrative"]["hook"]
        assert story == quest["description"]
        assert quest["narrative"]["source"] == "composed"  # no model in tests
        assert len(story) >= 30 and story.endswith((".", "!", "?")), story
        assert "{" not in story
        # What to do is said apart from the story, in one plain sentence (0.11.0).
        assert quest["narrative"]["summary"] and quest["narrative"]["summary"] != story


async def test_a_streak_older_than_yesterday_is_over(explorer_client):
    """The flame on the character card goes out at midnight of the day after, not at the next ride."""
    import uuid
    from datetime import timedelta

    from app.core.security import utcnow
    from app.db.session import get_session_factory
    from app.economy.models import UserStreak

    c = explorer_client
    me = (await c.get("/users/me")).json()
    async with get_session_factory()() as db:
        db.add(
            UserStreak(
                user_id=uuid.UUID(me["id"]),
                current_days=4,
                longest_days=9,
                last_activity_date=(utcnow() - timedelta(days=3)).date(),
            )
        )
        await db.commit()
    card = (await c.get("/character")).json()
    assert (card["streakDays"], card["longestStreakDays"], card["streakActiveToday"]) == (0, 9, False)


def test_the_model_is_asked_for_a_line_or_two_and_no_old_lore():
    assert "25 words at most" in narrative.SYSTEM and "at most one joke" in narrative.SYSTEM
    assert "No riddles" in narrative.SYSTEM and "rune where two ways met" not in narrative.SYSTEM


async def told(story: str, place: str | None = None, completion: str = "You found it."):
    """What `enrich` makes of a story the model wrote about this place."""
    from types import SimpleNamespace

    from app.quests.generator import GeneratedQuest

    class Model:
        enabled = True

        async def complete_json(self, system, user, schema):
            return {"title": "Visit the hill", "story": story, "completion": completion}

    quest = GeneratedQuest.__new__(GeneratedQuest)
    quest.title, quest.description, quest.character_class = "x", "y", "ANY"
    quest.activity, quest.difficulty, quest.recommended_distance_km = "RIDE", "EASY", 5
    quest.objectives = [SimpleNamespace(title="Visit it", extra={"poiName": place})] if place else []
    quest.variables, quest.narrative = {}, {}
    return (await narrative.enrich(Model(), quest)).narrative.get("source") == "llm"


async def test_a_short_story_is_kept_and_a_long_one_is_not():
    assert await told("Go and see the hill. A goblin sells tickets.")
    assert not await told("Go and see the hill. " + "A goblin sells tickets. " * 8)
    # Too long a last word costs the last word, not the story.
    assert await told("Go and see the hill.", completion="You found it, and " + "it was a hill, " * 5)


async def test_a_story_with_a_number_in_it_is_not_used():
    """It would be in kilometres, whatever the player counts in."""
    assert not await told("Ride 4 kilometres to the hill. A goblin sells tickets.")
    assert await told("Go up Hill 60. A goblin sells tickets.", place="Hill 60")


async def test_a_real_place_may_have_a_retired_word_in_its_name():
    assert await told("Go up Box Hill. A goblin sells tickets.", place="Box Hill")
    assert not await told("Go and open a box. A goblin sells tickets.")


async def test_a_model_line_that_breaks_the_voice_is_not_used():
    from app.quests.generator import GeneratedQuest

    class Loud:
        enabled = True

        async def complete_json(self, system, user, schema):
            return {
                "title": "Onward, Hero",
                "story": "A grand quest awaits you, traveller! " * 6,
                "completion": "Done!",
            }

    quest = GeneratedQuest.__new__(GeneratedQuest)
    quest.title, quest.description, quest.character_class = "The Green Hour", "A plain line.", "ANY"
    quest.activity, quest.difficulty, quest.recommended_distance_km = "RIDE", "EASY", 5
    quest.objectives, quest.variables, quest.narrative = [], {}, {"giver": "ada-pym", "completion": "Authored."}
    out = await narrative.enrich(Loud(), quest)
    assert out.title == "The Green Hour"
    assert out.narrative["completion"] == "Authored."


async def test_the_model_never_overwrites_a_giver_or_an_authored_completion():
    from app.quests.generator import GeneratedQuest

    class Plain:
        enabled = True

        async def complete_json(self, system, user, schema):
            return {
                "title": "The Green Hour",
                "story": "Go and stand in the park for a while. The squirrels like an audience.",
                "completion": "The squirrels took a bow.",
            }

    quest = GeneratedQuest.__new__(GeneratedQuest)
    quest.title, quest.description, quest.character_class = "x", "y", "ANY"
    quest.activity, quest.difficulty, quest.recommended_distance_km = "RIDE", "EASY", 5
    quest.objectives, quest.variables, quest.narrative = [], {}, {"giver": "ada-pym", "completion": "Authored."}
    out = await narrative.enrich(Plain(), quest)
    assert out.narrative["source"] == "llm"
    assert out.narrative["giver"] == "ada-pym"
    assert out.narrative["completion"] == "Authored."
