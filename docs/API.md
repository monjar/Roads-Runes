# Roads & Runes API

Base path: `/api/v1`. All requests and responses are JSON. All IDs are UUIDs
(string). All timestamps are ISO 8601 with timezone. All distances and
elevations are **metres**; durations are **seconds**. Clients convert units.
Sentences the server writes (quest titles and objectives, hints, item and title texts) are already in the
rider's own: miles, feet and mph when `settings.units` is `IMPERIAL` (`app/core/units.py`).

## Conventions

### Authentication

Every endpoint except `/auth/*` and `/health` requires
`Authorization: Bearer <accessToken>`. Access tokens are short-lived JWTs;
refresh tokens are opaque, stored server-side and rotated on use.

### Error schema

```json
{
  "error": {
    "code": "QUEST_INVALID_TRANSITION",
    "message": "Quest cannot move from AVAILABLE to COMPLETED",
    "details": {"from": "AVAILABLE", "to": "COMPLETED"}
  }
}
```

HTTP status maps: 400 validation, 401 unauthenticated, 403 forbidden,
404 not found, 409 invalid state transition / conflict, 422 semantic
validation, 429 rate limited, 500 internal.

A body over 8 MB is 413 `TOO_LARGE`. The calls that cost money or a lot of work are counted per rider
per day (`app/core/limits.py`): planning 300, asking for new quests 30, reports 20; past that,
429 `DAILY_LIMIT`. Sign-in is limited per address.

Stable error codes used by the client:

```
VALIDATION_ERROR
UNAUTHENTICATED
FORBIDDEN
NOT_FOUND
CONFLICT
QUEST_INVALID_TRANSITION
RIDE_INVALID_STATE
RIDE_DUPLICATE
ROUTE_GENERATION_FAILED
QUEST_GENERATION_FAILED
FEATURE_DISABLED
RATE_LIMITED
DAILY_LIMIT
TOO_LARGE
NAME_REFUSED
OBJECT_OUT_OF_RANGE
OBJECT_GONE
OBJECT_NOT_CLAIMABLE
GPS_TOO_WEAK
CLAIM_TOO_FAST
```

### Pagination

List endpoints accept `limit` (default 25, max 100) and `cursor`. Responses:

```json
{"items": [...], "nextCursor": "opaque-or-null"}
```

### Field naming

JSON uses `camelCase`. Coordinates are `{"latitude": 51.49, "longitude": -0.04}`.
Geometry is returned as an array of coordinates (`[[lon, lat], ...]`, GeoJSON
order) under `coordinates` plus an `encodedPolyline` (Google polyline5).

---

## Auth

### `POST /auth/apple`

```json
{"identityToken": "<apple id token>", "authorizationCode": "...", "fullName": {"givenName": "A", "familyName": "B"}}
```

Response:

```json
{"accessToken": "...", "refreshToken": "...", "expiresIn": 3600, "isNewUser": true, "user": User}
```

### `POST /auth/refresh` → same token response. Body `{"refreshToken": "..."}`.

### `POST /auth/dev`

Only when `DEV_AUTH_ENABLED=true` (never in production). Body
`{"subject": "dev-user-1", "displayName": "Dev"}` → token response.

---

## Users

`User`:

```json
{
  "id": "uuid",
  "displayName": "Amir",
  "avatarUrl": null,
  "createdAt": "2026-01-01T00:00:00Z",
  "hasCharacter": true,
  "settings": {
    "defaultRideVisibility": "PRIVATE",
    "batteryMode": "BALANCED",
    "mapStyle": "ADVENTURE",
    "stravaUploadMode": "NEVER",
    "units": "METRIC"
  }
}
```

- `GET /users/me`
- `PATCH /users/me` — any subset of `displayName`, `avatarUrl`, `settings`.
- `DELETE /users/me` → 204 (0.11.1). The account and everything in it, at once and for good. Its tokens stop working.
- `GET /users/search?q=<name>&limit=10` → `[FriendSummary]`. People by their character's name, for
  adding as friends; never the searcher, never anyone in a blocked relationship. The app
  used to ask for a user id, which nobody knows.
- `POST /users/{id}/report` `{"reason": "NAME|HARASSMENT|CHEATING|OTHER", "note": "≤500, optional"}` → 204
  (0.16.0). Read on `/admin`; the other rider is never told. 20 a day.
- In everything about another rider (`PublicProfile`, `FriendSummary`, the feed, parties)
  `displayName` is their character's name since 0.16.0. Someone who has blocked the caller is 404.
- `GET /users/{id}` → `PublicProfile`:

```json
{
  "id": "uuid", "displayName": "...", "avatarUrl": null,
  "characterClass": "EXPLORER", "overallLevel": 8, "title": "Wanderer",
  "questsCompleted": 12, "discoveriesFound": 30, "favouriteTerrain": "GRAVEL",
  "friendship": "NONE|REQUEST_SENT|REQUEST_RECEIVED|FRIENDS|BLOCKED",
  "recentAdventures": [AdventureSummaryPublic]
}
```

Never includes home location, ride start/end points or live location.

---

## Character

`Character`:

```json
{
  "id": "uuid",
  "name": "Rowan",
  "characterClass": "EXPLORER",
  "overallLevel": 8, "overallXP": 1820, "nextOverallLevelXP": 2200, "overallLevelFloorXP": 1500,
  "classLevel": 6, "classXP": 900, "nextClassLevelXP": 1200, "classLevelFloorXP": 700,
  "title": "Familiar Face", "titlePinned": false,
  "abilities": [AbilityState],
  "unspentAbilityPoints": 1,
  "createdAt": "..."
}
```

Since 0.6.2 `unspentAbilityPoints` is the knacks this trade has to choose,
derived from the trade's level less what it has learned, and only the current
trade's knacks count anywhere (the sheet, quests, XP). `titlePinned` (optional)
is true once the player has chosen what to wear. `sheet` gains `vsEldersPct`,
`lateRoadPct`, `lateRoadAfterMeters` and `wordOldPlacesPct` (all optional), and
`xpPct` / `coinPct` carry the XP and coin knacks.

`Ability` / `AbilityState`:

```json
{
  "ability": {
    "id": "explorer_trail_sense",
    "characterClass": "EXPLORER",
    "name": "Trail Sense",
    "description": "Quest stops are looked for 15% further out, and new ground does 5% more against things, per rank.",
    "requiredClassLevel": 2,
    "maxRank": 3,
    "effects": [{"type": "QUEST_POI_VISIBILITY", "perRank": 0.15}, {"type": "DAMAGE_PCT", "kind": "GROUND", "perRank": 0.05}]
  },
  "rank": 1,
  "unlocked": true,
  "canUnlock": false
}
```

`ability.working` (0.6.0, optional) says whether the server acts on that knack
yet; the character sheet marks the others "not yet".

- `GET /character/classes` → `[ClassInfo]`: `{"id": "WIZARD", "name": "Wizard", "tagline": "Cuts the runes again. Looks twice.", "description": "…", "enabled": true, "guild": "the Cutters", "saying": "Look twice, then once more.", "crest": "wizard"}`. `guild`, `saying` and `crest` are optional (0.6.0); a trade's lore is in `docs/WORLD.md`.
- `POST /character` `{"name": "Rowan", "characterClass": "EXPLORER"}` → `Character` (409 if exists; 403 `FEATURE_DISABLED` for classes behind flags).
- `GET /character`
- `GET /character/abilities` → `[AbilityState]`
- `POST /character/abilities/{abilityId}/unlock` → `Character` (409 `NO_ABILITY_POINTS` with no knack to choose)
- `GET /character/titles` (0.6.2) → `[Title]`, every title there is, the earned first:
  `{"slug": "level-5", "name": "Familiar Face", "source": "LEVEL|ARC|DEED|CAST", "how": "Reach level 5.", "earned": true, "earnedAt": "...", "worn": true}`
- `PUT /character/title` (0.6.2) `{"slug": "arc-first-light"}` → `Character`: wear an earned title
  and keep it (409 `TITLE_NOT_EARNED`); `{"slug": null}` wears the newest earned again.

A title is worn as soon as it is earned until the player chooses one. Since 0.7.0 there are deed
titles (`DEED`, five per deed) and the cast's (`CAST`): finishing enough of one person's notices
(by `narrative.poster.castId`) earns their title, which is all the standing with the cast there is. Level titles are Passer-by (1),
Familiar Face (5), Roadwise (10), Journeyman (20), Waywright (30), Old Hand (40) and Known to the
Roads (50); finishing an arc gives its own. New XP sources in 0.6.2: `PATHFINDER`, `FAR_WANDERER`,
`WELCOME_BACK` (the first outing after 14 days or more pays its first kilometre twice), and
`STORY_ARC_COMPLETED` is paid once per arc whichever way its last step was finished.
- `GET /character/bikes` → `[Bike]`; `POST /character/bikes`; `PATCH /character/bikes/{id}`; `DELETE /character/bikes/{id}`

`Bike`:

```json
{"id": "uuid", "name": "Boardman ADV 8.8", "bikeType": "GRAVEL", "allowGravel": true, "allowTrails": true, "maxTechnicalSurface": 2, "isDefault": true}
```

`bikeType ∈ ROAD | GRAVEL | MOUNTAIN | HYBRID | FOLDING | OTHER`.

- `GET /character/rider-profile`, `PUT /character/rider-profile`

`RiderProfile`:

```json
{
  "comfortableDistanceKm": 30, "comfortableElevationGain": 400, "maxPreferredGradient": 8,
  "trafficTolerance": 0.3, "gravelComfort": 0.6, "technicalTrailComfort": 0.2, "cyclewayPreference": 0.8
}
```

A new rider starts at 8 km (25 before 0.16.0), until they say how far they usually go.

---

## Codex

### `GET /codex` (flag `codex`)

The world in its own words, and what this player has met of it. Nothing is
stored: "met" is read from the player's own world objects. Pages about
mechanics the server is not running yet (a page whose `flag` is off) are left
out.

```json
{
  "chapters": [{"id": "WORLD", "title": "The Old Roads"}, {"id": "CREATURES", "title": "Things that settle"}, "…"],
  "entries": [{"id": "the-fog", "chapter": "WORLD", "title": "The fog", "body": ["Ground you have not read. …"],
               "by": "enid-sallow", "byName": "Enid Sallow", "characterClass": null}],
  "creatures": [{
    "id": "fen-troll", "name": "Fen Troll", "family": "WATER", "flavour": "Sleeps by the water; wakes for footsteps.",
    "hint": "Keeps to water.", "page": "…", "leaves": "a bridge nail",
    "wants": ["ROAD", "RUNE"], "minds": ["WORD"], "rune": "dagaz",
    "elders": [{"tier": 2, "name": "Culvert Troll", "flavour": "…", "seen": true}, {"tier": 3, "name": "Old Arch", "flavour": "…", "seen": false}],
    "sigil": {"body": "hulk", "feature": "horns", "mark": "water"},
    "state": "MET", "seenCount": 3, "seenOffCount": 1, "firstSeenAt": "…", "lastSeenOffAt": "…"
  }],
  "runes": [{"id": "raido", "name": "Raido", "order": 5, "six": "ROAD", "gloss": "The road-rune. …", "lends": "the road",
             "roadForm": "LOOP", "state": "HELD", "found": 2}],
  "sixes": [{"id": "ROAD", "name": "the Road Six", "how": "Found lying anywhere. …"}],
  "people": [{"id": "ada-pym", "name": "Ada Pym", "role": "Keeps the board", "posts": "ANY", "page": "…", "pageBy": "enid-sallow", "lines": ["…"]}],
  "counts": {"creaturesSeenOff": 1, "creaturesSeen": 2, "creaturesTotal": 12, "runesHeld": 1, "runesTotal": 24}
}
```

