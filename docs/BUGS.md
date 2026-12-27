# Bug hunt, December 2026

Everything found wrong in 0.9.2, and what became of it.

**How it was done.** A local server with 0.9.2's code and production's settings, new riders, and
the live services: Overpass, Nominatim, Valhalla and Claude. Our GraphHopper for London was used
as well where a finding says so. Every screen was walked by UI tests with a picture of each, on an
iPhone SE, a 17e and a 17 Pro. The Watch was photographed with sample data. Rides were simulated,
and three riders each played a month through the API. No production data was read.

**What a simulator cannot show:** real GPS, battery, recording with the screen locked in a pocket,
haptics, and the phone and the Watch talking to each other. Those are for a ride
([FIELD_TESTS.md](FIELD_TESTS.md)).

**Severity**

| | |
|---|---|
| Critical | Loses a ride, or something earned |
| Major | A feature does not do what it says, or gets in the way of riding |
| Minor | Wrong or untidy, and easy to ride past |

**Status:** *fixed* means fixed in 0.9.3, unless it says 0.10, the new Pathfinder, 0.11,
quests and chests, or 0.12, routes that do it. *Open* has no release yet. "Test" names what fails if it comes back.

## Riding

| # | Severity | What happens | Expected | Evidence | Status |
|---|---|---|---|---|---|
| R1 | Critical | Finish a ride the server never heard of (no signal at the start): every retry fails, and after 50 the ride is deleted | It is sent when there is signal | Code; ridden with the server cut off; test `testAWholeRideWithNoSignalReachesTheServerWhole` | Fixed |
| R2 | Critical | Close the app in the seconds a ride is being sent: the ride is gone | Kept until the server has it | Test `testARideIsKeptOnThePhoneWhileItIsBeingSent` | Fixed |
| R3 | Critical | Points and tiles that reach the server after the ride ended are refused with a 409, on every launch | They join the ride, and pay nothing twice | Snitch RR-3 and RR-5; `test_late_uploads.py` | Fixed |
| R4 | Critical | With "While using the app" location, recording could stop when the screen locks | It records either way | Code; the setting is tested, the pocket is not | Fixed, needs a ride |
| R5 | Major | Tap Start on a poor signal: the ride waits for up to four server calls, and GPS starts after two of them | It starts at once and loads the rest behind | Code; test `testARideStartsBeforeTheServerAnswers` | Fixed |
| R6 | Major | A paused ride says it resumes when you move. It never does, so the rest of the ride is not recorded | It resumes | Code; test in `RideRecorderTests` | Fixed |
| R7 | Major | After a crash, finished objectives count again, home moves to where you resumed, and a run is saved to Health as cycling | The ride goes on as it was | Code; tests in `RideRecorderTests` | Fixed |
| R8 | Major | Step back 130 m on an out-and-back route: progress jumps to 88% and the directions follow | It stays on the way out | Test `testAStepBackOnTheWayOutIsNotTheWayHome` | Fixed |
| R9 | Major | "then 164 m" under a turn is the length after the next turn, not the way to it | The way to it | Code and picture | Fixed |
| R10 | Major | Start a ride from a legend's page: the page stays open under the planner and can keep the ride screen from showing | The ride screen shows | Code | Fixed |
| R11 | Minor | The ride clock stands still between fixes | It ticks | Picture | Fixed |
| R12 | Minor | Ending a ride says "saved to Health" whether or not Health is allowed | Said only when true | Picture and code | Fixed |
| R13 | Minor | The saved card says 167 m newly explored, the summary 256 m | One number | Pictures | Open |
| R14 | Minor | The questions about location and Health cover the first ride as it starts. The ride goes on behind them | Asked before | Pictures | Open |
| R15 | Major | With location turned off for the app, a ride starts, records nothing, and the app never says so | It says so, with a way to turn it on | Picture: "0 m · 0 s" after a ride | Fixed |
| R16 | Minor | "You have an unfinished…" is cut short | Whole | Picture | Fixed |
| R17 | Major | After a crash, new ground starts again from 0.0, and an explore quest with it | It goes on from where it was | Picture; test `testCrashRecoveryKeepsWhatTheRideHadClaimed` | Fixed |
| R18 | Minor | On a quest's route the directions say "Waypoint 1, then 0 m", at the quest's place and at points that are only there to shape the route | The place by name, and nothing at the others | Store pictures; `test_told_stops.py` | Fixed in 0.11.1 |

