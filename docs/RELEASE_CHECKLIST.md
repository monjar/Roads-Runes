# Roads & Runes: release checklist (App Store)

The newest build is **0.16.0 (20261227.1020)**, from commit `b47ac88`, on TestFlight since 28 December 2026. It has what the sweep before launch put right, and still carries the testers' tools and the switch between looks (`docs/SKINS.md`). So it is **not** for the store: App Review would see them.

The store page shows **Tabletop** since 28 December 2026: 11 new pictures and new words. The build picked there is still **0.12.0 (20261225.0923)**, which wears the old look, so it must be changed before submitting. The one to pick is **0.16.0 (20261228.1535)**, from commit `c7e1761`: made without the testers' tools, wearing Tabletop, checked by Apple's tool and not uploaded yet.

"Tell Claude" means paste it in the chat: it is safe to share. Never send a private key, a password or a `.p8` file.

## 1. Merge what is built

- [x] #20 to #53, merged from 25 to 27 December 2026. The live server runs 0.16.0. So does the newest build on TestFlight. The 0.12.0 build works with it too.
- [x] **Claude:** the live server plans on our own router, `/privacy` and `/support` open, and deleting an account there works (tried with a throwaway player).

## 2. Decisions only you can make

- [x] **Name:** Roads & Runes. Set in App Store Connect on 25 December 2026.
- [x] **Version:** 0.12.0, with build 20261225.923 picked, until the 0.16.0 store build is uploaded. 1.0 stays for the whole story.
- [ ] **A public support email.** It goes on the support and privacy pages. Apple requires a way to reach you there, so the app cannot be submitted without it. Better a new address than your own.
- [x] **Price and countries:** free, United Kingdom only. New countries are not added by themselves.
- [ ] **Age rating.** Filled in on 25 December 2026 as 13+. Read the answers and their reasons in `docs/STORE_PAGE.md`, section 3, and change any you disagree with.
- [x] **Selling in the EU:** no, so Apple's trader question can wait until that changes.
- [ ] **Privacy policy.** Read `/privacy` once it is live. It is written from what the code does, and it is not legal advice.

## 3. Make the server ready for strangers

It runs with development settings today: anyone with its address can make an account without Apple, and it sleeps when nobody is using it. Say yes to these and Claude prepares the change; you merge it.

- [ ] **First:** open the app on your own phone and check that you signed in with Apple. If you used "Developer sign in", tell Claude before anything changes: that sign-in stops working, and your progress belongs to it.
- [ ] Production settings: `ENVIRONMENT=production`, developer sign-in off, `pledge` added to the flags so promises stay on.
- [x] **Twice the memory** (1 GB), 27 December 2026.
- [ ] **At launch:** one machine always awake (`min_machines_running = 1`), so nobody waits for it to start. Decided on 27 December 2026 to let it sleep until then.
- [x] **Credit in the Anthropic console.** Topped up on 25 December 2026, after it ran out. Without it the Pathfinder cannot read typed sentences.
- [ ] **Auto-reload** in the Anthropic console, so that it does not run out again.
- [ ] A **monthly spending limit** in the Anthropic console. Every message to the Pathfinder costs you a little, and strangers will send them.
- [ ] Know the free services behind it: map searches and places come from public OpenStreetMap servers, and routes outside the UK from a public Valhalla. Their fair-use rules suit a small number of players. A big launch needs our own.

## 4. The store build

- [x] **Claude:** 0.12.0 is on TestFlight. If section 2 settles on another version, a new build is needed.
- [x] **Claude:** the store build of 0.16.0 is made (20261228.1535). It leaves out the testers' tools: the switch between looks, Snitch and its key (`docs/QA.md`). It wears Tabletop.
- [ ] **After 0.17.0 (plain words) is merged**, that build still has the old app text, and store pictures 3, 5 and 6 show old quest names. **Claude** makes a 0.17.0 store build and takes those pictures again; use them instead of the 0.16.0 ones here and below.
- [ ] Say yes to its upload. Then **Claude** sends it, sets the page's version to 0.16.0 and picks it. The ordinary TestFlight build keeps the testers' tools, so it is **not** the one to pick.
- [x] **The look:** Tabletop, picked on 28 December 2026. The widgets keep Today's colours, and are not in any build so far.
- [ ] Install it and open it as a new player would: sign in with Apple, choose a class, allow location, see quests.
- [ ] Plan a ride, then ask for two cafés.
- [ ] Ride one quest with the phone locked in a pocket: the whole route is recorded and Journey's end appears.
- [ ] The same with the Watch, if you wear it.
- [ ] On a spare Apple Account, not your own: Character → Settings → **Delete my account**. You are signed out, and signing in again starts from nothing.
- [ ] Settings → Privacy policy and Help both open.

## 5. Fill in the store page

Every field is in `docs/STORE_PAGE.md`, in order.

- [x] **Claude:** pictures from the current app, at Apple's sizes: `ios/build/store/`.
- [x] **Claude**, 25 December 2026: subtitle, categories, content rights, privacy policy link, age rating, promotional text, description, keywords, support link, review notes, manual release, and the 11 pictures.
- [ ] Copyright: `2026` and your name or your company's.
- [ ] App Review contact: your name, phone and email. Only Apple sees these. Paste the **Notes** from `docs/STORE_PAGE.md` over the old ones at the same time: Apple takes no change to them until the contact is there.
- [ ] App Privacy (section 4) answered and **published**. Only you can: Apple has no way for Claude to do it.

## 6. Just before you submit

- [ ] The build picked was made with `make ios-store`, and its version matches the page.
- [ ] The support page shows your email.
- [ ] Version Release is **Manually release this version**.
- [ ] Press **Add for Review**, then submit. Tell Claude, and forward anything App Review writes.

## 7. After release

- [ ] Press **Release this version** on the day you choose.
- [ ] **Claude:** the store page is live and its links work.
- [ ] Read the first reviews and crash reports (App Store Connect, and Xcode's Organizer) and tell Claude what you see.

## Good to have, not needed to submit

- **Sign in with Apple, taken back on deletion.** Apple says an app should also cancel its sign-in when an account is deleted. That needs a "Sign in with Apple" key from your developer account. Until then the privacy page says how to do it by hand in iPhone Settings. A reviewer may ask for it.
- **Widgets, the Live Activity and the Watch complication** are left out of builds until the app group is attached to their App IDs in the developer portal.
- **Xcode 27** is needed for uploads from April 2027.
