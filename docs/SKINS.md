# Skins

The app can wear three designs, so that people trying it can say which one they like.
**This is a trial.** The switch shows only in development and TestFlight builds. A build
from the App Store has no switch and always wears Today, even on a phone where a test
build was set to another.

| Skin | What it is |
|---|---|
| **Today** | The cream paper and ink the app has always had, tidied up: one icon set, plainer rows, one main button on a screen. |
| **Lanternlight** | A night ride. Deep violet, amber light, blackletter titles. It has a day as well: Night, Day, or As my phone. |
| **Tabletop** | A board game. A blue table, white cards with a hard edge, hex tiles, playing pieces, a leaning map. |

Change it in **Character → Settings → App look**. The screen changes where it stands and the
choice is kept. For tests and pictures there are launch arguments, which win over the choice:
`-skin today|lanternlight|tabletop` and `-lanternHours night|day|phone`.

Test builds also draw each skin's fog over unexplored ground on the World map, as the designs do,
with **Show the fog** in the map key to turn it off. App Store builds follow the server's flags.

The widgets, the Live Activity and the Watch app keep Today's look while this is a trial.

## How it is built

Every screen is laid out once. A skin changes what the layout is made of.

- **`Components/Skin.swift`**: the three skins, the choice that is worn (`SkinStore`) and their
  colours (`SkinPalette`). `Theme.Colors`, `Theme.Typography` and `Theme.Radius` read the worn
  skin each time they are asked, and SwiftUI redraws what read them.
- **`Components/SkinKit.swift`**: the pieces that change shape: cards, buttons, rows, grid tiles,
  numbers, the page behind it all. `HeroPage` and `InnerPage` are the two kinds of page.
- **`Services/Maps/SkinMap.swift`**: the colours of what is drawn on the map, and what covers
  ground not explored yet: hatching, clouds, or hexes.
- **`Resources/MapStyles/skin-*.json`**: one map per skin, written by `ios/Tools/skin_maps.py`
  from the parchment map. Change a colour in the script, not in the files.

Tabletop's page is blue with white words and its cards are white with navy ones. A colour there
has two values, and `.onCard()` says which one a view stands on. `.panel`, `.card`, `.rowGroup`
and `.floating` say it already. A card drawn by hand has to call it, or its words are white on white.

When adding a screen:

1. Build it from `InnerPage` or `HeroPage` and the kit's rows, cards and tiles.
2. Take colours, letters and corners from `Theme`, never as numbers.
3. Look at it in all three: `SkinCaptureUITests` photographs the main screens in one skin, and
   any UI test runs in the skin named by `TEST_RUNNER_RR_SKIN`.

`SkinTests` checks that every word can be read (4.5 to 1) on the page and on a card, that each
font opens, and that each map is there.

## What moved, and what differs from the drawings

- Following the drawings, a ride's time left the riding card and is on the Paused page, and the
  World's place shortcuts are in its search.
- **Sign in with Apple** is Apple's own button in every skin. Its words and logo may not be redrawn.
- Rune pages show the rune itself, not a rune stone.
- The planner keeps its conversation, its row of settings and up to four rides to compare. The
  drawing shows one ride and "Show another way".

## Fonts

All are under the SIL Open Font License; the licences are beside them in `Resources/Fonts`.

| Skin | Titles | Everything else |
|---|---|---|
| Today | Caprasimo | Figtree |
| Lanternlight | Grenze Gotisch | Alegreya Sans |
| Tabletop | Lilita One | Nunito |

Grenze Gotisch's line height was tightened (ascent 860, descent −250), since its own left a gap
between two lines of a title. Its letters are untouched, and its licence reserves no name.

## After the trial

Keep one. Make its palette the only one, delete the others with their fonts, maps and the
switch, and bring the widgets and the Watch over to it.
