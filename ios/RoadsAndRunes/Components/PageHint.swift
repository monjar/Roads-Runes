import SwiftUI

/// What a page is for, in plain words, behind the "?" in its corner (0.17.0). One or two
/// sentences: what the thing is, then what to do with it. No jokes (docs/VOICE.md).
/// `InnerPage` and `HeroPage` ask for one by name, so a new page can't forget it.
enum PageHint: String, CaseIterable {
    // The tabs, and the Ride button.
    case world, quests, journal, character, ride
    // Quests.
    case quest, moreQuests, story, festival, planner, quickStart
    // Journal.
    case journey, journeysEnd, place, district, letters, shareCard
    // The Codex.
    case codex, howItWorks, creature, legends, legend, runeSets, classes, codexPlaces
    // Character.
    case skills, runes, rune, gear, gearSlot, gearItem, consumable, stall, offer, coins, savings, levels, titles, look, changeClass
    case profile, bike, suitsYou, settings, integrations
    // Friends.
    case friends, findFriend, player, party, blocked, report
    // The rest.
    case search

    var text: String {
        switch self {
        case .world: "This is the map around you. Go into new tiles to clear the fog, and tap a mark to see what it is."
        case .quests: "A quest is a small job near you that pays XP and coins. Tap one to read it, then Start to get a route."
        case .journal: "The Journal keeps your finished journeys, what you've found and the map you've explored."
        case .character: "This is you in the game. Journeys earn XP, XP raises your level, and coins buy things. Tap anything below to see more."
        case .ride: "Start a journey here. Go anywhere with no route, or plan one first. Everything on the way counts."
        case .quest: "This is one quest: what to do, how far it is and what it pays. Tap Start to follow the route."
        case .moreQuests: "Everything else you can do: the bounty, surprise quests, your story, and the quests you've finished."
        case .story: "The story is a set of quests in order. Finish one to open the next. Each chapter gives a reward."
        case .festival: "A festival is a short set of quests for one time of year. Finish them before it ends to get the reward."
        case .planner: "Plan a route here. Type what you want or use the buttons, pick one of the routes, then start."
        case .quickStart: "This is a route made for you. Start it now, or change it first."
        case .journey: "This is one journey you finished: where you went and what you found. You can add a note or share it."
        case .journeysEnd: "This is what your journey earned: XP, coins and anything you found or defeated."
        case .place: "This is a real place you found by going past it. It stays in your Journal."
        case .district: "A district is a real part of town. Explore half of its tiles to make it yours, and it pays you coins every week."
        case .letters: "A letter is a note to yourself, left at a place. Pass there again three months later and you get to read it."
        case .shareCard: "This is a picture of your journey to send to someone. It only shows the route if you add it."
        case .codex: "The Codex is the game's guide. It explains how things work and keeps every creature, legend and rune you've met."
        case .howItWorks: "These are the rules of the game, one short card each."
        case .creature: "Creatures live at real places. Go near one on a journey to fight it. What it's weak to hurts it more."
        case .legends: "Legends are the biggest creatures. One takes several journeys to defeat."
        case .legend: "A legend is a very big creature with three phases. You can break one phase a day, so it takes several journeys."
        case .runeSets: "There are 24 runes in four sets of six. This shows which ones you've found and how to find the rest."
        case .classes: "Your class decides which quests you get and what earns the most XP. You can change it in Settings."
        case .codexPlaces: "These are the real places you've found by going past them."
        case .skills: "Skills are small powers from your class. You get skill points as your class levels up. Spend them here."
        case .runes: "A rune gives you a power. Pick up rune stones on the map to get one, then inscribe it to switch it on."
        case .rune: "This is one rune and what it does. It only works while it's inscribed. More of its stones raise its rank."
        case .gear: "Gear gives small bonuses while you wear it. You find it in chests and on defeated creatures, or buy it at the stall."
        case .gearSlot: "You can wear one thing in each slot. Tap one to put it on."
        case .gearItem: "This is one piece of gear and what it does. It only works while you wear it."
        case .consumable: "This is something from your bag. It works once, and then it's gone."
        case .stall: "The stall is the game's shop. It sells things for coins you earned, never for real money. It has new things every week."
        case .offer: "This is one thing for sale at the stall. It costs coins you earned in the game."
        case .coins: "This lists every coin you've earned and spent."
        case .savings: "Pick a real treat and a number of coins. Reach it, then buy yourself the treat. No coins are spent."
        case .levels: "XP raises your level. This shows what each level gives you."
        case .titles: "A title is a name shown under yours. You earn them by doing things, and you wear one at a time."
        case .look: "Change how you look: the colour of your route, the frame on your marker and the frame on your crest."
        case .changeClass: "Your class decides which quests you get and what earns the most XP. Your old class keeps its level."
        case .profile: "This tells the app how you like to travel, so routes and quests fit you. It doesn't change your level."
        case .bike: "Tell the app about your bike, so routes only use roads and paths it can manage."
        case .suitsYou: "Set how far and how steep you like to go. Routes try to stay inside this."
        case .settings: "Change how the app works: units, voice, reminders and your account."
        case .integrations: "Connect other apps, so your finished journeys show up there too."
        case .friends: "Friends can share quests with you and see your finished journeys, if you let them. They never see where you are."
        case .findFriend: "Search for a player by their character's name, then ask to be friends. They have to say yes."
        case .player: "This is another player. You can invite a friend to a quest, or block or report someone."
        case .party: "A party is a group of friends doing the same quest."
        case .blocked: "People you've blocked can't find you or see your journeys. Unblock them here."
        case .report: "Tell us if a player's name or behaviour is not OK. They aren't told who reported them."
        case .search: "Find a real place, then plan a route to it."
        }
    }
}

/// The "?" in a page's corner. It opens a small bubble under itself; a tap anywhere closes it.
struct HintButton: View {
    let hint: PageHint
    var background: Color?
    @State private var open = false

    init(_ hint: PageHint, background: Color? = nil) {
        self.hint = hint
        self.background = background
    }

    var body: some View {
        IconCircleButton(symbol: "questionmark", background: background) { open = true }
            .accessibilityLabel("What is this?")
            .accessibilityIdentifier("page.hint")
            .popover(isPresented: $open, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                // Set very large, the words scroll rather than run off the screen.
                ViewThatFits(in: .vertical) {
                    words
                    ScrollView { words }
                }
                .frame(idealWidth: 290, maxWidth: 290)
                // Tabletop's words are white on the board and dark on a card: this is a card.
                .onCard()
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Skin.current == .lanternlight ? Theme.Colors.surface : Theme.Colors.sheet)
            }
    }

    private var words: some View {
        Text(hint.text)
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Colors.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .accessibilityIdentifier("page.hint.text")
    }
}
