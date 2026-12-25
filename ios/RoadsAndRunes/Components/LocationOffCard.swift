import RoadsAndRunesCore
import SwiftUI

/// Location is turned off for the app, so nothing can be recorded (0.9.3). A ride used
/// to start all the same, count nothing, and say nothing about it.
struct LocationOffCard: View {
    /// What it means where the card stands.
    let line: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "location.slash.fill")
                .font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.Colors.terracottaDeep)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Location is off").font(Theme.Typography.text(15, .semibold)).foregroundStyle(Theme.Colors.ink)
                Text(line).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.onAccent)
            .padding(.horizontal, 14).frame(height: 44)
            .background(Theme.Colors.terracottaDeep, in: PillShape())
            .buttonStyle(.pressable)
            .accessibilityIdentifier("location.settings")
        }
        .padding(12)
        .background(Theme.Colors.terracottaTint, in: RoundedRectangle(cornerRadius: Theme.Radius.fitted(20), style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("location.off")
    }
}
