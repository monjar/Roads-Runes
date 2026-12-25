import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Quests tab (0.11.0): the quest in hand, up to three new ones and one story step,
/// each quest once. Everything else is one tap away, under More.
struct QuestsView: View {
    @Environment(AppContainer.self) private var container
    @State private var model: QuestsViewModel?
    /// Navigation state lives in the view so setting it always pushes the detail.
    @State private var selectedQuest: Quest?
    @State private var showingMore = false
    /// A quest to open, handed over from a marker tapped on the World map.
    var openQuest: Binding<UUID?> = .constant(nil)

    var body: some View {
        NavigationStack {
            ScrollView {
                if let model { content(model) }
            }
            .background(Theme.Colors.cream)
            .statusBarBacking()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedQuest) { quest in QuestDetailView(quest: quest) }
            .navigationDestination(isPresented: $showingMore) {
                if let model { QuestsMoreView(model: model) }
            }
            .refreshable {
                await model?.load()
                await container.legends.refreshClues()
            }
            // Back from a quest (started, abandoned) or from a ride, the list and the current quest have changed.
            .onChange(of: selectedQuest) { _, quest in
                if quest == nil { Task { await model?.load() } }
            }
            .onChange(of: container.rideRecorder.isActive) { _, active in
                if !active { Task { await model?.load() } }
            }
            .onChange(of: container.sync.latestSummary) { _, summary in
                if summary != nil { Task { await container.legends.refreshClues() } }
            }
            .onChange(of: openQuest.wrappedValue, initial: true) { _, id in
                guard let id else { return }
                Task { await open(questId: id) }
            }
        }
        .task {
            if model == nil { model = QuestsViewModel(container: container) }
            await model?.load()
        }
        .task { await container.legends.refreshClues() }
    }

    private func content(_ model: QuestsViewModel) -> some View {
        let board = model.board
        return VStack(alignment: .leading, spacing: 14) {
            Text("Quests").font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
            if let error = model.error { ErrorLine(text: error) }
            if let current = board.current {
                CurrentQuestCard(quest: current, units: model.units, canStart: !container.rideRecorder.isActive) {
                    QuickStartCoordinator.shared.handle(.quest(id: current.id), autoStart: true)
                } onOpen: {
                    selectedQuest = current
                }
            }
            if let step = board.story {
                SectionHeader(title: "Story")
                row(step, model, id: "storyRow")
            }
            SectionHeader(title: "New quests")
            if board.fresh.isEmpty {
                if model.isLoading {
                    // Loading is not "nothing here": say it is looking.
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.Colors.terracotta)
                        Text("Finding quests near you…").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("quests.loading")
                } else {
                    Text("No new quests here yet. Tap Find more quests.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                }
            }
            ForEach(board.fresh + (model.showsSpare ? board.spare : [])) { row($0, model) }
            if let note = model.findNote {
                Text(note).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("quests.findNote")
            }
            Button { Task { await model.findMore() } } label: {
                HStack(spacing: 8) {
                    if model.isFinding { ProgressView().controlSize(.small).tint(Theme.Colors.ink) }
                    Text("Find more quests")
                }
            }
            .buttonStyle(.secondaryWide)
            .disabled(model.isFinding)
            .accessibilityIdentifier("quests.findMore")
            QuestShortcut(title: "More", detail: "Bounty, sealed quests, your story and finished quests", icon: .scroll, id: "quests.more") {
                showingMore = true
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, Theme.Layout.tabBarClearance)
    }

    private func row(_ quest: Quest, _ model: QuestsViewModel, id: String = "questRow") -> some View {
        Button { selectedQuest = quest } label: { QuestCard(quest: quest, units: model.units) }
            .buttonStyle(.pressable)
            .accessibilityIdentifier(id)
    }

    /// The quest a World marker pointed at, once the board has it.
    private func open(questId: UUID) async {
        if model == nil { model = QuestsViewModel(container: container) }
        if model?.all.contains(where: { $0.id == questId }) != true { await model?.load() }
        openQuest.wrappedValue = nil
        if let quest = model?.all.first(where: { $0.id == questId }) {
            showingMore = false
            selectedQuest = quest
        }
    }
}

/// A row that leads somewhere: an icon, a label, what is behind it, a chevron.
struct QuestShortcut: View {
    let title: String
    var detail: String?
    let icon: GameIcon
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconShape(icon).foregroundStyle(Theme.Colors.terracottaDeep).frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typography.text(15, .semibold)).foregroundStyle(Theme.Colors.ink)
                    if let detail {
                        Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Colors.muted)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier(id)
    }
}