## Watch

| # | Severity | What happens | Expected | Evidence | Status |
|---|---|---|---|---|---|
| W1 | Major | The phone app closes during a ride: the Watch shows that ride whenever it is opened, days later too, and starts a workout for it | Only a ride under way is shown | Seen in the simulator; four tests in `StartFlowTests` | Fixed |
| W2 | Major | Off the route, the Watch still counts down to the next turn | It says "Off route" | Picture; test `testOffTheRouteIsSaidInPlaceOfTheNextTurn` | Fixed |
| W3 | Minor | The Quest page always says the last objective: "2 of 2" on the first | "1 of 2" | Picture; test `testTheQuestPageCountsTheObjectiveInHand` | Fixed |
| W4 | Minor | Paused says "still recording" | "Starts again when you move" | Picture | Fixed |

## Planning a ride

Measured with 40 requests on production's setup (`backend/scripts/pathfinder_benchmark.py`):
distance within 10% on 13 of 25, more of the surface asked for on 0 of 6, half the plans took
longer than 6.7 s.

| # | Severity | What happens | Expected | Evidence | Status |
|---|---|---|---|---|---|
| P1 | Major | Ask for 20 km through 2 nice cafés: 8.6 km | About 20 km | Benchmark; Snitch RR-4 | Fixed in 0.10 |
| P2 | Major | More gravel, or more bike lanes, changes nothing. Gravel stays under 1% | More of it wherever it exists | Benchmark | Fixed in 0.10 |
| P3 | Major | "Tate Modern museum London" is not found | Found, or "did you mean…?" | Benchmark | Fixed in 0.10 |
| P4 | Major | A place that is not found is dropped, and another ride is planned | The rider is asked | Code | Fixed in 0.10 |
| P5 | Major | One way, 12 km, no destination: an error | A one-way route | Benchmark | Fixed in 0.10 |
| P6 | Major | "A 25 km loop through Dulwich Park" starts 6.3 km from the rider | It starts where they are | Benchmark | Fixed in 0.10 |
| P7 | Major | Change the text, distance or bike after planning: Start rides the old route | Start waits for a new plan | Code | Fixed in 0.10 |
| P8 | Major | 25 km is always sent, also for a walk, so the rider's profile is never used | Unset means unset | Code | Fixed in 0.10 |
| P9 | Major | Open the planner before the first GPS fix: an error that never clears | It plans when the fix comes | Code; stopped a UI test for a minute | Fixed in 0.10 |
| P10 | Minor | "From here" and "Loop" look like buttons and are not | They are | Pictures | Fixed in 0.10 |
| P11 | Minor | "And back" is ignored when the destination came from the map | A round trip | Code | Fixed in 0.10 |
| P12 | Minor | Return in the text box can start a second plan beside the first | One at a time | Code | Fixed in 0.10 |
| P13 | Minor | The distance slider says km to a rider who uses miles | Miles | Code | Fixed in 0.10 |
| P14 | Minor | The stops on the way are out of order, and one memorial is listed twice | In order, once each | Picture | Fixed in 0.10 |
| P15 | Minor | A bounty that fails to plan from a quick start opens an empty planner | The bounty is still the destination | Code | Fixed in 0.10 |
| P16 | Minor | The close button scrolls away | It stays | Pictures | Fixed in 0.10 |
| P17 | Major | Type a wish and press Find rides without sending it: the words are ignored and any ride comes back | The words are obeyed | Reported from the phone; `testTypedWordsAreNeverIgnored` | Fixed in 0.12 |
| P18 | Major | "20-30 km around the park, end at the station" is planned as 20 to 30 km in all, and never goes round the park | That distance inside the park, then the station | Reported from the phone; `test_pathfinder_tasks.py` | Fixed in 0.12 |
| P19 | Major | "Plan a route here" on a creature leads past it and does nothing that defeats it | A ride that defeats it | Reported from the phone; the test rides the plan and the creature falls | Fixed in 0.12 |
| P20 | Major | "A pub after the loop in the park" puts the pub before the park: a stop had no place in the ride | After the park, and the plan says so | Reported from the phone; `test_pathfinder_order.py`, `testAPubAfterTheParkIsAfterThePark` | Fixed in 0.13 |
| P21 | Major | When a wish cannot be met, there are no rides, or rides that leave it out without a word | Rides all the same, each with what fell short and why | Reported from the phone; `testTooMuchToAskStillGivesRidesAndSaysWhy` | Fixed in 0.13 |
| P22 | Major | A place nobody knows, or one that could be several, holds back every ride until the question is answered, whatever else was asked | The best rides meanwhile, with the question above them | `testAPlaceNobodyKnowsIsAskedAbout` | Fixed in 0.13 |
| P23 | Minor | "2 laps of Battersea Park" is ridden as 13 to 17 km: the held points land on the wrong side of a divided road | About 10 km | Real roads | Fixed in 0.13 |
| P24 | Major | The planner opens before the phone knows where it is: "Can't find your location yet… or try again", and trying again never works | It looks again, and uses the place the map already shows | `testAFixThatComesLateIsUsed` | Fixed in 0.13 |
| P25 | Minor | "Hampton Court" is a cycle path in Islington, being nearer than the palace | The palace | `test_the_place_people_mean` | Fixed in 0.13 |
| P26 | Major | When the public map server is busy, a ride has no pub and says "the map shows none" | A second place to ask, and the truth when neither answers | `test_when_the_map_is_busy_the_place_search_is_asked`, `test_a_map_that_did_not_answer_is_not_said_to_be_empty` | Fixed in 0.13 |
| P27 | Minor | With Claude out of reach the planner says "I didn't catch that. Try it in other words" | That it couldn't read just now, and that the buttons work | Seen when the account ran out of credit | Fixed in 0.13 |

