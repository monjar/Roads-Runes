"""Application settings.

Every environment-specific value lives here and is read from the environment
(or a `.env` file). Never hard-code credentials; never use production
credentials locally.
"""

from __future__ import annotations

from functools import lru_cache
from typing import Literal

from pydantic import field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

Environment = Literal["development", "staging", "production", "test"]

ALL_FEATURE_FLAGS: tuple[str, ...] = (
    "wizard_class",
    "warrior_class",
    "scribe_class",
    "party_quests",
    "fog_of_war",
    "story_quests",
    "strava",
    "llm_narrative",
    "nl_route_requests",
    "codex",
    "effort_combat",
    "ink_fog",
    "chronicle_llm",
    "pledge",
    "parchment_map",
    "place_lore",
    "ride_anywhere",
    "route_shapes",
    "pathfinder",
)

DEFAULT_FLAGS: dict[str, bool] = {
    "wizard_class": True,
    "warrior_class": True,
    "scribe_class": True,
    "party_quests": False,
    "fog_of_war": True,
    "story_quests": False,
    "strava": False,
    "llm_narrative": False,
    "nl_route_requests": True,
    # The Journal's codex: what the world is, and what this player has met (0.6.0).
    "codex": True,
    # Fights decided by effort over an outing instead of one pass/fail check (0.6.1).
    # Off until the build that understands it is on the phone; see docs/ROADMAP.md.
    "effort_combat": False,
    # The fog as one ink wash on the World tab, with a frontier chevron (0.7.0). The
    # Journal's map card draws it whatever this says.
    "ink_fog": False,
    # The journal entry written by a model after the summary is committed (0.7.2,
    # app/chronicle/written.py). The composed entry stays either way.
    "chronicle_llm": False,
    # The pledge (0.7.3): promise a creature or a quest for today or tomorrow, kept
    # or never mentioned. On where the game is made (DEVELOPMENT_FLAGS), off elsewhere.
    "pledge": False,
    # The World tab's map as a bundled parchment style (0.7.3). Other tabs keep theirs.
    "parchment_map": False,
    # Place lore from Wikidata (0.9.0, discoveries/place_lore.py): a checked one-line
    # description kept on a place at tile import. Off until it has been read over.
    "place_lore": False,
    # Ride anywhere (0.9.2): a journey with no route, and GET /world/around as it goes.
    "ride_anywhere": True,
    # Plan a ride's cards differ in shape, not only costing, and "to X and back" is a
    # loop (0.9.2, docs/ROUTING.md). FEATURE_FLAGS=!route_shapes plans as 0.9.1 did.
    "route_shapes": True,
    # Plans you can talk to (0.10.0, app/pathfinder): /plans. /routes/generate stays for
    # builds from before it.
    "pathfinder": True,
}

# Flags on wherever ENVIRONMENT is development (the local stack and the Fly backend)
# until FEATURE_FLAGS says otherwise; tests and production keep DEFAULT_FLAGS.
DEVELOPMENT_FLAGS: dict[str, bool] = {"pledge": True}

# Overrides saved on /admin (app/admin/flags.py), applied over FEATURE_FLAGS. Held per
# process and read by every Settings instance, since every caller asks `settings.flags`.
RUNTIME_FLAG_OVERRIDES: dict[str, bool] = {}


