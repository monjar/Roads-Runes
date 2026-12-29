# Voice: how the app talks

Roads & Runes is an app first, not a novel. Every line says something useful in
plain words. The humour is silly fantasy: the jokes come from daft creatures, and
the instructions stay plain. This page covers **every** line a player reads:
buttons, errors, the Watch, quests, the story, the Codex and anything a model
writes. (Rewritten 2026-12-29 for 0.17.0. `docs/WORLD.md` is background only.)

## Rules

1. **Say what to do, or what it does, first**, in one short sentence.
2. **Then at most one joke**, and only in descriptions: quest stories, creatures,
   legends, runes, Codex pages, the journal and "quest done" lines. Never on a
   button, a setting, an error, an objective, or while riding.
3. **The joke is something daft a creature, goblin, troll or wizard does.** No
   riddles, no wise sayings, no mood, nothing mysterious.
4. **If it isn't funny, leave it out.** Plain is fine.
5. **Keep it short.** Quest and step text 25 words, "done" lines 12, rune lines
   15, creature and Codex pages 35.
6. **Buttons are a verb and a noun**, three words at most: "Open chest", "Plan a
   ride", "Light a lamp".
7. **One word per idea**, from the glossary below, everywhere.
8. **Titles say what you do**: "Open a chest", not "A Box Nobody Came Back For".
9. **Numbers carry a label**: "Health 260 / 400", "Wizard level 3".
10. **Errors say what happened and what to do**, in two short sentences at most.
    No codes and no jokes.
11. **Empty states say how to fill them**: "No creatures met yet. Ride near one
    to add it."
12. **No characters speak.** Nobody posts, signs or is quoted. (Ada Pym and the
    other four left the app in 0.17.0; their ids stay on quests, unseen, because
    five titles count them.)
13. An exclamation mark is for a celebration only. Never praise speed. Nothing to
    read while moving; a spoken line on the ride is five words or fewer.
14. **Every page has a "?"** in its corner that says what the page is and what to do
    there: two or three plain sentences, 30 words, no joke (`PageHint.swift`).
15. A joke never says anything about a real place's owners, staff or visitors.

## How it sounds

| | Not | But |
|---|---|---|
| Quest title | There and Back, Differently | A new way home |
| Its story | Go somewhere new. Then refuse to come home the same way. | Go somewhere new, then take different roads home. The goblins are watching the old ones. |
| Its done line | Out one way, back another. Twice the map for one outing. | Home by new roads! The goblins are still waiting. |
| A Codex page | Ground you have not read. Plenty of people have passed it. That is not the same thing. | The fog covers places you haven't been. Go there and it clears for good. |
| The journal | Nothing else to report, which is its own kind of report. | No fights today. The creatures saw you coming. |

## Glossary

