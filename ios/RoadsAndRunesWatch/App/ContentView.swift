import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI
import WatchKit

struct ContentView: View {
    @Environment(RideStore.self) private var store
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if store.hasRoute || store.isRiding {
                RidePages(isRoaming: store.isRoaming)
            } else if store.planning != nil {
                PlanningScreen()
            } else if let end = store.journeyEnd {
                JourneyEndCard(end: end, token: store.journeyEndToken) {
                    store.dismissJourneyEnd()
                }
            } else {
                IdleScreen()
            }
            if let objective = store.pendingObjective {
                ObjectiveCompleteOverlay(event: objective, token: store.objectiveToken) {
                    store.clearObjective()
                }
                .transition(.opacity)
            } else if store.isAskingStillOut {
                StillOutOverlay()
                    .transition(.opacity)
            }
        }
        .animation(isLuminanceReduced ? nil : .easeInOut(duration: 0.2), value: store.pendingObjective)
        .onChange(of: store.turnCueToken) { _, _ in
            if let cue = store.turnCue { TurnHaptics.play(cue) }
        }
        // The journey's own question (0.9.2): one tap, never a turn's or a fight's.
        .onChange(of: store.isAskingStillOut) { _, asking in
            if asking { TurnHaptics.tap(.notice) }
        }
    }
}

/// A turn, felt: two soft taps as it comes up; when it is here, one for a right
/// turn and two for a left (design 7a), so the wrist says which way without a look.
/// Every tap is named in Core (`WristTap`), where a test keeps a fight's taps
/// apart from these.
enum TurnHaptics {
    static func play(_ cue: TurnCue) {
        switch cue {
        case .approaching:
            tap(.click)
            later(0.25) { tap(.click) }
        case .now(let side):
            tap(side == .left ? .directionDown : .directionUp)
            if side == .left { later(0.45) { tap(.directionDown) } }
        }
    }

    /// A fight beat: one tap, never one a turn uses.
    static func play(_ beat: FightBeat) {
        tap(beat.tap)
    }

    /// Journey's end has come: the journey is over, so no turn is near to be
    /// mistaken for it, and it takes the game's own success tap.
    static func journeyEnded() {
        tap(.success)
    }

    static func tap(_ tap: WristTap) {
        let device = WKInterfaceDevice.current()
        switch tap {
        case .click: device.play(.click)
        case .directionUp: device.play(.directionUp)
        case .directionDown: device.play(.directionDown)
        case .start: device.play(.start)
        case .success: device.play(.success)
        case .failure: device.play(.failure)
        case .notice: device.play(.notification)
        }
    }

    private static func later(_ seconds: Double, _ body: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            body()
        }
    }
}

/// Vertical pages (design 7a + 16a): navigation, the map, quest, ride, controls.
struct RidePages: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var page: RidePage

    init(isRoaming: Bool) {
        _page = State(initialValue: .opening(kept: UserDefaults.standard.string(forKey: RidePage.key), isRoaming: isRoaming))
    }

    var body: some View {
        TabView(selection: $page) {
            Group {
                if isLuminanceReduced {
                    AlwaysOnNavigationScreen()
                } else {
                    NavigationScreen()
                }
            }
            .tag(RidePage.navigation)
            // Directions answer "what do I do next"; the map answers "where am I".
            // Always-On keeps both (0.7.3): the map dims to the route, the rider and
            // the next turn, and moves only now and then.
            MapScreen().tag(RidePage.map)
            QuestScreen().tag(RidePage.quest)
            StatsScreen().tag(RidePage.stats)
            ControlsScreen().tag(RidePage.controls)
        }
        .tabViewStyle(.verticalPage)
        .onChange(of: page) { _, page in UserDefaults.standard.set(page.rawValue, forKey: RidePage.key) }
    }
}

/// The page a journey opens on: the one the rider left the last on, so somebody who
/// rides with the map finds the map.
enum RidePage: String {
    case navigation, map, quest, stats, controls

    static let key = "watch.ridePage"

    /// Never the page with End on it; and with no route there are no turns, so the map.
    static func opening(kept: String?, isRoaming: Bool) -> RidePage {
        let page = kept.flatMap(RidePage.init(rawValue:)) ?? .navigation
        return page == .controls || page == .navigation ? (isRoaming ? .map : .navigation) : page
    }
}

/// Native dark watch face (design 7a): terracotta is the instruction and the
/// route, sage is you and success; system type, numbers heavy.
enum WatchTheme {
    static let accent = Color(red: 0.965, green: 0.627, blue: 0.420)      // #f6a06b terracotta on ink
    static let sage = Color(red: 0.478, green: 0.541, blue: 0.369)        // #7a8a5e
    static let sageLight = Color(red: 0.682, green: 0.749, blue: 0.573)   // #aebf92
    static let secondary = Color(red: 0.753, green: 0.714, blue: 0.647)   // #c0b6a5
    static let tertiary = Color(red: 0.510, green: 0.475, blue: 0.416)    // #82796a
    static let surface = Color(red: 0.165, green: 0.165, blue: 0.165)     // #2a2a2a
    static let cream = Color(red: 0.961, green: 0.918, blue: 0.847)       // #f5ead8
    static let heart = Color(red: 1.0, green: 0.561, blue: 0.561)         // #ff8f8f
    static let success = sage
    static let danger = accent
}

/// "Still out? End ride or keep going." (0.9.2), after a long stop: read at a
/// standstill, so a line and two pills.
struct StillOutOverlay: View {
    @Environment(WatchContainer.self) private var container
    @Environment(RideStore.self) private var store

    var body: some View {
        VStack(spacing: 8) {
            Text(LoreCopy.stillOut(store.activity))
                .font(.system(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("watch.stillOut")
            WatchPill(title: "End \(store.journey)", identifier: "watch.stillOut.end") {
                container.send(.end)
            }
            WatchPill(title: "Keep going", identifier: "watch.stillOut.keepGoing", style: .quiet) {
                container.send(.keepGoing)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.92))
    }
}