## Quests and chests

| # | Severity | What happens | Expected | Evidence | Status |
|---|---|---|---|---|---|
| Q1 | Major | The same chest comes back. 30 chests in a month came from 10 or 11 places; from another start, one place was opened 13 times | A place rests | Played month; Snitch RR-5 | Fixed in 0.11 |
| Q2 | Major | The same quests come back: 13 to 21 kinds returned within 14 days | A kind rests | Played month | Fixed in 0.11 |
| Q3 | Major | Climbing quests cannot be finished on their own route: "Climb 343 m", on a route that climbs 177 | The goal fits the route | 168 quests for new riders: all 4 with a required climb fell short | Fixed in 0.11 |
| Q4 | Major | A route drawn as all new ground is kept while other rides cover it, so a new-ground quest can fail on its own route | It is drawn again | Played month: 52 to 75% credited | Fixed in 0.11 |
| Q5 | Major | The Quests tab lists each quest two or three times | Once | Pictures | Fixed in 0.11 |
| Q6 | Major | Quests are told in riddles: "Come back the way you did not go" | One plain sentence | Live quests for four classes | Fixed in 0.11 |
| Q7 | Major | The text says at least 13.5 km, the quest and its route say 12.0 | One number | Live quest | Fixed in 0.11 |
| Q8 | Major | Quests written together just after the server wakes lose Claude's words and fall back to stock lines | Each has its own | Live log; `test_llm_client.py` | Fixed |
| Q9 | Minor | A 200 m errand and a 24.5 km ride both pay 157 XP | More for more | Picture | Fixed in 0.11 |
| Q10 | Minor | A new rider can be given 40 to 55 km quests, labelled by distance only | Sized to the rider | Live quests | Fixed in 0.11 |
| Q11 | Minor | The quest page explains ways it does not offer: "Quiet roads would be the loop again here" | Said only if useful | Picture | Fixed in 0.11 |
| Q12 | Minor | The last line of a quest showed between its buttons | Hidden behind them | Picture | Fixed |
| Q13 | Minor | The sixth quest on a new board is listed with its first guess, "Climb 450 m", on a route that climbs 103 | Its route's numbers | 203 quests for new riders; `test_simple_quests.py` | Fixed in 0.11 |
| Q14 | Minor | "Come home another way" is listed as 186 m away, before the rider has left | No distance | Picture | Fixed in 0.11 |
| Q15 | Minor | A quest dropped for being far too long can be replaced by itself, dropped again, and leave the board one short | Another quest | 800 boards dealt in the test world: 11 dropped a quest, 7 drew the same kind again, 4 came out short; `test_simple_quests.py` | Fixed in 0.11 |
| Q16 | Minor | A quest dropped for being far too long still reaches the app, as expired | Never sent | First-journey test, 1 run in about 70; `test_simple_quests.py` | Fixed in 0.11 |
| Q17 | Minor | A new rider's first board can hold two quests of 44 km: the limit is 1.8 times the 25 km every new rider starts with | A gentler first day, or a question about distance when a character is made | Board dealt on the South Bank | Open, a choice about balance |
| Q18 | Minor | Finish a quest and tap Done: its page is still there, with "Start quest" on it | Back on the Quests list | Store pictures; `testStorePictures` | Fixed after 0.11.1 |
| Q19 | Major | A creature asks for "3 new tiles", and nothing says what a tile is or shows one | Tiles on the map, and a line saying what they are | Reported from the phone; `testACreaturesTilesAreOnTheMapAndTheRideTakesThem` | Fixed in 0.12 |
| Q20 | Major | A creature that wants a loop, a square or a triangle hardly ever falls: real streets do not make the shape strictly enough | Riding round a block counts | 10 places for each shape on real roads | Fixed in 0.12 |
| Q21 | Major | A creature that wants "a photo and a note" cannot be defeated: the ride screen takes no photo for it | A note is enough | Code | Fixed in 0.12 |
| Q22 | Minor | Quests say what to do but not how: "Pick up 3 pieces", "Ride 2.4 km of new roads", "in the fog" when there is no fog | A line under each step | `testEveryKindOfStepSaysHow` | Fixed in 0.12 |
| Q23 | Major | "Pick up 3 pieces" is planned past one piece, with a tick beside it | A ride past three | Real roads; `test_three_pieces_are_passed_when_a_road_stays_clear_of_one` | Fixed in 0.13 |
| Q24 | Minor | A creature can stand where no road comes near, 170 m off in one case, so no ride defeats it. The ride says so | Creatures within reach of a road | Seen where few places are stored yet | Open |