/// Quest page (0.11.0): the route on the map, what the quest asks in one sentence,
/// how far, how long and what it pays, then one Start button. The story is a tap away.
struct QuestDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    @State private var model: QuestDetailModel?
    @State private var showPlanner = false
    @State private var showsStory = false
    let quest: Quest

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.Colors.cream.ignoresSafeArea()
            if let model { content(model) } else { ProgressView().tint(Theme.Colors.terracotta) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesTabBar()
        // A ride started from here changes the quest (accepted → completed); show the new state.
        .onChange(of: container.rideRecorder.isActive) { _, active in
            if !active { Task { await model?.refresh() } }
        }
        // Only now has the server counted the ride. A finished quest has nothing left to
        // start, so Journey's end closes on the list and not on this page.
        .onChange(of: container.sync.latestSummary?.ride.id) { _, ride in
            guard ride != nil else { return }
            Task {
                await model?.refresh()
                if model?.quest.status == .completed { dismiss() }
            }
        }
        .task {
            if model == nil { model = QuestDetailModel(quest: quest, container: container) }
            await model?.refresh()
            await model?.loadRoute()
            // The other ways come after the quest's own route, which is enough to go on.
            await model?.loadWays()
        }
        .task(id: model?.route?.id) { await model?.readTiles() }
        .fullScreenCover(isPresented: $showPlanner) {
            if let model { PathfinderView(.quest(model.quest)) }
        }
    }

    @ViewBuilder
    private func content(_ model: QuestDetailModel) -> some View {
        let quest = model.quest
        let formatter = UnitFormatter(units: model.units)
        GeometryReader { geometry in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        MapLibreView(
                            styleURL: Config.mapStyleURL(for: .adventure),
                            center: model.position ?? quest.origin,
                            zoom: 12.5,
                            cells: [],
                            route: model.route?.path ?? [],
                            guide: model.guide,
                            tiles: model.tiles,
                            markers: markers(for: quest, route: model.route, focused: model.focusedStop),
                            emphasis: .adventure,
                            onMarkerTap: { marker in
                                guard let poi = model.route?.pois.first(where: { "stop-\($0.id.uuidString)" == marker.id }) else { return }
                                withAnimation(.snappy) { model.focus(poi) }
                            },
                            camera: model.routeCamera
                        )
                        .frame(height: 360)
                        .overlay(alignment: .bottom) {
                            if let stop = model.focusedStop {
                                StopCallout(poi: stop, units: model.units) { withAnimation(.snappy) { model.focus(nil) } }
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 44)
                                    .transition(.opacity)
                            } else {
                                routeStatus(model)
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 44)
                            }
                        }
                        HStack {
                            IconCircleButton(symbol: "chevron.left") { dismiss() }.accessibilityLabel("Back").accessibilityIdentifier("quest.back")
                            Spacer()
                            // Only for a class's own quest: "Open quest" on anyone's read like a button.
                            if quest.characterClass != .any {
                                HStack(spacing: 8) {
                                    ClassEmblem(characterClass: quest.characterClass, size: 22)
                                    Eyebrow(text: "\(ClassStyle.name(quest.characterClass)) quest", color: Theme.Colors.cream)
                                }
                                .foregroundStyle(Theme.Colors.cream)
                                .padding(.horizontal, 14)
                                .frame(height: 40)
                                .background(ClassStyle.color(quest.characterClass), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 16)
                        // The scroll view runs under the status bar; keep the controls below it.
                        .padding(.top, geometry.safeAreaInsets.top + 8)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        if model.offersWays { waysRow(model, formatter: formatter) }
                        VStack(alignment: .leading, spacing: 4) {
                            Eyebrow(text: quest.title, color: ClassStyle.textColor(quest.characterClass))
                            Text(quest.sentence).font(Theme.Typography.voice(26, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("quest.sentence")
                        }
                        HStack(spacing: 8) {
                            FactTile(value: formatter.distance(meters: model.route?.distanceMeters ?? quest.recommendedDistanceKm * 1000), label: "Distance")
                            FactTile(value: formatter.duration(seconds: model.route.map { Double($0.estimatedDurationSeconds) } ?? Double(quest.estimatedDurationMinutes * 60)), label: "Time")
                            FactTile(value: "\(quest.rewards.ac ?? 0)", label: "Coins", valueColor: Theme.Colors.sageDeep)
                        }
                        ForEach(Array(quest.rewards.rewardItems.enumerated()), id: \.offset) { _, item in
                            QuestItemRewardLine(item: item)
                        }
                        // One goal is the sentence itself: until it is under way only how to do it is news.
                        if quest.objectives.count > 1 || quest.status != .available {
                            goals(quest, model)
                        } else if !SealedQuest.isSealed(quest), let how = quest.objectives.first?.how {
                            Text(how).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("quest.how")
                        }
                        if !model.tiles.isEmpty {
                            HStack(spacing: 8) {
                                TileSwatch(standing: .onTheWay)
                                Text(model.tiles.count == 1 ? "1 new tile on this route" : "\(model.tiles.count) new tiles on this route")
                                    .font(Theme.Typography.text(13, .semibold)).foregroundStyle(Theme.Colors.ink)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("quest.tiles")
                        }
                        if let expires = quest.expiresAt, quest.status == .available {
                            Text("Here until \(expires.formatted(date: .abbreviated, time: .omitted))").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        }
                        story(quest)
                        // A promise to go out for it (0.7.3), while it is on the board.
                        if quest.status == .available || quest.status == .accepted {
                            PledgeButton(kind: .quest, targetId: quest.id, targetName: quest.title, mark: .quest)
                        }
                        if quest.status == .accepted || quest.status == .active {
                            Button("Abandon quest") { Task { await model.abandon() } }
                                .font(Theme.Typography.text(14, .semibold))
                                .foregroundStyle(Theme.Colors.muted)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .contentShape(Rectangle())
                                .disabled(model.busy || container.rideRecorder.isActive)
                                .accessibilityIdentifier("quest.abandon")
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 14)
                    .padding(.bottom, 130)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .sheetSurface()
                    .offset(y: -28)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        actions(model)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)
            // Solid, as on the planner: the last line of the quest showed between the buttons.
            .background(Theme.Colors.cream.ignoresSafeArea())
            .background(alignment: .top) {
                LinearGradient(colors: [Theme.Colors.cream.opacity(0), Theme.Colors.cream], startPoint: .top, endPoint: .bottom)
                    .frame(height: 20).offset(y: -20).allowsHitTesting(false)
            }
    }

    private func goals(_ quest: Quest, _ model: QuestDetailModel) -> some View {
        VStack(spacing: 8) {
            let objectives = quest.sortedObjectives
            ForEach(Array(objectives.enumerated()), id: \.element.id) { offset, objective in
                ObjectiveRow(
                    objective: SealedQuestCopy.shown(objective, in: quest),
                    distanceMeters: model.distance(to: objective),
                    units: model.units,
                    index: objective.required ? requiredIndex(objectives, offset) : nil,
                    accent: ClassStyle.color(quest.characterClass),
                    showsHow: !SealedQuest.isSealed(quest)
                )
            }
        }
    }

    /// The quest's own words, for a rider who wants them: shut until tapped.
    @ViewBuilder
    private func story(_ quest: Quest) -> some View {
        let words = quest.narrative.hook ?? quest.description
        if !words.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation(.snappy) { showsStory.toggle() } } label: {
                    HStack(spacing: 8) {
                        IconShape(.openBook).foregroundStyle(Theme.Colors.terracottaDeep).frame(width: 18, height: 18)
                        Text(showsStory ? "Hide story" : "Read story").font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.terracottaDeep)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.Colors.terracottaDeep)
                            .rotationEffect(.degrees(showsStory ? 180 : 0))
                        Spacer(minLength: 0)
                    }
                    .frame(height: 44)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("quest.story")
                if showsStory {
                    Text(words).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("quest.storyText")
                    if let poster = quest.narrative.poster { PosterLine(poster: poster) }
                    if let completion = quest.narrative.completion, quest.status == .completed {
                        Text(completion).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft).italic()
                    }
                }
            }
        }
    }

    /// What the map is waiting for, or why it has no route: never a bare map and silence.
    @ViewBuilder
    private func routeStatus(_ model: QuestDetailModel) -> some View {
        switch model.routeState {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().tint(Theme.Colors.ink).controlSize(.small)
                Text("Drawing the route from where you are…").font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.ink)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Theme.Colors.cream.opacity(0.94), in: Capsule())
            .shadow(color: Theme.Colors.ink.opacity(0.14), radius: 2, y: 1)
            .accessibilityIdentifier("quest.route.loading")
        case .failed:
            HStack(spacing: 10) {
                Text("Couldn't draw the route").font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.ink)
                Button("Try again") { Task { await model.retryRoute() } }
                    .font(Theme.Typography.captionStrong)
                    .foregroundStyle(Theme.Colors.terracottaDeep)
                    .accessibilityIdentifier("quest.route.retry")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Theme.Colors.cream.opacity(0.94), in: Capsule())
            .shadow(color: Theme.Colors.ink.opacity(0.14), radius: 2, y: 1)
        case .idle, .loaded:
            EmptyView()
        }
    }

    /// One chip per way to ride it, under the map: tapping one draws it and makes it the quest's.
    /// Quiet while it loads, and gone if it fails; the quest's own route is enough to go on.
    @ViewBuilder
    private func waysRow(_ model: QuestDetailModel, formatter: UnitFormatter) -> some View {
        switch model.waysState {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).tint(Theme.Colors.muted)
                Text("Finding other ways…").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("quest.ways.loading")
        case .loaded:
            VStack(alignment: .leading, spacing: 6) {
                if model.ways.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        // Every chip as tall as the tallest, badge or no badge.
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(model.ways) { way in
                                Button { Task { await model.choose(way) } } label: {
                                    WayChip(way: way, selected: way.route.id == model.chosenWayId, formatter: formatter)
                                }
                                .buttonStyle(.pressable)
                                .accessibilityLabel(wayAccessibilityLabel(way, formatter: formatter))
                                .accessibilityHint(way.summary)
                                .accessibilityAddTraits(way.route.id == model.chosenWayId ? .isSelected : [])
                                .accessibilityIdentifier("quest.way.\(way.kind.rawValue.lowercased())")
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 2)
                    }
                    .padding(.horizontal, -22)
                    .disabled(container.rideRecorder.isActive)
                }
                if let error = model.wayError {
                    ErrorLine(text: error).accessibilityIdentifier("quest.ways.error")
                }
            }
        case .idle, .failed:
            EmptyView()
        }
    }

    /// "The long way, 14.2 km, 52 min, bonus 60 XP and 10 coins: ride the whole long way".
    private func wayAccessibilityLabel(_ way: QuestWay, formatter: UnitFormatter) -> String {
        var parts = [way.name, formatter.distance(meters: way.route.distanceMeters),
                     formatter.duration(seconds: Double(way.route.estimatedDurationSeconds))]
        if let bonus = way.bonus {
            var pays: [String] = []
            if bonus.xp > 0 { pays.append("\(bonus.xp) XP") }
            if bonus.ac > 0 { pays.append("\(bonus.ac) \(bonus.ac == 1 ? "coin" : "coins")") }
            if !pays.isEmpty {
                let condition = bonus.condition.isEmpty ? "" : ": \(bonus.condition.prefix(1).lowercased() + bonus.condition.dropFirst())"
                parts.append("bonus \(pays.joined(separator: " and "))\(condition)")
            }
        }
        return parts.joined(separator: ", ")
    }

    private func requiredIndex(_ objectives: [Objective], _ offset: Int) -> Int {
        objectives.prefix(offset + 1).filter { $0.required }.count
    }

    private func markers(for quest: Quest, route: RouteOption?, focused: RoutePOI?) -> [MapMarker] {
        var out: [MapMarker] = quest.sortedObjectives.compactMap { objective in
            guard let coordinate = objective.coordinate else { return nil }
            return MapMarker(id: objective.id.uuidString, coordinate: coordinate, kind: objective.status == .completed ? .objectiveDone : .objective, title: objective.title)
        }
        // What the route passes on the way, so the rider can see where the coffee is.
        // Not for a sealed quest: a stop on its way could name the goal (0.7.3).
        let stops: [RoutePOI] = SealedQuest.isSealed(quest) ? [] : Array(route?.pois.prefix(10) ?? [])
        for poi in stops {
            out.append(MapMarker(
                id: "stop-\(poi.id.uuidString)",
                coordinate: poi.coordinate,
                kind: poi.id == focused?.id ? .stopActive : .stop,
                title: poi.name,
                mark: DiscoveryIcon.mark(for: poi.category)
            ))
        }
        return out
    }

    @ViewBuilder
    private func actions(_ model: QuestDetailModel) -> some View {
        let quest = model.quest
        VStack(alignment: .leading, spacing: 8) {
            // What went wrong is said beside the button, not below the fold.
            if let error = model.error { ErrorLine(text: error) }
            switch quest.status {
            case .available, .accepted, .active:
                HStack(spacing: 10) {
                    // Never for a sealed quest: another route would give its goal away.
                    if !SealedQuest.isSealed(quest) {
                        Button("Change route") { showPlanner = true }
                            .buttonStyle(.secondary)
                            .accessibilityIdentifier("quest.change")
                    }
                    Button { Task { await model.start() } } label: { busyLabel("Start quest", busy: model.busy) }
                        .buttonStyle(.primary)
                        .accessibilityIdentifier("quest.start")
                }
                // Not while a new way is being settled: the ride asks for the quest's route.
                .disabled(model.busy || model.isChoosingWay || container.rideRecorder.isActive)
            default:
                Text(quest.status.rawValue.capitalized)
                    .font(Theme.Typography.text(14, .semibold))
                    .foregroundStyle(Theme.Colors.muted)
                    .frame(maxWidth: .infinity)
                    .frame(height: Theme.Layout.primaryButtonHeight)
                    .background(Theme.Colors.surface, in: Capsule())
            }
        }
    }

    /// Keeps the button's width while its request runs.
    private func busyLabel(_ title: String, busy: Bool) -> some View {
        ZStack {
            Text(title).opacity(busy ? 0 : 1)
            if busy { ProgressView().tint(Theme.Colors.cream) }
        }
    }
}

