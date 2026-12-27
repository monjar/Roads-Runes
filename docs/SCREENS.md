# Screens

Since 0.14.0 the app is on trial in several looks and every screen was laid out again
([SKINS.md](SKINS.md)). The pictures below are from 0.11.0 and will be taken again once one look is chosen.

## As built (0.11.0)

Captured on the iPhone 17 Pro simulator (iOS 26.5) on 2026-10-19 against the
local backend: a new Explorer in Rotherhithe, from choosing a class through a
quest's route, a short simulated ride and its reckoning, to the Journal. World,
Quests, Quest detail and Character were taken again on 2026-12-25 for 0.11.0.
They live in `docs/screenshots/app/` at half the device resolution.

| Choose your class | World | Quests | Quest detail |
|---|---|---|---|
| ![Choose your class](screenshots/app/01-choose-class.png) | ![World](screenshots/app/02-world.png) | ![Quests](screenshots/app/03-quests.png) | ![Quest detail](screenshots/app/04-quest-detail.png) |
| The name, then the four trades; any class can take any quest. | Ride anywhere beside Plan a ride, place shortcuts, and quests, chests and creatures on the map; Next up and the streak above the tabs. | The quest in hand with its one Start button, a story step, up to three new quests, each in one sentence with its distance and coins. The rest is under More. | The route through its stops, what the quest asks, how far, how long and what it pays, then Start quest. The story is a tap away. |