## The rest of the app

| # | Severity | What happens | Expected | Evidence | Status |
|---|---|---|---|---|---|
| A1 | Major | The World map opens on a fixed place in London, not on the rider, if GPS is slow | On the rider | Code and picture | Fixed |
| A2 | Major | "Newly explored" on Stats is every kilometre ridden: 43.2 km against 33.3 km in the Journal | What was new | Picture; `test_exploration_stats.py` | Fixed |
| A3 | Minor | On a small phone, the World's buttons cover the place card | One or the other | Picture | Fixed |
| A4 | Minor | Tab names are cut short; so is the line under the title on the welcome screen | Whole | Pictures | Fixed |
| A5 | Minor | A Journal line stops at the first decimal point: "6." | The first sentence | Picture | Fixed |
| A6 | Minor | Scrolling text shows through the clock on Quests and Journal | Hidden behind it | Pictures | Fixed |
| A7 | Minor | The same on Character | Hidden behind it | Picture | Fixed in 0.11 |
| A8 | Minor | The look you are wearing is greyed out, as if locked | Marked as worn | Picture | Fixed |
| A9 | Minor | Buttons on the stall and in Gear look like plain text | They look like buttons | Pictures | Fixed in 0.11 |
| A10 | Minor | "0 shapes · next at 1 shapes" | "1 shape" | Picture | Fixed in 0.11 |
| A11 | Minor | District names are cut short beside "Yours" | Whole | Picture | Fixed in 0.11 |
| A12 | Minor | The quests board took 14 to 17 s with four riders at once; 4.8 s alone | A few seconds | Timed on this Mac | Better in 0.16: places are read once a request, and our own router draws every route |
| A13 | Critical | Open the app with no signal: the sign-in screen, or "create a character". No ride can be started | The rider's own World, ready to ride | `testENoSignal`, server not answering | Fixed in 0.10 |
| A14 | Critical | Signal drops, or the server restarts, while the hourly sign-in is renewed: signed out for good | Still signed in; tried again later | `testOnlyARefusalEndsTheSession` | Fixed in 0.10 |
| A15 | Major | The answer to that renewal is lost on its way: the next try is refused, because each renewal key works once | Still signed in | Reading `refresh_tokens` in `auth/service.py` | Fixed in 0.16: the old key works until its replacement has been used |
| A16 | Minor | A rider who counts in miles is told to "Ride at least 8 km" | "Ride at least 5 mi" | `test_units.py` | Fixed in 0.16 |