| Idea | Say | Not |
|---|---|---|
| A monster | **creature**; a named stronger one is an **elder** | thing, monster, it |
| Beaten / partly beaten | **defeated** / **weakened** | seen off, gone, beaten, loosened |
| Its hit points | **health** ("Health 260 / 400") | its hold, HP |
| Weak to / resists | **Weak to** / **Resists** | wants / does not mind |
| The five kinds of effort | **distance**, **exploring**, **climbing**, **rune shape**, **a note** | the road, new ground, height, a rune, the word |
| The map you have and have not covered | **explored** / **unexplored**, counted in **tiles**; the unexplored is **the fog** | read / unread ground, cells, patches, areas, territory |
| A chest | **chest** | box |
| A rune piece | **rune stone** | stone of it, shard |
| Money | **coins**; your balance is your **purse**; extra pay is a **bonus** | AC, the book, a purse of 100 |
| Your type of character | **class** (Explorer, Wizard, Warrior, Scribe) | trade, guild |
| An ability / a point to spend | **skill** / **skill point** | knack, ability point |
| Roads or tiles you haven't been on | **new roads**, **new tiles** | new ground, unread ground |
| The goal for the week | **this week's quest** | the week's notice |
| Where a creature is | it **lives**, **sits** or **hides** there | it has settled |
| Days in a row | **streak** | days kept |
| A recorded activity | **ride**, **run** or **walk** when known; **journey** when it could be any | outing, adventure |
| A journey with no route (0.9.2) | **Ride anywhere** (**Run anywhere**, **Walk anywhere**), the button; the card under it says "No route. Every chest, creature and place on the way counts." The journey itself is still a **Free ride** | free roam, roam, explore mode, wander |
| A quest a journey finished without being ridden for it | "**Also finished:** Ten Miles Out" on Journey's end | bonus quest, side quest |
| A journey left standing a long while | "**Still out?** End ride or keep going." with **End ride** and **Keep going** | idle, inactive, timeout |
| The summary after a journey | **Journey's end**; its button is **Done** | the reckoning, Close the book |
| Levels | **Level up!**; "Wizard level 3" for a class level | the roads count again, bare "Explorer 8" |
| The lure | **lamp**; the button is **Light a lamp** | leave a lamp out, lure |
| A place on the map | **place**; one not found yet is a **hidden place** | discovery, a mystery, "?" |
| Riding a rune's shape | **rune ride**; the button is **Ride its shape** | cut it |
| What you wear | **gear**, in five **slots** (Bell, Lantern, Bag, Map case, Keepsake); one piece is an **item** | equipment, kit, loadout |
| How rare an item is | **Common**, **Rare**, **Legendary** | Plain, Good, Storied |
| What you carry and don't wear | your **bag** (gear and consumables) | inventory, stash |
| The shop | **the stall** (opens at level 3) | market, store |
| The wallet ledger | **coin history** | the book |
| The map fragment | **map piece** | fragment |
| Other consumables | **lamp**, **rest token**, **sealed chest** | — |
| A creature with a twist | **Stubborn**, **Skittish** or **Mossy** before its name | variant, mutation |
| One that got away twice and came back | a **grudge**: "Fen Troll the Grumpy" | nemesis, revenant |
| A quest whose goal you learn on the way | **surprise quest** ("You find out the goal halfway."); `sealed` in the code | sealed quest, mystery quest |
| A promise to go out for something | **pledge**; the button is **Pledge it**; kept: "You kept your pledge." | vow, oath |
| A note to your future self at a place | **letter**; the button is **Leave a letter** | message, cairn |
| A real reward set against coins | **savings goal** | treasury |
| The picture of a journey to send someone | **share card** | — |
| Taking up a quest and riding it | the button is **Start quest**; its words are behind **Read story** | Accept, Begin, Continue |
| Every mark on the World map | **Show everything** | mysteries, layers |
| A great creature that takes several journeys | a **legend** ("A legend has woken: the Fog Dragon"); its health comes in three **phases**, and breaking one is "**Phase broken!**" | boss, old one, raid |
| Seven tiles round a park to visit | a **lair** ("Visit 5 of its 7 tiles in 14 days") | dungeon |
| A map with no marker, only a clue | **treasure map**, its **clue**, the **buried treasure** | riddle, fragment |
| A lair's reward | a **great chest** | strongbox |
| A named area from the map | **district**, with its **title** after a comma: "Rotherhithe, the Riverlands"; under 10% explored, "Rotherhithe, in the fog" | parish, region, territory |
| How much of a district you've covered | **explored %**, counting only tiles with a road or path; until those are known, "12 tiles explored" | read, kept |
| A district you keep visiting | **yours** ("Rotherhithe is yours. 5 coins a week while you keep visiting."); lapsed: "was yours" | kept ground, held, rent |
| A district at 90% | **District complete!** | — |
| Every journey on one map | the **Atlas**, its **calendar** and **your year** | — |
| The four times of year | **Spring Festival**, **Midsummer**, **Harvest**, **Midwinter** | quarter days, Lady Day, Michaelmas |
| Looks you can buy | route **ink**, marker **frames**, crest **frames** | skins, cosmetics |

Keep as they are: XP, level, runes, **inscribe**, rank, bounty, quest, quest
board, Codex, Journal, deeds, titles, the fog, lamp, gear, bag.

## Checks

- `backend/app/lore/voice.py` and `tests/test_voice.py` hold every line in
  the server's config, the journal's lines and a model's stories to the banned and
  retired words and to the lengths above.
- UI tests find controls by accessibility identifier, not by their words, so a
  rewrite does not break them.
