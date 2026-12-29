import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

@MainActor
@Observable
final class JournalViewModel {
    private(set) var adventures: [AdventureEntry] = []
    private(set) var discoveries: [UserDiscovery] = []
    private(set) var stats: ExplorationStats?
    private(set) var cells: [CellRender] = []
    /// The fog as ink (0.7.0): the paper over ground not yet read, with the read ground cut out.
    private(set) var inkWash: [[Coordinate]] = []
    /// Where runes were cut, drawn on the map (0.7.0).
    private(set) var cuts: [RuneCutInfo] = []
    private(set) var mapCenter: Coordinate?
    /// The world's pages and what this player has met; nil while loading, or with the codex off.
    private(set) var codex: Codex?
    var error: String?
    /// The journeys have come at least once: an empty list means none, not "not yet".
    private(set) var loaded = false
    /// Nothing came, and there is nothing older to show.
    private(set) var failed = false
    private let container: AppContainer

    init(container: AppContainer) { self.container = container }
    var units: Units { container.session.units }

    /// Takes an adventure out of the journal. The server discards the ride, so
    /// its distance and speeds leave the stats with it; XP already earned stays.
    func delete(_ entry: AdventureEntry) async -> Bool {
        do {
            try await container.api.deleteRide(id: entry.ride.id)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        adventures.removeAll { $0.id == entry.id }
        stats = try? await container.api.journalStats()
        return true
    }

    func load() async {
        failed = false
        do {
            adventures = try await container.api.adventures().items
            discoveries = try await container.api.myDiscoveries().items
            stats = try await container.api.journalStats()
            error = nil
            loaded = true
            if container.session.isEnabled("codex") {
                codex = try? await container.api.codex()
            }
        } catch {
            if loaded { self.error = error.localizedDescription } else { failed = true }
        }
        let center = container.location.lastFix?.coordinate ?? adventures.first?.quest?.origin ?? SampleData.origin
        mapCenter = center
        cuts = (try? await container.api.runeCuts()) ?? []
        // The read ground, whether or not the World draws the fog, as one wash.
        let dLat = 8000 / 111_195.0, dLon = 8000 / (111_195.0 * max(0.2, cos(center.latitude * .pi / 180)))
        let box = BoundingBox(minLat: center.latitude - dLat, minLon: center.longitude - dLon,
                              maxLat: center.latitude + dLat, maxLon: center.longitude + dLon)
        if let read = try? await container.api.exploration(in: box) {
            let outlines = container.cellIndexing.outlines(of: read.cells.map(\.h3))
            inkWash = InkFog.wash(bounds: InkFog.padded(box), outlines: outlines)
            cells = []
        } else if let world = try? await container.api.world(center: center, radiusMeters: 8000) {
            cells = FogGrid(indexing: container.cellIndexing).render(serverCells: world.cells, localStates: [:])
        }
    }

    /// A mark where each rune ride was made: "Raido rune ride, by the pond".
    var cutMarkers: [MapMarker] {
        cuts.map { cut in
            MapMarker(id: "cut-\(cut.id)", coordinate: cut.coordinate, kind: .collectable,
                      title: cut.placeName.map { "\(cut.name) rune ride, by \($0)" } ?? "\(cut.name) rune ride",
                      mark: .rune(cut.runeId))
        }
    }

    struct DiscoveryItem: Identifiable, Hashable {
        let summary: DiscoverySummary
        let date: Date?
        let questTitle: String?
        var id: UUID { summary.id }
        var group: String { DiscoveryIcon.group(for: summary.category) }
    }

    /// Discoveries with names and kinds, collected from the adventures that found them.
    var discoveryItems: [DiscoveryItem] {
        var seen: Set<UUID> = []
        var items: [DiscoveryItem] = []
        let dates = Dictionary(discoveries.map { ($0.discoveryId, $0.discoveredAt) }, uniquingKeysWith: { a, _ in a })
        for entry in adventures {
            for summary in entry.discoveries where !seen.contains(summary.id) {
                seen.insert(summary.id)
                items.append(DiscoveryItem(summary: summary, date: dates[summary.id] ?? summary.discoveredAt ?? entry.ride.startedAt, questTitle: entry.quest?.title))
            }
        }
        return items.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// A month and its journeys, the newest first.
    struct Month: Identifiable {
        let start: Date
        let entries: [AdventureEntry]
        var id: Date { start }
        /// "December", with the year when it was another one.
        var title: String {
            let calendar = Calendar.current
            return calendar.isDate(start, equalTo: Date(), toGranularity: .year)
                ? start.formatted(.dateTime.month(.wide)) : start.formatted(.dateTime.month(.wide).year())
        }
    }

    var months: [Month] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: adventures) { calendar.dateInterval(of: .month, for: $0.ride.startedAt)?.start ?? $0.ride.startedAt }
        return groups.map { Month(start: $0.key, entries: $0.value.sorted { $0.ride.startedAt > $1.ride.startedAt }) }.sorted { $0.start > $1.start }
    }
}

