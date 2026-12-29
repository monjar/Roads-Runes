import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// "Where to?" (0.14.0): the Ride button's screen. Two ways to go out, one of them
/// chosen, and one button. The caller does it once this has closed.
struct RideScreen: View {
    enum Choice { case anywhere, plan }

    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var choice: Choice = .plan
    let onGo: (Choice) -> Void

    private var activity: Activity { container.session.defaultActivity }
    /// Ride anywhere is behind the server's flag.
    private var offersAnywhere: Bool { container.session.isEnabled(FeatureFlag.rideAnywhere) }

    var body: some View {
        VStack(spacing: 0) {
            MapLibreView(
                styleURL: Config.mapStyleURL(for: .adventure),
                center: container.location.lastFix?.coordinate ?? SampleData.origin,
                zoom: 14.5,
                riderFrame: container.session.inventory?.look?.markerFrame,
                interactive: false,
                attributionMargins: CGPoint(x: 12, y: 44)
            )
            .ignoresSafeArea(edges: .top)
            .clockShade()
            .overlay(alignment: .topLeading) {
                IconCircleButton(symbol: "chevron.left") { dismiss() }
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("ride.back")
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
            }
            .overlay(alignment: .topTrailing) { HintButton(.ride).padding(.horizontal, 18).padding(.top, 8) }
            VStack(alignment: .leading, spacing: 12) {
                // Set large, the ways to go scroll and the button stays.
                ViewThatFits(in: .vertical) {
                    ways
                    ScrollView(showsIndicators: false) { ways }
                }
                Button { onGo(choice) } label: {
                    Text(choice == .plan ? "Plan a \(activity.noun)" : "Start \(activity.noun)")
                }
                .buttonStyle(.primary)
                .disabled(container.rideRecorder.isActive)
                .accessibilityIdentifier("ride.go")
                .padding(.top, 10)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheetSurface()
            .padding(.top, -30)
            // The map gives way first when the words are set large.
            .layoutPriority(1)
        }
        .background { (Skin.current == .tabletop ? Color.white : Theme.Colors.cream).ignoresSafeArea() }
        .onAppear { if offersAnywhere { choice = .anywhere } }
    }

    private var ways: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where to?").font(Theme.Typography.voice(30, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                .accessibilityAddTraits(.isHeader)
            if offersAnywhere {
                option(.anywhere, title: "Anywhere", line: "No route. Everything on the way counts.", icon: .compass, id: "ride.anywhere")
            }
            option(.plan, title: "Plan a \(activity.noun)", line: "Pick a place, a distance or a mood.", icon: .road, id: "ride.plan")
        }
    }

    private func option(_ value: Choice, title: String, line: String, icon: GameIcon, id: String) -> some View {
        let chosen = choice == value
        return Button { withAnimation(.snappy(duration: 0.2)) { choice = value } } label: {
            HStack(spacing: 14) {
                // The words need the width more than the picture does.
                if !typeSize.isAccessibilitySize { RowIcon(icon, tone: .purple, size: 46) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Theme.Typography.voice(19, relativeTo: .title3)).foregroundStyle(Theme.Colors.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(line).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Image(systemName: "checkmark").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Skin.current == .lanternlight ? Theme.Colors.lamp : Theme.Colors.sageDeep)
                    .opacity(chosen ? 1 : 0)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .panel(radius: 26, selected: chosen)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}
