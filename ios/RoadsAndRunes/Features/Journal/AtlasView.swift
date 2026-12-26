import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The Atlas (0.9.0), the Journal's map grown up: every journey of the year on
/// one map (on parchment when that map is on), a calendar with the days you went
/// out marked, and your year in plain rows.
@MainActor
@Observable
final class AtlasModel {
    private(set) var atlas: Atlas?
    private(set) var loading = false
    var error: String?
    var year: Int
    var month: AtlasCalendar.Month
    private let api: any RoadsAndRunesAPI

    init(api: any RoadsAndRunesAPI, today: Date = Date(), calendar: Calendar = .current) {
        self.api = api
        let parts = calendar.dateComponents([.year, .month], from: today)
        let current = parts.year ?? 2026
        year = current
        thisYear = current
        month = AtlasCalendar.Month(year: current, month: parts.month ?? 1)
    }

    let thisYear: Int

    func load() async {
        loading = true
        defer { loading = false }
        do {
            atlas = try await api.atlas(year: year)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func show(year: Int) async {
        guard year <= thisYear, year != self.year else { return }
        self.year = year
        month = AtlasCalendar.Month(year: year, month: year == thisYear ? month.month : 12)
        atlas = nil
        await load()
    }

    func showMonth(_ next: AtlasCalendar.Month) async {
        month = next
        if next.year != year { await show(year: next.year) }
    }

    var paths: [[Coordinate]] { atlas?.traces.map(\.path).filter { $0.count >= 2 } ?? [] }

    /// Where every line of the year fits, for the camera.
    var fit: [Coordinate] {
        let all = paths.flatMap { $0 }
        guard let first = all.first else { return [] }
        var box = BoundingBox(minLat: first.latitude, minLon: first.longitude, maxLat: first.latitude, maxLon: first.longitude)
        for point in all {
            box = BoundingBox(minLat: min(box.minLat, point.latitude), minLon: min(box.minLon, point.longitude),
                              maxLat: max(box.maxLat, point.latitude), maxLon: max(box.maxLon, point.longitude))
        }
        return [Coordinate(latitude: box.minLat, longitude: box.minLon), Coordinate(latitude: box.maxLat, longitude: box.maxLon)]
    }
}

struct AtlasSection: View {
    @Environment(AppContainer.self) private var container
    let journal: JournalViewModel
    @State private var model: AtlasModel?
    @State private var openDay: String?
    @State private var camera: MapCamera?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let model {
                if let error = model.error { ErrorLine(text: error) }
                mapCard(model)
                calendar(model)
                yourYear(model)
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journal.atlas")
        .task {
            if model == nil { model = AtlasModel(api: container.api) }
            await model?.load()
            fitCamera()
        }
        .onChange(of: model?.year) { _, _ in fitCamera() }
        .sheet(item: Binding(get: { openDay.map(DayKey.init) }, set: { openDay = $0?.id })) { day in
            AtlasDaySheet(day: day.id, traces: model?.atlas?.traces(on: day.id) ?? [], adventures: adventures(on: day.id),
                          units: journal.units, ink: inkColor)
                .presentationDetents([.medium, .large])
        }
    }

    private struct DayKey: Identifiable { let id: String }

    private var inkColor: UIColor { LookStyle.routeColor(container.session.inventory) }

    private func fitCamera() {
        guard let fit = model?.fit, fit.count >= 2 else { return }
        camera = MapCamera(fit: fit, padding: UIEdgeInsets(top: 40, left: 30, bottom: 40, right: 30))
    }

    private func adventures(on day: String) -> [AdventureEntry] {
        journal.adventures.filter { Self.dayKey($0.ride.startedAt) == day }
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: Parts

    private func mapCard(_ model: AtlasModel) -> some View {
        ZStack(alignment: .bottomLeading) {
            MapLibreView(
                styleURL: styleURL,
                center: model.fit.first ?? journal.mapCenter ?? SampleData.origin,
                zoom: 11.5,
                cells: journal.cells,
                inkWash: journal.inkWash,
                route: [],
                markers: journal.cutMarkers,
                routeColor: inkColor,
                traces: model.paths,
                interactive: false,
                camera: camera
            )
            if let atlas = model.atlas {
                StatusPill(text: atlas.traces.isEmpty ? "No journeys this year yet" : "\(atlas.traces.count) \(atlas.traces.count == 1 ? "journey" : "journeys") on the map")
                    .padding(12)
            }
        }
        .frame(height: 260)
        .mapFrame()
        .accessibilityIdentifier("atlas.map")
    }

    /// The parchment map when it is on, else the usual Outdoors map.
    private var styleURL: URL {
        return Config.mapStyleURL(for: .adventure)
    }

    // MARK: The calendar

    private static let weekdays = ["M", "T", "W", "T", "F", "S", "S"]

    private func calendar(_ model: AtlasModel) -> some View {
        let days = model.atlas?.daysByKey ?? [:]
        let month = model.month
        let out = days.filter { $0.key.hasPrefix(String(format: "%04d-%02d", month.year, month.month)) }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(monthTitle(month)).font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("atlas.month")
                    Text(out == 0 ? "No days out yet" : "\(out) \(out == 1 ? "day" : "days") out. Tap one to see it.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                }
                Spacer()
                if model.loading { ProgressView().tint(Theme.Colors.terracotta) }
                step("chevron.left", "Month before", "atlas.monthBefore") { await model.showMonth(month.previous) }
                step("chevron.right", "Month after", "atlas.monthAfter") { await model.showMonth(month.next) }
                    .disabled(month.year >= model.thisYear && month.next.year > model.thisYear)
            }
            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    ForEach(Array(Self.weekdays.enumerated()), id: \.offset) { _, letter in
                        Text(letter).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                ForEach(Array(AtlasCalendar.grid(month).enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            dayCell(day.map { AtlasCalendar.key(month, day: $0) }, number: day, days: days)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .padding(bare ? 0 : 12)
            .background {
                if !bare { Color.clear.panel(radius: 22) }
            }
            .onCard()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("atlas.calendar")
    }

    /// The month straight on the page, with no card under it.
    private var bare: Bool { Skin.current == .lanternlight || Skin.current == .clear }

    private func step(_ symbol: String, _ label: String, _ id: String, _ go: @escaping () async -> Void) -> some View {
        Button { Task { await go() } } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.Colors.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func dayCell(_ key: String?, number: Int?, days: [String: AtlasDay]) -> some View {
        if let key, let number {
            let out = days[key]
            Button { if out != nil { openDay = key } } label: {
                ZStack {
                    if out != nil {
                        // Two journeys in a day are said to VoiceOver and shown on the day's page.
                        KnobShape().fill(Skin.current == .tabletop ? Color(hex: 0xFFC93C) : Theme.Colors.terracotta).frame(width: 36, height: 36)
                    }
                    Text("\(number)")
                        .font(Theme.Typography.text(13, out != nil ? .bold : .regular).monospacedDigit())
                        .foregroundStyle(out == nil ? Theme.Colors.inkSoft : Skin.current == .tabletop ? Color(hex: 0x4A2A00) : Theme.Colors.onAccent)
                }
                .frame(height: 38)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            // Not disabled: that greyed the whole month out.
            .allowsHitTesting(out != nil)
            .accessibilityRemoveTraits(out == nil ? .isButton : [])
            .accessibilityLabel(out.map { "\(key), \($0.journeys) \($0.journeys == 1 ? "journey" : "journeys")" } ?? key)
            .accessibilityIdentifier(out != nil ? "atlas.day.\(key)" : "atlas.empty.\(key)")
        } else {
            Color.clear.frame(height: 38)
        }
    }

    private func monthTitle(_ month: AtlasCalendar.Month) -> String {
        var parts = DateComponents()
        parts.year = month.year
        parts.month = month.month
        parts.day = 1
        let date = Calendar.current.date(from: parts) ?? Date()
        return date.formatted(.dateTime.month(.wide).year())
    }

    // MARK: Your year

    @ViewBuilder
    private func yourYear(_ model: AtlasModel) -> some View {
        if let year = model.atlas?.year {
            let f = UnitFormatter(units: journal.units)
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Your \(String(model.year))")
                RowList([
                    Fact(label: "Journeys", value: "\(year.journeys)"),
                    Fact(label: "Distance", value: f.distance(meters: year.distanceMeters)),
                    Fact(label: "New tiles explored", value: "\(year.newTiles)"),
                    Fact(label: "Creatures defeated", value: "\(year.creaturesDefeated)"),
                    Fact(label: "Legends defeated", value: "\(year.legendsDefeated)"),
                    Fact(label: "Rune rides", value: "\(year.runesCut)"),
                    Fact(label: "Districts yours", value: "\(year.districtsYours)"),
                ] + (year.deedsReached.isEmpty ? [] : [Fact(label: "Deeds reached", value: year.deedsReached.joined(separator: ", "))])) { fact in
                    InfoRow(title: fact.label, value: fact.value).accessibilityElement(children: .combine)
                }
                .accessibilityIdentifier("atlas.yourYear")
            }
            if !year.firsts.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Firsts")
                    RowList(year.firsts.enumerated().map { Fact(icon: .star, label: $1.text, value: $1.day.map(Self.shortDay) ?? "", spot: "first-\($0)") }) { fact in
                        InfoRow(icon: fact.icon, title: fact.label, value: fact.value).accessibilityElement(children: .combine)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("atlas.firsts")
            }
        }
    }

    /// "3 Oct" from "2026-10-03".
    static func shortDay(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return key }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        guard let date = Calendar.current.date(from: components) else { return key }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// One day of the calendar: its lines on the map and the journeys made.
struct AtlasDaySheet: View {
    let day: String
    let traces: [AtlasTrace]
    let adventures: [AdventureEntry]
    let units: Units
    let ink: UIColor

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    SheetHandle().frame(maxWidth: .infinity)
                    Text(title).font(Theme.Typography.title).foregroundStyle(Theme.Colors.ink).accessibilityAddTraits(.isHeader)
                    let paths = traces.map(\.path).filter { $0.count >= 2 }
                    if !paths.isEmpty {
                        MapLibreView(styleURL: Config.mapStyleURL(for: .adventure), center: paths.first?.first, zoom: 12,
                                     route: [], routeColor: ink, traces: paths, interactive: false,
                                     camera: MapCamera(fit: paths.flatMap { $0 }, padding: UIEdgeInsets(top: 30, left: 30, bottom: 30, right: 30)))
                            .frame(height: 200)
                            .mapFrame()
                    }
                    if adventures.isEmpty {
                        Text("\(traces.count) \(traces.count == 1 ? "journey" : "journeys") this day.")
                            .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                    ForEach(adventures) { entry in
                        NavigationLink { AdventureDetailView(entry: entry) } label: { AdventureRow(entry: entry, units: units) }
                            .buttonStyle(.pressable)
                            .accessibilityIdentifier("atlas.dayJourney")
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .pageGround()
            .toolbar(.hidden, for: .navigationBar)
        }
        .accessibilityIdentifier("atlas.daySheet")
    }

    private var title: String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return Calendar.current.date(from: components)?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? day
    }
}
