"""What a plan comes to after several messages, each said to the plan the last one left."""

from __future__ import annotations

import pytest

from evals.claude import told
from evals.talks import TALKS


@pytest.mark.parametrize("talk", TALKS, ids=lambda talk: talk.name)
def test_talk(talk, outcome):
    wrong = [w for w in outcome if w]
    assert not wrong, told(outcome)
