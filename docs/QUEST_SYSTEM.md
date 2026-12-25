# Quest system

| Quest list | Quest detail | Completion |
|---|---|---|
| ![](screenshots/03-quests.png) | ![](screenshots/04-quest-detail.png) | ![](screenshots/07-adventure-complete.png) |

## Objects

* **Template** (`backend/app/quests/config/templates.json`) – class, type,
  minimum class level, weight, objective rules and objective specs, narrative
  variants, and `summary`, the sentence the quest is told in.
* **QuestInstance** – a template instantiated for one user, with concrete
  objectives, difficulty, XP, expiry (14 days, or when the chest or monster it
  points at expires) and a status. Its origin is where the player last was when
  its route was drawn: a quest starts where the player is, so the origin, the
  route and any RETURN_TO_START move with them (`GET /quests/{id}/route` with a
  position). The targets stay where they are; a quest whose targets are out of
  reach from where the player now is, or whose world object has gone, is retired
  when the board is next loaded.
* **QuestObjective** – typed objective with location/radius, target metres,
  target cells, target elevation, progress and `provisional` flag.
* **StoryArc / StoryQuest** – authored chains, loaded from
  `app/quests/config/story_arcs.json` and on in the deployed flags (see "Story
  arcs" below).

## Ways to ride it (2026-10-19)

A quest is not always a loop. Its page offers its ways (`GET /quests/{id}/ways`,
`app/routing/quest_ways.py`): Loop, One way (ending at the furthest objective,
unless coming home is required), Quiet roads, New ground and The long way. Each
is planned once from the quest's origin. One that comes back as the same road
as another is left out, and the page says why. The rider's pick becomes the
quest's route (`POST /quests/{id}/way`). The board's distance, the planner and
the Watch's "Start quest" then follow it.

Rewards stay the quest's own. The long way and new ground add a small bonus,
paid only when the journey did what the way promised (`ways.json`).

## How it is told and started (0.11.0)

A quest is one plain sentence, how far it is and what it pays: "Ride to the water
at Connaught Passage · 29.7 km · 57 coins". The sentence is `narrative.summary`,
written with the template (`summary` in `templates.json`); a quest from before
0.11.0 is told by its first required objective. The title is a small line above,
and the story is read behind a tap.

There is one button, **Start quest**. It takes the quest up if it is new and rides
the route on its page. **Change route** opens the Pathfinder on that route.

The Quests tab (`QuestBoard` in RoadsAndRunesCore) shows the quest in hand, up to
three new ones and one story step, each quest once. The rest is under **More**.

## State machine

```
AVAILABLE → ACCEPTED → ACTIVE → COMPLETED
    │           │         ├──→ ABANDONED
    │           ├──→ ABANDONED
    ├──→ EXPIRED (also from ACCEPTED)
    └──────────────────── ACTIVE → FAILED
```

`assert_transition` raises `QUEST_INVALID_TRANSITION` (HTTP 409) for anything
else. AVAILABLE → COMPLETED is impossible outside `admin_override`.

Starting a quest demotes any other ACTIVE quest to ACCEPTED: one active quest
keeps navigation and the Watch screen unambiguous.

## Generation

Inputs (`GenerationContext`): origin, class and levels, rider profile
(comfortable distance/elevation, gravel comfort), bike capabilities, explored
and visited H3 cells, recently completed templates, nearby POIs (radius grows
with the Trail Sense ability), unlocked templates from abilities, seed.

Stage 1 (`generator.py`, deterministic):

1. Filter templates by class, level and ability unlocks, and weight them.
   Another class's template marked `"open": true` is lent to everyone, a little
   less often. **Nothing comes back too soon** (0.11.0): a kind rests 14 days and a
   place 30, counted from when the quest was offered, finished or not. If fewer than
   two are left for the board, the longest-rested come back first. **A template the rider
   already has open is never dealt again**: a board holds one quest per
   template, and asking for more than there are templates returns fewer, then
   none. (It used to fall back to generating without that exclusion "rather
   than returning nothing", and a rider who had been offered everything got
   the whole board again, a street apart. A board opened with a location also
   tidies any such repeats an older server left — the nearer copy stays.)
2. For each pick, `instantiate()` resolves rules:
   * `distanceKm` / `newTerritoryKm` / `elevationMeters` ranges scaled by
     the rider's comfortable distance, and never past 1.5× of it;
   * `poiCategory` (+ `poiTagAny`, `requireUnexplored`, `requiresGravel`) →
     choose a POI in the distance band; missing POI → template skipped;
   * `regionCount` → unexplored cells at random bearings/distances, or
     frontier cells (unexplored cells bordering explored ones) when
     `frontier` is set, or — with `regionLayout: "line"` — all on one bearing
     from the rider, nearest first, so a quest that calls itself a line is
     one (The Ley Line used to be a triangle across the city, 50 km for a
     template whose narrative promised "one straight idea").
3. Objectives get coordinates (POI, cell centre with a 250 m radius, or the
   origin for RETURN_TO_START) and targets.
4. Difficulty, XP and coins come from the distance as a share of what is
   comfortable (`quests/pay.py`): farther pays more, and a steep quest a little
   more again.
5. A second pass re-rolls region templates with new seeds if sparse POI data
   left fewer than the requested count.
6. The board is the class's and everyone's: one class quest and one open
   quest, judged against everything the rider has open, not the batch alone —
   a second batch in the same town owes the board nothing it already has.

Stage 2 (`narrative.py`): if `llm_narrative` is on, Claude rewrites title,
hook and completion text from the facts. Objectives and coordinates are never
touched. Any failure falls back to the template narrative.

Then the board draws each quest's route, and the route has the last word
(`settle_quest_routes`, `fit_goals`): the distance and pay become the route's, a goal
larger than its route can give comes down to it, in every sentence that says it, and a
quest whose road turned out 1.8 times too long is swapped before it is seen.

After persisting, target cells/POIs are marked `DISCOVERED` on the user's map
so the fog shows where to go.

## Story arcs

The generated board is a different three quests every time and goes nowhere. An
arc is the other thing: a fixed order of steps, authored in
`app/quests/config/story_arcs.json`, where riding one is what opens the next.

A step names a **template**, not a place. Where it actually sends the rider is
generated from their own position, profile and explored ground like any other
quest — only the title and description are written, so an arc reads the same in
London and in Lisbon and still sends each rider somewhere real near them.
Authored text may name what the generator found (`{poiName}`); text naming
something the template does not produce is used as written rather than dropped.

Rules the code keeps:

* **One step at a time on each track.** A chain read three-at-once is not a
  chain. Since 0.6.2 there are two tracks: `MAIN`, the campaign (Act I, "The
  Board": First Light, What Settles, The Rune at the Crossing, each chapter
  waiting for the one before through `after`), and `SIDE`, the trade's own arc.
  Each has one live step at most.
* **Progress is derived, never stored.** A step is done when a quest carrying its
  id is COMPLETED — there is no second source of truth to drift.
* **A class arc is that class's**, measured against their *class* level; an open
  arc is anyone's, measured against their *overall* level.
* **Steps never expire.** The generated board turns over every fortnight; an arc
  waits for the rider.
* **A step is not a duplicate.** `retire_duplicates` keeps one quest per template
  and skips story steps: two arcs may be built on the same template, and the step
  is the one quest that is *supposed* to be on the board.
* **A waiting step does not cost the board its template.** Generation excludes
  templates the rider already has open; story steps are left out of that set, or a
  step waiting a month would retire its template from the ordinary board for a
  month.
* **A stalled arc does not stall the others.** "Somewhere to Look From" needs high
  ground and a flat city has none, so `story.due()` returns the next step of
  *every* unlocked arc and `offer()` takes the first that can actually be built
  here. The waiting one comes back the day the rider is somewhere it works, and
  until then shows as WAITING with the reason its template gives
  (`waitingReason`, kept on `characters.story_waiting`).
* **A finale places its old one.** A template with an `elder` rule (the end of
  The Rune at the Crossing) places a named elder bound to the step (tier 3, 400
  hold, wanting Raido without needing it, 1.5 to 4 km out), and a thing a live
  step points at does not leave while the step is open.
* **An arc has an ending, paid once.** Each arc names a `reward` (a title and a
  purse). `story.settle_arc` pays it on whichever path finished the last step (a
  ride, a chest opened by hand, the complete button), keyed by arc: the title
  through `award_title`, the purse as a `STORY_ARC` coin line outside the
  per-ride cap, and a `STORY_ARC_COMPLETED` XP line. Every completed step
  says where it leaves the arc (`questCompletion.storyProgress`: steps done, the
  next step's title, or that the arc is finished).

`GET /quests/story` returns every arc — locked ones included, because what is
coming is the reason to come back — each step marked COMPLETED, OPEN (on the
board now), READY (next up), WAITING or LOCKED. All of it is behind the
`story_quests` feature flag.

Act II, "Five More Cuts" (0.7.0), is five chapters after The Rune at the
Crossing, one per rune (Kenaz, Ansuz, Wunjo, Sowilo, Dagaz), each learn,
fetch, prove and cut: an old place, a `CARRY`, something seen off, and an
`INSCRIBE_RUNE` in the rune's road form (a note for Ansuz, a stop for
Wunjo). Finishing a chapter teaches its rune (`reward.rune`, held at rank I).
A step may remember something (`flag`, set when its quest is finished with
every optional objective done too) and a later step may read it
(`variants`, by `ifFlag`): the second chapter's fetch is posted "for whoever
came home the other way". Nothing is ever locked out.

Every notice says who posted it (`narrative.poster`, a cast member and one of
their lines, by seed) and has an authored `completion` line; a story step's
comes from the arc file, a generated quest's from its template. Story-only
templates (`storyOnly`) are dealt by their arc and never on the board.

## Progress and completion

* The client reports objective events (`POST /quests/{id}/progress`) as it
  observes them; the server marks them `provisional`.
* Post-ride processing re-evaluates every objective from the validated trace:
  visit objectives need a point within 1.25× radius (or a target cell in the
  trace), distance/elevation/new-roads objectives compare against computed
  metrics, RETURN_TO_START needs the last point near the first after ≥ 1 km,
  photo/note objectives require a client event at the location.
* Provisional completions the trace does not support are reverted.
* When all required objectives are complete the quest becomes COMPLETED and
  the reward service grants XP (`QUEST_COMPLETED` with difficulty modifier,
  objective XP, exploration, discoveries, class bonus, capped per ride).
* `POST /quests/{id}/complete` is an explicit path for the client after
  processing; it refuses while the ride is still processing.

## Safety rules

Objectives never require interaction while moving. Photo/note objectives carry
`extra.safety = "Stop safely before completing this objective."` and the
client only enables them when stationary. POIs must be `cycling_accessible`.
Regions are cell centres with a generous radius so the rider never has to hit
an exact point.

## Adding a template

Add an entry to `templates.json` with an existing objective type set; unit
tests assert every objective type is known. Keep `minLevel` honest and add a
narrative variant or two, and a plain `summary`. If the template needs new rules, extend
`instantiate()` and the post-ride `evaluate_objectives()` together.
