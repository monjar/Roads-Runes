"""Distances in the words the server writes, in the rider's own units.

Everything is worked out and stored in metres. The app turns numbers into miles itself,
but a sentence ("Ride at least 8 km") comes from here ready to read, so it has to be put
into miles on its way out. A field of type `Told` is: whatever the rider wrote (a ride's
title, a note) is a plain `str` and is never touched.
"""

from __future__ import annotations

import math
import re
from contextvars import ContextVar
from typing import Annotated, Any

from pydantic import PlainSerializer

MILE_M = 1609.344
FEET = 3.280839895

# How the rider being answered counts distance; set once per request, when they are known.
miles: ContextVar[bool] = ContextVar("in_miles", default=False)

_KM = 1000 / MILE_M
_NUMBER = r"\d[\d,]*(?:\.\d+)?"
_SAID = re.compile(
    rf"(?P<limit>\b(?:within|up to|at most) )?"
    rf"(?:(?P<low>{_NUMBER}) (?P<lowunit>km |m )?to )?"
    rf"(?:(?P<pace>\d+:\d\d)/km|(?P<n>{_NUMBER}) ?(?P<unit>km/h|km|m)\b(?![²/]))"
)
# Something to do at least that much of: said a little high and never low, so that whoever
# does what they read has done enough.
_GOAL = re.compile(
    r"\b(?:ride|run|walk|climb|travel|cover|draw|find|fill in|hold it for|average|asks|at least)\b[^.,]*$", re.I
)
_HEIGHT = re.compile(r"\b(?:climb|height|highest)\b", re.I)
_WORDS = (("within a kilometre", "within half a mile"), ("a kilometre", "0.7 miles"))


def _shown(value: float) -> str:
    return f"{value:.1f}".rstrip("0").rstrip(".") if value < 100 else f"{round(value):,}"


def _tenths(value: float, way: int) -> float:
    """To one decimal: up (1), down (-1) or the nearest (0). A hair over is not a tenth more."""
    tens = value * 10
    return max(1, math.ceil(tens - 0.05) if way > 0 else math.floor(tens + 0.05) if way < 0 else round(tens)) / 10


def _said(number: str, unit: str, way: int, height: bool) -> str:
    value = float(number.replace(",", ""))
    if unit == "m" and height:
        return f"{math.ceil(value * FEET - 1e-6) if way > 0 else round(value * FEET):,} ft"
    if unit == "m":
        if value < MILE_M / 10:  # "within 60 m": nobody measures that to the foot
            return f"{max(10, round(value * FEET / 10) * 10)} ft"
        value /= 1000
    return f"{_shown(_tenths(value * _KM, way))} {'mph' if unit == 'km/h' else 'mi'}"


def in_miles(text: str) -> str:
    height = bool(_HEIGHT.search(text))

    def swap(found: re.Match[str]) -> str:
        if found["pace"]:
            minutes, seconds = found["pace"].split(":")
            whole = int((int(minutes) * 60 + int(seconds)) / _KM)  # a pace to be faster than
            return f"{whole // 60}:{whole % 60:02d}/mi"
        limit = found["limit"] or ""
        goal = _GOAL.search(text[: found.start()]) or text[found.end() :].startswith((" of new", " of road", " of it"))
        # "Climb 80 m, within 300 m of it": the second is along the ground.
        up = height and not limit
        if not found["low"]:
            return limit + _said(found["n"], found["unit"], -1 if limit else 1 if goal else 0, up)
        low = _said(found["low"], (found["lowunit"] or found["unit"]).strip(), 1 if goal else 0, up)
        high = _said(found["n"], found["unit"], -1 if goal else 0, up)
        if low.rsplit(" ", 1)[1] == high.rsplit(" ", 1)[1]:
            low = low.rsplit(" ", 1)[0]
        return f"{limit}{low} to {high}"

    for metric, imperial in _WORDS:
        text = text.replace(metric, imperial)
    return _SAID.sub(swap, text)


def told(value: Any) -> Any:
    """Text as the rider being answered reads it; anything else unchanged."""
    if not miles.get():
        return value
    if isinstance(value, str):
        return in_miles(value)
    if isinstance(value, dict):
        return {k: told(v) if isinstance(v, str) else v for k, v in value.items()}
    return value


Told = Annotated[str, PlainSerializer(told, return_type=str, when_used="json")]
ToldDict = Annotated[dict[str, Any], PlainSerializer(told, return_type=dict[str, Any], when_used="json")]
