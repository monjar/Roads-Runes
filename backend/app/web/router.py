"""The pages anyone can read without the app: the privacy policy and the support page.

The App Store asks for the address of each, and the app links to them from Settings. What
the policy says has to stay true of the code: docs/PRIVACY.md lists where each line of it
comes from.
"""

from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, Request
from fastapi.responses import HTMLResponse
from fastapi.templating import Jinja2Templates

from app.core.deps import SettingsDep

router = APIRouter(include_in_schema=False)
templates = Jinja2Templates(directory=Path(__file__).parent / "templates")


@router.get("/privacy", response_class=HTMLResponse)
async def privacy(request: Request, settings: SettingsDep) -> HTMLResponse:
    return templates.TemplateResponse(request, "privacy.html", {"email": settings.support_email})


@router.get("/support", response_class=HTMLResponse)
async def support(request: Request, settings: SettingsDep) -> HTMLResponse:
    return templates.TemplateResponse(request, "support.html", {"email": settings.support_email})