`state` for a creature is `UNSEEN` (never placed for this player), `SEEN` (on
their map at least once) or `MET` (seen off, or loosened). A rune is `HELD` or
`NOT_FOUND`. `wants`/`minds` are kinds of effort (`ROAD`, `GROUND`, `CLIMB`,
`RUNE`, `WORD`); the app shows them only when `effort_combat` is on. A monster
placed from 0.6.0 carries `speciesId` in its payload, and its `name` is its
elder's name at tiers 2 and 3.

With `effort_combat` on (0.6.1) a monster's `monster` block gains `holdMax`,
`holdLeft`, `wants`, `minds`, `rune`, `roadForm` and sometimes `unpassedDays`,
and its `killMethods` is empty, so a phone from before 0.6.1 never judges a
fight. A ride summary's `worldObjects.fights[]` reports each fight
(`outcome` SEEN_OFF / LOOSENED / UNTOUCHED, `holdBefore`, `holdAfter`,
`damage` by kind, `finisher`, `wouldHaveDone`, and the thing's `latitude` and
`longitude` for the reckoning's ink mark), `missed[].reason` gains
`LOOSENED` and `UNTOUCHED`, and the XP breakdown gains `BLOWS_LANDED`.

A note sent as an encounter event (`method: LORE`, with `note`) is, with the
flag on, the word: the server places it on the trace at the fix nearest its
`occurredAt` and it lands on anything within 120 m. No event is sent for a
creature seen off by effort; the server reads the trace.

---

## World

### `GET /world?latitude&longitude&radiusMeters=5000`

```json
{
  "center": {"latitude": 51.49, "longitude": -0.04},
  "h3Resolution": 9,
  "cells": [{"h3": "89194ad1...", "state": "VISITED", "firstVisitedAt": "..."}],
  "discoveries": [DiscoverySummary],
  "questMarkers": [{"questId": "uuid", "title": "...", "latitude": 51.5, "longitude": -0.02, "difficulty": "MODERATE", "questType": "EXPLORE_REGION"}],
  "featureFlags": {"fog_of_war": true, "story_quests": false}
}
```

Cell states: `UNSEEN` (omitted), `DISCOVERED`, `VISITED`, `EXPLORED`.

### `GET /world/exploration?minLat&minLon&maxLat&maxLon` → `{ "h3Resolution": 9, "cells": [...] }`

### `GET /world/exploration/stats`

```json
{
  "cellsVisited": 412, "cellsExplored": 130, "newTerritoryKm": 96.2, "uniqueRoadsKm": 210.4,
  "regionsVisited": 7, "questsCompleted": 12, "discoveriesFound": 30, "storyQuestsCompleted": 0,
  "totalDistanceMeters": 812000, "totalElevationMeters": 6200
}
```

### `GET /world/objects?latitude&longitude&radiusMeters=6000` → `[WorldObject]`

The chests, pieces and monsters placed for this player around the position given (placing them if
today's have not been). `GET /world/objects/{id}` is one of them; `GET /world/objects/bounty` is
today's bounty (`404 NO_BOUNTY` until the world has been looked at today).

```json
{
  "id": "uuid", "kind": "CHEST", "status": "SPAWNED", "tier": 1,
  "latitude": 51.4881, "longitude": -0.0202, "name": "Old chest", "anchorName": "Wall of the Ancestors",
  "bounty": false, "rewardAC": 25, "expiresAt": "...", "claimedAt": null,
  "monster": null, "setId": null, "piece": null, "claimRadiusMeters": 40,
  "setName": null, "setSize": null, "setOwned": null, "pieceOwned": null
}
```

A piece (`COLLECTABLE`) carries its set: `setId`, `piece`, `setName`, `setSize`, and, in the list for a
player, `setOwned` (how many different pieces of it they hold) and `pieceOwned` (they already hold this
one, so it is coins and not progress).

`kind` is `CHEST`, `COLLECTABLE`, `MONSTER` or (0.8.0) `LAIR`; `status` is `SPAWNED`, `CLAIMED` or
`EXPIRED` (buried treasure is `HIDDEN` and never listed).
`claimRadiusMeters` is how close the player must be to take it, and null for a monster.

0.9.2: the first look at an area also starts fetching its places from OpenStreetMap, in the
background (before, only a quest board, a route or a lamp did). A tile counts as done for the day
only once it had places to anchor on and none within the spawn radius are still to be fetched, so a
look that came before the places spawns again once they arrive (it used to stay empty until
midnight).

**Placed during a journey (0.9.2).** Something placed after a journey started and before it ended is
judged only on the fixes from the moment it was placed: a chest or a piece is opened by the trace from
then on, and a creature is fought from then on (both fight rules). Ground ridden before it existed
pays nothing. Something placed after the journey ended is judged as before.

### `GET /world/around?latitude&longitude&rideId&radiusMeters=6000` (0.9.2, flag `ride_anywhere`)

Ride anywhere: what is round the rider during a journey with no route, asked as they go.

```json
{
  "objects": [WorldObject],
  "places": [DiscoverySummary],
  "importing": false
}
```

- `objects`: the live chests, pieces and creatures within `radiusMeters` (at most 8000), never a lair.
- `places`: named places within 3 km (at most 100, nearest first), with `discoveredByUser`, so the
  ride can say when it finds a new one.
- `importing`: places within the spawn radius are still being fetched; ask again in a minute or two.

With `rideId` naming the player's own journey still `RECORDING`, the call may also place things here,
as `GET /world/objects` does, at most once a minute and 20 times a journey (per server process). The
per-tile daily slots and each journey's coin and XP caps stay the limit on farming. Without a
recording journey it only lists what is already there. `403 FEATURE_DISABLED` with the flag off
(`FEATURE_FLAGS=!ride_anywhere`); the phone then hides "Ride anywhere".

A journey with no route and no quest is created as any other (`POST /rides` with `routeId` and
`questId` null) and processed as any other: XP, tiles, places found, chests and creatures passed, and
the quests it fits (see Rides).

### `POST /world/objects/{id}/claim`

Open a chest or pick up a piece from beside it. (A ride still claims whatever its trace passes; this
is for a player who has walked up to one.)

```json
{"latitude": 51.48835, "longitude": -0.0202, "horizontalAccuracyMeters": 8}
```

→ `{"object": WorldObject, "acAwarded": 25, "walletBalance": 185, "questCompleted": Quest|null,
"xpAwarded": 15, "levelUps": [], "setCompleted": {"id", "name", "bonusAC"}|null}`

It is worth the XP a ride past it would have given, and the piece that completes a set pays the set's
purse and XP there and then (`setCompleted`; `acAwarded` includes it).

The player must be within `claimRadiusMeters × 1.25`, plus the stated accuracy up to 25 m. Opening
the chest a quest points at completes that objective, and the quest when nothing else was asked
(`questCompleted`). It is paid once; a ride past it afterwards pays nothing more, though what was
taken by hand during a ride counts towards that ride's quest.

`409` with one of: `OBJECT_OUT_OF_RANGE` (`details.distanceMeters`, `details.radiusMeters`),
`OBJECT_GONE` (already claimed or expired), `OBJECT_NOT_CLAIMABLE` (a monster), `GPS_TOO_WEAK`
(accuracy worse than 65 m), `CLAIM_TOO_FAST` (more than 500 m from the last one, faster than 25 m/s).

### `POST /world/objects/lure`

A lamp left out: one creature comes to the nearest named place within 250 m of the spot, quota
aside, and the player's purse pays 50 coins only if something comes.

```json
{"latitude": 51.4990, "longitude": -0.0480}
```

→ `[WorldObject]` (the one that came). `409 NOTHING_TO_LURE` when there is no place to come to
(no charge); `409 INSUFFICIENT_AC` when the purse is short.

---

## Quests

`Quest` (a quest instance owned by the user):

```json
{
  "id": "uuid",
  "questType": "EXPLORE_REGION",
  "characterClass": "EXPLORER",
  "templateId": "EXPLORER_NEW_TERRITORY",
  "title": "Beyond the Water",
  "description": "...",
  "narrative": {"summary": "Ride to Old Station on 5 km of new roads",
                "hook": "...", "completion": "...",
                "poster": {"castId": "nell-foss", "name": "Nell Foss", "line": "By the pond. Not there at lamp-lighting."}},
  "difficulty": "EASY|MODERATE|HARD|EPIC",
  "recommendedDistanceKm": 28,
  "estimatedDurationMinutes": 120,
  "baseXP": 350,
  "status": "AVAILABLE|ACCEPTED|ACTIVE|COMPLETED|ABANDONED|FAILED|EXPIRED",
  "expiresAt": null,
  "storyQuestId": null,
  "origin": {"latitude": 51.49, "longitude": -0.04},
  "objectives": [Objective],
  "rewards": {"xp": 350, "ac": 60, "items": [], "titles": []},
  "suggestedRouteId": null,
  "acceptedAt": null, "startedAt": null, "completedAt": null
}
```

`Objective`:

```json
{
  "id": "uuid",
  "objectiveType": "VISIT_LOCATION",
  "title": "Reach Old Station",
  "latitude": 51.49, "longitude": -0.04, "radiusMeters": 50,
  "targetMeters": null, "targetCells": null, "targetElevationMeters": null,
  "required": true, "order": 1,
  "completionRule": "INDIVIDUAL",
  "status": "PENDING|COMPLETED|SKIPPED",
  "completedAt": null,
  "progress": {"current": 0, "target": 1}
}
```

Objective types: `VISIT_LOCATION, VISIT_REGION, EXPLORE_DISTANCE, EXPLORE_NEW_ROADS, REACH_ELEVATION, COMPLETE_DISTANCE, COMPLETE_CLIMB, VISIT_POI, PHOTO_LOCATION, WRITE_NOTE, VISIT_MULTIPLE_LOCATIONS, RETURN_TO_START, COMPLETE_WITH_FRIEND, COMPLETE_ROUTE, RIDE_DURATION, SUSTAIN_SPEED, SLAY_MONSTER, OPEN_CHEST, COLLECT, INSCRIBE_RUNE, CARRY`.

0.7.0 adds two. `INSCRIBE_RUNE` asks for a rune round a place: `extra.roadForm` is `LOOP`,
`TRIANGLE`, `SQUARE` or `ZIGZAG` (a shape cut with the trace within `radiusMeters` of the
place, judged by the rune matcher), `NOTE` (a note of a few words sent as the objective's
`progress` event within reach) or `STOP` (staying within reach for `extra.stopSeconds`);
`extra.rune` names the rune. `CARRY` asks for the trace to reach the objective's place and
later `extra.to` (`{"latitude", "longitude", "name", "discoveryId"}`); `progress` counts 0, 1
(picked up) and 2 (delivered).

`RIDE_DURATION` counts minutes and `SUSTAIN_SPEED` the ride's average km/h (with a floor
in `extra.minDistanceMeters`, so a fast two kilometres does not pass); both are judged
server-side when the ride is processed. `PHOTO_LOCATION` and `WRITE_NOTE` need the rider
to act and complete through `POST /quests/{id}/progress`.

A puzzle objective (Wizard quests) omits `latitude`/`longitude`, `discoveryId` and the
place's name and category in `extra` until it is completed — the route generated for the
quest still passes the place, but the app cannot name or pin it, and neither the composed
story nor the model is told its name. The app renders such an objective as "hidden".

Every notice carries `narrative.poster` (0.6.2, optional): who put it up and one of their
lines, picked by seed and attached after the story is written. `narrative.summary` (0.11.0) is
what the quest asks in one plain sentence, always sent; an app from before it shows `hook`.
`rewards.ac` is what it pays in coins, always sent since 0.11.0. `narrative.completion` is
an authored line for every template and every story step.

- `GET /quests?latitude&longitude&status=AVAILABLE&limit` → paginated. If the
  user has fewer than 3 `AVAILABLE` quests near the point the server
  generates more (idempotent within a Redis-cached window).
- `POST /quests/generate` `{"latitude","longitude","count":3,"request":"optional free text"}` → `{"items":[Quest]}`
- `GET /quests/{id}`
- `POST /quests/{id}/accept` → `Quest` (AVAILABLE→ACCEPTED)
- `POST /quests/{id}/start` `{"rideId": "uuid|null"}` → `Quest` (ACCEPTED→ACTIVE)
- `POST /quests/{id}/progress` — client-observed objective events, batched:

```json
{"events": [{"objectiveId": "uuid", "occurredAt": "...", "latitude": 51.49, "longitude": -0.04, "value": null}]}
```

Returns `Quest`. Server marks objectives provisionally complete; ride
post-processing re-validates.

- `POST /quests/{id}/complete` `{"rideId": "uuid"}` → `QuestCompletion`
  (ACTIVE→COMPLETED only; otherwise 409 `QUEST_INVALID_TRANSITION`).
- `POST /quests/{id}/abandon` → `Quest`
- `GET /quests/{id}/route?latitude&longitude` → `RouteOption`: the quest's route from where the player is (spec §20 "suggested route"). A quest starts where the player stands: the route runs from the given position through the objectives still to do and back, with the rider's default bike and profile, and is stored as the quest's `suggestedRouteId`. It is returned unchanged while the player stays within 150 m of where it starts; further than that it is drawn again from the new position, and the quest's `origin` and any `RETURN_TO_START` objective move with it. Without a position the stored route is returned as it is. A route that cannot be drawn is `502 ROUTE_GENERATION_FAILED`, never a quest with no route and no reason. `POST /routes/generate` with the `questId` (the planner's "Tweak the route") adds alternatives without replacing it.
- `GET /quests/{id}/ways?latitude&longitude` (2026-10-19) → `{"ways": [QuestWay], "chosenRouteId": "uuid|null", "notes": ["..."]}`: the ways to ride the quest from where the player is, in this order when they exist. `chosenRouteId` is the quest's `suggestedRouteId`. Each way is a `RouteOption` stored with the quest, and its `questWay` is the kind. A way is planned once and kept while the player stays within 150 m of the quest's origin. Further than that the quest moves (as for `/route`), and the ways are planned again and the choice goes back to the loop. On the public routing server the first call takes 5–20 s, so open the quest's `/route` first and the ways after.
  - `LOOP` "Loop": the quest's own route, out to the furthest objective and home another way. A quest with nowhere to go has the circle loop instead.
  - `ONE_WAY` "One way": through the objectives nearest first, ending at the furthest. It is not offered when `RETURN_TO_START` is required, or when no objective is more than 300 m from the start.
  - `QUIET` "Quiet roads": the loop on the quietest costing (traffic aversion at least 0.95, cycleways 0.9).
  - `NEW_GROUND` "New ground": the loop's way home pulled towards cells the rider has never been, or for a circle loop the heading with most unknown cells. It is offered only when it finds more new ground than the loop. When the loop is already at least 90% new it is not planned at all.
  - `LONG_WAY` "The long way": a loop for 1.5× the quest's distance, home on the other side from the loop, at least 0.5× the line off it.

  A way that is the same road as one already offered (`similarity` ≥ 0.75) is left out, as is a way shorter than a required distance. Either way, `notes` says so, for example "Quiet roads would be the loop again here" or "No one way here: this quest asks you to come home". A sealed quest has its one way with the note "The board picked this way". A party quest has its one way with the note "Your party rides one way together".

  `QuestWay`: `{"kind", "name", "summary", "bonus": {"xp": 60, "ac": 10, "condition": "Go the whole long way"} | null, "route": RouteOption}`. Names, summaries and bonuses are in `app/quests/config/ways.json`.
- `POST /quests/{id}/way` `{"routeId": "uuid"}` → `Quest`: one of the quest's ways becomes its route. `suggestedRouteId` is set to it, and `recommendedDistanceKm` and `estimatedDurationMinutes` follow it. `GET /quests/{id}/route`, the board and the Watch's "Start quest" then use it. Errors: `404` for a route that is not one of the quest's ways, `409 QUEST_SEALED` for a sealed quest, `409 QUEST_INVALID_TRANSITION` for a quest that has ended.
- **Way bonus**: a quest finished on a ride whose `routeId` is its long way or its new ground pays one extra XP line (`QUEST_WAY_BONUS`, `{"way": name}`) and one coin line (`QUEST_WAY`), when the ride did what the way promised:
  - the long way: at least 85% of its length;
  - new ground: at least 1 km of new roads.
- The board (`GET /quests`) routes its `AVAILABLE` and `ACCEPTED` quests from the position it is given, and retires what cannot be done from there: a quest whose furthest target is beyond reach (18 km for a ride, scaled for feet, or 0.6 × the comfortable distance if that is more), and a quest whose chest or monster has gone. A quest about a world object expires when the object does.
- `POST /quests/sealed` (0.7.3) `{"minutes": 20|40|90, "latitude", "longitude", "activity": "RIDE|RUN|WALK|null"}` → `Quest`, already `ACCEPTED`, with its route fixed (`suggestedRouteId`; `GET /quests/{id}/route` returns it). See **The sealed quest** below.

### The sealed quest (0.7.3)

Pick a time, the board picks the way, the goal opens halfway. The server picks somewhere about half the time away at the activity's usual pace (`core/activity.py`: ride 15, run 9.5, walk 4.8 km/h), as the crow flies over roads about 1.3 times longer: a hidden place or a creature when there is one in reach, a place already found when not, a tile on the map at the last (never a memorial, grave, place of worship or hospital). The route goes out to it and home another way (a loop to a place, docs/ROUTING.md), so the journey lasts about the minutes asked. One at a time: a new sealed quest retires one that is `AVAILABLE` or `ACCEPTED` (`EXPIRED`); one already `ACTIVE` is left alone. It expires a day after it is made.

```json
{
  "id": "uuid", "questType": "SEALED", "templateId": "SEALED", "characterClass": "ANY", "activity": "RIDE",
  "title": "Sealed quest (40 min)",
  "description": "The board picked the way. Your goal opens halfway.",
  "narrative": {"hook": "The board picked the way. Your goal opens halfway.", "completion": null, "source": "sealed",
                "sealed": {"minutes": 40, "revealAtFraction": 0.5}},
  "difficulty": "EASY", "baseXP": 150, "rewards": {"xp": 150, "ac": 20, "items": [], "titles": []},
  "recommendedDistanceKm": 9.6, "estimatedDurationMinutes": 38,
  "status": "ACCEPTED", "suggestedRouteId": "uuid",
  "objectives": [{
    "objectiveType": "VISIT_POI", "title": "Reach the goal",
    "latitude": null, "longitude": null, "discoveryId": null, "radiusMeters": 90,
    "extra": {"sealed": true, "hidden": true, "revealAtFraction": 0.5, "goal": Goal}
  }],
  "extra": {"sealed": true, "minutes": 40, "revealAtFraction": 0.5, "goal": Goal}
}
```

`Goal` = `{"kind": "PLACE|CREATURE|TILE", "name": "Stave Hill", "title": "Ride to Stave Hill", "latitude", "longitude", "category": "VIEWPOINT|null", "discoveryId": "uuid|null", "objectId": "uuid|null", "icon": "troll|null"}` (`icon` is a creature's `GameIcon`). The objective is hidden the way a puzzle's is (no pin, no name on the objective until it is done), but the goal itself rides along in `extra.goal`, and the route (and `GET /routes/{id}/package`, whose `quest` is the same `Quest`) leads there: the hiding is the app's, until the route is `revealAtFraction` along it, and then only at a standstill and in Journey's end. A creature goal is reached (within 150 m), not fought for; a place goal is `VISIT_POI` (90 m), a tile `VISIT_LOCATION` (250 m). Paid like an `EASY` quest for 20 and 40 minutes and a `MODERATE` one for 90. `minutes` other than 20, 40 or 90 is 400 `VALIDATION_ERROR`; a route that cannot be drawn is 502 `ROUTE_GENERATION_FAILED` and makes no quest.

`Quest.extra` (0.7.3) is `{}` for every other quest.

`QuestCompletion`:

```json
{
  "quest": Quest,
  "xpAwarded": 420,
  "xpBreakdown": [{"source": "QUEST_COMPLETED", "xp": 350}, {"source": "CLASS_BONUS", "xp": 70}],
  "levelUps": [{"kind": "OVERALL|CLASS", "from": 7, "to": 8}],
  "abilitiesUnlocked": [Ability],
  "titlesUnlocked": ["Wanderer"],
  "storyProgress": null
}
```

---

### `GET /quests/story`

Every authored arc and where the rider stands in it. Behind the `story_quests`
flag; 403 when it is off.

```json
[{
  "slug": "first-light", "title": "First Light", "description": "…",
  "characterClass": null, "minLevel": 1, "unlocked": true,
  "quests": [
    {"slug": "first-light-out-of-the-door", "sequence": 1, "title": "Out of the Door",
     "description": "…", "state": "COMPLETED", "questId": null},
    {"slug": "first-light-something-green", "sequence": 2, "title": "Something Green",
     "description": "…", "state": "OPEN", "questId": "uuid"}
  ]
}]
```

`state` is `COMPLETED` (done), `OPEN` (on the board now, `questId` set), `READY`
(next up), `WAITING` (next up, but it cannot be set where the player is;
`waitingReason` says why) or `LOCKED` (waiting on the step before). Locked arcs are
returned too — `unlocked` says whether this player's class, level and the chapter
before have reached it. A step is put on the board by `GET /quests`
(`ensure_available`), one per track, and never expires.

0.6.2 adds to each arc (all optional): `track` (`MAIN`, the campaign; `SIDE`, a
trade's own arc), `act` and `actTitle`, `chapter`, `after` (the chapter that must be
finished first), `giver` (a cast id) and `reward` (`{"title", "ac"}`). Act I, "The
Board", is First Light, What Settles and The Rune at the Crossing; its finale places a
named elder bound to its step, which stays while the step is open. An arc's ending is
paid once, whichever way its last step was finished. See `docs/QUEST_SYSTEM.md`.

### `GET /quests/week` (0.6.2)

The week's notice: one goal an ISO week, a fixed target, paid once (150 coins and
200 XP) by the outing that meets it.

```json
{"week": "2026-W41", "kind": "OUTINGS|NEW_GROUND|PLACES|SEEN_OFF", "title": "Three outings this week.",
 "line": "Pinned Monday. Comes down Sunday night.", "postedBy": "Ada Pym", "target": 3, "unit": "outings",
 "progress": 1, "done": false, "paid": false, "coins": 150, "xp": 200, "endsAt": "..."}
```

## Runes and deeds (0.7.0)

Runes are the build. A rune is held from its first stone (picked up on an outing or by
hand, from the Road Six set anywhere and the Ground Six only on their own kind of ground);
after that each stone is a shard towards the next rank. Only inscribed runes act, each
changing one rule (`backend/app/inventory/config/runes.json`); a rank widens the rule's
number, never a damage percentage. Slots open at levels 1, 10 and 25.

- `GET /runes` → `{"runes": [Rune], "inscribed": ["raido"], "slots": 1, "slotsAtLevel": [1, 10, 25]}`,
  `Rune` = `{"id", "name", "six": "ROAD|GROUND", "gloss", "roadForm", "held", "rank", "shards", "inscribed",
  "rule" (what it does at its rank, or rank I), "nextRank": {"shards": 2, "coins": 100}|null}`
- `POST /runes/{id}/rank` → `Runes`: two stones and coins take it a rank deeper (409 `RUNE_NOT_HELD`,
  `RUNE_NEEDS_STONES`, `RUNE_MAX_RANK`, `INSUFFICIENT_AC`)
- `PUT /runes/inscribed` `{"runes": ["raido", "kenaz"]}` → `Runes` (409 `NO_SLOT`, `RUNE_NOT_HELD`,
  `RUNE_TWICE`, `LOADOUT_LOCKED` while a ride is recording)
- `GET /runes/cuts` → `[{"runeId", "name", "latitude", "longitude", "woke", "source": "WAKING|FIGHT|QUEST",
  "placeName", "cutAt", "rideId"}]`, for the marks on the maps
- `GET /character/deeds` → `{"deeds": [{"id": "LEGS|LUNGS|EYES|HAND|INK", "name", "what", "unit", "value",
  "tier", "next", "title", "frame"}], "records": [{"id": "RECORD_FURTHEST|RECORD_NEW_GROUND|RECORD_HIGHEST",
  "name", "unit", "value"}]}`

The sheet (`Character.sheet`, `Ride.loadout`) gains `inscribed` (`{"raido": 1}`) and `rules`
(`{"CARRIED_SCALE": 2.0}`). Cutting an inscribed rune's road form on an outing planned as its rune ride wakes it: it counts
a rank deeper for that outing and lands a rune blow on every creature within reach
(`worldObjects.woken`). A shape cut by chance on an ordinary outing wakes nothing. A ride summary gains `runesFound` (stones picked up) and `deeds`
(`{"reached": [{"deed", "name", "tier", "title", "frame"}], "records": [...]}`). Deed titles
join `GET /character/titles` (`source: DEED`).

Cartographer, Arcane Sight and Second Chance work from 0.7.0: a ring of ground read round
new cells (`discovered_via: CARTOGRAPHER`), rune stones likelier, and one missed optional
objective of a finished quest counting (`extra.forgiven`).

## Gear, the bag and the stall (0.7.2)

Gear is worn in five slots that open with level: Bell (1), Lantern (3), Bag (5), Map case
(13) and Keepsake (21). Fifteen items (`backend/app/inventory/config/gear.json`), Common,
Rare or Legendary; each changes a rule, never a damage percentage, and joins the runes'
rules on the sheet (`Character.sheet.rules`, `gear`, `lootFindPct`; sheet version 4). A
Legendary item comes to a player once, ever. Every change goes through
`inventory/service.py` and its idempotent ledger.

- `GET /inventory` → `Inventory`:
  ```json
  {"slots": [{"slot": "BELL", "name": "Bell", "opensAtLevel": 1, "open": true, "item": GearItem|null}],
   "bag": [GearItem], "bagSize": 20,
   "consumables": [{"id": "LAMP|MAP_FRAGMENT|REST_TOKEN|SEALED_CHEST_COMMON|SEALED_CHEST_RARE",
                    "name": "Lamp", "icon": "lantern", "text": "...", "count": 2}],
   "finishesSinceRare": 3, "levelRewardsPaid": [LevelReward]}
  ```
  `GearItem` = `{"id", "itemId": "tin-bell", "name": "Tin Bell", "slot", "rarity": "COMMON|RARE|LEGENDARY",
  "icon": "tinBell", "text": "Creatures show up from 500 m away.", "sellPrice", "equipped", "acquiredAt",
  "source": "MONSTER|BOUNTY|CHEST|QUEST|STALL|SEALED_CHEST"}`. The first call after 0.7.2 pays every level
  already reached, once, and lists it in `levelRewardsPaid`.
- `PUT /inventory/gear` `{"slot": "BELL", "itemId": uuid|null}` → `Inventory` (409 `WRONG_SLOT`,
  `SLOT_LOCKED`, `LOADOUT_LOCKED` during a recording ride)
- `POST /inventory/items/{id}/sell` → `Inventory` with `soldFor` and `walletBalance` (409 `TAKE_OFF_FIRST`)
- `POST /inventory/consumables/{id}/use` `{"latitude", "longitude"}` → `{"consumable", "revealedTiles",
  "placeName", "latitude", "longitude", "itemFound": ItemFound|null, "inventory": Inventory}`. A map piece
  reveals tiles round the nearest hidden place within 5 km (409 `NO_HIDDEN_PLACE`); a sealed chest gives an
  item of its rarity (409 `OPEN_LATER` during a journey). None held: 409 `NONE_LEFT`. Lamps are used by
  `POST /world/objects/lure` before coins, and rest tokens by the streak, on their own.
- `GET /inventory/stall` → `{"open", "opensAtLevel": 3, "week": "2026-W41", "resetsAt",
  "offers": [{"id": "w41-0", "kind": "GEAR|CONSUMABLE", "itemId", "consumable", "name", "rarity", "icon",
  "slot", "text", "price", "bought"}]}`: four offers a week, the same all week.
- `POST /inventory/stall/{offerId}/buy` → `Inventory` (409 `STALL_CLOSED`, `ALREADY_BOUGHT`,
  `INSUFFICIENT_AC`)
- `GET /inventory/levels` → `[{"level": 3, "reached": true, "rewards": [{"kind":
  "SLOT|RUNE_SLOT|STALL|TITLE|CONSUMABLE", "text": "Lantern slot opens", "icon", "consumable", "count",
  "slot", "level"}]}]` for levels 1 to 50: every level gives something.

New coin kinds in `GET /wallet/transactions`: `STALL`, `ITEM_SOLD`.

**What a journey found.** A ride summary (and `POST /world/objects/{id}/claim`, as `itemFound`) gains
`itemsFound`: `[{"kind": "GEAR|CONSUMABLE", "inventoryItemId", "itemId", "consumable", "name", "icon",
"rarity", "slot", "source": "MONSTER|CHEST|QUEST|BOUNTY", "fromName": "Fen Troll", "soldOnTheSpot": false,
"soldFor": null}]`. A drop into a full bag (20) is sold on the spot. `streak.restTokenUsed` says a rest
token kept the streak over a missed day; `levelUps[].rewards` lists what each new level gave. Hard quests
carry a Rare item in `rewards.items` (`{"itemId", "name", "rarity", "icon", "slot"}`), epic ones sometimes a
Legendary.

**Creatures.** Twenty-four species; every `monster.sigil` carries an `icon` (a `GameIcon` name).
`monster.variant` = `{"id": "STUBBORN|SKITTISH|MOSSY", "name": "Stubborn", "text"}` and `displayName`
("Stubborn Fen Troll"). A creature that gets away weakened twice from the same place comes back once as a
grudge: `monster.grudge` = `{"epithet": "Grumpy", "line"}`, named "Fen Troll the Grumpy". The Codex
creature page gains `trophies` (`{"name": "a bridge nail", "count": 3}`).

**The written entry** (flag `chronicle_llm`, off): after a ride is counted, a job may write
`entryWritten` (`{"lines": [...], "by": "model"}`) on the ride and its journal entry. The composed
`entry` stays; the app shows the written one when there is one.

## Between rides (0.7.3)

### The pledge (flag `pledge`)

A promise to go out for one creature or quest on one day. Kept, Journey's end says "You said you would. You did."; missed, nothing is ever said or charged. Behind `pledge` (on where `ENVIRONMENT=development`, off elsewhere); 403 `FEATURE_DISABLED` when it is off.

`Pledge`:

```json
{"day": "2026-10-06", "targetKind": "CREATURE|QUEST", "targetId": "uuid", "targetName": "Fen Troll",
 "icon": "troll", "remindAt": "07:30", "status": "PLEDGED|KEPT"}
```

`day` is the phone's own date. `icon` is a `GameIcon` name: the creature's mark, or for a quest the mark of the creature it is about, else `scroll`. `remindAt` (`HH:MM`, 24-hour) is the phone's one local reminder; the server only keeps it. `targetName` is kept as it was when pledged.

- `GET /pledge?today=2026-10-05` → `{"today": Pledge|null, "tomorrow": Pledge|null}`. `today` is the phone's date (the server's UTC date without it). Any earlier pledge still `PLEDGED` becomes `MISSED` here, quietly; a missed pledge is never returned.
- `PUT /pledge` `{"day": "2026-10-06", "targetKind": "CREATURE", "targetId": "uuid", "remindAt": "07:30"}` → `Pledge`. One a day: a second for the same day replaces the first. The target must be the player's live creature (`SPAWNED`, not expired) or an open quest (`AVAILABLE`, `ACCEPTED`, `ACTIVE`): otherwise 404 "That creature or quest isn't on your map any more. Pick another.". A day that is not today or tomorrow anywhere on Earth (the server's UTC date, one day before to two after) is 400 `PLEDGE_DAY`; a malformed `remindAt` is 400 `VALIDATION_ERROR`.
- `DELETE /pledge/{day}` → 204, pledged or not.

A journey keeps the pledge for its day (`localDate` sent on `POST /rides`; without it, the UTC date of `startedAt` and a day either side) when it defeated the creature pledged or finished the quest pledged (on the ride, or by a chest opened by hand during it). A pledge already marked missed for that day is kept all the same. The ride summary then carries:

```json
"pledge": {"kept": true, "day": "2026-10-06", "targetKind": "CREATURE", "targetId": "uuid",
           "targetName": "Fen Troll", "icon": "troll", "line": "You said you would. You did."}
```

Otherwise there is no `pledge` key. A failure here is a Journey's end without the line, never a lost journey.

### Letters

A line left at a place for yourself, never sent anywhere. The phone decides when one may be written (at a standstill, during a journey or not); the server takes it any time.

`Letter`:

```json
{"id": "uuid", "text": "The bench by the river gets the sun at four.", "latitude": 51.49, "longitude": -0.04,
 "placeName": "The Mayflower", "writtenAt": "...", "shownAt": null, "shownRideId": null}
```

- `POST /letters` `{"latitude", "longitude", "text"}` → 201 `Letter`. `text` is trimmed and must then be 1 to 140 characters: 400 `LETTER_EMPTY` ("Your letter is empty. Write a few words first.") or `LETTER_TOO_LONG` ("That letter is too long. Keep it to 140 characters."). `placeName` is the nearest named place within 80 m, if any.
- `GET /letters` → `[Letter]`, newest first (a plain list).
- `DELETE /letters/{id}` → 204; 404 when it is not there ("That letter is already gone. Refresh your letters.").

A journey that passes within 60 m of a letter written at least `letterMinAgeDays` before it began (`GET /config`; 90 by default, `LETTER_MIN_AGE_DAYS`), and not shown before, shows it once: the letter gets `shownAt` and `shownRideId`, and the ride summary carries

```json
"letters": [{"id": "uuid", "text": "Remember the heron.", "writtenAt": "...", "placeName": "The Mayflower",
             "latitude": 51.49, "longitude": -0.04, "line": "You wrote this here in October."}]
```

(`"in October 2025."` when it was written in another year; `[]` when none). A flagged journey finds letters too: they are not a reward.

## Legends, lairs and treasure (0.8.0)

On screen a boss is a **legend**; the code keeps `old_ones` / `OldOne`. No flag: a legend
is fought whether `effort_combat` is on or off.

### Legends

One legend is awake at a time. It wakes, with no scheduler, after a journey is processed
and on `GET /legends`, when none is awake and the player has defeated 3 creatures since a
legend last woke or fell asleep (ever, for the first). A legend asleep wakes again first,
with the health it had; otherwise the next in this order that can live somewhere near the
player, skipping those defeated: the Fog Dragon, the Water Wyrm, the Hill King, the Trail
Wyrm, the Rune Golem (`backend/app/world_objects/config/legends.json`). After all five, the
second round: "The Fog Dragon II", each phase a quarter more health (625).

Where it lives: 2 to 8 km from where the player usually starts, only where the routing
engine finds a way for how they move (the route must end within 300 m of it), never at a
sensitive place. The Fog Dragon lies at the edge of the biggest connected block of
unexplored tiles in that ring (its tile next to explored ground nearest the block's
middle); the Water Wyrm at water with a trail within 200 m; the Hill King at the highest
viewpoint by its `ele` tag (else the nearest); the Trail Wyrm on a trail (a named route
first); the Rune Golem at an old place.

Health is three phases of 500. A journey that comes within reach (`engageMeters`, 150 m, or
Nauthiz's) folds the fight model against the **current phase** only: weak to = `wants`,
resists = `minds`, its ground 1 km. A legend counts as an elder (Vanguard, Thurisaz), and
the capstones add their percentages. At most one phase breaks per journey and per day:
damage past a break is lost and the next phase starts full; a phase that would break on a
day one already broke is left with 1 (`heldOver`). A phase's `rune` says what lands as a
rune: `ANY` (any rune shape ridden near it, or a woken rune), `WOKEN` (only a rune woken on
a rune ride), or a rune id (`dagaz`: only its shape, `roadForm`). `stopIsNote`: a stop of
3 minutes within a note's reach counts as a note. Each journey's wound is kept by ride id;
a rerun replaces it.

Left alone, a legend heals 50 (a tenth of a phase) per full week since it was last hit (or
woke), worked out on read, never above the phase's health and never un-breaking a phase.
After 4 weeks untouched it falls asleep (`DORMANT`, off the map) with what it had healed. It
never takes anything from the player.

Pay, once each by `legend:{id}:phase:{n}`: a phase broken pays 150 coins (`LEGEND`, outside
the per-journey cap), 300 XP (`LEGEND_PHASE`), a Rare item and a treasure map. The third
phase is the defeat instead: 400 coins, 800 XP (`LEGEND_DEFEATED`), a Legendary item (the
Rare of its slot when that Legendary was had), a treasure map, its Hard rune (as a stone
towards the next rank if held) and the title "Bane of the Fog Dragon" (`source: LEGEND`).

`LegendOut`:

```json
{"id": "uuid", "speciesId": "fog-dragon", "name": "The Fog Dragon", "icon": "fogDragon",
 "flavour": "...", "page": "...", "livesAt": "the biggest stretch of unexplored tiles near you",
 "latitude": 51.51, "longitude": -0.06, "anchorName": "Near Burgess Park", "status": "AWAKE|DORMANT|DEFEATED",
 "phase": 1,
 "phases": [{"n": 1, "weakTo": ["GROUND"], "resists": ["WORD"], "healthMax": 500, "healthLeft": 360,
             "broken": false, "rune": null, "roadForm": null, "stopIsNote": false}],
 "healthLeft": 1360, "healthMax": 1500, "moved": false, "wokeAt": "...", "lastHitAt": "...",
 "defeatedAt": null, "healsPerWeek": 50, "rune": "hagalaz", "sleepsAfterDays": 28, "sleepsAt": "...",
 "phaseBrokenToday": false, "round": 1, "journeys": null}
```

- `GET /legends?latitude&longitude` → `{"awake": LegendOut|null, "defeated": [LegendSummary], "sleeping":
  [LegendSummary], "creaturesUntilNext": 2|null}` (null while one is awake). Wakes one first if it is due.
  The position is optional: it is used only when the player has no journey counted yet (otherwise a
  legend lives near where they usually start).
  `LegendSummary` = `{"id", "speciesId", "name", "icon", "status", "rune", "wokeAt", "defeatedAt"}`.
- `GET /legends/{id}` → `LegendOut` with `journeys: [{"rideId", "date": "2026-10-05", "damage": 140,
  "phase": 1}]`. 404 `NO_SUCH_LEGEND`.
- `POST /legends/{id}/move` → `LegendOut`: the one free move ("Can't reach it? Move it once."),
  somewhere else it may live at least 500 m away. 409 `ALREADY_MOVED`, `NOT_AWAKE`, `NOWHERE_ELSE`.

`GET /world/objects` is unchanged: the legend comes from `/legends`.

### Lairs

A world object of kind `LAIR`, at most one live, offered from level 8 (on `GET /world/objects`,
the quest board, and after a journey) at a park or green place 2 to 6 km from where the
player usually starts; one a fortnight. Its seven tiles are its own and the six around it;
entering five of them (on any journeys, not metres inside) within 14 days opens its **great
chest**, once (`lair:{id}`): 250 coins (`LAIR`, outside the cap), a Rare item, a Rare sealed
chest, and on the first lair ever the Ingwaz rune. `WorldObject` gains

```json
"lair": {"cells": [[51.48, -0.08], ...], "visited": [0, 3], "need": 5, "endsAt": "..."}
```

(`cells` are the tiles' middles; `visited` are indices into them). A lair cannot be claimed by
hand (409 `OBJECT_NOT_CLAIMABLE`); it leaves the map once its chest is open or it ends.

### Treasure maps

A consumable `TREASURE_MAP` (`Inventory.consumables` now lists six), from every phase broken
and three tier-3 chests in ten (by hand too: `POST /world/objects/{id}/claim` gains
`itemsFound`, the drop and the map). Never sold at the stall.

- `POST /inventory/consumables/TREASURE_MAP/use` `{"latitude", "longitude"}` → `ConsumableUse` with
  `"clue": "Buried by water, in a green place, about 2 km north-east of here."` and `"treasureId"`.
  It buries a chest (kind `CHEST`, status `HIDDEN`) 1 to 4 km away at a non-sensitive place that has
  something to say about it (water, high ground, a green place, something old); the clue is made from
  those facts and never from a name. 409 `ONE_AT_A_TIME` (a clue is open), `NO_PLACE_FOR_TREASURE`
  (the map is kept), `NEEDS_LOCATION`, `NONE_LEFT`.
- `GET /inventory/treasure` → `[{"treasureId", "clue", "buriedAt", "fromLatitude", "fromLongitude"}]`, the
  open clue (one at a time). `from…` is where the map was read, which the clue's "of here" means.

A hidden chest is never in `GET /world/objects` or `GET /world`, and `GET /world/objects/{id}` is 404 for
it. A journey passing within 40 m opens it, once (`treasure:{id}`): 120 coins (`TREASURE`, outside the cap)
and an item of a tier-3 chest's rarity, never nothing. Hot and cold is not built.

### The Hard Six

Six more runes can be held and inscribed (`GET /runes` lists them, `six: "HARD"`). They are never
stones on the map: a legend leaves one when defeated, and the first great chest holds Ingwaz.

| rune | rule | I / II / III / woken | where it acts |
|---|---|---|---|
| uruz | `CLIMB_SHARED_M` | 500 / 750 / 1000 / 1250 | the fold: climbing within v m of a creature counts in full against it, before contact too |
| isa | `WEAKENED_STAYS_DAYS` | 2 / 3 / 4 / 5 | a weakened creature stays v days longer (the week's cap too) |
| nauthiz | `ENGAGE_M` | 250 / 300 / 350 / 400 | `engageMeters` = max(150, v) |
| hagalaz | `FIND_RADIUS_M` | 150 / 200 / 250 / 300 | hidden places within v m of the journey are found |
| thurisaz | `ELDER_CARRIED_SCALE` | 1.5 / 2 / 2.5 / 3 | the opening blow × v against elders, bounties and legends |
| ingwaz | `PICKUP_REACH_M` | 60 / 80 / 100 / 120 | chests and pieces within v m of the journey are picked up |

### Capstone skills

One per class at class level 20, rank 1, against legends only: Fog Breaker (Explorer,
exploring +25%), Rune Master (Wizard, a rune shape +25%), Giant Toppler (Warrior, climbing
and distance +20%), Loremaster (Scribe, a note +25% and reaching a legend from 500 m). The
sheet is version 5: `vsLegendsPct` (`{"GROUND": 0.25}`, by kind; an effect naming no kind is
every kind's) and `legendWordRadiusMeters`.

### Act III

`GET /quests/story` gains act 3, "What Holds the Ground": Habits (two ordinary steps), The
Lair (`LAIR_VISIT`: a lair's great chest opened on the journey; `progressTarget` 5, progress
the tiles visited), The One That Stayed (`WOUND_BOSS`: 300 damage to the legend on one
journey; `extra.legendId`), Double Pay (today's bounty defeated). A step that cannot be set
waits ("Waiting for a lair near you. Lairs come at level 8.").

### On the ride summary

```json
"legend": {"id": "uuid", "speciesId": "fog-dragon", "name": "The Fog Dragon", "icon": "fogDragon",
           "phaseBefore": 1, "phaseAfter": 2, "healthLeft": 1000, "healthMax": 1500,
           "phaseHealthLeft": 500, "phaseHealthMax": 500, "damage": 140, "kinds": {"GROUND": 120, "CARRIED": 20},
           "phaseBroken": true, "defeated": false, "heldOver": false,
           "rewards": {"coins": 150, "xp": 300, "items": [ItemFound], "rune": null, "title": null}|null,
           "line": "Phase broken! The Fog Dragon is down to its second phase."},
"lair": {"id": "uuid", "name": "The lair at Burgess Park", "visited": 3, "need": 5, "tiles": 7, "newTiles": 2,
         "done": false, "endsAt": "...", "rewards": null, "line": "3 / 5 of the lair's tiles visited."},
"treasureFound": {"id": "uuid", "name": "Buried treasure", "clue": "...", "coins": 120, "item": ItemFound,
                  "line": "You found the buried treasure!"},
"legendWoke": {"id": "uuid", "speciesId": "fog-dragon", "name": "The Fog Dragon", "icon": "fogDragon",
               "line": "A legend has woken: the Fog Dragon"}
```

Each is null when there was none. `legend` is there when the journey came within reach (with
`damage: 0` and "took no damage this time" when nothing landed); `rewards` is set only on the
journey that paid. Their coins are in `acBreakdown` (`LEGEND`, `LAIR`, `TREASURE`), the legend's XP
in `xpBreakdown`, its title in `titlesUnlocked`, and a Hard rune given in `runesFound`. `ItemFound.source`
may also be `LEGEND`, `LAIR` or `TREASURE`.

## The parish (0.9.0)

### Districts

A **district** is a named OpenStreetMap place node (`place=suburb|neighbourhood|quarter|village|town|hamlet`),
kept in `regions` (never a Discovery, never a hidden place). The tile import fetches them as a fifth set; a
tile imported before 0.9.0 fetches only its place nodes, once (tracked on `poi_import_areas` key
`regions:v1:<row>:<col>`; `TILE_VERSION` is unchanged). A tile belongs to the nearest district node within
4 km (worked out on the fly, never stored).

**Explored %** counts only a district's tiles with a road or path: `way[highway]` minus motorway, trunk,
their links and `access=private`, fetched once per district (job `districts_fetch_ways`, after the first
journey into it; retried an hour after a failure). Until then `percent` is null and the app shows
`exploredTiles` ("12 tiles explored"). Every tile the player has counts as explored (passed, or shown by
a skill or a map piece), as on the map.

A district's **title** comes from its places (`backend/app/districts/config/titles.json`, first rule
that applies): water ≥ 30% "the Riverlands"; ≥ 2 viewpoints or peaks "the Highlands"; historical (not
sensitive) ≥ 25% "the Old Stones"; nature ≥ 40% "the Greenwood"; pubs the top kind "the Tavern Quarter";
cafés and food the top kind "the Market Quarter"; trails ≥ 20% "the Back Lanes"; cultural ≥ 15% "the
Museum Quarter"; fewer than 5 places "the Quiet End"; otherwise none. Under 10% explored (or before the
%) `title` is null and `displayName` is "Rotherhithe, in the fog".

**Yours**: 50% or more and passed through in the last 30 days (Othala: 45–90); worked out on read, never
taken away. **Complete** at 90%, once: `REGION_COMPLETED` XP (500, in the journey's XP), 200 coins
(`DISTRICT`, outside the cap) and the title "Warden of Rotherhithe" (slug `warden:<district id>`,
`source: DISTRICT`, listed in `GET /character/titles` once earned).

**Weekly pay**: on the first journey of an ISO week on which a district is yours, 5 coins for each one
that is (Fehu adds 1–4 each), at most 10, doubled from the day before a festival to the day after
(`DISTRICT_PAY`, outside the cap; once a week, key `district-pay:{week}`).

`DistrictOut`:

```json
{"id": "uuid", "name": "Rotherhithe", "kind": "suburb", "title": "the Riverlands",
 "displayName": "Rotherhithe, the Riverlands", "percent": 47.5, "exploredTiles": 60, "wayTiles": 120,
 "yours": false, "wasYours": false, "completed": false, "weeklyCoins": 5,
 "latitude": 51.4995, "longitude": -0.0525, "firstPassed": "...", "lastPassed": "..."}
```

- `GET /districts` → `[DistrictOut]`, every district passed through, last passed first.
- `GET /districts/here?lat&lon` → `DistrictOut` for the district at a point (passed or not; zeros if
  never), or `null` where there is none known.
- `GET /districts/{id}` → `DistrictOut` + `"ledger": {"placesFound", "creaturesDefeated" (legends
  included), "runesCut", "questsDone" (where their objectives were, or where the quest was set),
  "firstPassed", "lastPassed"}`, counted within the district's tiles. 404 when there is no such district.

On the ride summary:

```json
"districts": [{"id": "uuid", "name": "Rotherhithe", "title": "the Riverlands",
               "displayName": "Rotherhithe, the Riverlands", "percent": 52.0, "exploredTiles": 64,
               "newTiles": 4, "becameYours": true, "completed": false}],
"districtPay": {"coins": 10, "districts": ["Rotherhithe", "Bermondsey"], "doubled": false}
```

`districts` is always there (empty when the journey was in none known); most new tiles first.
`districtPay` only on the journey that was paid. Their coins are in `acBreakdown` (`DISTRICT` with
`detail.name`, `DISTRICT_PAY` with `detail.districts`), a completion's XP in `xpBreakdown`
(`REGION_COMPLETED`) and its title in `titlesUnlocked`.

### The Atlas

- `GET /journal/atlas?year=2026` (default this year) →

```json
{"traces": [{"rideId": "uuid", "activity": "RIDE", "date": "2026-10-05", "polyline": "encoded, ≤ 200 points"}],
 "days": [{"date": "2026-10-05", "journeys": 2, "distanceMeters": 23100.0}],
 "year": {"year": 2026, "journeys": 140, "distanceMeters": 2100000.0, "newTiles": 3200, "creaturesDefeated": 61,
          "legendsDefeated": 2, "runesCut": 14, "districtsYours": 3, "deedsReached": ["Well Travelled"],
          "firsts": [{"kind": "FIRST_CREATURE", "date": "2026-03-02", "text": "First creature defeated: Fen Troll."}]}}
```

Journeys counted (processed or flagged) that began in that year (UTC). `traces` are the newest 1,000
in date order. `firsts` kinds: `FIRST_CREATURE`, `FIRST_LEGEND`, `FIRST_RUNE` (each the first ever,
listed when it fell in that year), `LONGEST_JOURNEY`, `HIGHEST_POINT` (that year's), and
`FIRST_DISTRICT_COMPLETE`. `districtsYours`: districts that became yours that year. `deedsReached`:
deed titles reached that year.

### Seasons

Four festivals, worked out from the date: Spring Festival (25 March), Midsummer (24 June), Harvest
(29 September), Midwinter (25 December). South of the equator (where the player usually starts)
Spring Festival and Harvest swap dates, and so do Midsummer and Midwinter. Each opens a **SEASON**
arc of three steps (a green place, a chest, a creature) for 14 days from its day; a missed one comes
back next year, and each year's is new (seeded by year; paid once per festival). `GET /quests/story`
lists a SEASON arc only while its festival is on, with `"track": "SEASON"`, `"season":
"SPRING|MIDSUMMER|HARVEST|MIDWINTER"`, `"startsAt"` and `"endsAt"`; its step quests expire at
`endsAt`. One live step per track, as MAIN and SIDE.

### Act IV, "The Parish"

After Act III: Home Ground (`DISTRICT_TILES`, `extra: {"district": "home", "districtId",
"districtName"}`: 10 new tiles in the district with most of your tiles, added up over the quest's
journeys; waits for a first district), Beating the Bounds (`DISTRICT_LOOP`: a journey ending within
500 m of its start whose tiles touch 60% of a district's edge tiles, an edge tile counting when the
journey passed it or a tile beside it; `progressTarget` 60, progress the best % of an edge touched),
The Next District (`DISTRICT_TILES`, `extra.district: "new"`: 25% of a district first passed since the
quest was taken; `progressTarget` 25), Going Quiet (`COMPLETE_DISTANCE` with `extra.activity: "WALK"`:
a walk of 2 km; a ride or run does not count).

### Looks

Route **ink** (Terracotta, the default, as the route line has always been; Ink, also free; and Sage,
Gold, Wizard Blue, Scribe Plum to buy), marker **frames** (Plain, Rope,
Laurel, Runic) and crest **frames** (Plain, Oak Leaves, Silver, Starry, and one for each deed tier
reached, `crest:<deed>-<tier>`, named for its deed title). `backend/app/inventory/config/cosmetics.json`.
Kept as `inventory_items` with ids `ink:…`, `marker:…`, `crest:…` (never in the bag).

- `GET /inventory` gains `"look": {"ink": "ink:terracotta", "markerFrame": "marker:plain", "crestFrame":
  "crest:plain"}` and `"cosmetics": [{"itemId": "ink:sage", "kind": "INK|MARKER_FRAME|CREST_FRAME",
  "name": "Sage", "color": "#7A8A5E", "text": "...", "source": "DEFAULT|STALL|DEED"}]` (every look owned).
- `PUT /inventory/look` `{"ink"?, "markerFrame"?, "crestFrame"?}` → `Inventory`. A field left out stays;
  null goes back to the default. 409 `LOOK_NOT_OWNED`, `WRONG_LOOK`.
- The stall's offers gain a fifth: `{"id": "w41-4", "kind": "COSMETIC", "itemId": "ink:sage",
  "cosmeticKind": "INK", "name": "Sage", "icon": "paintbrush", "color": "#7A8A5E", "text": "...",
  "price": 200, "bought": false}` (a look not owned, 200–400 coins; none once all are owned). Buying it
  returns `Inventory`; its `ItemFound` (in the purchase ledger) has `kind: "COSMETIC"`.

### The Trade Six

| rune | rule | I / II / III / woken | where it acts |
|---|---|---|---|
| fehu | `DISTRICT_PAY_EXTRA` | 1 / 2 / 3 / 4 | each district that is yours pays v more coins a week (`weeklyCoins`) |
| gebo | `CHEST_COINS_SCALE` | 1.1 / 1.2 / 1.3 / 1.4 | chests' coins × v (on a journey and by hand; folded into the sheet's `coinPct.CHEST`) |
| mannaz | `FOOT_XP_SCALE` | 1.1 / 1.15 / 1.2 / 1.25 | on a run or walk, `NEW_ROAD_EXPLORED`, `LONG_DISTANCE_ADVENTURE` and `KNOWN_GROUND` XP × v |
| tiwaz | `QUARRY_CARRIED_SCALE` | 1.25 / 1.5 / 1.75 / 2 | the fold: against the ride's `quarryId` (a creature, or the legend), `carriedFraction` × v after `CARRIED_SCALE` and `ELDER_CARRIED_SCALE`; `carriedCap` unchanged |
| perthro | `SEALED_UPGRADE` | 0.1 / 0.15 / 0.2 / 0.25 | a sealed chest opened is one rarity better with chance v (seeded by its ledger key) |
| othala | `DISTRICT_KEEP_DAYS` | 45 / 60 / 75 / 90 | a district stays yours v days after the last visit |

Given, never found: Act III's chapters (Habits mannaz, The Lair gebo, The One That Stayed tiwaz,
Double Pay perthro), Act IV's (Home Ground fehu, Beating the Bounds othala, The Next District gebo,
Going Quiet mannaz) and the festivals' (Spring Festival perthro, Midsummer tiwaz, Harvest gebo,
Midwinter othala); a rune already held is a stone towards its next rank. The shared fight fixture
(`tests/fixtures/fight_tracks.json`) carries `quarry: true|false` on Tiwaz's cases.

### Place lore (flag `place_lore`, off)

At tile import, never per journey: places with a `wikidata` tag get Wikidata's English description
(one batched `wbgetentities` request, at most 50 a tile, 5 s), kept in the place's `tags.lore` only if
it is at most 120 characters, has no number, no capitalised word that is not in the place's own name
or tags, and nothing sensitive. The app shows it as "From Wikidata: …".

## Routes

### `POST /routes/rune` (0.7.0)

A rune ride: up to three routes whose waypoints on the road network make a rune's road
form, starting where the player is.

```json
{"origin": {"latitude": 51.49, "longitude": -0.04}, "rune": "raido", "activity": "RIDE", "bikeId": null}
```

→ `{"alternatives": [RouteOption], "rune": "raido", "roadForm": "LOOP", "hint": "Cut Raido here: a loop, about 2.4 km.", "engine": "graphhopper"}`.
Loops, triangles and squares on a bike, zigzags on foot (409 `RUNE_NOT_FOR_ACTIVITY`); a
rune with no road form is 409 `RUNE_NOT_A_SHAPE`. Each route's label is the rune's name and
its `request` carries `rune` and `roadForm`.

### Plans: the Pathfinder (0.10.0, flag `pathfinder`)

A plan is what the rider asked for and the rides found for it. Everything in it is optional. Every
call below answers with the whole plan. With the flag off they are `404`.

- `POST /plans` `{"state": PlanState, "text": "20 km loop|null", "questId": "uuid|null"}` → `201`. Only
  `state.here` is needed. `text` is read as a first message. With a `questId` the quest's own places
  are in the plan and stay in it, its own route is the first option, and a sealed quest is
  `409 ROUTE_SEALED`.
- `GET /plans/{id}`: only the rider's own; anyone else's is `404`.
- `PATCH /plans/{id}` `{"changes": {"distanceKm": 30, "loop": null}, "selectedRouteId": "uuid|null"}`: what the
  rider set by hand. Each field present replaces the plan's, and null clears it.
- `POST /plans/{id}/messages` `{"text": "Make it go through 2 nice cafes", "selectedRouteId", "here"}`: something
  said. `selectedRouteId` is the ride on screen, which is what "it" means.
- `POST /plans/{id}/answers` `{"questionId", "optionId": "…|null", "place": {…}|null}`: one of a question's
  options, or a place tapped on the map; neither leaves it out.
- `POST /plans/{id}/undo`: back to before the last change, with the rides it had.
- `POST /plans/{id}/select` `{"routeId"}`: only so that the plan opens on it next time.

```json
{
  "id": "uuid", "questId": null, "canUndo": true, "updatedAt": "…",
  "state": {
    "here": {"latitude": 51.48, "longitude": -0.01},
    "activity": null, "bikeId": null,
    "start": null, "destination": null,
    "checkpoints": [{"id": "a1", "latitude": 51.45, "longitude": -0.08, "name": "Dulwich Park", "quest": false, "radiusMeters": null,
                     "osm": null, "around": {"km": 20, "kmMax": 30, "laps": null, "outline": null}}],
    "quarryId": null,
    "distanceKm": 20, "loop": true,
    "surface": {"road": null, "bikeLanes": null, "gravel": 0.35, "offroad": null},
    "stops": [{"kind": "CAFE", "count": 2, "nice": true}], "refusedStops": [],
    "quiet": null, "hills": null, "scenic": null,
    "avoid": [{"name": "A2", "points": [], "around": null, "radiusMeters": null}]
  },
  "questions": [{"id": "q1", "slot": "destination", "said": "the Red Lion", "text": "Which Red Lion do you mean?", "options": []}],
  "messages": [{"role": "rider|pathfinder", "text": "…"}],
  "options": [{
    "route": {"…": "RouteOption"}, "name": "West loop",
    "checks": [{"kind": "distance|place|stop|surface|quiet|hills|avoid|back|task", "met": true, "text": "20.3 km"}],
    "shares": {"road": 0.93, "bikeLanes": 0.41, "gravel": 0.07, "offroad": 0.0},
    "newTiles": ["89194ad2263ffff"]
  }],
  "selectedRouteId": "uuid"
}
```

0.12.0: a checkpoint's `around` is a distance (or a number of laps) ridden inside that place, on top of
the way there. `quarryId` is the creature the ride is for: the rides defeat it, and a `task` check says
how, as it does for a quest's steps. `newTiles` are the unexplored tiles a ride goes through; with a
creature or quest that counts tiles, only those that count. All are optional both ways.

0.13.0, all optional both ways:

- A stop's `at` is its place in the ride: `{"after", "before"}` (a checkpoint's id, `destination` or a
  kind of stop), `near` (a place), `part` (`start|halfway|end|finish`), `fromKm` and `toKm` (negative
  counts from the finish). `says` is the same in words ("after Richmond Park") and `like` is what the
  stop should have. An app that sends a stop back without them keeps the ones it had.
- `kind` can also be `BAKERY`, `ICE_CREAM`, `BIKE_SHOP`, `STATION`, `WATER`, `TOILETS` or `SHOP`.
- A checkpoint's `follow` `{"km", "line", "water"}` is a path or river ridden along.
- `distanceMinKm` and `distanceMaxKm` are the ends of a range or a limit, and `minutes` a length asked
  for as time; `distanceKm` is what is aimed for. A `PATCH` of `distanceKm` clears all three.
- A check's `why` is the reason it was not met, when that is known.

A question no longer holds the rides back: `questions` and `options` can both be there, the rides being
the best guess until it is answered. When the roads cannot give everything, the closest rides are
offered, and their checks and the last message say what fell short and why. There are no
options only when there is no road to ride, or when a place nobody can find was all that was asked. The words in `messages` and
`checks` are in the rider's units. An option's `route.id` is ridden like any other: `POST /rides`,
`GET /routes/{id}/export`.

### `POST /routes/generate`

Apps before 0.10.0 plan with this. It is unchanged.

```json
{
  "origin": {"latitude": 51.49, "longitude": -0.04},
  "destination": null,
  "waypoints": [],
  "bikeId": "uuid",
  "questId": "uuid|null",
  "distanceTargetKm": 30,
  "loop": true,
  "preferences": {
    "trafficAversion": 0.8, "cyclewayPreference": 0.9, "gravelPreference": 0.6,
    "scenicPreference": 0.8, "hillTolerance": 0.4
  },
  "request": "around 30 km, quiet roads, some gravel and a pub near the end"
}
```

`request` is free text, read by Claude into preferences (there is no keyword parser
behind it — with no provider configured the request is reported unread rather than
guessed at). Three of those preferences change where the ride goes:

* **a place** — "a ride **in Notting Hill** with 5 pubs". The phrase is resolved by
  `app/routing/geocode.py` (Photon, then Nominatim, both biased to within 60 km of
  `origin`, answers cached). If the place is more than 2 km away the ride is planned
  *there*, and the response carries `parsedRequest.startsAt` so the app can say where the
  ride begins. A phrase that resolves to nothing is ignored — the geocoder is what decides
  whether a phrase was a place.
* **a place to pass through** — "visit **the Moby Dick** then to Aragon Tower". Each
  name in `via` is resolved as a point, the way `destination` is, and becomes a real
  waypoint in the order it was said. A name is what separates this from a stop: "2 pubs"
  names none. Resolved places come back in `parsedRequest.via`; one that resolves to
  nothing is named in `parsedRequest.notes` rather than dropped in silence.
* **how many stops** — "about **5 pubs**". That many places of the category are chosen
  around the centre, one per sector of the circle so the ride threads them rather than
  doubling back, and they are passed to the routing engine as waypoints. They come back in
  `parsedRequest.stops` as `[{"name", "latitude", "longitude"}]` and appear in the route's
  `pois` like any other stop.

0.9.2 (flag `route_shapes`, on; `FEATURE_FLAGS=!route_shapes` plans as 0.9.1 did):

* **where it starts** — "**from Aragon Tower** to Westminster and back". `origin` is resolved
  like `destination`; it comes back in `parsedRequest.origin` (`{"query", "name", "latitude",
  "longitude"}`) and the understood line starts "from Aragon Tower". When it is more than 300 m
  from `origin` in the request body the ride starts there and `parsedRequest.startsAt` says so.
  One the geocoder cannot place is a note: "couldn't find 'X' — starting from here instead".
* **"some pubs"** — a kind of stop with no number means 3 on a loop and 2 one way.
  `parsedRequest.poi.countImplied` is `true` then, and finding fewer is not a shortfall (only
  finding none is: "no stops like that nearby").
* **to a place and back** is a loop: stops split between the way out and the way back (a stop
  after the destination is the usual case), and `parsedRequest.stops` lists them in riding order.
* **fewer cards** — 1 to 3. A card too like another is dropped, and `parsedRequest.notes` may say
  why: "Direct and As asked are the same road here", "the stops add only 300 m", "only two
  different ways here", "the way back shares some roads with the way out". Labels are unique;
  "Another way", "The long way" and "Other stops" name cards that differ in shape.

Response `{"alternatives": [RouteOption], "parsedRequest": RoutePreferences|null}`.

`RouteOption`:

```json
{
  "id": "uuid",
  "label": "Adventure",
  "distanceMeters": 31200,
  "estimatedDurationSeconds": 6900,
  "elevationGainMeters": 340, "elevationLossMeters": 335,
  "highestPointMeters": 120, "maxGradientPercent": 9.5, "averageClimbGradientPercent": 4.1,
  "longestClimb": {"startMeters": 12000, "lengthMeters": 1800, "gainMeters": 90, "averageGradientPercent": 5.0},
  "surface": {"paved": 0.7, "gravel": 0.25, "trail": 0.05, "unknown": 0.0},
  "cyclewayFraction": 0.55,
  "trafficExposure": 0.2,
  "newTerritoryFraction": 0.62,
  "questObjectiveCoverage": 1.0,
  "score": 0.81,
  "detailsMissing": false,
  "selfOverlap": 0.12,
  "pois": [RoutePOI],
  "coordinates": [[-0.04, 51.49], ...],
  "encodedPolyline": "...",
  "instructions": [Instruction],
  "elevationSamples": [{"distanceMeters": 0, "elevationMeters": 22}],
  "climbs": [Climb]
}
```

`detailsMissing` (0.9.2, default `false`): the engine's surface and road-class details could not be
had (Valhalla's `trace_attributes` failed, or the quest board's prefetch skipped them), so `surface`,
`cyclewayFraction` and `trafficExposure` are defaults, not measurements. `selfOverlap` (0.9.2,
optional): on a loop, the share of the way back that rides the way out (0..1); `null` one way, on a
quest's or rune's route, and from servers before 0.9.2. An older app ignores both.

`Instruction`:

```json
{"index": 0, "text": "Turn right onto Rotherhithe Street", "streetName": "Rotherhithe Street", "sign": "RIGHT", "distanceMeters": 180, "durationSeconds": 40, "coordinateIndex": 12, "latitude": 51.5, "longitude": -0.04}
```

`sign ∈ CONTINUE | SLIGHT_LEFT | LEFT | SHARP_LEFT | SLIGHT_RIGHT | RIGHT | SHARP_RIGHT | U_TURN | ROUNDABOUT | FINISH | WAYPOINT`.

`RoutePOI`:

```json
{"discoveryId": "uuid", "name": "The Crown", "category": "PUB", "latitude": 51.5, "longitude": -0.03,
 "routePositionMeters": 24600, "detourMeters": 600, "detourSeconds": 180, "estimatedArrivalSeconds": 5400,
 "relevance": 0.9, "requested": true}
```

`requested` marks a stop the rider asked for ("with about 5 pubs"): it was routed through as a
waypoint and is always listed, whatever its detour. The rest are places the route happens to pass.

### `POST /routes/{id}/reroute`

Off the route, mid-ride: one new route from where the rider is.

```json
{
  "origin": {"latitude": 51.5031, "longitude": -0.0612},
  "progressMeters": 2300,
  "completedObjectiveIds": ["uuid"],
  "visitedStopIds": ["uuid"]
}
```

→ `RouteOption`, labelled `Rerouted`. It runs from `origin`, through the quest objectives not yet done
(by the server's record or by `completedObjectiveIds`) and the requested stops still ahead of
`progressMeters` and not in `visitedStopIds`, to where route `{id}` ended: the start for a loop, the
destination otherwise. A loop with nothing left to visit is rejoined part-way round rather than cut
short. It is one engine request with no alternatives, no place import and no request reading, so it
answers in about a second; it never becomes a quest's `suggestedRouteId`. `502 ROUTE_GENERATION_FAILED`
when no way can be found, `404` for a route that is not the caller's.

- `GET /routes/{id}` → `RouteOption`
- `GET /routes/{id}/package` → `RoutePackage` (everything needed offline):

```json
{"route": RouteOption, "quest": Quest|null, "pois": [RoutePOI], "mapRegion": {"minLat":..,"minLon":..,"maxLat":..,"maxLon":..}, "generatedAt": "..."}
```

With `effort_combat` on, fetching the package of the route chosen to ride places one creature at a
real place beside its far half (from halfway to nine tenths of the way), once per route, unless one is
already waiting there. Fetch the world objects after the package to see it.

### `GET /routes/{id}/export?format=fit|gpx` (Garmin)

The route as a course for a Garmin Edge or watch (docs/GARMIN.md). `fit` (the default) is a FIT
course file, `application/vnd.ant.fit`: the line with its heights, a course point for each turn (named
for the street, at most 16 characters; a street changing its name is not a turn), each requested stop,
and each quest objective the phone can show that is not done and lies within 300 m of the line. A
hidden objective's place is never in the file. `gpx` is the same line as a track with the places as
waypoints and no turns. `Content-Disposition` names the file after the quest, else the route's label,
activity and day: `attachment; filename="Scenic ride 8 Oct.fit"`. `409 ROUTE_SEALED` for a sealed
quest's route while the quest is open; `404` for a route that is not the caller's.

---

## Rides

`Ride`:

```json
{
  "id": "uuid", "clientRideId": "uuid",
  "status": "RECORDING|UPLOADED|PROCESSING|PROCESSED|FLAGGED|DISCARDED",
  "startedAt": "...", "endedAt": null,
  "distanceMeters": 32400, "durationSeconds": 7480, "movingSeconds": 7000,
  "elevationGainMeters": 340, "activeCalories": 876,
  "averageSpeedMps": 4.3, "maxSpeedMps": 11.2,
  "questId": "uuid|null", "bikeId": "uuid|null", "routeId": "uuid|null",
  "visibility": "PRIVATE|FRIENDS|PUBLIC",
  "healthKitWorkoutId": null,
  "pointCount": 1800,
  "createdAt": "...",
  "loadout": {"version": 1, "characterClass": "EXPLORER", "overallLevel": 8, "classLevel": 6,
              "damagePct": {"GROUND": 0.3}, "runeThreshold": 0.22, "runeReachMeters": 1000,
              "coinPct": {}, "xpPct": {}},
  "quarryId": "uuid|null"
}
```

`loadout` (0.6.1) is the character sheet frozen when the ride was created; the
fight is judged against it (docs/COMBAT.md). `Character.sheet` carries the
same shape, for an outing started offline. `quarryId` is the world object the
outing was planned for.

- `POST /rides` `{"clientRideId": "uuid", "startedAt": "...", "localDate": "2026-10-05", "questId": null, "bikeId": null, "routeId": null, "quarryId": null, "title": null}` → `Ride`. `localDate` (0.7.3, optional) is the day the journey began on the phone's calendar: the day whose pledge it keeps. Duplicate `clientRideId` returns the existing ride (idempotent). `title` (≤120 chars) names a custom adventure — a ride planned from a free-text request rather than a quest; quest rides are named by the quest.
- `POST /rides/{id}/points` — batched during the ride when network allows (optional; the complete call may carry everything):

```json
{"points": [{"latitude": 51.49, "longitude": -0.04, "timestamp": "...", "altitudeMeters": 12.0, "horizontalAccuracyMeters": 8.0, "speedMps": 4.2, "heartRateBpm": 132}]}
```

- `POST /rides/{id}/exploration` `{"cellsVisited": ["89194ad1..."]}` batched; idempotent.
- `POST /rides/{id}/complete`:

```json
{
  "endedAt": "...", "distanceMeters": 32400, "durationSeconds": 7480, "movingSeconds": 7000,
  "elevationGainMeters": 340, "activeCalories": 876,
  "points": [...optional remaining points...],
  "cellsVisited": [...optional remaining cells...],
  "objectiveEvents": [{"objectiveId": "uuid", "occurredAt": "...", "latitude": 51.49, "longitude": -0.04, "note": null}],
  "healthKitWorkoutId": null
}
```

Returns `{"ride": Ride, "processing": "QUEUED"}`. Post-processing runs as a
background job (validation, exploration, XP). Poll:

- `GET /rides/{id}/summary` → 202 while processing, then `AdventureSummary`:

```json
{
  "ride": Ride,
  "quest": Quest|null,
  "questCompletion": QuestCompletion|null,
  "xpAwarded": 420,
  "xpBreakdown": [...],
  "newCells": 34, "newTerritoryMeters": 12600, "newRoadsMeters": 9800,
  "discoveries": [DiscoverySummary],
  "levelUps": [...], "abilitiesUnlocked": [...], "titlesUnlocked": ["Early Riser"],
  "acAwarded": 96, "acBreakdown": [{"kind": "RIDE_DISTANCE", "ac": 16, "detail": {...}}], "walletBalance": 410,
  "worldObjects": {
    "claimed": [{"id": "uuid", "kind": "COLLECTABLE", "name": "Raido (Old Runes)", "tier": 1, "rewardAC": 10, "method": "PASS",
                 "setId": "RUNES", "piece": "Raido", "setName": "Old Runes", "setSize": 6, "setOwned": 3}],
    "missed": [{"id": "uuid", "kind": "MONSTER", "name": "Fen Troll", "reason": "UNBEATEN", "expiresAt": "...",
                "attempt": {"method": "PACE", "paceSecPerKm": 138.2, "targetSecPerKm": 130.0, "windowMeters": 1000.0, "progress": 0.941}}],
    "setsCompleted": [{"id": "COINS", "name": "Milled Coins", "bonusAC": 50}]
  },
  "streak": {"days": 6, "longest": 9, "extended": true, "milestone": null, "bonusAC": 30},
  "flags": []
}
```

What a ride pays:

- **XP** (`xpBreakdown[].source`): `QUEST_COMPLETED`, `STORY_QUEST_COMPLETED`, `STORY_ARC_COMPLETED`,
  `QUEST_OBJECTIVE_COMPLETED`, `NEW_AREA_EXPLORED`, `NEW_ROAD_EXPLORED`, `DISCOVERY_FOUND`,
  `LONG_DISTANCE_ADVENTURE`, `CLIMB_COMPLETED`, `CHEST_OPENED`, `COLLECTABLE_FOUND`, `MONSTER_BEATEN`
  (a bounty half as much again), `SET_COMPLETED`, `KNOWN_GROUND`, `CLASS_BONUS`. `KNOWN_GROUND` is the
  distance not on new roads: 2 XP a kilometre for a ride, more on foot, from 1 km, capped at 60. A ride on
  roads already ridden is never worth nothing, and a new kilometre is always worth ten times a known one.
- **Coins** (`acBreakdown[].kind`): `RIDE_DISTANCE` at the activity's own rate (ride 2, run 5, walk 4 a
  kilometre), `NEW_CELLS`, `QUEST_COMPLETED`, `CHEST_OPENED`, `COLLECTABLE`, `MONSTER_SLAIN`, `BOUNTY`,
  `STREAK`, `SET_COMPLETED` (the piece that completes a set), `STORY_ARC` (the last step of an arc).
- `missed[].attempt` is the nearest of the monster's ways to being satisfied: for `PACE` the pace given
  and wanted, for `CLIMB` `gainMeters` and `targetGainMeters`, for `EXPLORE` `cells` and `targetCells`.
  `progress` is 1 at the target. A note not written or a shape not drawn has no attempt.
- `questCompletion.storyProgress`, for a quest that is a step of an arc:
  `{"arcSlug", "arcTitle", "stepTitle", "stepsDone", "stepsTotal", "arcCompleted", "nextTitle", "reward"}`.
  On the last step `reward` is `{"title", "ac"}`: the title is set on the character and listed in
  `titlesUnlocked`, the purse is the `STORY_ARC` coin line. A title earned this way is kept until a
  level brings a new one. Since 0.6.2 the ending is paid once per arc (`story.settle_arc`), on a
  ride, by a chest opened by hand, or by `POST /quests/{id}/complete`, and `reward` is null on
  any later completion of the same arc.
- `entry` (0.6.2): two to five sentences about the outing, composed from its facts by seed
  (`app/chronicle/compose.py`); null for an outing under 300 m.
- `weekNotice` (0.6.2): the week's notice when this outing met it and paid it; null otherwise.
- `codexFirsts` (0.6.2): `[{"speciesId", "name", "metAs"}]`, creatures seen off or loosened for
  the first time on this outing, for the reckoning's codex stamp.
- `pledge` and `letters` (0.7.3): a pledge this journey kept (absent otherwise; a missed pledge is
  never mentioned) and the letters it found again. See **Between rides**.
- `legend`, `lair`, `treasureFound` and `legendWoke` (0.8.0). See **Legends, lairs and treasure**.
- `alsoFinished` (0.9.2, flag `ride_anywhere`): `{"id", "title"}` of a quest the rider had taken that
  a journey with no quest of its own finished on the way ("Also finished: Ten miles out"); absent
  otherwise. Such a journey (`questId` null, a Ride anywhere or a planned ride with no quest) is
  judged against the rider's quests that were taken before it started, are for the same activity,
  are not sealed or a party's, and have no objective that needs a planned route (`INSCRIBE_RUNE`,
  `COMPLETE_ROUTE`). What the trace meets is marked done on each of them, as on a quest ride; the
  first (oldest taken) with every required objective done is finished through the usual
  `ACCEPTED → ACTIVE → COMPLETED` and paid as a quest ride (`questCompletion`, the `QUEST_COMPLETED`
  XP and coin lines). At most one a journey: the others keep their progress and finish on the next.
  `quest` and `ride.questId` stay null, so the journey is still a free one in the Journal. An app
  from before 0.9.2 ignores `alsoFinished` and shows no quest card (it needs `quest`).

- `GET /rides` paginated, newest first. `GET /rides/{id}`. `GET /rides/{id}/geometry` → `{"coordinates": [...], "encodedPolyline": "..."}`.
- `PATCH /rides/{id}` `{"visibility": "FRIENDS", "title": "...", "notes": "..."}`
- `DELETE /rides/{id}` — discards the ride; it leaves the journal and the stats (XP already awarded stays)
- `RideOut` carries where its Strava upload stands: `stravaUploadStatus` (`QUEUED` /
  `UPLOADED` / `FAILED` / null when never sent), `stravaActivityId` (set once Strava has
  made the activity; `UPLOADED` without one means Strava has the file and is still
  processing it) and `stravaError` (Strava's own message when it failed). A rider whose
  `stravaUploadMode` is `AUTO` and who is connected has the ride uploaded right after it
  is processed; `ASK` is asked in the app on the ride summary; `POST
  /integrations/strava/upload/{ride_id}` sends or re-sends it either way.

---

## Discoveries

`DiscoverySummary`:

```json
{"id": "uuid", "name": "Greenwich Foot Tunnel", "category": "LANDMARK", "latitude": 51.48, "longitude": -0.01,
 "source": "OSM|CURATED|USER", "discoveredByUser": true, "discoveredAt": "..."}
```

`category ∈ NATURE | HISTORICAL | CULTURAL | FOOD | PUB | CAFE | VIEWPOINT | CYCLING | LANDMARK | TRAIL | CUSTOM`.

- `GET /discoveries?latitude&longitude&radiusMeters&category` → paginated
- `GET /discoveries/{id}` → `Discovery` (summary + `description`, `osmId`, `userDiscovery`)
- `PUT /discoveries/{id}/user` `{"note": "...", "rating": 4, "tags": ["coffee"], "photoIds": []}` → `UserDiscovery`
- `GET /discoveries/mine` → paginated `UserDiscovery`

---

## Journal

- `GET /journal/adventures` → paginated `AdventureEntry` (`{ride, quest, xpAwarded, discoveries, newTerritoryMeters, photos, notes, entry}`); `entry` (0.6.2) is the outing's written lines, null before 0.6.2
- `GET /journal/stats` → same shape as `/world/exploration/stats` plus secondary speed stats.
- `GET /journal/atlas?year` (0.9.0) → every trace, the calendar and the year; see [The parish](#the-parish-090).

---

## Social

- `GET /friends` → `[FriendSummary]`
- `GET /friends/requests` → `{"incoming": [...], "outgoing": [...]}`
- `POST /friends/requests` `{"userId": "uuid"}`
- `POST /friends/requests/{id}/accept`, `POST /friends/requests/{id}/decline`
- `DELETE /friends/{userId}`
- `POST /friends/{userId}/block` → 204; `DELETE /friends/{userId}/block` → 204 takes it back (0.16.0), and only
  one's own; `GET /friends/blocked` → `[FriendSummary]`, those the caller has blocked
- `GET /feed` → paginated `[FeedEvent]` (`FRIEND_QUEST_COMPLETED | FRIEND_DISCOVERY | FRIEND_LEVEL_UP | FRIEND_NEW_REGION`)

Parties:

- `POST /parties` `{"questId": "uuid", "memberIds": ["uuid"]}` → `Party`
- `GET /parties`, `GET /parties/{id}`
- `POST /parties/{id}/invite` `{"userId": "uuid"}`; `POST /parties/{id}/accept`; `POST /parties/{id}/leave`
- `POST /parties/{id}/ready`, `POST /parties/{id}/start`, `POST /parties/{id}/cancel`

`Party.status ∈ FORMING | READY | ACTIVE | COMPLETED | CANCELLED`.

---

## Integrations

- `GET /integrations/strava` → `{"connected": false, "athleteName": null, "uploadMode": "NEVER|ASK|AUTO"}`
- `GET /integrations/strava/authorize` → `{"url": "https://www.strava.com/oauth/authorize?..."}`
- `POST /integrations/strava/callback` `{"code": "..."}`
- `DELETE /integrations/strava`
- `POST /integrations/strava/upload/{rideId}` → `{"status": "QUEUED"}`
- `GET /rides/{id}/export?format=gpx|tcx|fit` → file of the fixes processing kept, with the journey's own sport. `fit` is a FIT activity (`application/vnd.ant.fit`) to import into Garmin Connect by hand; `409 NO_TRACK` when nothing was kept. `Content-Disposition` names it after the title, else `Ride 8 Oct 2026.fit`

---

## Devices & notifications

- `PUT /devices` `{"token": "apns", "platform": "IOS|WATCHOS", "environment": "SANDBOX|PRODUCTION"}`
- `DELETE /devices/{token}`

## Meta

- `GET /health` → `{"status": "ok", "version": "..."}`: the process is up.
- `GET /ready` → the same once the database has answered too (0.16.0).
- `GET /config` → `{"featureFlags": {...}, "h3Resolution": 9, "levels": {"max": 50, "maxClass": 50}, "environment": "development", "combat": {...}, "letterMinAgeDays": 90}`. 0.7.3 adds the flags `pledge` (on where `ENVIRONMENT=development`, off elsewhere) and `parchment_map` (off: the World tab's parchment map style), and `letterMinAgeDays`. `combat` (0.6.1) holds the fight's constants from `world_objects.json`; see `docs/COMBAT.md`. Flags added since 0.6.0: `codex` (on), `effort_combat` (off until ridden), `ink_fog` (0.7.0, off: the World tab's fog as one ink wash with a frontier chevron; the Journal's map card draws the wash regardless). 0.9.0 adds `place_lore` (off: Wikidata's line on a place). 0.9.2 adds `route_shapes` (on: Plan a ride's cards differ in shape and "to X and back" is a loop; see `docs/ROUTING.md`). An objective event may carry `note` (0.7.0): the note written for a `WRITE_NOTE` or an Ansuz `INSCRIBE_RUNE`, which the server judges by.