### App, found before launch (0.16.0)

| # | Severity | What happens | Expected | Evidence | Status |
|---|---|---|---|---|---|
| P1 | Critical | Sign out with a ride not sent yet: it is sent as the next rider's, or lost | It waits for its own rider, and signing out says so | `RideSafetyTests` | Fixed in 0.16 |
| P2 | Critical | Continue a ride after a crash with a slow server: nothing is recorded until it answers | It records first | `RideSafetyTests` | Fixed in 0.16 |
| P3 | Critical | End a ride with the phone's storage full: it is gone, and nothing says so | It is kept in memory and the rider is told to make room | `RideSafetyTests` | Fixed in 0.16 |
| P4 | Major | A ride that did not send waits until the app is opened again | Tried again by itself, less often each time | `SyncServiceTests` | Fixed in 0.16 |
| P5 | Major | End a ride on the phone and the Watch together: ended twice | Once | `RideSafetyTests`, Watch `StartFlowTests` | Fixed in 0.16 |
| P6 | Major | With Precise Location off, a ride records nothing and does not say why | A card says so, with the way to Settings | Code | Fixed in 0.16 |
| P7 | Major | One tap discards a ride, abandons a quest or deletes a bike | It asks first | `NewRiderUITests` | Fixed in 0.16 |
| P8 | Major | A turn makes no sound, so the phone has to be looked at | A chime before it and at it; spoken with voice on | `TurnAnnouncerTests` | Fixed in 0.16 |
| P9 | Major | The World did not load: an empty map | "The map didn't load. Try again" | `WorldLoadingTests` | Fixed in 0.16 |
| P10 | Major | Somewhere new, creatures take a while to appear and the map looks bare | "Looking for creatures…" until they do | `WorldLoadingTests` | Fixed in 0.16 |
| P11 | Major | At the largest text sizes, buttons on the first pages and after a crash are off the screen | The pages scroll | Pictures | Fixed in 0.16 |
| P12 | Major | VoiceOver does not read the turn card, and reads map markers by their internal names | It reads both in words | `WorldLoadingTests` | Fixed in 0.16 |
| P13 | Minor | A rider who counts in miles still sees kilometres in goals, tiles and streaks | Miles everywhere | `UnitWordsTests` | Fixed in 0.16 |
| P14 | Minor | The Journal and a friend's page look empty when they did not load | They say so, with **Try again** | `WorldLoadingTests` | Fixed in 0.16 |
| P15 | Minor | The Become button is grey and nothing says why | "Write your name above first." | `NewRiderUITests` | Fixed in 0.16 |
| P16 | Minor | A letter half written is lost to a swipe | It is still there | Code | Fixed in 0.16 |
| P17 | Major | Start a free ride standing still: the ride's map shows open sea until you move | The streets around the rider | Picture | Fixed in 0.16 |
| P18 | Minor | The ride screen is light at night, whatever the phone is set to | A dark one | Code | Open: Lanternlight has one, Today does not |

## Looked at, and not bugs

- **The map cannot be moved while riding.** It can.
- **A ride starts by itself.** The walk's own tap landed on Start.
- **"+28 coins" over parts that add to 29.** Very likely the picture caught the number still counting up; the server paid 29.
- **The retry that makes a ride on the server forgets which creature it was for.** Fixed with R1.

## Doing it again

- `backend/scripts/pathfinder_benchmark.py` asks the planner 40 things and scores the answers.
- `backend/scripts/play_month.py` plays 30 days and counts what repeats. In 0.11: 30 chests from 30 places, and no kind of quest back within 14 days, for all four classes.
- `ios/RoadsAndRunesUITests/ScreenWalkUITests.swift` walks the app and keeps the pictures.