enum JournalSection: Int, CaseIterable, Hashable {
    case adventures, discoveries, map, districts, stats

    /// The second segment is the codex (docs/WORLD.md) when it is on: the places
    /// found are its last chapter. The map grew into the Atlas (0.9.0), with the
    /// districts beside it.
    func title(codex: Bool) -> String {
        switch self {
        case .adventures: return "Journeys"
        case .discoveries: return codex ? "Codex" : "Places"
        case .map: return "Atlas"
        case .districts: return "Districts"
        case .stats: return "Stats"
        }
    }

    var identifier: String? {
        switch self {
        case .map: return "journal.segment.atlas"
        case .districts: return "journal.segment.districts"
        default: return nil
        }
    }
}

/// Journal (design 14a/14b): the month in exploration terms, completed quests as
/// entries, the explored world as the collection's cover. Statistics is a tab,
/// not the headline (spec §41–42).
struct JournalView: View {
    @Environment(AppContainer.self) private var container
    @State private var model: JournalViewModel?
    @State private var section: JournalSection = .adventures
    @State private var filter: String? = nil
    @State private var deleting: AdventureEntry?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    TabTitle(title: "Journal", hint: .journal)
                    SegmentedPill(options: JournalSection.allCases, title: { $0.title(codex: codexOn) }, selection: $section,
                                  identifier: { $0.identifier })
                    if let model {
                        if let error = model.error { ErrorLine(text: error) }
                        if model.loaded || section == .districts { page(model) } else if model.failed {
                            LoadFailed(what: "Your Journal didn't load.") { await model.load() }
                        } else {
                            ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity, minHeight: 160)
                                .accessibilityLabel("Loading")
                        }
                    } else {
                        ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, Theme.Layout.tabBarClearance)
            }
            .pageGround()
            .statusBarBacking()
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model?.load() }
            .confirmationDialog(
                "Delete this journey?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { entry in
                Button("Delete journey", role: .destructive) { Task { _ = await model?.delete(entry) } }
                Button("Keep journey", role: .cancel) {}
            } message: { _ in
                Text("It's removed from your Journal and stats. The XP you earned stays.")
            }
        }
        .task {
            if model == nil { model = JournalViewModel(container: container) }
            await model?.load()
        }
        .onChange(of: container.sync.latestSummary) { _, summary in
            if summary == nil { Task { await model?.load() } }
        }
    }

    @ViewBuilder
    private func page(_ model: JournalViewModel) -> some View {
        switch section {
        case .adventures: adventures(model)
        case .discoveries:
            if codexOn {
                CodexBrowser(codex: model.codex, showWants: container.session.isEnabled("effort_combat")) {
                    discoveries(model)
                }
            } else {
                discoveries(model)
            }
        case .map:
            AtlasSection(journal: model)
            mapSection(model)
        case .districts: DistrictsSection()
        case .stats: StatsView(stats: model.stats, units: model.units)
        }
    }

    private var codexOn: Bool { container.session.isEnabled("codex") }

    // MARK: Adventures (14a)

    @ViewBuilder
    private func adventures(_ model: JournalViewModel) -> some View {
        if model.adventures.isEmpty {
            EmptyState(icon: .openBook, title: LoreCopy.emptyJournalTitle, message: LoreCopy.emptyJournalMessage)
        }
        ForEach(model.months) { month in
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: month.title, subtitle: "\(month.entries.count) \(month.entries.count == 1 ? "journey" : "journeys")")
                RowList(month.entries) { entry in
                    NavigationLink { AdventureDetailView(entry: entry, onDelete: { await model.delete(entry) }) } label: {
                        AdventureRow(entry: entry, units: model.units)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("adventureRow")
                    .contextMenu {
                        Button(role: .destructive) { deleting = entry } label: { Label("Delete journey", systemImage: "trash") }
                    }
                }
            }
            .padding(.top, 6)
        }
        // Letters to your future self (0.7.3): where, when, and whether one came back.
        VStack(spacing: 0) {
            if Skin.current != .tabletop { RowRule() }
            NavigationLink { LettersView() } label: { InfoRow(icon: .quillInk, tone: .green, title: "Your letters", detail: "To your future self", chevron: true) }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("journal.letters")
        }
        .rowGroup()
        .padding(.top, 6)
    }

    // MARK: Places found (14b)

    @ViewBuilder
    private func discoveries(_ model: JournalViewModel) -> some View {
        let items = model.discoveryItems
        let groups = ["Natural", "Historical", "Cultural", "Cycling"].filter { g in items.contains { $0.group == g } }
        mapCard(model, height: 210)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FilterChip(text: "All \(items.count)", selected: filter == nil) { filter = nil }
                ForEach(groups, id: \.self) { group in
                    FilterChip(text: "\(group) \(items.filter { $0.group == group }.count)", selected: filter == group) { filter = group }
                }
            }
        }
        let visible = items.filter { filter == nil || $0.group == filter }
        if visible.isEmpty {
            EmptyState(icon: .star, title: "No places found yet", message: "Pass landmarks, parks, pubs and viewpoints to add them here.")
        }
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(visible) { item in
                NavigationLink { DiscoveryDetailView(discoveryId: item.id) } label: {
                    DiscoveryTile(name: item.summary.name, category: item.summary.category, subtitle: subtitle(for: item))
                }
                .buttonStyle(.pressable)
            }
        }
    }

    private func subtitle(for item: JournalViewModel.DiscoveryItem) -> String {
        var parts = [item.group]
        if let date = item.date { parts.append(date.formatted(.dateTime.day().month(.abbreviated))) }
        if let quest = item.questTitle { parts.append(quest) }
        return parts.joined(separator: " · ")
    }

    // MARK: Map

    /// Under the Atlas: the tiles explored, and what the paper means.
    @ViewBuilder
    private func mapSection(_ model: JournalViewModel) -> some View {
        if let stats = model.stats {
            HStack(spacing: 8) {
                FactTile(value: "\(stats.cellsVisited)", label: "Tiles visited")
                FactTile(value: "\(stats.cellsExplored)", label: "Fully explored")
                FactTile(value: "\(stats.cellsDiscovered ?? 0)", label: "From quests")
            }
            Text("The fog is where you haven't been. Go there to fill in the map.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
        }
    }

    private func mapCard(_ model: JournalViewModel, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            MapLibreView(
                styleURL: Config.mapStyleURL(for: .adventure),
                center: model.mapCenter ?? SampleData.origin,
                zoom: 11.5,
                cells: model.cells,
                inkWash: model.inkWash,
                route: [],
                markers: model.cutMarkers
            )
            .allowsHitTesting(false)
            if let stats = model.stats {
                StatusPill(text: "\(stats.cellsVisited) tiles · \(stats.cellsExplored) fully explored").padding(12)
            }
        }
        .frame(height: height)
        .background(Theme.Colors.surface)
        .mapFrame()
    }
}

