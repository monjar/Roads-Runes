"""Consistent error schema for the API (see docs/API.md)."""

from __future__ import annotations

from typing import Any

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException


class AppError(Exception):
    status_code = 400
    code = "VALIDATION_ERROR"

    def __init__(
        self,
        message: str,
        *,
        code: str | None = None,
        status_code: int | None = None,
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(message)
        self.message = message
        if code:
            self.code = code
        if status_code:
            self.status_code = status_code
        self.details = details or {}

    def to_response(self) -> JSONResponse:
        return JSONResponse(
            status_code=self.status_code,
            content={"error": {"code": self.code, "message": self.message, "details": self.details}},
        )


class NotFound(AppError):
    status_code = 404
    code = "NOT_FOUND"


class Unauthenticated(AppError):
    status_code = 401
    code = "UNAUTHENTICATED"


class Forbidden(AppError):
    status_code = 403
    code = "FORBIDDEN"


class Conflict(AppError):
    status_code = 409
    code = "CONFLICT"


class InvalidTransition(AppError):
    status_code = 409
    code = "QUEST_INVALID_TRANSITION"


class RideInvalidState(AppError):
    status_code = 409
    code = "RIDE_INVALID_STATE"


class FeatureDisabled(AppError):
    status_code = 403
    code = "FEATURE_DISABLED"


class RateLimited(AppError):
    status_code = 429
    code = "RATE_LIMITED"


class RouteGenerationFailed(AppError):
    status_code = 502
    code = "ROUTE_GENERATION_FAILED"


class QuestGenerationFailed(AppError):
    status_code = 500
    code = "QUEST_GENERATION_FAILED"


def _told(exc: RequestValidationError) -> list[dict[str, Any]]:
    """What was wrong and where, without repeating what was sent (or a NaN, which JSON has
    no word for and which used to turn this answer into a 500)."""
    return [{"loc": [str(p) for p in e["loc"]], "msg": e["msg"], "type": e["type"]} for e in exc.errors()]


def install_error_handlers(app: FastAPI) -> None:
    @app.exception_handler(AppError)
    async def _app_error(_: Request, exc: AppError) -> JSONResponse:
        return exc.to_response()

    @app.exception_handler(RequestValidationError)
    async def _validation(_: Request, exc: RequestValidationError) -> JSONResponse:
        return JSONResponse(
            status_code=400,
            content={
                "error": {
                    "code": "VALIDATION_ERROR",
                    "message": "Something in that request wasn't right. Check it and try again.",
                    "details": {"errors": _told(exc)},
                }
            },
        )

    @app.exception_handler(Exception)
    async def _unexpected(_: Request, exc: Exception) -> JSONResponse:
        # Starlette still logs it and raises it to the server; this is only what is said.
        return JSONResponse(
            status_code=500,
            content={
                "error": {
                    "code": "INTERNAL",
                    "message": "Something went wrong on our side. Try again in a moment.",
                    "details": {},
                }
            },
        )

    @app.exception_handler(StarletteHTTPException)
    async def _http(_: Request, exc: StarletteHTTPException) -> JSONResponse:
        code = {401: "UNAUTHENTICATED", 403: "FORBIDDEN", 404: "NOT_FOUND"}.get(exc.status_code, "HTTP_ERROR")
        return JSONResponse(
            status_code=exc.status_code,
            content={"error": {"code": code, "message": str(exc.detail), "details": {}}},
            headers=getattr(exc, "headers", None),  # a 401's WWW-Authenticate (app/admin/router.py)
        )
