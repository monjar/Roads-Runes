"""The real Claude, with what it costs counted, and how a reading is judged."""

from __future__ import annotations

import statistics
import time
from dataclasses import dataclass, field
from typing import Any

from app.core.llm import AnthropicLLM
from app.pathfinder.state import PlanState
from app.pathfinder.talk import Change, Reading, read

# Dollars for a million tokens, in and out (December 2026).
PRICES = {"haiku-5-5": (0.10, 0.50), "sonnet-5": (2.0, 10.0), "opus-5-6": (4.0, 20.0), "opus-5-5": (4.0, 20.0)}


class Claude(AnthropicLLM):
    def __init__(self, api_key: str, model: str, effort: str) -> None:
        super().__init__(api_key, model)
        self._effort = None if effort == "none" else effort
        self.model = model
        self.tokens = [0, 0]
        self.took: list[float] = []

    def _get_client(self) -> Any:
        if self._client is None:
            client = super()._get_client()
            ask = client.messages.create

            async def create(**kwargs: Any) -> Any:
                began = time.monotonic()
                response = await ask(**kwargs)
                self.took.append(time.monotonic() - began)
                self.tokens[0] += response.usage.input_tokens
                self.tokens[1] += response.usage.output_tokens
                return response

            client.messages.create = create
        return self._client

    def new_loop(self) -> None:
        """A connection belongs to the event loop that opened it, and each test has its own."""
        self._client = None

    def bill(self) -> str:
        if not self.took:
            return "Claude was not asked anything."
        price = next((p for name, p in PRICES.items() if name in self.model), None)
        cents = sum(t * p for t, p in zip(self.tokens, price, strict=True)) / 1e4 if price else None
        cost = f"{cents:.1f} cents, {cents / len(self.took):.3f} each" if cents is not None else "price not known here"
        times = f"median {statistics.median(self.took):.1f} s, worst {max(self.took):.1f} s"
        return f"{self.model}, effort {self._effort}: {len(self.took)} messages, {times}; {cost}"


def c(op: str, **wants: Any) -> dict[str, Any]:
    """A change that must come out. Only the fields named are looked at."""
    return {"op": op, **wants}


def may(op: str, **wants: Any) -> dict[str, Any]:
    """A change that is as right as leaving it out."""
    return {"op": op, "_may": True, **wants}


@dataclass(frozen=True)
class Either:
    """Readings that are each right: the sentence can fairly be taken more than one way."""

    ways: tuple[list[dict[str, Any]], ...]


def either(*ways: list[dict[str, Any]]) -> Either:
    return Either(ways)


@dataclass(frozen=True)
class Message:
    group: str
    plan: PlanState
    said: str
    wants: list[dict[str, Any]] | Either
    earlier: list[dict[str, str]] = field(default_factory=list)

    @property
    def ways(self) -> tuple[list[dict[str, Any]], ...]:
        return self.wants.ways if isinstance(self.wants, Either) else (self.wants,)


NAMES = ("place", "after", "before", "near", "like")
NUMBERS = ("number", "number_to", "share", "km", "km_to")


def matches(want: dict[str, Any], got: Change) -> bool:
    for key, value in want.items():
        if key == "_may":
            continue
        have = getattr(got, key)
        if key in NAMES and value:
            if have is None or not (value.lower() in have.lower() or have.lower() in value.lower()):
                return False
        elif key in NUMBERS and value:
            room = 0.26 if key == "share" else 0.0
            if have is None or abs(have - value) > max(room, abs(value) * 0.12):
                return False
        elif have != value:
            return False
    return True


def faults(message: Message, reading: Reading) -> str | None:
    """What is wrong with a reading, or None. The fairest of several ways to take it counts."""
    if reading.source != "read":
        return reading.source
    told = [_faults(message, reading.changes, way) for way in message.ways]
    return None if None in told else min((t for t in told if t), key=len)


def _faults(message: Message, changes: list[Change], wants: list[dict[str, Any]]) -> str | None:
    # Said twice, a loop is still one loop.
    loops = [g for g in changes if g.op == "set_loop"]
    left, missed = [g for g in changes if g not in loops[1:]], []
    for want in sorted(wants, key=lambda w: "_may" in w):
        hit = next((got for got in left if matches(want, got)), None)
        if hit is not None:
            left.remove(hit)
        elif "_may" not in want:
            missed.append(want)
    if message.plan.start is None:
        left = [g for g in left if g.op != "start_here"]  # it does already
    if any(w["op"] == "set_destination" or w.get("part") == "finish" for w in wants):
        # A ride to a place is one way unless they say otherwise: saying so changes nothing.
        left = [g for g in left if not (g.op == "set_loop" and g.yes is False)]
    said = []
    if missed:
        said.append(f"missed {missed}")
    if left:
        said.append(f"made up {[short(g) for g in left]}")
    return ", ".join(said) or None


def told(outcome: list[str | None]) -> str:
    """Each way it went wrong, and how often it did not when it was asked more than once."""
    wrong = [w for w in outcome if w]
    share = f"{len(outcome) - len(wrong)} of {len(outcome)} right: " if len(outcome) > 1 else ""
    return share + " | ".join(dict.fromkeys(wrong))


def short(change: Change) -> dict[str, Any]:
    return {k: v for k, v in vars(change).items() if v is not None and v is not False}


async def reading_of(claude: Claude, message: Message, routes: list[dict[str, Any]]) -> Reading:
    shown = [] if message.plan.empty else routes
    return await read(claude, message.said, message.plan, shown, message.earlier)
