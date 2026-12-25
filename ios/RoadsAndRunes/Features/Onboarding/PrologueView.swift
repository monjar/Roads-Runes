import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// How to play, in five pages, before a class is chosen (docs/VOICE.md): what
/// there is to do and how, each with the mark the player will meet on the map.
/// The same pages open once for a player who already has a character, and again
/// from Settings and the Codex. It replaced four plates of premise that never
/// said what to do.
struct PrologueView: View {
    let finish: String
    let onDone: () -> Void
    @State private var page = 0

    struct Plate {
        let icon: GameIcon
        let line: String
        let more: String
    }

    static let plates: [Plate] = [
        Plate(icon: .cycling, line: "Ride real roads.",
              more: "Plan a ride, a run or a walk from the map. Everything in the game waits on real streets near you."),
        Plate(icon: .chest, line: "Open chests. Gather rune stones.",
              more: "Chests and rune stones sit at real places on the map. Get close, then tap to open or pick up. Chests are full of coins."),
        Plate(icon: .troll, line: "Defeat creatures by riding.",
              more: "Creatures wait at parks, pubs and landmarks. Ride near one and every kilometre, hill and new street wears it down. Tap one to see what it is weak to."),
        Plate(icon: .scroll, line: "Take quests from the board.",
              more: "Quests send you somewhere new for coins and XP. Today's bounty is a creature worth double."),
        Plate(icon: .pointyHat, line: "Grow your character.",
              more: "Level up to learn skills and earn titles. Inscribe runes for their powers. Spend coins on lamps to call a creature to a place you choose."),
    ]

    var body: some View {
        VStack(spacing: 6) {
            TabView(selection: $page) {
                ForEach(Array(Self.plates.enumerated()), id: \.offset) { index, plate in
                    PlateWords(icon: plate.icon, title: plate.line, detail: plate.more)
                        .frame(maxHeight: .infinity)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 8) {
                ForEach(Self.plates.indices, id: \.self) { index in
                    Capsule().fill(index == page ? Theme.Colors.terracotta : Theme.Colors.hatch)
                        .frame(width: index == page ? 20 : 8, height: 8)
                }
            }
            .padding(.bottom, 28)
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(Self.plates.count)")
            Button(page == Self.plates.count - 1 ? finish : "Next") {
                if page == Self.plates.count - 1 { onDone() } else { withAnimation(.snappy) { page += 1 } }
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("prologue.next")
            .padding(.horizontal, 24)
            Button("Skip", action: onDone).buttonStyle(.quiet).accessibilityIdentifier("prologue.skip")
        }
        .padding(.bottom, 8)
        .pageGround()
    }
}

/// Shown once to a player who already had a character: v2 is how to play, which
/// replaced the premise plates every earlier player had seen (v1).
enum Prologue {
    static let seenKey = "prologue.seen.v2"

    static var seen: Bool {
        get { UserDefaults.standard.bool(forKey: seenKey) }
        set { UserDefaults.standard.set(newValue, forKey: seenKey) }
    }
}
