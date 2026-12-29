import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Districts in the Journal (0.9.0): every named area passed through, how much of
/// it is explored (a percentage once its roads are known, else a count of tiles),
/// whether it is yours and what it pays.
struct DistrictsSection: View {
    @Environment(AppContainer.self) private var container

    var body: some View {
        let store = container.districts
        VStack(alignment: .leading, spacing: 14) {
            // The one here, when it is close to a milestone: "Rotherhithe is 47% explored. 3% to make it yours."
            if let line = store.milestoneLine {
                Text(line).font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.sageText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("districts.milestone")
            }
            if let error = store.error, store.districts.isEmpty { ErrorLine(text: error) }
            if store.loaded, store.districts.isEmpty {
                EmptyState(icon: .village, title: "No districts yet",
                           message: "Ride, run or walk through a named part of town to add it here.")
                    .accessibilityIdentifier("districts.empty")
            } else if !store.districts.isEmpty {
                RowList(store.districts) { district in
                    NavigationLink { DistrictPage(district: district) } label: { DistrictRow(district: district) }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("districtRow")
                }
                Text("At 50% a district is yours and pays coins every week while you keep visiting.")
                    .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !store.loaded {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journal.districts")
        .task { await store.refresh() }
    }
}

/// One district: its name and title, how far explored, Yours, what it pays.
struct DistrictRow: View {
    let district: District

    var body: some View {
        HStack(spacing: 12) {
            PercentRing(percent: district.percent, tiles: district.exploredTiles, size: 46, yours: district.yours)
            InfoRow(title: district.name, detail: district.standingTitle,
                    value: district.yours ? "Yours" : district.wasYours ? "Was yours" : nil, chevron: true)
        }
    }
}

extension District {
    /// "The Riverlands", or "In the fog" before it is explored enough for a name.
    var standingTitle: String {
        let full = DistrictCopy.fullName(name: name, title: title, percent: percent)
        guard let comma = full.range(of: ", ") else { return DistrictCopy.inTheFog.capitalizedFirst }
        return String(full[comma.upperBound...]).capitalizedFirst
    }
}

/// How far a district is explored: a ring with its percentage, or (until its roads
/// are known) a plain ring with the count of tiles. Marks at 50% and 90%.
struct PercentRing: View {
    let percent: Double?
    let tiles: Int
    var size: CGFloat = 46
    var yours = false

    var body: some View {
        ZStack {
            Circle().stroke(Theme.Colors.track, lineWidth: size * 0.11)
            if let percent {
                Circle()
                    .trim(from: 0, to: min(1, max(0, percent / 100)))
                    .stroke(yours || percent >= DistrictRules.yoursAtPercent ? Theme.Colors.sageDeep : Theme.Colors.terracotta,
                            style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                ForEach([DistrictRules.yoursAtPercent, DistrictRules.completeAtPercent], id: \.self) { mark in
                    PillShape().fill(Theme.Colors.ink.opacity(0.45))
                        .frame(width: 1.5, height: size * 0.16)
                        .offset(y: -size / 2 + size * 0.055)
                        .rotationEffect(.degrees(mark / 100 * 360))
                }
            }
            VStack(spacing: 0) {
                Text(percent.map { "\(Int(max(0, min(100, $0)).rounded(.down)))%" } ?? "\(tiles)")
                    .font(Theme.Typography.text(size * 0.27, .bold).monospacedDigit())
                    .foregroundStyle(Theme.Colors.ink)
                    .minimumScaleFactor(0.6)
                if percent == nil, size >= 80 {
                    Text(tiles == 1 ? "tile" : "tiles").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                }
            }
            .padding(size * 0.14)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DistrictCopy.progress(percent: percent, tiles: tiles))
    }
}

/// A district's page: its name and title, the ring, whether it is yours, its
/// ledger, the first and last visit, and one button to plan a ride there.
struct DistrictPage: View {
    @Environment(AppContainer.self) private var container
    let district: District
    @State private var page: District?
    @State private var error: String?
    @State private var planning = false

    private var shown: District { page ?? district }

    var body: some View {
        InnerPage(title: shown.name, hint: .district, detail: shown.standingTitle, backId: "district.back") {
            HStack(spacing: 18) {
                PercentRing(percent: shown.percent, tiles: shown.exploredTiles, size: 90, yours: shown.yours)
                VStack(alignment: .leading, spacing: 4) {
                    Text(shown.completed ? "Complete" : shown.yours ? "Yours" : shown.wasYours ? "Was yours" : "Not yours yet")
                        .font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                        .accessibilityIdentifier(shown.completed ? "district.complete" : "district.yours")
                    Text(standingLine).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("district.standing")
                }
                Spacer(minLength: 0)
            }
            .card()
            MapLibreView(styleURL: Config.mapStyleURL(for: .adventure), center: shown.coordinate, zoom: 12.4, cells: [], route: [], markers: [])
                .frame(height: 180)
                .mapFrame()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if let error { ErrorLine(text: error) }
            if let ledger = shown.ledger {
                StatStrip([.init("\(ledger.placesFound)", "Places"), .init("\(ledger.creaturesDefeated)", "Creatures"), .init("\(ledger.questsDone)", "Quests")])
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("district.ledger")
            }
            RowList(visits) { visit in
                InfoRow(icon: .calendar, title: visit.label, value: visit.value).accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("district.visits")
        } actions: {
            Button(DistrictCopy.planButton) { planning = true }
                .buttonStyle(.primary)
                .accessibilityIdentifier("district.plan")
        }
        .fullScreenCover(isPresented: $planning) { PathfinderView(.place(Self.place(for: shown))) }
        .task {
            do {
                page = try await container.districts.page(id: district.id)
                error = nil
            } catch {
                self.error = "Couldn't load this district's ledger. Pull to try again."
            }
        }
        .refreshable {
            page = try? await container.districts.page(id: district.id)
        }
    }

    private var visits: [Fact] {
        func day(_ date: Date) -> String { Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.day().month(.abbreviated)) }
        return [shown.firstVisit.map { Fact(label: "First visit", value: day($0)) }, shown.lastVisit.map { Fact(label: "Last visit", value: day($0)) }].compactMap { $0 }
    }

    private var standingLine: String {
        if shown.yours { return "\(shown.progressLine.capitalizedFirst). \(LoreCopy.purse(shown.weeklyCoins).capitalizedFirst) a week while you keep visiting." }
        return DistrictCopy.standing(shown) ?? shown.progressLine.capitalizedFirst
    }

    /// The district's middle as somewhere to ride to.
    static func place(for district: District) -> Place {
        Place(id: "district-\(district.id)", name: district.name, category: "District", address: nil, mark: .token(.village, ring: .sage),
              coordinate: district.coordinate, source: .pin)
    }
}