/// A journey in the Journal: its quest's crest or how it was travelled, its name, when
/// and how far, and what it earned.
struct AdventureRow: View {
    let entry: AdventureEntry
    let units: Units

    var body: some View {
        InfoRow(
            icon: entry.quest.map { GameIcon.crest($0.characterClass.rawValue) } ?? .forActivity(entry.ride.activity?.rawValue ?? "RIDE"),
            title: entry.quest?.title ?? entry.ride.title ?? LoreCopy.free(entry.ride.activity),
            detail: "\(day), \(UnitFormatter(units: units).distance(meters: entry.ride.distanceMeters))",
            value: "+\(entry.xpAwarded) XP",
            chevron: true
        )
    }

    private var day: String {
        let calendar = Calendar.current, date = entry.ride.startedAt
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// Exploration-first statistics (spec §42); speed stays secondary.
struct StatsView: View {
    let stats: ExplorationStats?
    let units: Units

    var body: some View {
        if let stats {
            let f = UnitFormatter(units: units)
            VStack(spacing: 12) {
                StatStrip([.init(f.area(squareKilometers: Double(stats.cellsVisited) * 0.1053), "Explored"), .init(f.distance(meters: stats.totalDistanceMeters), "Travelled")])
                StatStrip([.init("\(stats.questsCompleted)", "Quests"), .init("\(stats.discoveriesFound)", "Places")])
                StatStrip([.init("\(stats.cellsVisited)", "Tiles"), .init(f.elevation(meters: stats.totalElevationMeters), "Climbed")])
            }
            VStack(spacing: 0) {
                if Skin.current != .tabletop { RowRule() }
                InfoRow(icon: .treasureMap, tone: .blue, title: "New roads", value: f.distance(meters: stats.newTerritoryKm * 1000))
                RowRule()
                InfoRow(icon: .openBook, tone: .purple, title: "Story quests", value: "\(stats.storyQuestsCompleted)")
                if let average = stats.averageSpeedMps {
                    RowRule()
                    InfoRow(icon: .road, tone: .green, title: "Average speed", value: f.speed(metersPerSecond: average))
                }
                if let fastest = stats.maxSpeedMps {
                    RowRule()
                    InfoRow(icon: .trophy, tone: .red, title: "Top speed", value: f.speed(metersPerSecond: fastest))
                }
            }
            .rowGroup()
            .padding(.top, 4)
        } else {
            ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
        }
    }
}

struct AdventureDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let entry: AdventureEntry
    /// Removes the adventure; the screen closes when it succeeds.
    var onDelete: (() async -> Bool)? = nil
    @State private var geometry: RideGeometry?
    @State private var notes: String = ""
    @State private var confirmingDelete = false
    @State private var strava: StravaStatus?
    @State private var stravaUpload: String?  // the ride's status, refreshed after a retry
    @State private var stravaError: String?
    @State private var stravaBusy = false

    /// Where this ride stands with Strava: sent (with a link once Strava has made
    /// the activity), failed (with the reason and a retry), or not sent (with the
    /// upload, when connected). Nothing at all when Strava is not connected.
    @ViewBuilder
    private var stravaRow: some View {
        let status = stravaUpload ?? entry.ride.stravaUploadStatus
        if status == "UPLOADED", let url = (refreshed ?? entry.ride).stravaURL {
            Link(destination: url) { Label("Open in Strava", systemImage: "arrow.up.right.square") }.buttonStyle(.surfacePill)
        } else if status == "UPLOADED" || status == "QUEUED" {
            Label(status == "QUEUED" ? "Sending to Strava…" : "On Strava", systemImage: "checkmark.circle")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.sageDeep)
        } else if status == "FAILED" {
            VStack(alignment: .leading, spacing: 4) {
                Text("Couldn't send to Strava. \(stravaError ?? entry.ride.stravaError ?? "Try again.")")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.terracottaDeep)
                Button(stravaBusy ? "Retrying…" : "Try again") { uploadToStrava() }.buttonStyle(.surfacePill).disabled(stravaBusy)
            }
        } else if container.session.isEnabled(FeatureFlag.strava), strava?.connected == true {
            Button(stravaBusy ? "Sending…" : "Upload to Strava") { uploadToStrava() }.buttonStyle(.surfacePill).disabled(stravaBusy)
        }
    }

    private func uploadToStrava() {
        stravaBusy = true
        Task {
            do {
                _ = try await container.api.uploadRideToStrava(rideId: entry.ride.id)
                stravaUpload = "QUEUED"
                stravaError = nil
                // The job runs in the background; look again in a few seconds for the link.
                try? await Task.sleep(for: .seconds(8))
                if let ride = try? await container.api.ride(id: entry.ride.id) {
                    stravaUpload = ride.stravaUploadStatus
                    stravaError = ride.stravaError
                    refreshed = ride
                }
            } catch {
                stravaUpload = "FAILED"
                stravaError = error.localizedDescription
            }
            stravaBusy = false
        }
    }
    @State private var refreshed: Ride?
    @State private var reckoning: AdventureSummary?
    @State private var loadingReckoning = false
    /// The share card (0.7.3) is made from the journey's summary, fetched when asked for.
    @State private var sharing: AdventureSummary?
    @State private var loadingShare = false
    @State private var shareError: String?
    /// The journey as a file (GPX, or FIT for Garmin), downloaded first and then shared.
    @State private var export: ExportRequest?
    @State private var writing = false

    var body: some View {
        let f = UnitFormatter(units: container.session.units)
        GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    MapLibreView(styleURL: Config.mapStyleURL(for: .adventure), center: geometry?.path.first ?? entry.quest?.origin, zoom: 12, cells: [],
                                 route: geometry?.path ?? [], markers: markers, routeColor: LookStyle.routeColor(container.session.inventory))
                        .frame(height: max(260, geo.size.height * 0.42))
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Eyebrow(text: when, color: Theme.Colors.value)
                            Text(entry.quest?.title ?? entry.ride.title ?? LoreCopy.free(entry.ride.activity))
                                .font(Theme.Typography.voice(30, relativeTo: .title)).foregroundStyle(Theme.Colors.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                        }
                        // The model's lines when it wrote some (0.7.2), else the composed entry.
                        if let written = entry.entryToRead, !written.isEmpty {
                            Text(written).font(Theme.Typography.text(15)).foregroundStyle(Theme.Colors.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("journal.entry")
                        }
                        StatStrip([.init(f.distance(meters: entry.ride.distanceMeters), entry.ride.activity == .walk ? "Walked" : entry.ride.activity == .run ? "Run" : "Ridden"),
                                   .init(f.duration(seconds: Double(entry.ride.durationSeconds)), "Time"),
                                   .init("\(entry.xpAwarded)", "XP")])
                        if !entry.discoveries.isEmpty {
                            SectionHeader(title: "Places found", subtitle: "\(entry.discoveries.count)")
                            ruled(entry.discoveries) { discovery in
                                NavigationLink { DiscoveryDetailView(discoveryId: discovery.id) } label: {
                                    HStack(spacing: 12) {
                                        MarkView(DiscoveryIcon.mark(for: discovery.category)).frame(width: 36, height: 36)
                                        InfoRow(title: discovery.name, detail: DiscoveryIcon.group(for: discovery.category), chevron: true)
                                    }
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                        VStack(spacing: 0) {
                            RowRule()
                            Button { withAnimation(.snappy) { writing.toggle() } } label: {
                                InfoRow(icon: .note, title: notes.isEmpty ? "Add a note" : "Your note", detail: notes.isEmpty ? "What made it memorable?" : notes, chevron: !writing)
                            }
                            .buttonStyle(.pressable)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("journal.note")
                            if writing { noteField }
                            // The summary was shown once, at the end of the ride, and never again.
                            RowRule()
                            Button {
                                loadingReckoning = true
                                Task {
                                    reckoning = try? await container.api.rideSummary(id: entry.ride.id)
                                    loadingReckoning = false
                                }
                            } label: { InfoRow(icon: .scroll, title: "Journey's end", detail: loadingReckoning ? "Loading…" : "See what you earned", chevron: true) }
                                .buttonStyle(.pressable)
                                .disabled(loadingReckoning)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("journal.reckoning")
                        }
                        stravaRow
                        if let shareError { ErrorLine(text: shareError) }
                        if onDelete != nil {
                            Button("Delete journey") { confirmingDelete = true }
                                .buttonStyle(.quiet).frame(maxWidth: .infinity)
                                .accessibilityIdentifier("journal.delete")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 24)
                    .sheetSurface()
                    .marksSheetTop()
                    .padding(.top, -24)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .clockShade()
        .background(alignment: .bottom) { Theme.Colors.sheet.frame(height: 300).ignoresSafeArea() }
        .pageGround()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                Button(loadingShare ? "Loading…" : "Share card") {
                    loadingShare = true
                    Task {
                        do {
                            sharing = try await container.api.rideSummary(id: entry.ride.id)
                            shareError = sharing == nil ? "This journey is still being counted. Try again in a moment." : nil
                        } catch {
                            shareError = error.localizedDescription
                        }
                        loadingShare = false
                    }
                }
                .buttonStyle(.primary)
                .disabled(loadingShare)
                .accessibilityIdentifier("journal.share")
                HStack {
                    // The file itself, fetched with the rider's token: a shared link to the API was refused by every app it went to.
                    Button("Save for Garmin") { export = .garminActivity(rideId: entry.ride.id, activity: entry.ride.activity) }
                        .frame(maxWidth: .infinity).accessibilityIdentifier("journal.garmin")
                    Button("Export GPX") { export = .gpx(rideId: entry.ride.id, activity: entry.ride.activity) }
                        .frame(maxWidth: .infinity).accessibilityIdentifier("journal.gpx")
                }
                .buttonStyle(.quiet)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .actionBacking()
        }
        .overlay(alignment: .topLeading) {
            IconCircleButton(symbol: "chevron.left") { dismiss() }
                .accessibilityLabel("Back")
                .accessibilityIdentifier("page.back")
                .padding(.horizontal, 18).padding(.top, 8)
        }
        .overlay(alignment: .topTrailing) { HintButton(.journey).padding(.horizontal, 18).padding(.top, 8) }
        .pushedPage()
        .confirmationDialog("Delete this journey?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete journey", role: .destructive) {
                Task {
                    if let onDelete, await onDelete() { dismiss() }
                }
            }
            Button("Keep journey", role: .cancel) {}
        } message: {
            Text("It's removed from your Journal and stats. The XP you earned stays.")
        }
        .fullScreenCover(item: $reckoning) { summary in
            AdventureSummaryView(summary: summary, units: container.session.units, animated: false) { reckoning = nil }
        }
        .sheet(item: $sharing) { summary in ShareCardSheet(summary: summary) }
        .sheet(item: $export) { ExportFileSheet(request: $0) }
        .task {
            notes = entry.notes ?? ""
            geometry = try? await container.api.rideGeometry(id: entry.ride.id)
            if container.session.isEnabled(FeatureFlag.strava) { strava = try? await container.api.stravaStatus() }
        }
    }

    /// "Today, by bike".
    private var when: String {
        let date = entry.ride.startedAt
        let day = Calendar.current.isDateInToday(date) ? "Today" : Calendar.current.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.day().month(.wide))
        return "\(day), \(entry.ride.activity == .walk || entry.ride.activity == .run ? "on foot" : "by bike")"
    }

    /// Rows on the sheet, which is a card already: lines, never a card in a card.
    private func ruled<Item: Identifiable>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        VStack(spacing: 0) { ForEach(items) { item in RowRule(); row(item) } }
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("What made this \(LoreCopy.journey(entry.ride.activity)) memorable?", text: $notes, axis: .vertical)
                .font(Theme.Typography.text(15))
                .lineLimit(3...6)
                .padding(14)
                .panel(radius: Theme.Radius.tile)
                .accessibilityIdentifier("journal.noteText")
            Button("Save note") {
                withAnimation(.snappy) { writing = false }
                Task { _ = try? await container.api.updateRide(id: entry.ride.id, RidePatch(notes: notes)) }
            }
            .buttonStyle(.surfacePill)
        }
        .padding(.bottom, 12)
    }

    private var markers: [MapMarker] {
        entry.discoveries.map { MapMarker(id: $0.id.uuidString, coordinate: $0.coordinate, kind: .discovery, title: $0.name) }
    }
}

