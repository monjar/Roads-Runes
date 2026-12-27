import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

struct RootView: View {
    @Environment(AppContainer.self) private var container
    /// A player from before the world had a premise sees it once (docs/ROADMAP.md, 0.6.0).
    @State private var showPrologue = false

    var body: some View {
        @Bindable var recorder = container.rideRecorder
        @Bindable var sync = container.sync
        Group {
            if container.session.state == .loading {
                ZStack {
                    PageGround().ignoresSafeArea()
                    ProgressView(LoreCopy.loading).font(Theme.Typography.caption).tint(Theme.Colors.terracotta)
                }
            } else if container.session.state != .ready || container.session.isOnboarding {
                // One branch for every onboarding state, so its step survives the character
                // being created (which makes the session ready before the bike and location steps).
                OnboardingFlow()
            } else {
                MainTabView()
            }
        }
        .fullScreenCover(isPresented: $recorder.isActive) {
            NavigationScreen()
        }
        .sheet(item: $recorder.recoverableRide) { state in
            RideRecoverySheet(state: state)
        }
        // One cover for the end of a ride: what the phone knows while the server
        // counts, then the reckoning in its place when it comes.
        .fullScreenCover(isPresented: Binding(
            get: { !recorder.isActive && (sync.latestSummary != nil || (sync.pending != nil && !sync.holdingHidden)) },
            set: { shown in if !shown { container.sync.holdingHidden = true } }
        )) {
            if let summary = container.sync.latestSummary {
                AdventureSummaryView(summary: summary, units: container.session.units) {
                    container.sync.dismissReckoning()
                }
            } else if let pending = container.sync.pending {
                RideHoldingView(pending: pending, timedOut: container.sync.pollTimedOut, units: container.session.units) {
                    container.sync.holdingHidden = true
                }
            }
        }
        .alert("Your phone is full", isPresented: $recorder.lastRideUnsafe) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(RideRecorder.storageFullMessage)
        }
        .fullScreenCover(isPresented: $showPrologue) {
            PrologueView(finish: "Carry on") {
                Prologue.seen = true
                showPrologue = false
            }
        }
        .onChange(of: container.session.state, initial: true) { _, state in
            if state == .ready, !container.session.isOnboarding, !Prologue.seen, !AppContainer.isUITesting {
                showPrologue = true
            }
        }
        // The widgets' snapshot (0.7.3): after Journey's end, when the character
        // moves (a streak kept, a level), and cleared on signing out.
        .onChange(of: container.sync.latestSummary?.ride.id) { _, id in
            if id != nil { WidgetSnapshotWriter.shared.journeyEnded() }
        }
        .onChange(of: WidgetSnapshotWriter.watched(container.session)) { WidgetSnapshotWriter.shared.write() }
        .onChange(of: SkinStore.shared.skin) { container.watch.lookChanged() }
        .tint(Theme.Colors.terracotta)
        .calmWhenAsked()
        // The skin says whether stock controls and the clock are drawn light or dark
        // (docs/SKINS.md); the phone's own setting only matters to Lanternlight.
        .preferredColorScheme(SkinStore.shared.colorScheme)
        .background { PhoneSchemeReader() }
    }
}

/// Tells the skin store whether the phone is set to dark. The scheme SwiftUI hands down
/// is the one asked for above, so this reads the screen's own.
private struct PhoneSchemeReader: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {
        let dark = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        DispatchQueue.main.async { if SkinStore.shared.phoneIsDark != dark { SkinStore.shared.phoneIsDark = dark } }
    }
}

/// World · Quests · Ride · Journal · Character. Ride is a mode, not a tab: its button
/// asks where to.
enum AppTab: Int, CaseIterable, Identifiable {
    case world, quests, journal, character

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .world: return "World"
        case .quests: return "Quests"
        case .journal: return "Journal"
        case .character: return "Character"
        }
    }

    var icon: GameIcon {
        switch self {
        case .world: return .treasureMap
        case .quests: return .scroll
        case .journal: return .openBook
        case .character: return .wizardFace
        }
    }
}

