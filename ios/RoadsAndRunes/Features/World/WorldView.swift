import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The World is the home: the map first (design 9a's map with fog of war),
/// used like any maps app — search, tap a place, long-press to drop a pin,
/// then ride there. Quests live on the Quests tab.
struct WorldView: View {
    @Environment(AppContainer.self) private var container
    @State private var model: WorldViewModel?
    @State private var searching = false
    @State private var directionsTo: Place?
    @State private var planAfterClosing: Place?
    @State private var planningFreeRide = false
    @State private var onScreen = false
    @State private var showingLegend = false
    var onOpenCharacter: () -> Void = {}
    /// A quest's marker was tapped (its id), or the board was asked for (nil):
    /// quests are read on their own tab.
    var onOpenQuests: (UUID?) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    content(model)
                } else {
                    ZStack {
                        PageGround().ignoresSafeArea()
                        ProgressView().tint(Theme.Colors.terracotta)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task {
            if model == nil { model = WorldViewModel(container: container) }
            container.location.requestWhenInUse()
            // Today's pledge, for its row under Next up (0.7.3).
            await container.pledges.refresh()
            // The legend awake (0.8.0), for its mark and Next up.
            await container.legends.refresh()
            // The districts passed through (0.9.0), for their names when zoomed out.
            await container.districts.refresh()
        }
        // The map in the hand needs to know thirty metres from fifty; put away, it
        // goes back to the coarse fix that costs nothing. Neither touches a ride's GPS.
        .onAppear {
            onScreen = true
            container.location.startBrowsing()
        }
        .onDisappear {
            onScreen = false
            container.location.startPassive()
        }
        // A ride stops the location manager when it ends; the map must start it again
        // or the player's position stays where the ride finished.
        .onChange(of: container.rideRecorder.isActive) { _, riding in
            guard !riding else { return }
            if onScreen { container.location.startBrowsing() } else { container.location.startPassive() }
            // The world as the journey left it, at once, and round where it ended.
            model?.locateMe()
            model?.rebuildCells()
            if let here = container.location.lastFix?.coordinate, let model { Task { await model.load(around: here, force: true) } }
        }
        .onChange(of: container.location.lastFix) { _, fix in
            guard let fix, let model else { return }
            if model.center == nil { model.center = fix.coordinate }
            // A journey looks after its own world (0.9.2, a roam refreshes it as it
            // goes): the map behind it does not reload every 500 m until it ends.
            guard !container.rideRecorder.isActive else { return }
            Task { await model.load(around: fix.coordinate) }
            // Which district this is, for Next up (0.9.0); the ride asks for its own.
            Task { await container.districts.noticePosition(fix.coordinate) }
            if withAnimation(.snappy, { model.noticeReach() }) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        .onChange(of: container.rideRecorder.localCellStates) { _, _ in model?.rebuildCells() }
        .onChange(of: container.mapPreferences.showFog) { _, _ in model?.rebuildCells() }
        .onChange(of: SkinStore.shared.skin) { _, _ in model?.rebuildCells() }
        .onChange(of: container.mapPreferences.showTiles) { _, _ in model?.readTiles() }
        .onChange(of: model?.openedQuestMarker) { _, quest in
            guard let quest else { return }
            model?.openedQuestMarker = nil
            onOpenQuests(quest)
        }
        .onChange(of: container.sync.latestSummary) { _, summary in
            if let summary {
                Task { await container.pledges.journeyEnded(summary) }
                Task { await container.legends.journeyEnded(summary) }
                Task { await container.districts.journeyEnded(summary) }
            }
            guard summary == nil, let model, let center = model.center else { return }
            Task { await model.load(around: center, force: true) }
        }
    }

    @ViewBuilder
    private func content(_ model: WorldViewModel) -> some View {
        ZStack(alignment: .top) {
            MapLibreView(
                styleURL: worldStyleURL,
                center: model.center ?? container.location.lastFix?.coordinate ?? SampleData.origin,
                zoom: 14,
                cells: model.cells,
                inkWash: model.inkWash,
                // Thinner than in the Journal: the streets under it are still to be ridden.
                inkStrength: 0.8,
                board: model.board,
                reach: model.reach,
                lairTiles: model.lairTiles,
                tiles: model.tiles,
                markers: model.markers + model.cutMarkers,
                // District names, quiet and only zoomed out, with every mark on (0.11.0).
                labels: container.mapPreferences.showEverything ? container.districts.labels : [],
                riderFrame: container.session.inventory?.look?.markerFrame,
                emphasis: styleKey.emphasis,
                leans: true,
                onRegionChanged: { center, _ in Task { await model.load(around: center) } },
                onMarkerTap: { marker in withAnimation(.snappy) { model.tapMarker(marker) } },
                camera: model.camera,
                onMapTap: { coordinate, feature in withAnimation(.snappy) { model.tapMap(at: coordinate, feature: feature) } },
                onLongPress: { coordinate in withAnimation(.snappy) { model.dropPin(at: coordinate) } },
                onVisibleRegionChanged: { model.regionChanged($0) },
                // The ⓘ in the gap between the cards and the tab bar, not under the bar's end.
                attributionMargins: CGPoint(
                    x: Theme.Spacing.md,
                    y: Theme.Layout.tabBarHeight + Theme.Layout.tabBarBottomPadding + 2
                )
            )
            .ignoresSafeArea()
            .clockShade()

            MapEdges(deep: model.selectedPlace == nil && model.selectedObject == nil && model.resultsTitle == nil)

            VStack(spacing: 10) {
                WorldSearchBar(character: container.session.character, onSearch: { searching = true }, onCharacter: onOpenCharacter)
                    .padding(.horizontal, 16)
                if container.location.authorization == .denied {
                    LocationOffCard(line: "Turn it on to see yourself on the map and record rides.")
                        .padding(.horizontal, 16)
                } else if !container.location.isPrecise {
                    LocationOffCard(trouble: .imprecise, line: "Turn on Precise Location to record rides.")
                        .padding(.horizontal, 16)
                }
                if model.worldFailed {
                    WorldFailedPill { await model.retry() }
                } else if model.isLooking {
                    LookingPill()
                }
                Spacer(minLength: 0)
                bottomStack(model)
            }
            .padding(.top, 8)
            // The floating tab bar is drawn over the content, not inset from it.
            .padding(.bottom, Theme.Layout.tabBarClearance)
        }
        .pageGround()
        .fullScreenCover(isPresented: $searching) {
            PlaceSearchScreen(
                search: model.search,
                onPick: { completion in
                    searching = false
                    Task { await model.pick(completion) }
                },
                onSubmit: { text in
                    searching = false
                    Task { await model.submit(text) }
                },
                onShortcut: { shortcut in
                    searching = false
                    Task { await model.runShortcut(shortcut) }
                }
            )
        }
        .fullScreenCover(item: $directionsTo) { place in PathfinderView(.place(place)) }
        // A legend's page (0.8.0), from its mark on the map.
        .sheet(item: Binding(get: { model.openedLegend }, set: { model.openedLegend = $0 })) { legend in
            LegendPage(legendId: legend.id)
        }
        .sheet(isPresented: $showingLegend) { MapLegend() }
        // A creature has a page of its own (0.14.0); a chest or a piece keeps its card over the map.
        .fullScreenCover(item: Binding(
            get: { model.selectedObject.flatMap { $0.kind == .monster && !$0.isLair ? $0 : nil } },
            set: { if $0 == nil { model.closeObject() } }
        ), onDismiss: {
            // The planner cannot rise while the page is still closing.
            if let place = planAfterClosing { planAfterClosing = nil; directionsTo = place }
        }) { object in
            EncounterPage(
                object: object,
                distanceMeters: model.position.map { GeoMath.distance($0, object.coordinate) },
                units: model.units,
                groundRound: model.groundRound?.objectId == object.id ? model.groundRound : nil,
                onPlan: {
                    planAfterClosing = WorldViewModel.place(for: object)
                    model.closeObject()
                },
                onClose: { model.closeObject() }
            )
        }
        .fullScreenCover(isPresented: $planningFreeRide) { PathfinderView() }
    }

    /// Everything that floats over the bottom of the map, as one stack above the tab
    /// bar: one margin, one spacing, every card the same width.
    /// The map's own buttons stand at the trailing edge. Going for a ride is the tab
    /// bar's, and the streak is on Character (0.14.0).
    @ViewBuilder
    private func bottomStack(_ model: WorldViewModel) -> some View {
        let showsToday = model.selectedPlace == nil && model.selectedObject == nil && model.resultsTitle == nil
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                Spacer(minLength: 0)
                mapButtons(model)
            }
            if let claimed = model.recentClaim {
                VStack(spacing: 6) {
                    ClaimToast(object: claimed)
                    if let detail = model.recentClaimDetail {
                        MapPill(text: detail, icon: .sparkles).accessibilityIdentifier("claimSet")
                    }
                    if let quest = model.recentQuestTitle {
                        MapPill(text: "Quest complete: \(quest)", icon: .scroll)
                            .accessibilityIdentifier("claimQuestComplete")
                    }
                }
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if let note = model.cutNote {
                MapPill(text: note, icon: .runeStone)
                    .accessibilityIdentifier("world.cutNote")
                    .transition(.opacity)
            }
            if showsToday {
                NextUpCard(next: model.nextUp, units: model.units, activity: container.session.defaultActivity,
                           pledge: container.pledges.isOn ? container.pledges.today : nil,
                           onLook: look(at: model.nextUp, model)) {
                    act(on: model.nextUp, model)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            bottomCard(model)
        }
        .padding(.horizontal, Theme.Spacing.md)
    }

    /// The frontier chevron, the map's layers and the locate button, at the trailing edge.
    private func mapButtons(_ model: WorldViewModel) -> some View {
        VStack(spacing: 10) {
            // The frontier chevron (0.7.0, ink fog): which way the nearest unexplored tile lies.
            if let bearing = model.frontierBearing {
                Button { model.goToFrontier() } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(Theme.Colors.ink)
                        .rotationEffect(.degrees(bearing))
                        .frame(width: 44, height: 44)
                        .floating(in: KnobShape())
                        .overlay(KnobShape().stroke(Theme.Colors.ink.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [1, 3])))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Nearest unexplored area")
                .accessibilityIdentifier("world.frontier")
            }
            HintButton(.world)
            MapStyleMenu { showingLegend = true }
            IconCircleButton(symbol: "location.fill", foreground: Skin.current == .today || Skin.current == .clear ? nil : Theme.Colors.terracotta) { model.locateMe() }
                .accessibilityLabel("Show my location")
        }
    }

    /// The Next up card itself: a creature or a chest opens its own card.
    private func look(at next: NextUp, _ model: WorldViewModel) -> (() -> Void)? {
        switch next {
        case .creature(let object, _), .treasure(let object, _): return { withAnimation(.snappy) { model.open(object) } }
        default: return nil
        }
    }

    /// The Next up card's one button.
    private func act(on next: NextUp, _ model: WorldViewModel) {
        switch next {
        case .firstRide: planningFreeRide = true
        case .inReach(let object): withAnimation(.snappy) { model.open(object) }
        case .skillPoints: onOpenCharacter()
        case .creature(let object, _), .treasure(let object, _): directionsTo = WorldViewModel.place(for: object)
        case .legend(let legend, _): directionsTo = WorldViewModel.place(for: legend)
        case .quests: onOpenQuests(nil)
        }
    }

    @ViewBuilder
    private func bottomCard(_ model: WorldViewModel) -> some View {
        if let lair = model.selectedObject, lair.isLair {
            // A lair (0.8.0): its tiles to visit, by when, and its great chest.
            LairCard(
                lair: lair,
                distanceMeters: model.position.map { GeoMath.distance($0, lair.coordinate) },
                units: model.units,
                onPlan: { directionsTo = WorldViewModel.place(for: lair) },
                onClose: { withAnimation(.snappy) { model.closeObject() } }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let object = model.selectedObject, object.kind != .monster {
            EncounterCard(
                object: object,
                distanceMeters: model.position.map { GeoMath.distance($0, object.coordinate) },
                units: model.units,
                inReach: model.isWithinReach(object),
                groundRound: model.groundRound?.objectId == object.id ? model.groundRound : nil,
                claiming: model.claiming == object.id,
                claimError: model.claimError,
                onClaim: { Task { await model.claim(object) } },
                onPlan: { directionsTo = WorldViewModel.place(for: object) },
                onClose: { withAnimation(.snappy) { model.closeObject() } }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let place = model.selectedPlace {
            PlaceCard(
                place: place,
                distanceMeters: model.position.map { GeoMath.distance($0, place.coordinate) },
                units: model.units,
                onDirections: { directionsTo = place },
                onClose: { withAnimation(.snappy) { model.closePlace() } },
                // The lamp only on a server that places one fairly (0.6.1+, which sends `combat`):
                // an older one took the coins and on most days placed nothing.
                lampCost: container.session.config?.combat != nil ? WorldViewModel.lampCost : nil,
                lampCheck: model.lampCheck,
                leavingLamp: model.leavingLamp,
                lampError: model.lampError,
                onLamp: { Task { await model.leaveLamp(at: place) } }
            )
            .task(id: place.id) {
                if container.session.config?.combat != nil { await model.checkLamp(at: place) }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let title = model.resultsTitle {
            PlaceResultsCard(
                title: title,
                places: model.results,
                origin: model.position,
                units: model.units,
                isLoading: model.isSearching,
                onSelect: { place in withAnimation(.snappy) { model.select(place) } },
                onClose: { withAnimation(.snappy) { model.clearResults() } }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var worldStyleURL: URL { Config.mapStyleURL(for: styleKey) }

    private var styleKey: Config.MapStyleKey {
        switch container.mapPreferences.mapStyle {
        case .minimal: return .minimal
        case .cycling: return .cycling
        case .detailed: return .detailed
        default: return .adventure
        }
    }
}

struct MapStyleMenu: View {
    @Environment(AppContainer.self) private var container
    /// Opens the key to the marks (MapLegend).
    var onLegend: () -> Void = {}

    var body: some View {
        Menu {
            Button(action: onLegend) { Label("What's on the map", systemImage: "questionmark.circle") }
                .accessibilityIdentifier("world.legend")
            Section("Map") {
                ForEach([MapStyle.minimal, .cycling, .adventure, .detailed], id: \.self) { style in
                    Button {
                        container.mapPreferences.mapStyle = style
                    } label: {
                        Label(Self.title(for: style), systemImage: container.mapPreferences.mapStyle == style ? "checkmark" : "map")
                    }
                }
            }
            // Off: quests, chests and creatures. On: rune stones, lairs, hidden places and the rest too.
            Section("Marks") {
                Button {
                    container.mapPreferences.showEverything.toggle()
                } label: {
                    Label("Show everything", systemImage: container.mapPreferences.showEverything ? "checkmark" : "eye")
                }
                .accessibilityIdentifier("map.showEverything")
                Button {
                    container.mapPreferences.showTiles.toggle()
                } label: {
                    Label("Show tiles", systemImage: container.mapPreferences.showTiles ? "checkmark" : "hexagon")
                }
                .accessibilityIdentifier("map.showTiles")
            }
        } label: {
            KnobFace(symbol: "square.3.layers.3d")
        }
        .accessibilityIdentifier("world.layers")
        .accessibilityLabel("Map style")
    }

    /// What each view is for, since the names alone did not say.
    static func title(for style: MapStyle) -> String {
        switch style {
        case .minimal: return "\(name(for: style)) · just the streets"
        case .cycling: return "\(name(for: style)) · cycleways in green"
        case .adventure: return "\(name(for: style)) · trails and parks"
        case .detailed: return "\(name(for: style)) · everything"
        default: return name(for: style)
        }
    }

    /// The style's short name: "Outdoors" for the trails-and-parks style.
    static func name(for style: MapStyle) -> String {
        style == .adventure ? "Outdoors" : style.rawValue.capitalized
    }
}

/// The world did not come: said on the map, with the way to ask again.
private struct WorldFailedPill: View {
    let retry: () async -> Void
    @State private var trying = false

    var body: some View {
        Button {
            trying = true
            Task { await retry(); trying = false }
        } label: {
            HStack(spacing: 8) {
                if trying { ProgressView().controlSize(.small).tint(Theme.Colors.ink) } else { Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .bold)) }
                Text(trying ? "Trying…" : "The map didn't load. Try again").font(Theme.Typography.captionStrong)
            }
            .foregroundStyle(Theme.Colors.ink)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .floating(in: PillShape())
        }
        .buttonStyle(.pressable)
        .disabled(trying)
        .accessibilityIdentifier("world.retry")
        .transition(.opacity)
    }
}

/// Somewhere new, the server takes a while to put creatures and chests out: a bare map says why.
private struct LookingPill: View {
    /// A quick answer shows nothing at all.
    @State private var shown = false

    var body: some View {
        Group {
            if shown {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.Colors.ink)
                    Text("Looking for creatures…").font(Theme.Typography.captionStrong)
                }
                .foregroundStyle(Theme.Colors.ink)
                .padding(.horizontal, 16).frame(minHeight: 40)
                .floating(in: PillShape())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("world.looking")
                .transition(.opacity)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { shown = true } }
        }
    }
}

/// Lanternlight's map has no cards on it: the night closes in at the top and the bottom,
/// so the words there can be read. Tabletop's board fades into the distance.
private struct MapEdges: View {
    /// The bottom one too, behind the title of what is next.
    let deep: Bool

    var body: some View {
        if Skin.current == .lanternlight {
            VStack(spacing: 0) {
                LinearGradient(colors: [Theme.Colors.cream.opacity(0.7), Theme.Colors.cream.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 130)
                Spacer(minLength: 0)
                if deep {
                    LinearGradient(colors: [Theme.Colors.cream.opacity(0), Theme.Colors.cream.opacity(0.9), Theme.Colors.cream], startPoint: .top, endPoint: .bottom).frame(height: 320)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        } else if Skin.current == .tabletop {
            // The far side of the board, in haze.
            VStack(spacing: 0) {
                LinearGradient(colors: [Color(hex: 0xBFE4FF, alpha: 0.75), Color(hex: 0xBFE4FF, alpha: 0)], startPoint: .top, endPoint: .bottom).frame(height: 130)
                Spacer(minLength: 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}
