import RoadsAndRunesCore
import SwiftUI

/// This week's quest on the Quests tab (docs/ROADMAP.md, 0.6.2): one goal a week,
/// with how far along it is and what it pays.
struct WeekNoticeCard: View {
    let notice: WeekNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow(text: "This week", color: Theme.Colors.sageDeep)
                Spacer()
                Text(standing).font(Theme.Typography.captionStrong.monospacedDigit())
                    .foregroundStyle(notice.done ? Theme.Colors.sageDeep : Theme.Colors.muted)
            }
            Text(notice.title).font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
            ProgressView(value: notice.fraction).tint(Theme.Colors.sageDeep)
                .accessibilityValue("\(notice.progress) of \(notice.target)")
        }
        .padding(16)
        .panel(radius: 26)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("weekNotice")
    }

    private var standing: String {
        if notice.paid { return "Done · reward paid" }
        var parts = ["\(notice.progress) of \(notice.target)"]
        if let coins = notice.coins { parts.append(LoreCopy.purse(coins)) }
        return parts.joined(separator: " · ")
    }
}