struct MainTabView: View {
    @Environment(AppContainer.self) private var container
    @State private var tab: AppTab = .world
    /// A quest a World marker pointed at, for the Quests tab to open.
    @State private var questToOpen: UUID?
    @State private var tabBar = TabBarVisibility()
    @State private var askingWhereTo = false
    /// What was chosen on the Ride screen, done once it has closed: a ride's own screen
    /// and the planner cannot rise over it.
    @State private var going: RideScreen.Choice?
    @State private var planning = false

    init() {
        UITabBar.appearance().isHidden = true
    }

    var body: some View {
        TabView(selection: $tab) {
            WorldView(
                onOpenCharacter: { withAnimation(.snappy(duration: 0.25)) { tab = .character } },
                onOpenQuests: { quest in
                    questToOpen = quest
                    withAnimation(.snappy(duration: 0.25)) { tab = .quests }
                }
            )
            .tag(AppTab.world).toolbar(.hidden, for: .tabBar)
            QuestsView(openQuest: $questToOpen).tag(AppTab.quests).toolbar(.hidden, for: .tabBar)
            JournalView().tag(AppTab.journal).toolbar(.hidden, for: .tabBar)
            CharacterView().tag(AppTab.character).toolbar(.hidden, for: .tabBar)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !tabBar.isHidden {
                SkinTabBar(selected: $tab) { askingWhereTo = true }
                    .padding(.bottom, Theme.Layout.tabBarBottomPadding)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: tabBar.isHidden)
        .pageGround()
        .environment(tabBar)
        .fullScreenCover(isPresented: $askingWhereTo, onDismiss: go) {
            RideScreen { choice in
                going = choice
                askingWhereTo = false
            }
        }
        .fullScreenCover(isPresented: $planning) { PathfinderView() }
        // A widget's or a Shortcut's link to a tab (0.7.3), once the tabs are up.
        .onChange(of: DeepLinkInbox.shared.destination, initial: true) {
            guard let link = DeepLinkInbox.shared.takeDestination(), let target = AppTab(link: link) else { return }
            withAnimation(.snappy(duration: 0.25)) { tab = target }
        }
        // The first look at the bag after 0.7.2 pays the levels already reached: said once.
        .task { await container.session.refreshInventory() }
        .sheet(isPresented: Binding(
            get: { !container.session.levelRewardsToShow.isEmpty && !container.rideRecorder.isActive },
            set: { shown in if !shown { container.session.levelRewardsToShow = [] } }
        )) {
            LevelRewardsSheet(rewards: container.session.levelRewardsToShow) { container.session.levelRewardsToShow = [] }
        }
        // A quick start (0.7.3): the route card with Start, from Siri, a widget, the board or the Watch.
        .sheet(isPresented: Binding(
            get: { QuickStartCoordinator.shared.isPresented && !container.rideRecorder.isActive },
            set: { shown in if !shown, !QuickStartCoordinator.shared.isStarting { QuickStartCoordinator.shared.dismiss() } }
        )) {
            QuickStartSheet(coordinator: QuickStartCoordinator.shared)
        }
    }

    private func go() {
        defer { going = nil }
        switch going {
        case .anywhere: QuickStartCoordinator.shared.handle(.roam(activity: container.session.defaultActivity), autoStart: true)
        case .plan: planning = true
        case nil: break
        }
    }
}

/// The four tabs with the Ride button standing in the middle: a floating ink capsule,
/// lit names over the dark, the edge of a white board, or a white bar under a thin line.
struct SkinTabBar: View {
    @Environment(AppContainer.self) private var container
    @Binding var selected: AppTab
    let onRide: () -> Void

    /// A skill point waiting and a skill to spend it on: the Character tab says so.
    private var skillWaiting: Bool {
        guard let character = container.session.character else { return false }
        return character.unspentAbilityPoints > 0 && character.abilities.contains(where: \.canUnlock)
    }