| Quest route | On the ride | Journey's end | Journal |
|---|---|---|---|
| ![Quest route](screenshots/app/05-quest-route.png) | ![Navigation](screenshots/app/06-navigation.png) | ![Journey's end](screenshots/app/07-journeys-end.png) | ![Journal](screenshots/app/08-journal.png) |
| The planner opened on the quest's own route: why this route, surface and climbing, the map and the elevation, Start ride. | The instruction card, the quest's goal and progress, the Watch pill, and distance, new ground and time in the stats pill. | The reckoning part-way through: districts, the codex, the written entry, places and new ground, Share card and Save for Garmin. | The month in exploration terms, letters, and the journey's entry with its XP. |

| Character | Ride anywhere | Reporting a problem | The report |
|---|---|---|---|
| ![Character](screenshots/app/09-character.png) | ![Ride anywhere](screenshots/app/10-ride-anywhere.png) | ![The Snitch tab](screenshots/app/11-qa-tab.png) | ![The report sheet](screenshots/app/12-qa-report.png) |
| Class, title and one level bar, then a row for each thing: skills, runes, gear, the stall, titles and deeds, and the rider's own profile and friends. | The card Ride anywhere opens: no route, and everything on the way counts. | Test builds only (Snitch, `docs/QA.md`): the terracotta tab on the right edge, and the card a new install shows once. | Pulled left, the tab opens the sheet: Bug, Idea or Other, what happened, the screenshot and the last seconds of video. |

The Watch has not been captured yet; its screens below are still the design
renders.

## As designed

The images below are renders of the app screens as designed in the Claude
Design project *Cycling Companion* (`docs/design/`), drawn with the same
tokens, fonts and layout the SwiftUI code uses. They are HTML/CSS renders
with synthetic ink maps, not device captures; regenerate them with
`node docs/screenshots/render.js` (see the header of that file).

Each screen names the design option it implements (turn 2 of the design
file: `9a`, `10a`, …), so the design canvas and the code can be compared.

### Design system in one paragraph

Cream ground, surface cards and pills. Terracotta is reserved for *the*
route and the one primary action on a screen; sage is the calm second
voice ("you are here", success, the Explorer). Class colour touches
emblems, quest markers and XP bars only. Caprasimo is the companion voice
(screen titles, quest and route names, primary buttons); Figtree carries
body copy and every number a rider reads while moving. Shape carries
meaning before colour: quest waypoints are diamonds, riders are circles,
friends are initials, mysteries are dashed `?` circles. Speed appears
nowhere on a primary surface.

### iPhone

| Choose your class (11a) | World (9a) | Quests |
|---|---|---|
| ![Choose class](screenshots/01-onboarding-class.png) | ![World](screenshots/02-world.png) | ![Quests](screenshots/03-quests.png) |
| Four heraldic cards, each with its fantasy in one line and how it plays. Any class can take any quest; the others are visible but locked behind feature flags. | The home is a map used like any maps app: a search pill (the rider's emblem and level at its end), place shortcuts (Cafés, Pubs, Parks…), tap a labelled place or long-press to drop a pin, then "Ride here". Fog of war and discoveries stay on the map; quests live on the Quests tab. | The current quest as the big ink card, then nearby adventures as rows with class tiles. |

| Quest detail (10a) | Three ways to ride it (2a) | Navigation (12a) |
|---|---|---|
| ![Quest detail](screenshots/04-quest-detail.png) | ![Routes](screenshots/05-routes.png) | ![Navigation](screenshots/06-navigation.png) |
| Map-led: the quest's fixed route drawn through numbered diamonds, the story in one paragraph, objectives as a checklist, journey facts (from the route) and the suitability line before Begin. Begin opens the planner on that route; "Tweak the route" reveals the request, distance and bike controls. | Stacked cards on one map; each leads with why this route; a surface strip and climbing make differences readable without the map. Never "Route 1/2/3". | Instruction card on cream, the quest as a quieter ink line with distance to the objective replacing speed in the stats pill. |

| Objective complete (12b) | Adventure complete (13b) | Journal (14a) |
|---|---|---|
| ![Objective complete](screenshots/10-objective-complete.png) | ![Adventure complete](screenshots/07-adventure-complete.png) | ![Journal](screenshots/08-journal.png) |
| A sage card replaces the instruction for a few seconds with the rising-triplet haptic, then navigation returns. No tap required. | The reckoning: the ride's line draws on the map, then what it earned arrives a part at a time (XP counting up as the level fills, each line of the breakdown, the coins, a level gained as its own card, what was taken and what got away, the quest's last word). One tap shows it all; cycling stats stay one quiet line (§40). Before it, while the server counts, a holding screen of what the phone itself knows. Any ride's reckoning opens again from the Journal. | The month in exploration terms, then completed quests as entries. Statistics is a tab, not the headline (§41–42). |

| Character (11b) | Friends (15b) |
|---|---|
| ![Character](screenshots/09-character.png) | ![Friends](screenshots/11-friends.png) |
| Heraldic mark, class level and XP, abilities as pills, and beneath it a clearly separate Cycling Profile that keeps rides suitable. | The light feed: "look where people went". Exact locations are never shared. |

### Apple Watch (7a, 16a)

| Navigation (§44) | Quest (§45) | Ride (§46) | Objective complete (§47) | Always-On (§48) |
|---|---|---|---|---|
| ![Watch navigation](screenshots/w1-watch-navigation.png) | ![Watch quest](screenshots/w2-watch-quest.png) | ![Watch stats](screenshots/w3-watch-stats.png) | ![Watch objective](screenshots/w4-watch-objective-complete.png) | ![Watch always-on](screenshots/w5-watch-always-on.png) |
| Terracotta arrow, huge distance, direction word, street. | Sage diamond, the objective, the distance to it. | Distance first; time, climb, new territory in sage; speed demoted. | Full sage takeover, rising triplet, returns to the arrow. | No seconds, thinner weights, 1 Hz. |

## What a ride says (0.5)

A ride is ridden with the phone in a pocket, so what happens on it is said, not only shown. One stream
of events (`RideEvent`, in `RoadsAndRunesCore`) feeds the chimes, the voice, the Watch and a line on screen.

| Event | Chime | Said (voice on) | On screen |
|---|---|---|---|
| The start | — | "Two chests and the Bog Wraith on this route." | the same, as a pill |
| Something in sight | two soft notes | "Bog Wraith, 200 metres. It wants a fast kilometre." | the encounter banner |
| A chest, a piece, a monster beaten | knocks and a bell / two bright notes / a rising four | "Chest opened. 25 coins." · "Raido. Old Runes, 3 of 6." · "Bog Wraith beaten. 60 coins." | the claim toast |
| A monster left behind unbeaten | two falling notes | "Bog Wraith got away." | a pill |
| An objective | two notes; a fanfare for the last | "Objective done. One left." · "Quest complete. Head home." | the objective card |
| A turn, a little before it and at it (0.16.0) | a rising pair for a right, a falling pair for a left | "Left in 150 metres." · "Turn left." | the turn card |
| New ground | the next note up a scale, for each new cell | — | the new-territory figure |
| A place not found before | one long note | "New place: Nunhead Reservoir." | a pill |
| Halfway, the last kilometre, arriving | two notes; a rising five | "Halfway." · "One kilometre to go." · "You are there." | a pill; the progress line |
| A hill, and its top | two low notes | "A hill ahead: 600 m." · "That was the worst of it." | a pill |
| Off the route, a new route | two low buzzes; two rising notes | "New route." | the off-route card; a pill |

- The setting is Off / Chimes / Chimes and voice (Settings → Sound on a ride); chimes to begin with. The
  chimes are synthesised from their notes, so there are no sound files. They mix with music; the voice
  turns it down for as long as a line takes. Both play with the phone on silent.
- Spoken lines are spaced (`RideAnnouncer`): the weightier first, and a line that has waited too long to
  be true is dropped rather than said late.
- Nothing here needs reading or a tap while moving, and nothing is said about speed against anyone.
- The ride screen shows how far is left with a line of progress, and draws the chests and monsters still
  to be had. The Watch taps the wrist for a turn (as it comes up, and when it is here: once for a right,
  twice for a left), shows "+60 AC" and a piece's set on the overlay, and new ground and distance to go
  on the ride page.

## Product states carried into the code (8a–8g)

- GPS weak: an ink status pill under the instruction card; directions continue.
- Watch disconnected / reconnecting / off: the sage "Watch · navigating" pill changes its dot.
- Off route (4c): the instruction card changes voice, not colour alone; one haptic, no dialog.
- Paused (8d): the stats pill becomes the paused card; Resume is the big sage pill, End sits beside it.
- Route cannot be generated (8f): the planner shows the server's message and keeps the request editable.
- Your own adventure (1a without a quest): the terracotta **Plan a ride** button on the World, or the dashed card under More on the Quests tab, opens the planner with no quest; "Ride here" on a place opens it with that destination (A → B, no distance slider). The ride is named from the request or "Ride to <place>", and the Journal and summary show that name instead of "Free ride".
- Simpler quests (0.11.0), where the app now differs from the designs below: a quest is headed by its sentence, with its title as a small line above and its story behind **Read story**; one **Start quest** rides the route shown, and **Change route** opens the Pathfinder. Character has one level bar, and Skills and the riding profile have pages of their own. The World shows quests, chests and creatures until **Show everything** is on, in the map's layers or its legend.
- Ride anywhere (0.9.2, flag `ride_anywhere`): on the World tab, a cream pill with a terracotta edge, **Ride anywhere** (Run / Walk anywhere for the rider's activity), sits to the left of the terracotta **Plan a ride**. It opens a small card (the quick-start sheet at 300 pt): the button's name as the title, "No route. Every chest, creature and place on the way counts.", and **Start ride**. The same card opens from Siri ("Ride anywhere with Roads & Runes") and from `roadsandrunes://quickstart?kind=roam`. The ride screen is the free-ride screen ("Free ride", "Every new road counts.") with the world drawn round the rider and refreshed as they go. Journey's end adds "Also finished: <quest>" with a scroll mark when the journey met an accepted quest's goal.
- A journey left standing (0.9.2): after 20 minutes without moving 50 m, an ink card under the top card asks "Still out? End ride or keep going." with **End ride** (terracotta) and **Keep going** (cream); again at an hour. Moving takes it away. A Ride anywhere left two hours ends itself at the last time it moved.
- Garmin (`docs/GARMIN.md`, step 2): **Send to Garmin** under the chosen route in the planner and on a quick start's route card (never for a sealed quest's route, never mid-ride), and **Save for Garmin** beside Share card on Journey's end and on a journey's page in the Journal. Each opens one small sheet that downloads the FIT file with the rider's token, gives the steps into Garmin Connect, then offers Share file. The Journal's **Export GPX** opens the same sheet for a GPX file, so other apps get the file itself, not a link they can't open.
