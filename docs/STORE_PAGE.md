# Roads & Runes: what to put in App Store Connect

Open [App Store Connect](https://appstoreconnect.apple.com) → Apps → the app. Copy the boxes as they are. The numbers in brackets are characters used and Apple's limit. Checked against Apple's help pages on 25 December 2026. `python3 backend/scripts/check_store_page.py --write` counts every box again.

**Where things are**

| Sidebar | Section of this page |
|---|---|
| **General → App Information** | 1, and 3 (age rating, on that same page) |
| **General → App Privacy** | 4 |
| **General → Pricing and Availability** | 5 |
| **iOS App → Prepare for Submission** (at the top) | 2, last: this is where the build is picked |

## 1. App Information

**Name** (13 / 30)

```
Roads & Runes
```

**Subtitle** (27 / 30)

```
Turn bike rides into quests
```

| Field | Value |
|---|---|
| Primary category | Health & Fitness |
| Secondary category | Games → Role Playing and Adventure |
| Content rights | **Yes**, it shows third-party content, and you have the rights: OpenStreetMap map data (ODbL, credited on the map), icons from game-icons.net (CC BY 3.0, credited in the app), and the fonts Caprasimo and Figtree (OFL) |
| Licence agreement | Keep Apple's standard one |
| Age Ratings | Section 3 |

## 2. The version page

**Screenshots.** Drag in, in their numbered order. The first three show in search results on iOS 26 and earlier.

| Slot | Files | Size |
|---|---|---|
| iPhone 6.9" | `ios/build/store/iphone/` | 1320 × 2868 |
| Apple Watch | `ios/build/store/watch/` | 416 × 496 |

**Header and search picture.** On the version page, the **Header and Search Results** tab. Only iOS 27 and later shows them. The header is the banner at the top of the product page. The search picture takes the place of the screenshots in search results.

| Slot | File | Size |
|---|---|---|
| Header | `ios/build/store/creative/header.png` | 3840 × 1646, PNG |
| Search results | `ios/build/store/creative/search.png` | 3840 × 2560 |

The app does not run on iPad, so there is no iPad slot to fill. The folder is not in git. To take the pictures again, see "Taking the pictures" below.

**Promotional text** (154 / 170). Can be changed at any time without a review.

```
Tell the Pathfinder what you fancy, like "a 15 mile loop with two nice cafes", and ride it. Then argue with it until the route is exactly how you want it.
```

**Description** (2,118 / 4,000)

```
Roads & Runes turns the streets and lanes around you into a board game. The map is covered in hexagon tiles. Ride, run or walk through the real world to uncover them, finish quests, open chests and defeat creatures.

A QUEST AT YOUR FRONT DOOR
Each quest is one plain sentence: where to go, how far it is and what it pays. Tap Start and follow the route, with a chime before each turn. Your board is built from real places near you, and places you have used take a rest before they come back.

A PATHFINDER THAT LISTENS
Ask for a ride in your own words, or set a distance, a loop, gravel, bike lanes and stops on the map. Everything is optional. You get up to four rides to choose from, each saying how close it came to what you asked. Then talk to it: "make it go through 2 nice cafes", "a bit shorter", "quieter roads".

YOUR EFFORT IS YOUR STRENGTH
Creatures are defeated by distance, climbing, exploring and rune shapes ridden on real streets. Pick a class (Explorer, Wizard, Warrior or Scribe), learn skills, carry gear and find rune stones. You never earn more by going faster, so ride at your own pace.

NO ROUTE? NO PROBLEM
Tap Ride, choose Anywhere and go. Every chest, creature and new street on the way still counts.

ON YOUR WRIST
The Apple Watch app shows the next turn, the map, your quest and your heart rate, so your phone can stay in your pocket.

YOUR JOURNAL
Every journey is kept with its map, its story and what you found. Watch your explored map grow, district by district.

PRIVATE BY DEFAULT
Your journeys are yours alone unless you choose to share one, and even then nobody sees the route. No ads, no tracking, nothing sold. You can delete your account and everything in it from Settings.

GOOD TO KNOW
Roads & Runes needs an internet connection to plan rides and find quests. Quests and routes depend on what is mapped where you live, and are at their best in the United Kingdom.

Continued use of GPS running in the background can dramatically decrease battery life. Check that a route is safe and open to you, follow the rules of the road, and look at the screen only when you have stopped.
```

**Keywords** (100 / 100 bytes). Words already in the name or subtitle need not be repeated.

```
cycling,cycle,route,planner,rpg,gps,explore,map,fantasy,adventure,gravel,walk,run,trail,fitness,loop
```

| Field | Value |
|---|---|
| Support URL | `https://roadsandrunes.fly.dev/support` |
| Marketing URL | leave empty |
| Version | the version of the build you pick (see the checklist, section 2) |
| Copyright | `2026` and your name or your company's |

**What's New** is not asked for on a first version.

**App Review Information**

| Field | Value |
|---|---|
| Sign-in required | **No**: the reviewer signs in with their own Apple Account, which makes a new player |
| Contact | Your name, phone (with + and the country code) and email. Only Apple sees these |

**Notes** (1,906 / 4,000)

```
Roads & Runes is a game played by riding, running or walking outdoors.

SIGNING IN. The only way in is Sign in with Apple, which makes a new player. There is no password and no demo account. Choose a name, a class, and an activity, then allow location.

TRYING IT INDOORS. The World tab fills with quests, chests and creatures around your location. Quests: open one and tap Start to see turn-by-turn navigation. The Ride button in the middle > Plan a ride: type "15 mile loop", then "make it go through 2 nice cafes". The Ride button > Anywhere starts recording without a route; pause and end it from the same screen. The first quest list for a new place can take several seconds, because it is made from real map data.

BACKGROUND LOCATION is used only while a journey is recording, so the route, the distance and the quest keep working with the screen locked. It stops when the journey ends.

HEALTH is optional. With permission the app reads heart rate during a journey and saves the journey as a workout. Health data is used only in the game and is never used for advertising or shared with other players.

OTHER PLAYERS can see a player's name, class and level. Sharing a journey shows its title, day and distance, never the route or where it was. Notes are private. On a player's page there are Block and Report; a report is sent to us, and Friends lists who is blocked. Names are checked for offensive words. There is no chat.

WRITTEN BY AI. The Pathfinder uses Claude, by Anthropic, to understand a typed request, and some quest text is written by it. It is sent the request and place names, never the player's name, heart rate or recorded route. The app says so and asks before the first typed message; planning works without typing. The privacy policy says it too.

DELETING THE ACCOUNT: Character > Settings > Delete my account. It is immediate.

There are no purchases, no ads and no tracking.
```

**Version Release:** choose **Manually release this version**, so you choose the day.

### What the pictures show, and taking them again

iPhone: 1 the World map after a ride, 2 the Pathfinder after "Make it go through 2 nice cafes", 3 a quest, 4 riding it, 5 Journey's end, 6 the Quests list. Watch: 1 the next turn, 2 the map, 3 the quest, 4 the ride's numbers, 5 Journey's end.

The iPhone pictures come from the app itself, run by a test: a new rider on the South Bank in London, a public place on purpose, never near anyone's home. It is built as the store build is (`RR_TESTER_TOOLS=NO`), so it wears Tabletop, in miles. The Watch pictures are the app's own screens showing an example ride on a real route there.

The iPhone ones were last taken on 29 December 2026, from 0.17.0. To take them again, start the local API on Postgres and the tunnel to the router, or pass `localhost:8000` through to the live server and delete the test's players afterwards. Then run `StoreCaptureUITests` on an iPhone 17 Pro Max simulator: `testStorePictures` for 2, 3 and 6 (2 minutes), `testStoreRide` for 1, 4 and 5 (about 15).

The header and search picture are drawn, not photographed: an invented town on Tabletop's tiles, so they need no map credit (Apple allows no © in them). The wizard, the chest and the wyvern stay inside the middle part that Apple never crops. To draw them again (Blender 5, about a minute):

```
uv run ios/Tools/store_art/layout.py board.json
Blender -b --factory-startup --python ios/Tools/store_art/render.py -- board.json header.png header
Blender -b --factory-startup --python ios/Tools/store_art/render.py -- board.json search.png search
```

## 3. Age rating

**Drafts, for you to decide.** Apple's help page lists these questions; the form's own wording may differ a little.

| Question | Answer | Why |
|---|---|---|
| Parental Controls | No | There are none |
| Age Assurance | No | The app does not check ages |
| Unrestricted Web Access | No | It opens only its own help pages, a map app and Strava's sign-in |
| User-Generated Content | No | Notes and custom places stay with whoever wrote them. A shared journey shows a title and numbers to friends |
| Social Media | No | Nothing to post, like or pass on |
| Messaging and Chat | No | There is no chat |
| Shared Location | No | Nobody sees where anyone is |
| Advertising | No | None |
| Profanity or Crude Humor | None | |
| Horror/Fear Themes | None | The creatures are friendly in tone |
| Alcohol, Tobacco, or Drug Use or References | None | A route can stop at a pub if the rider asks for one; the app itself says nothing about drinking. If you would rather be careful, **Infrequent** makes the app 13+ |
| Dating and Relationships | No | |
| Medical or Treatment Information | None | |
| Health or Wellness Topics | **Yes** | It is about exercise and shows heart rate |
| Mature or Suggestive Themes, Sexual Content, Graphic Sexual Content | None | |
| Cartoon or Fantasy Violence | **Infrequent** | Creatures are "defeated" by riding; no blood, no weapon in use, a bar goes down |
| Realistic Violence, Graphic Violence, Guns or Other Weapons | None | |
| Gambling, Simulated Gambling | None | |
| Contests | None | No rankings between players |
| Loot Boxes | No | Apple means random items **for purchase**. Chests are free and coins cannot be bought |

These answers come to **9+**. The privacy policy says the app is not meant for children under 13, so use **Override to Higher Age Rating → 13+** to match it.

## 4. App Privacy

Next to **Privacy Policy**, press **Edit**:

| Field | Value |
|---|---|
| Privacy Policy URL | `https://roadsandrunes.fly.dev/privacy` |
| User Privacy Choices URL | leave empty |

Then **Get Started → Yes, we collect data from this app**. Tick these eight, and give each the same three answers: used for **App Functionality** only, **linked** to the person, **not** used for tracking.

| Apple's data type | What it is here |
|---|---|
| Contact Info → Name | The name shared when signing in, or typed |
| Health & Fitness → Health | Heart rate during a journey, if allowed |
| Health & Fitness → Fitness | Distance, speed, time, calories |
| Location → Precise Location | The route of each journey |
| Contacts → Contacts | Friends in the game. Apple counts a "social graph". The phone's address book is never read |
| User Content → Gameplay Content | Character, quests, coins, places found |
| User Content → Other User Content | Notes, and what is typed to the Pathfinder |
| Identifiers → User ID | The id from Sign in with Apple |

Press **Publish** when done. The same eight are in the app's own privacy file (`ios/RoadsAndRunes/Resources/PrivacyInfo.xcprivacy`); change both together.

Not ticked, and why: photographs stay on the phone; usage events are written only to the phone's own log; Snitch, the testers' reporting tool, is not started in a build made for the App Store and has no key there (`make ios-store`).

## 5. Pricing and Availability

| Section | What to do |
|---|---|
| Price Schedule | **Free** (set) |
| App Availability | **United Kingdom only** at first (set). Our own router covers all of it; elsewhere rides are planned by a public server that can be slow |
| Pre-orders | Leave off |

**EU trader question:** only matters if you sell in the EU. App Store Connect home → **Business** → **Compliance** → Digital Services Act. A trader's address, phone and email are shown on the EU store page.

## 6. Export compliance

Nothing to do: the build says it uses only standard encryption.