    var body: some View {
        let skin = Skin.current
        HStack(spacing: 0) {
            slot(.world)
            slot(.quests)
            RideKnob(title: container.session.defaultActivity.noun.capitalized, action: onRide)
                .frame(width: 84)
                .disabled(container.rideRecorder.isActive)
            slot(.journal)
            slot(.character)
        }
        .padding(.horizontal, skin == .today ? 12 : 8)
        .frame(height: Theme.Layout.tabBarHeight)
        .background { ground(skin) }
        .padding(.horizontal, skin == .today ? 18 : 0)
        // The bar has one height; past this its names would be cut short. Holding a finger
        // on a tab shows it large, as the system's own bar does.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder
    private func ground(_ skin: Skin) -> some View {
        switch skin {
        case .today:
            Capsule().fill(Theme.Colors.ink).shadow(color: .black.opacity(0.28), radius: 9, y: 6)
        case .lanternlight:
            LinearGradient(colors: [Theme.Colors.cream.opacity(0), Theme.Colors.cream.opacity(0.94), Theme.Colors.cream], startPoint: .top, endPoint: .bottom)
                .padding(.top, -44)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        case .tabletop:
            Color.white.ignoresSafeArea(edges: .bottom)
        case .clear:
            Color.white.overlay(alignment: .top) { RowRule() }.ignoresSafeArea(edges: .bottom)
        }
    }

    private func color(_ tab: AppTab) -> Color {
        let chosen = selected == tab
        switch Skin.current {
        case .today: return chosen ? Color(hex: 0xFFF6E8) : Color(hex: 0xC0B6A5)
        case .lanternlight: return chosen ? Theme.Colors.lamp : Theme.Colors.muted
        case .tabletop: return chosen ? Color(hex: 0xC5341F) : Color(hex: 0x1D3F80)
        case .clear: return chosen ? Theme.Colors.ink : Theme.Colors.mutedLight
        }
    }

    private func slot(_ tab: AppTab) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { selected = tab }
        } label: {
            VStack(spacing: 4) {
                IconShape(tab.icon).frame(width: 24, height: 24)
                    .overlay(alignment: .topTrailing) {
                        if tab == .character, skillWaiting {
                            Circle().fill(Theme.Colors.gold).frame(width: 9, height: 9)
                                .offset(x: 4, y: -2)
                                .accessibilityLabel("A skill point to spend")
                        }
                    }
                Text(tab.title).font(Theme.Typography.tab).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(color(tab))
            // The whole slot takes the tap, not only the words.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(tab.title)
        .accessibilityShowsLargeContentViewer { Text(tab.title) }
        .accessibilityAddTraits(selected == tab ? [.isSelected] : [])
    }
}

/// The Ride button in the middle of the tab bar.
struct RideKnob: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(Theme.Typography.voice(18, relativeTo: .headline))
                .foregroundStyle(Theme.Colors.onPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(width: size.width, height: size.height)
                .background { ground }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .offset(y: Skin.current == .today || Skin.current == .clear ? 0 : -14)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Text(title) }
        .accessibilityIdentifier("tab.ride")
    }

    private var size: CGSize {
        switch Skin.current {
        case .today, .lanternlight: return CGSize(width: 74, height: 74)
        case .tabletop: return CGSize(width: 84, height: 74)
        case .clear: return CGSize(width: 82, height: 48)
        }
    }

    @ViewBuilder
    private var ground: some View {
        switch Skin.current {
        case .today:
            Circle().fill(Theme.Colors.primary).overlay(Circle().strokeBorder(Color(hex: 0xF5EAD8), lineWidth: 4))
                .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
        case .lanternlight:
            Circle().fill(Theme.Colors.primary)
                .overlay(Circle().strokeBorder(Theme.Colors.primaryEdge, lineWidth: 1).padding(4))
                .padding(3).lampGlow(14, 0.5)
        case .tabletop:
            ZStack {
                HexShape().fill(Theme.Colors.primaryEdge).offset(y: 5)
                HexShape().fill(Theme.Colors.primary)
            }
        case .clear:
            Capsule().fill(Theme.Colors.primary)
        }
    }
}

extension AdventureSummary: @retroactive Identifiable {
    public var id: UUID { ride.id }
}

extension ActiveRideState: @retroactive Identifiable {
    public var id: UUID { clientRideId }
}
