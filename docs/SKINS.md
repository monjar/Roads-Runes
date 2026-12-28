# Skins

The app can wear four designs, so that people trying it can say which one they like.
**This is a trial.** The switch shows only in builds made with the testers' tools
(`RR_TESTER_TOOLS`, [QA.md](QA.md#the-testers-tools)), and never in an app from the App Store.
Without it the app always wears **Tabletop**, the look picked for the store on 28 December 2026, even on a
phone where a test build was set to another. A test build starts in it too, until its tester picks. The name is in
`Skin.house` and `WatchLook.house`.

| Skin | What it is |
|---|---|
| **Today** | The cream paper and ink the app has always had, tidied up: one icon set, plainer rows, one main button on a screen. |
| **Lanternlight** | A night ride. Deep violet, amber light, blackletter titles. It has a day as well: Night, Day, or As my phone. |
| **Tabletop** | A board game. A blue table, white cards with a hard edge, thick hex tiles, playing pieces, a leaning map. |
| **Clear** | A white page, black words, large numbers. One bright colour, for the button that starts a ride and for the ride itself. |

Change it in **Character → Settings → App look**. The screen changes where it stands and the
choice is kept. For tests and pictures there are launch arguments, which win over the choice:
`-skin today|lanternlight|tabletop|clear` and `-lanternHours night|day|phone`.

Each skin draws its own fog over unexplored ground on the World map. With the server's `ink_fog`
flag on, everybody has it. With the flag off only test builds draw it, with **Show the fog** in the
map key to turn it off.

The Watch wears the phone's look (below). The widgets, the Live Activity and the Watch's
complication keep Today's while this is a trial.

## How it is built

Every screen is laid out once. A skin changes what the layout is made of.

- **`Components/Skin.swift`**: the four skins, the choice that is worn (`SkinStore`) and their
  colours (`SkinPalette`). `Theme.Colors`, `Theme.Typography` and `Theme.Radius` read the worn
  skin each time they are asked, and SwiftUI redraws what read them.
- **`Components/SkinKit.swift`**: the pieces that change shape: cards, buttons, rows, grid tiles,
  numbers, the page behind it all. `HeroPage` and `InnerPage` are the two kinds of page.
- **`Services/Maps/SkinMap.swift`**: the colours of what is drawn on the map, and what covers
  ground not explored yet: hatching, clouds, hexes, or plain grey.
- **`Services/Maps/HexBoard.swift`**: Tabletop's raised tiles, below.
- **`Resources/MapStyles/skin-*.json`**: one map per skin, written by `ios/Tools/skin_maps.py`
  from the parchment map. Change a colour in the script, not in the files.

Tabletop's page is blue with white words and its cards are white with navy ones. A colour there
has two values, and `.onCard()` says which one a view stands on. `.panel`, `.card`, `.rowGroup`
and `.floating` say it already. A card drawn by hand has to call it, or its words are white on white.

### Tabletop's raised tiles

On the World map every tile is a thick piece. Explored ground stands tallest, with the map as
its top and wooden sides; tiles not explored yet are lower and blue, with only a thin seam between one tile and the next.

MapLibre can raise things above its map but cannot dig into it, so the map itself is the top of the
tallest tiles, and whatever is lower is drawn where it would be seen: moved toward the viewer, and
cut off where taller ground hides it. `HexBoard` works the shapes out from the H3 cells and the
way the map is turned and tilted. They are flat fills in real places, so panning and zooming cost nothing; a
new board is made, off the main thread, only when the map leaves the old one, is turned or is tilted.

The map starts leaning back 28°. Two fingers dragged up or down tilt it, from flat to 60°, and the
angle it is left at is remembered.

Further out than zoom 12, and with too many tiles to be worth it, the flat hex pattern is drawn
instead. With **Show the fog** off there is no board. The planner and the riding screen have none
either: a rider has to see the roads there.

When adding a screen:

1. Build it from `InnerPage` or `HeroPage` and the kit's rows, cards and tiles.
2. Take colours, letters and corners from `Theme`, never as numbers.
3. Look at it in all four: `SkinCaptureUITests` photographs the main screens in one skin, and
   any UI test runs in the skin named by `TEST_RUNNER_RR_SKIN`.

`SkinTests` checks that every word can be read (4.5 to 1) on the page and on a card, that each
font opens, and that each map is there.

## What moved, and what differs from the drawings

- Following the drawings, a ride's time left the riding card and is on the Paused page, and the
  World's place shortcuts are in its search.
- **Sign in with Apple** is Apple's own button in every skin. Its words and logo may not be redrawn.
- Rune pages show the rune itself, not a rune stone.
- Clear's drawings have three places to go: Explore, Ride, You. The app keeps its four tabs and Ride
  in the middle, since every screen is laid out once. The drawn You page is Journal and Character here.
- Clear's drawings use black for some main buttons. Here the main button is always the bright one and
  the small ones beside it are black.
- Outside Today, the ink every rider starts with (Terracotta) is drawn in the skin's own route colour.
- The planner keeps its conversation, its row of settings and up to four rides to compare. The
  drawing shows one ride and "Show another way".

## On the Watch

The phone sends the look's name with everything it leaves for the Watch, and by itself the moment it
changes (`WatchMessages.look`). The Watch keeps it. A name it does not know is worn as Tabletop, and an
older phone, which sends none, changes nothing.

- **`RoadsAndRunesWatch/App/WatchTheme.swift`** has the four sets of colours: the arrow, the route,
  the rider, buttons, small words, the screen when something is done, and what the marks are drawn in.
- **The ground is black in every look**, to be read in the sun and to spare the battery. So
  Lanternlight is always its night, Clear is inside out (white discs, black drawings) and
  Tabletop's blue is for buttons and the screen when something is done.
- **The letters are the Watch's own** in every look, since they are read while moving. Apple draws the
  map underneath, so that does not change either. Always-On stays plain.

For pictures, launch the Watch app with `-watch.look tabletop`. `WatchLookTests` checks that every
word can be read.

## Fonts

All are under the SIL Open Font License; the licences are beside them in `Resources/Fonts`.

| Skin | Titles | Everything else |
|---|---|---|
| Today | Caprasimo | Figtree |
| Lanternlight | Grenze Gotisch | Alegreya Sans |
| Tabletop | Lilita One | Nunito |
| Clear | Barlow | Barlow, with Barlow Semi Condensed for numbers |

Grenze Gotisch's line height was tightened (ascent 860, descent −250), since its own left a gap
between two lines of a title. Its letters are untouched, and its licence reserves no name.

## After the trial

Keep one. Make its palette the only one, delete the others with their fonts, maps and the
switch on the phone and the Watch, and bring the widgets over to it.
