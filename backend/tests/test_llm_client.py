"""The Claude client's own manners: finding out what the model takes (no network)."""

from __future__ import annotations

import asyncio
from types import SimpleNamespace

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