def parse_feature_flags(raw: str) -> dict[str, bool]:
    """FEATURE_FLAGS is a comma separated list; `name` enables, `!name` disables."""
    parsed: dict[str, bool] = {}
    for token in (t.strip() for t in raw.split(",")):
        if token.startswith("!"):
            parsed[token[1:]] = False
        elif token:
            parsed[token] = True
    return parsed


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    environment: Environment = "development"
    app_name: str = "Roads & Runes"
    api_prefix: str = "/api/v1"
    log_level: str = "INFO"

    database_url: str = "postgresql+asyncpg://rr:rr@localhost:5432/roadsandrunes"
    database_echo: bool = False
    redis_url: str = "redis://localhost:6379/0"
    graphhopper_url: str = "http://localhost:8989"
    graphhopper_timeout_seconds: float = 20.0
    # "auto": GraphHopper where its graph covers the ride, Valhalla everywhere else
    # (routing/README.md). The public Valhalla server is for development only.
    routing_engine: Literal["auto", "graphhopper", "valhalla", "synthetic"] = "auto"
    valhalla_url: str = "https://valhalla1.openstreetmap.de"
    valhalla_api_key: str = ""
    valhalla_timeout_seconds: float = 30.0
    # The public server's fair use is about one request a second (routing/valhalla.py Pacer).
    valhalla_min_interval_s: float = 1.0
    # Discoveries are imported from OpenStreetMap per area on first use (discoveries/osm_import.py).
    poi_import_enabled: bool = True
    # Place names in a ride request ("a ride in Notting Hill") are resolved by these, in order.
    geocoding_enabled: bool = True
    photon_url: str = "https://photon.komoot.io/api"
    nominatim_url: str = "https://nominatim.openstreetmap.org/search"
    overpass_urls: str = "https://overpass-api.de/api/interpreter,https://overpass.private.coffee/api/interpreter"
    object_storage_url: str = ""

    jwt_secret: str = "change-me-in-real-environments"
    jwt_algorithm: str = "HS256"
    access_token_ttl_seconds: int = 3600
    refresh_token_ttl_days: int = 90

    apple_client_id: str = "com.roadsandrunes.app"
    apple_jwks_url: str = "https://appleid.apple.com/auth/keys"
    apple_issuer: str = "https://appleid.apple.com"
    dev_auth_enabled: bool = False

    h3_resolution: int = 9
    explored_distance_threshold_meters: float = 400.0

    # Reading a rider's typed request is the model's job (app/routing/preferences.py),
    # so this is on by default and falls back to no provider when there is no key.
    llm_provider: Literal["none", "anthropic"] = "anthropic"
    anthropic_api_key: str = ""
    # Reading a ride request is small structured extraction: Haiku scores the same as
    # Sonnet on backend/scripts/eval_requests.py (26/26 on the hard set) and answers
    # faster. Swap in claude-sonnet-5 with ANTHROPIC_MODEL if that ever stops holding.
    anthropic_model: str = "claude-haiku-4-5-20251001"

    # Reading what a rider says to the Pathfinder: Haiku 5.5 gets about 97 in 100 of the
    # prompt suite right (evals/README.md), in about a second, for a twentieth of a cent each.
    # Opus 5.6 read 83 of its first 84, for about two cents: PATHFINDER_MODEL=claude-opus-5-6.
    pathfinder_model: str = "claude-haiku-5-5"

    strava_client_id: str = ""
    strava_client_secret: str = ""
    strava_redirect_uri: str = "roadsandrunes://strava/callback"

    apns_enabled: bool = False

    feature_flags: str = ""
    # HTTP Basic password for /admin (app/admin/router.py); empty turns the page off.
    # Separate from user sign-in, which developer sign-in makes anyone's to claim.
    admin_token: str = ""
    # Shown on /privacy and /support (app/web). Empty shows no address.
    support_email: str = ""
    job_queue: Literal["inline", "redis"] = "inline"
    rate_limit_per_minute: int = 240
    # Sign-in and refresh, counted by address: many phones share one on a mobile network.
    address_limit_per_minute: int = 60
    # A 20,000-point ride finished without signal is about 5 MB (core/limits.py).
    max_body_bytes: int = 8_000_000
    # What one rider may ask for in a day of the things that cost money or a lot of work.
    # Far above a keen day's planning; there to stop a script.
    daily_pathfinder_limit: int = 300
    daily_quests_limit: int = 30
    daily_report_limit: int = 20
    # After this many new quests in a day, the rest are told without the model.
    daily_told_quests: int = 60
    # A letter is shown again only on a journey this many days after it was written
    # (0.7.3, between/letters.py): "a season or more later".
    letter_min_age_days: int = 90

    @field_validator("h3_resolution")
    @classmethod
    def _validate_resolution(cls, value: int) -> int:
        if not 6 <= value <= 11:
            raise ValueError("h3_resolution must be between 6 and 11")
        return value

    @property
    def is_production(self) -> bool:
        return self.environment == "production"

    @property
    def default_flags(self) -> dict[str, bool]:
        """The code's flags for this environment, before FEATURE_FLAGS."""
        resolved = dict(DEFAULT_FLAGS)
        if self.environment == "development":
            resolved.update(DEVELOPMENT_FLAGS)
        return resolved

    @property
    def env_flags(self) -> dict[str, bool]:
        """Defaults overridden by FEATURE_FLAGS."""
        return self.default_flags | parse_feature_flags(self.feature_flags)

    @property
    def flags(self) -> dict[str, bool]:
        """Resolved feature flags: FEATURE_FLAGS overridden by what /admin saved."""
        return self.env_flags | RUNTIME_FLAG_OVERRIDES

    def validate_for_environment(self) -> None:
        if self.is_production:
            if self.dev_auth_enabled:
                raise RuntimeError("DEV_AUTH_ENABLED must be false in production")
            if self.jwt_secret == "change-me-in-real-environments":
                raise RuntimeError("JWT_SECRET must be set in production")
            if len(self.jwt_secret) < 32:
                raise RuntimeError("JWT_SECRET must be at least 32 characters (openssl rand -hex 32)")
        if self.admin_token and len(self.admin_token) < 24:
            raise RuntimeError("ADMIN_TOKEN must be at least 24 characters (openssl rand -hex 24)")


@lru_cache
def get_settings() -> Settings:
    settings = Settings()
    settings.validate_for_environment()
    return settings
