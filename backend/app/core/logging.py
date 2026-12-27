"""Structured logging via structlog. Backend events use the names in spec §78."""

from __future__ import annotations

import logging
import sys

import structlog


class NoQueryStrings(logging.Filter):
    """The access log says which address was asked for, not with what: the query is where
    the rider is standing."""

    def filter(self, record: logging.LogRecord) -> bool:
        if isinstance(record.args, tuple) and len(record.args) == 5:  # uvicorn's access line
            client, method, path, http, status = record.args
            record.args = (client, method, str(path).split("?", 1)[0], http, status)
        return True


def configure_logging(level: str = "INFO", json_output: bool = True) -> None:
    logging.basicConfig(format="%(message)s", stream=sys.stdout, level=level.upper())
    # httpx logs every address it asks for at INFO: coordinates, and what a rider typed.
    for name in ("httpx", "httpcore"):
        logging.getLogger(name).setLevel(logging.WARNING)
    access = logging.getLogger("uvicorn.access")
    if not any(isinstance(f, NoQueryStrings) for f in access.filters):
        access.addFilter(NoQueryStrings())
    renderer = structlog.processors.JSONRenderer() if json_output else structlog.dev.ConsoleRenderer()
    structlog.configure(
        processors=[
            structlog.contextvars.merge_contextvars,
            structlog.processors.add_log_level,
            structlog.processors.TimeStamper(fmt="iso"),
            structlog.processors.StackInfoRenderer(),
            structlog.processors.format_exc_info,
            renderer,
        ],
        wrapper_class=structlog.make_filtering_bound_logger(logging.getLevelName(level.upper())),
        logger_factory=structlog.PrintLoggerFactory(),
        cache_logger_on_first_use=True,
    )


def get_logger(name: str) -> structlog.stdlib.BoundLogger:
    return structlog.get_logger(name)


# Canonical backend event names (spec §78)
EVENT_ROUTE_GENERATED = "route_generated"
EVENT_ROUTE_GENERATION_FAILED = "route_generation_failed"
EVENT_QUEST_GENERATION_FAILED = "quest_generation_failed"
EVENT_RIDE_UPLOAD_FAILED = "ride_upload_failed"
EVENT_STRAVA_UPLOAD_FAILED = "strava_upload_failed"
EVENT_EXPLORATION_VALIDATION_FAILED = "exploration_validation_failed"