struct DiscoveryDetailView: View {
    @Environment(AppContainer.self) private var container
    let discoveryId: UUID
    @State private var discovery: Discovery?
    @State private var note = ""
    @State private var rating = 0
    @State private var saved = false
    @State private var planning: Place?
    @State private var leavingLetter = false

    /// "Bridge, found today".
    private func foundLine(_ discovery: Discovery) -> String {
        let kind = DiscoveryIcon.group(for: discovery.category)
        guard let date = discovery.userDiscovery?.discoveredAt else { return "\(kind)." }
        return "\(kind), found \(Calendar.current.isDateInToday(date) ? "today" : date.formatted(.dateTime.day().month(.wide)))."
    }

    var body: some View {
        HeroPage(face: .icon(.forPlace(discovery?.category.rawValue ?? "")), hint: .place, field: Theme.Colors.sageDeep) {
            if let discovery {
                VStack(alignment: .leading, spacing: 6) {
                    Text(discovery.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(foundLine(discovery)).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                }
                if let description = discovery.description {
                    Text(description).font(Theme.Typography.body).foregroundStyle(Theme.Colors.ink).fixedSize(horizontal: false, vertical: true)
                }
                // Place lore (0.9.0): Wikidata's line, with its credit.
                if let lore = discovery.loreLine {
                    Text(lore).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("place.lore")
                }
                if let here = container.location.lastFix?.coordinate {
                    StatStrip([.init(UnitFormatter(units: container.session.units).distance(meters: GeoMath.distance(here, discovery.coordinate)), "Away")]
                              + (rating > 0 ? [.init("\(rating) of 5", "You gave it")] : []))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your note").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                    TextField("Stop safely before writing.", text: $note, axis: .vertical)
                        .font(Theme.Typography.text(15))
                        .lineLimit(2...6)
                        .padding(14)
                        .panel(radius: Theme.Radius.tile)
                    HStack(spacing: 6) {
                        ForEach(1...5, id: \.self) { star in
                            Button { rating = star } label: {
                                Image(systemName: star <= rating ? "star.fill" : "star").font(.system(size: 22)).foregroundStyle(Theme.Colors.terracotta)
                                    .frame(minWidth: 36, minHeight: 44)
                            }
                            .buttonStyle(.pressable)
                            .accessibilityLabel("\(star) \(star == 1 ? "star" : "stars")")
                        }
                        Spacer(minLength: 0)
                        Button(saved ? "Saved" : "Save note") {
                            Task {
                                _ = try? await container.api.updateUserDiscovery(id: discoveryId, UserDiscoveryIn(note: note, rating: rating == 0 ? nil : rating))
                                saved = true
                            }
                        }
                        .buttonStyle(.surfacePill)
                    }
                }
                Button { leavingLetter = true } label: { InfoRow(icon: .quillInk, title: "Leave a letter", detail: "A note to your future self.", chevron: true) }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .combine)
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        } actions: {
            if let discovery {
                Button("Ride here") {
                    planning = Place(id: "discovery-\(discovery.id)", name: discovery.name, category: DiscoveryIcon.group(for: discovery.category), address: nil,
                                     mark: DiscoveryIcon.mark(for: discovery.category), coordinate: discovery.coordinate, source: .pin)
                }
                .buttonStyle(.primary)
                .disabled(container.rideRecorder.isActive)
                .accessibilityIdentifier("discovery.ride")
            }
        }
        .fullScreenCover(item: $planning) { place in PathfinderView(.place(place)) }
        .sheet(isPresented: $leavingLetter) {
            if let discovery { LetterSheet(coordinate: discovery.coordinate, placeName: discovery.name) }
        }
        .onChange(of: note) { _, _ in saved = false }
        .task {
            discovery = try? await container.api.discovery(id: discoveryId)
            note = discovery?.userDiscovery?.note ?? ""
            rating = discovery?.userDiscovery?.rating ?? 0
        }
    }
}