/// A way to ride a quest: its name, how far and how long, and what it pays on top.
private struct WayChip: View {
    let way: QuestWay
    let selected: Bool
    let formatter: UnitFormatter

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(way.name)
                    .font(Theme.Typography.captionStrong)
                    .foregroundStyle(selected ? Theme.Colors.cream : Theme.Colors.ink)
                    .lineLimit(1)
                if let bonus = way.bonus, bonus.xp > 0 || bonus.ac > 0 {
                    Text(bonus.xp > 0 ? "+\(bonus.xp) XP" : "+\(bonus.ac) coins")
                        .font(Theme.Typography.text(10.5, .bold, relativeTo: .caption2))
                        .foregroundStyle(selected ? Theme.Colors.ink : Theme.Colors.sageText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(selected ? Theme.Colors.sageLight : Theme.Colors.sageTint, in: Capsule())
                        .lineLimit(1)
                }
            }
            Text("\(formatter.distance(meters: way.route.distanceMeters)) · \(formatter.duration(seconds: Double(way.route.estimatedDurationSeconds)))")
                .font(Theme.Typography.caption)
                .foregroundStyle(selected ? Theme.Colors.cream.opacity(0.8) : Theme.Colors.muted)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(selected ? Theme.Colors.ink : Theme.Colors.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
