# Privacy

Location privacy is a first-class system.

## Identity

Sign in with Apple only. The backend stores the Apple subject and an internal
UUID; email is optional and never a primary key. Of the name Apple offers, the first name
is kept for the rider's own screens and the surname is not (0.16.0). Other riders only ever
see the character's name.

## What is public

`GET /users/{id}` exposes the character's name, avatar, class, level, title, quest
and discovery counts, favourite terrain and recent adventures (title,
distance, new territory, XP). It never includes home location, ride start or
end points, live location or private routes. Ride geometry and points are only
readable by the owner.

## Ride visibility

`PRIVATE` (default) / `FRIENDS` / `PUBLIC`, set per ride and defaulted from
the user's settings. Feed events carry no coordinates, are made only from journeys that
are shared, and go when the journey is made private or deleted. Home-area masking of
the first/last kilometre of shared rides is planned before public rides ship.

## Live location

No stranger location. Party members receive only what the shared quest needs;
exact location sharing requires mutual friendship and explicit opt-in and is
not implemented in MVP.

## User content

Notes and custom discoveries stay private (`PUBLIC` is downgraded to
`PRIVATE` server-side) until moderation infrastructure exists. Custom
discoveries are `PENDING` moderation and visible only to their creator.

## Analytics

Product events only (`docs/PRODUCT_SPEC.md` §79), written to the phone's own log and sent
nowhere. No precise location in them.

## Between riders

Blocking someone hides the blocker from them entirely; only the blocker can lift it.
Reports (`player_reports`) are read on `/admin` and go with either account.

## Logs

The access log has no query strings, because the query is where the rider is standing, and
the addresses the server asks other services for are not logged (`app/core/logging.py`).

## Data retention

A deleted journey loses its track, heart rate, notes and results at once; an empty row
stays so that a late upload does not bring it back.

Rides, points and cells persist for the account's life. `DELETE /users/me` (the app's
Settings → Delete account, 0.11.1) removes the user's row and everything of theirs with
it, at once: the database's foreign keys cascade, and the places they made themselves are
deleted first. Nothing is kept for a purge job. The phone then clears what it holds:
rides waiting to be sent, plans, stored routes, photographs. Fly's daily volume snapshots
keep a copy for up to 5 days. Strava tokens go on disconnect and with the account.

Photographs taken for a quest never leave the phone; there is no upload for them.

## The public pages

`/privacy` and `/support` on the API's host (`backend/app/web/`) are what the App Store
page links to. `SUPPORT_EMAIL` puts an address on both. **If a change alters what is
stored, who can see it or which service is sent something, change the privacy page, the
App Privacy table in `docs/STORE_PAGE.md` and the two `PrivacyInfo.xcprivacy` files with
it.**

| Outside service | What it is sent | Where in the code |
|---|---|---|
| Anthropic | What is typed to the Pathfinder, with place names; a quest's facts | `app/core/llm.py`; asked from `app/pathfinder/talk.py`, `app/routing/preferences.py`, `app/quests/narrative.py` |
| Overpass, Nominatim, Photon | A point or a place's name | `app/discoveries/`, `app/routing/geocode.py`, `app/pathfinder/places.py` |
| Public Valhalla | A route's points, outside the UK or while our own router is asleep or down | `app/routing/` |
| OpenFreeMap | The map tiles a phone is looking at | the app's map |
| Apple | Sign-in; place searches | the app |
| Strava | Journeys, only if connected | `app/integrations/` |

## Permissions

Location "while using" for the map; "always" is requested only when starting
a ride, with an explanation. HealthKit is optional and the app works without
it. Notifications are optional. Motion is not asked for.

Before the first typed sentence goes to the Pathfinder, the app says who reads it (Claude, by
Anthropic), what they are sent and where the policy is. "Keep typing off" leaves the planner's
buttons working and sends nothing typed (`TypingNotice.swift`). The answer is the rider's, and is
forgotten when they sign out.
