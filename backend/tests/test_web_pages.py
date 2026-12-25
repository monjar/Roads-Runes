"""The two pages the App Store asks for."""

from __future__ import annotations

from httpx import ASGITransport, AsyncClient


async def test_the_privacy_policy_and_support_page_are_public(app, settings, monkeypatch):
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as anyone:
        for path in ("/privacy", "/support"):
            page = await anyone.get(path)
            assert page.status_code == 200 and "Delete account" in page.text
            assert "mailto:" not in page.text, "no address until one is chosen"
        monkeypatch.setattr(settings, "support_email", "help@example.com")
        for path in ("/privacy", "/support"):
            assert "mailto:help@example.com" in (await anyone.get(path)).text
