"""The Claude client's own manners: finding out what the model takes (no network)."""

from __future__ import annotations

import asyncio
from types import SimpleNamespace

import pytest

from app.core.llm import AnthropicLLM


class NoEffort:
    """A model that takes no reasoning effort, as Haiku 4.5 does not."""

    def __init__(self, together: int) -> None:
        self.sent: list[dict] = []
        self._all_here = asyncio.Barrier(together)
        self._together = together
        self.messages = SimpleNamespace(create=self.create)

    async def create(self, **kwargs):
        self.sent.append(kwargs)
        if len(self.sent) <= self._together:
            await self._all_here.wait()  # every first call is out before any is answered
        if "effort" in kwargs.get("output_config", {}):
            raise RuntimeError("Error code: 400 - This model does not support the effort parameter.")
        return SimpleNamespace(stop_reason="end_turn", content=[SimpleNamespace(type="text", text='{"title": "Yes"}')])


async def test_calls_made_together_all_survive_finding_out():
    """A board asks for several quests' words at once. The first rejection used to
    turn the parameter off, and the rest took their own for a failure."""
    llm = AnthropicLLM("key", "claude-haiku-4-5")
    llm._client = client = NoEffort(together=4)
    replies = await asyncio.gather(
        *(llm.complete_json("s", "u", "{}") for _ in range(2)), *(llm.extract("s", "u", {}) for _ in range(2))
    )
    assert replies == [{"title": "Yes"}] * 4
    before = len(client.sent)
    assert await llm.complete_json("s", "u", "{}") == {"title": "Yes"}
    assert len(client.sent) == before + 1  # found out once, not asked again


class Replies:
    """A model that answers with the given texts, and may refuse a detailed schema."""

    def __init__(self, *texts: str, refuses: bool = False) -> None:
        self.sent: list[dict] = []
        self.texts, self.refuses = list(texts), refuses
        self.messages = SimpleNamespace(create=self.create)

    async def create(self, **kwargs):
        self.sent.append(kwargs)
        if self.refuses and "format" in kwargs.get("output_config", {}):
            raise RuntimeError("Error code: 400 - Schema is too complex.")
        return SimpleNamespace(stop_reason="end_turn", content=[SimpleNamespace(type="text", text=self.texts.pop(0))])


async def test_a_schema_too_detailed_for_the_model_is_described_instead():
    """Haiku 5.5 takes fewer optional fields than Opus: every typed message failed on it."""
    llm = AnthropicLLM("key", "claude-haiku-5-5")
    llm._client = client = Replies('{"a": 1}', '{"a": 2}', refuses=True)
    assert await llm.extract("s", "u", {"title": "Mark"}) == {"a": 1}
    assert "Mark" in client.sent[-1]["system"] and client.sent[-1]["output_config"] == {"effort": "low"}
    assert await llm.extract("s", "u", {}) == {"a": 2}
    assert len(client.sent) == 3  # found out once


@pytest.mark.parametrize(
    ("text", "answer"),
    [
        ('{"a": [{"b": 1}]}', {"a": [{"b": 1}]}),
        ('Here it is: {"a": 1}. Enjoy!', {"a": 1}),
        ('{"a": 1}\n\nWait, that should be 2.\n\n{"a": 2}', {"a": 2}),
        ('{"a": 1}\n\nWait, {"b": 2} is not needed, so it stands.', {"a": 1}),
        ('{"a": [{"b": 1}', None),
        ("I cannot say", None),
    ],
)
async def test_the_last_whole_answer_counts(text, answer):
    llm = AnthropicLLM("key", "claude-haiku-5-5")
    llm._client = Replies(text)
    assert await llm.extract("s", "u", {}) == answer
