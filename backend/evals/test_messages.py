"""What one message is read as: each sentence, and the changes that should come of it."""

from __future__ import annotations

import pytest

from evals.claude import told
from evals.messages import MESSAGES


@pytest.mark.parametrize("message", MESSAGES, ids=lambda m: f"{m.group}: {m.said[:70]}")
def test_message(message, outcome):
    wrong = [w for w in outcome if w]
    assert not wrong, told(outcome)
