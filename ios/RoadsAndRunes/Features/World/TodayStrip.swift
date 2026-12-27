import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Whether the streak is safe today, on the Character screen (0.14.0; it stood on the
/// World map before).
struct StreakRow: View {
    let character: Character
    let units: Units

    private var days: Int { character.streakDays ?? 0 }
    private var done: Bool { character.streakActiveToday == true }

    var body: some View {
        InfoRow(icon: .campfire, tone: .red, title: title, detail: line)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("character.streak")
    }

    private var title: String {
        if done { return LoreCopy.streak(max(days, 1)) }
        return days == 0 ? "Start a streak" : LoreCopy.streak(days)
    }

    private var line: String {
        if done {
            let next = [7, 30].first { $0 > days }
            return next.map { "\($0 - days) more \($0 - days == 1 ? "day" : "days") to a bonus" } ?? "Done for today"
        }
        return "Go \(UnitFormatter(units: units).streakGoal) today\(days == 0 ? "" : " to keep it")"
    }
}
