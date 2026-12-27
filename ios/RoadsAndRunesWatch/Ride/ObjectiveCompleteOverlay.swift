import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI
import WatchKit

/// Objective complete (design 16a, the whole screen in one colour): takes over for ~4 s with the
/// rising-triplet haptic, then returns to the arrow. No tap required.
struct ObjectiveCompleteOverlay: View {
    let event: WatchObjectiveCompleted
    let token: Int
    let dismiss: () -> Void

    /// DEFEATED for the phone's GONE, PHASE BROKEN! for a legend's phase (`WristMarks.heading`).
    private var label: String { WristMarks.heading(event) }

    var body: some View {
        VStack(spacing: 6) {
            // What happened, as the phone draws it: the creature defeated, a chest
            // opened, a find; an item found ringed by its rarity.
            MarkView(WristMarks.claim(event), palette: WatchTheme.marks)
                .frame(width: 56, height: 56)
            // DEFEATED, OPENED, FOUND, DONE or PHASE BROKEN!; an older phone sends none.
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .padding(.top, 6)
            Text(event.title)
                .font(.system(size: 17, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
            // An item found: Common, Rare or Legendary.
            if let rarity = WristMarks.rarityWord(event.rarity) {
                Text(rarity)
                    .font(.system(size: 13, weight: .semibold))
            }
            if let detail = event.detail {
                Text(detail)
                    .font(.system(size: 13, weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 10)
            }
            Spacer(minLength: 0)
            if let xp = event.xp {
                Text("+\(xp) XP")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
            } else if let coins = event.coins, coins > 0 {
                Text(LoreCopy.earned(coins))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(WatchTheme.done)
        .ignoresSafeArea()
        .task(id: token) {
            // One tap, from the game's set: a phase broken included.
            TurnHaptics.tap(event.tap)
            try? await Task.sleep(for: .seconds(4))
            dismiss()
        }
        .onTapGesture { dismiss() }
    }
}
