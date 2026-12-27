"""The names riders give their characters, which other riders see.

Not a promise that nothing rude gets through: a short list of slurs and the worst
swearing, caught when they stand as a word or are the whole name. Everything else is what
Report is for. Kept turned (rot13) so nobody has to read it in passing.
"""

from __future__ import annotations

import codecs
import re
import unicodedata

from app.core.errors import AppError

# As a word of its own, or the whole name with its spaces taken out.
_WORDS = (
    "shpx shpxre shpxvat zbgureshpxre phag avttre avttn snttbg snt cnxv puvax fcvp xvxr genaal ergneq "
    "encvfg encr cnrqb cnrqbcuvyr crqb crqbcuvyr anmv uvgyre jnax jnaxre fyhg juber qlxr pbba tbbx xxx"
).split()
# Anywhere inside, because no honest name holds them.
_ANYWHERE = "avttre avttn snttbg zbgureshpxre shpx crqbcuvyr cnrqbcuvyr".split()
WORDS = frozenset(codecs.decode(w, "rot13") for w in _WORDS)
ANYWHERE = tuple(codecs.decode(w, "rot13") for w in _ANYWHERE)
# The whole name, so that nobody can write to a rider as if they ran the game.
STAFF = frozenset(
    "admin administrator moderator mod staff support helpdesk official system roadsandrunes roadsrunes".split()
)
LOOKS_LIKE = str.maketrans("01345$7@!", "oieasstai")


def _plain(name: str) -> str:
    letters = unicodedata.normalize("NFKD", name.lower())
    return "".join(c for c in letters if not unicodedata.combining(c)).translate(LOOKS_LIKE)


def acceptable(name: str) -> bool:
    words = re.findall(r"[a-z]+", _plain(name))
    joined = "".join(words)
    return joined not in WORDS | STAFF and not WORDS.intersection(words) and not any(w in joined for w in ANYWHERE)


def clean(name: str) -> str:
    """The name as it is kept: no control characters, single spaces. 400 `NAME_REFUSED`
    when there is nothing left of it, or it is one other riders should not have to read."""
    kept = " ".join("".join(c if unicodedata.category(c)[0] != "C" else " " for c in name).split())
    if not kept:
        raise AppError("Give your character a name.", code="NAME_REFUSED")
    if not acceptable(kept):
        raise AppError("Other riders will see this name. Please pick another.", code="NAME_REFUSED")
    return kept
