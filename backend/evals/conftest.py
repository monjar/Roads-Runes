"""The prompt suite: the real Claude, asked real sentences. See README.md.

It is run by hand and never by CI: it costs money, it needs the network, and a model that
reads one sentence in thirty another way today is no reason to hold a change back.
"""

from __future__ import annotations

import asyncio
import logging
import os
import tempfile
from collections import defaultdict
from pathlib import Path

import pytest

# Its own throwaway database, whatever the shell says: the test harness empties the one it is given.
os.environ["TEST_DATABASE_URL"] = f"sqlite+aiosqlite:///{tempfile.mkdtemp(prefix='prompt-suite-')}/rides.db"

from app.core.config import Settings  # noqa: E402
from evals.claude import Claude, faults, reading_of  # noqa: E402
from evals.plans import ROUTES  # noqa: E402
from evals.talking import conversation  # noqa: E402
from tests.conftest import (  # noqa: E402, F401
    app,
    client,
    engine,
    explorer_client,
    no_festival_today,
    no_road_too_long,
    settings,
    user_client,
)

HERE = Path(__file__).parent
AT_ONCE = 24  # sentences read at the same time
CLAUDE = pytest.StashKey[Claude]()
READ = pytest.StashKey[dict[str, list[str | None]]]()
SCORE = pytest.StashKey[dict[str, list[bool]]]()
WRONG = pytest.StashKey[list[str]]()


def pytest_addoption(parser: pytest.Parser) -> None:
    group = parser.getgroup("prompt suite")
    group.addoption("--model", default=None, help="the model to ask (default: the one the server uses)")
    group.addoption("--effort", default="low", help="low, medium, high or none")
    group.addoption("--times", type=int, default=1, help="ask each sentence and conversation so many times")


def pytest_configure(config: pytest.Config) -> None:
    config.stash[READ], config.stash[SCORE], config.stash[WRONG] = {}, defaultdict(list), []


def _why_not(config: pytest.Config) -> str | None:
    if os.environ.get("CI"):
        return "the prompt suite is run by hand, never by CI"
    where = Path(config.invocation_params.dir)
    named = [(where / str(a).split("::")[0]).resolve() for a in config.args]
    if not any(p == HERE or HERE in p.parents for p in named):
        return "the prompt suite costs money, so it runs only when named: pytest evals"
    return None


def pytest_collection_modifyitems(config: pytest.Config, items: list[pytest.Item]) -> None:
    why = _why_not(config)
    if why:
        for item in items:
            if HERE in item.path.parents:
                item.add_marker(pytest.mark.skip(reason=why))


def pytest_collection_finish(session: pytest.Session) -> None:
    """Asks everything that needs no app at once, so that hundreds of sentences take half a
    minute and not ten. The tests after this only look at what came back."""
    config = session.config
    items = [i for i in session.items if HERE in i.path.parents]
    if config.option.collectonly or not items or _why_not(config):
        return
    asked = {i.nodeid: i.callspec.params for i in items if hasattr(i, "callspec")}  # type: ignore[attr-defined]
    own = Settings()
    if not own.anthropic_api_key:
        pytest.exit("The prompt suite needs ANTHROPIC_API_KEY, in the environment or backend/.env.", returncode=4)
    claude = config.stash[CLAUDE] = Claude(
        own.anthropic_api_key, config.option.model or own.pathfinder_model, config.option.effort
    )

    async def ask() -> None:
        turns = asyncio.Semaphore(AT_ONCE)

        async def one(node: str, params: dict) -> None:
            async with turns:
                try:
                    if "message" in params:
                        message = params["message"]
                        wrong = faults(message, await reading_of(claude, message, ROUTES))
                    else:
                        wrong = await conversation(claude, params["talk"])
                except Exception as exc:  # noqa: BLE001 - one broken case must not cost the rest their answers
                    wrong = f"{type(exc).__name__}: {exc}"
                config.stash[READ][node].append(wrong)

        chosen = {n: p for n, p in asked.items() if "message" in p or "talk" in p}
        config.stash[READ].update({n: [] for n in chosen})
        await asyncio.gather(*(one(n, p) for n, p in chosen.items() for _ in range(config.option.times)))

    logging.getLogger("httpx").setLevel(logging.WARNING)
    asyncio.run(ask())


@pytest.fixture
def outcome(request: pytest.FixtureRequest):
    """What was wrong each time this one was asked."""
    return request.config.stash[READ][request.node.nodeid]


@pytest.fixture
def claude(request: pytest.FixtureRequest) -> Claude:
    asked = request.config.stash[CLAUDE]
    asked.new_loop()
    return asked


@pytest.hookimpl(wrapper=True)
def pytest_runtest_makereport(item: pytest.Item, call: pytest.CallInfo):
    report = yield
    params = getattr(getattr(item, "callspec", None), "params", {})
    of = params.get("message") or params.get("talk") or params.get("scene")
    if of is not None and report.outcome != "skipped" and (report.when == "call" or report.failed):
        item.config.stash[SCORE][of.group].append(report.passed)
        if report.failed:
            told = str(call.excinfo.value).split("\nassert ")[0].strip() if call.excinfo else ""
            if not told and call.excinfo:
                told = str(call.excinfo.traceback[-1].statement)  # the check itself says what was wanted
            asked = of.said if isinstance(getattr(of, "said", None), str) else of.name
            item.config.stash[WRONG].append(f"{of.group}: {asked!r}\n    {told}")
    return report


def pytest_terminal_summary(terminalreporter, config: pytest.Config) -> None:
    score = config.stash[SCORE]
    if not score:
        return
    terminalreporter.section("prompt suite")
    for wrong in config.stash[WRONG]:
        terminalreporter.line(wrong)
    terminalreporter.line("")
    width = max(map(len, score))
    for group, right in score.items():
        terminalreporter.line(f"{group:<{width}}  {sum(right):>3} of {len(right)}")
    every = [r for right in score.values() for r in right]
    terminalreporter.line(f"{'all':<{width}}  {sum(every):>3} of {len(every)}  ({sum(every) / len(every):.0%})")
    if CLAUDE in config.stash:
        terminalreporter.line(config.stash[CLAUDE].bill())
