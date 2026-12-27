import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Runes as the build (docs/ROADMAP.md, 0.7.0): the slots the level has opened,
/// what is inscribed in them, every rune held with its rank, its rune stones and what
/// it does, and a way to go and ride its shape. Only inscribed runes work.
struct RunesScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var state: RunesState?
    @State private var error: String?
    @State private var busy: String?
    @State private var opened: RuneChoice?
    /// The server has no runes (one from before 0.7.0): say so, not a spinner for ever.
    @State private var missing = false

    var body: some View {
        InnerPage(title: "Runes") {
            if missing {
                EmptyState(icon: .runeStone, title: "Runes aren't here yet", message: "Come back another day.")
            } else if let error {
                ErrorLine(text: error)
            }
            if missing {
                EmptyView()
            } else if let state {
                slots(state)
                let held = state.runes.filter(\.held)
                if held.isEmpty {
                    EmptyState(icon: .runeStone, title: "No runes yet",
                               message: "Rune stones turn up at places on the map. Pick one up and its rune is yours.")
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("runes.empty")
                }
                SectionHeader(title: held.isEmpty ? "Still to find" : "Your runes", subtitle: "\(held.count) of \(state.runes.count)")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 18) {
                    ForEach(Array((held + state.runes.filter { !$0.held }).enumerated()), id: \.element.id) { index, rune in
                        Button { opened = RuneChoice(id: rune.id) } label: {
                            GridCell(face: .rune(rune.id), title: rune.name, detail: detail(rune), tint: .at(index), found: rune.held, badge: rune.canRaise)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("rune.\(rune.id)")
                    }
                }
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        }
        .task { await load() }
        .navigationDestination(item: $opened) { choice in
            if let state, let rune = state.runes.first(where: { $0.id == choice.id }) {
                HeldRunePage(rune: rune, full: state.inscribed.count >= state.slots, busy: busy != nil, error: error) {
                    await toggle(rune, state: state)
                } raise: {
                    await raise(rune)
                }
            }
        }
    }

    private struct RuneChoice: Identifiable, Hashable { let id: String }

    /// Loops, triangles and squares are ridden on a bike; a zigzag is run or walked.
    static func cutForms(for activity: Activity) -> Set<String> {
        activity == .run || activity == .walk ? ["ZIGZAG"] : ["LOOP", "TRIANGLE", "SQUARE"]
    }

    /// "Rank I", "1 of 3 stones", "Not found".
    private func detail(_ rune: RuneInfo) -> String {
        guard rune.held else { return "Not found" }
        guard let next = rune.nextRank, rune.shards > 0 else { return "Rank \(LoreCopy.roman(rune.rank))" }
        return "\(min(rune.shards, next.shards)) of \(next.shards) stones"
    }

    private func slots(_ state: RunesState) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if state.inscribed.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nothing inscribed yet").font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                    Text("Only inscribed runes work. Tap a rune of yours to inscribe it.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(Array(state.inscribed.enumerated()), id: \.element) { index, id in
                HStack(spacing: 14) {
                    RowIcon(rune: id, size: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Inscribed").font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.value)
                        Text(state.runes.first { $0.id == id }?.name ?? id.capitalized).font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                        if index == state.inscribed.count - 1 { Text(room(state)).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("runes.slots")
    }

    /// What the other slots are doing.
    private func room(_ state: RunesState) -> String {
        let free = state.slots - state.inscribed.count
        if free > 0 { return "\(free) more \(free == 1 ? "slot is" : "slots are") free." }
        guard state.slotsAtLevel.indices.contains(state.slots) else { return "Every slot is full." }
        return "\(state.slots == 1 ? "Second" : "Third") slot opens at level \(state.slotsAtLevel[state.slots])."
    }

    /// Where a Ground Six rune's stones turn up (backend inventory/config/runes.json, `ground`).
    static func ground(of rune: String) -> String {
        switch rune {
        case "laguz": return "water"
        case "berkano": return "parks, gardens and woods"
        case "eihwaz": return "old and historic places"
        case "ehwaz": return "cycleways and bike shops"
        case "jera": return "farms, orchards and allotments"
        case "algiz": return "viewpoints and peaks"
        default: return "its own kind of place"
        }
    }

    private func load() async {
        do {
            state = try await container.api.runes()
            error = nil
        } catch let failure as APIError where failure.isNotFound {
            missing = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func toggle(_ rune: RuneInfo, state: RunesState) async {
        busy = rune.id
        defer { busy = nil }
        let next = rune.inscribed ? state.inscribed.filter { $0 != rune.id } : state.inscribed + [rune.id]
        do {
            self.state = try await container.api.inscribe(runes: next)
            error = nil
            await container.session.refreshCharacter()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func raise(_ rune: RuneInfo) async {
        busy = rune.id
        defer { busy = nil }
        do {
            state = try await container.api.raiseRune(id: rune.id)
            error = nil
            await container.session.refreshCharacter()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One rune as the build has it: what it does, its rank, and inscribing it.
private struct HeldRunePage: View {
    @Environment(AppContainer.self) private var container
    let rune: RuneInfo
    /// Every open slot has a rune in it already.
    let full: Bool
    let busy: Bool
    let error: String?
    let toggle: () async -> Void
    let raise: () async -> Void
    @State private var cutting = false

    var body: some View {
        HeroPage(face: .rune(rune.id), field: Theme.Colors.sageDeep, dim: !rune.held) {
            VStack(alignment: .leading, spacing: 8) {
                Text(rune.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                if let gloss = rune.gloss {
                    Text(gloss).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if rune.held {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(rune.nextRank.map { "\(rune.shards) of \($0.shards) rune stones" } ?? "Every rank reached")
                        Spacer()
                        Text("Rank \(LoreCopy.roman(rune.rank))")
                    }
                    .font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.ink)
                    ProgressTrack(fraction: rune.nextRank.map { Double(rune.shards) / Double(max(1, $0.shards)) } ?? 1, height: 9)
                    if let next = rune.nextRank {
                        Text("Ranking it up costs \(next.coins.formatted()) coins.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Text(rune.rule).font(Theme.Typography.body).foregroundStyle(Theme.Colors.ink).fixedSize(horizontal: false, vertical: true)
            FactList(facts: (Self.shape(rune.roadForm).map { [Fact(icon: .road, label: "Shape", value: $0)] } ?? [])
                + [Fact(icon: .runeStone, label: "Six", value: "The \(rune.six.capitalized) Six")])
            if let where_ = whereabouts {
                Text(where_).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            } else if rune.held, !rune.inscribed, full {
                Text("Your slots are full. Take a rune out first.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
            } else if rune.held {
                Text("Swap runes for free any time you're not on a journey.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error { ErrorLine(text: error) }
        } actions: {
            if rune.held {
                // The one thing to do next is the big button; the rest are quiet under it.
                if rune.canRaise {
                    raiseButton.buttonStyle(.primary)
                } else if rune.inscribed, canCut {
                    cutButton.buttonStyle(.primary)
                } else if !rune.inscribed {
                    inscribeButton.buttonStyle(.primary)
                }
                HStack(spacing: 28) {
                    if rune.canRaise || rune.inscribed { inscribeButton }
                    if canCut, rune.canRaise || !rune.inscribed { cutButton }
                }
                .buttonStyle(.quiet)
            }
        }
        .fullScreenCover(isPresented: $cutting) { PathfinderView(.rune(rune.id)) }
    }

    /// "A loop": the shape to go in, when it has one.
    private static func shape(_ form: String?) -> String? {
        switch form {
        case "LOOP": return "A loop"
        case "TRIANGLE": return "A triangle"
        case "SQUARE": return "A square"
        case "ZIGZAG": return "A zigzag"
        default: return nil
        }
    }

    private var canCut: Bool {
        rune.roadForm.map { RunesScreen.cutForms(for: container.session.defaultActivity).contains($0) } ?? false
    }

    private var inscribeButton: some View {
        Button(rune.inscribed ? "Take it out" : "Inscribe it") { Task { await toggle() } }
            .disabled(busy || (!rune.inscribed && full))
            .accessibilityIdentifier("rune.\(rune.id).inscribe")
    }

    private var raiseButton: some View {
        Button("Rank it up") { Task { await raise() } }.disabled(busy).accessibilityIdentifier("rune.\(rune.id).raise")
    }

    private var cutButton: some View {
        Button("\(container.session.defaultActivity.verb) its shape") { cutting = true }.accessibilityIdentifier("rune.\(rune.id).cut")
    }

    private var whereabouts: String? {
        guard !rune.held else { return nil }
        // The Hard Six (0.8.0): a legend leaves each, and a lair's great chest holds Ingwaz.
        if let how = HardRunes.howToFind(rune.id) { return how }
        return rune.six == "GROUND" ? "Found only near \(RunesScreen.ground(of: rune.id))." : "Its stones turn up at places on the map."
    }
}

/// The five deeds and the three records, on the sheet (0.7.0): a record of what has
/// been done, not points to spend. Each deed wears the mark of its kind of effort.
struct DeedsCard: View {
    @Environment(AppContainer.self) private var container
    @State private var deeds: DeedsState?
    /// The server could not say (one from before 0.7.0 has no deeds): not a spinner for ever.
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let deeds {
                ForEach(deeds.deeds) { deed in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(deed.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                            Spacer(minLength: 8)
                            Text(line(deed)).font(Theme.Typography.caption.monospacedDigit()).foregroundStyle(Theme.Colors.muted)
                        }
                        ProgressTrack(fraction: deed.next.map { $0 > 0 ? deed.value / $0 : 1 } ?? 1, height: 9)
                    }
                    .accessibilityElement(children: .combine)
                    if deed.id != deeds.deeds.last?.id { RowRule() }
                }
                ForEach(deeds.records) { record in
                    RowRule()
                    HStack {
                        Text(record.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                        Spacer()
                        Text(record.value.map { format($0, record.unit) } ?? "Not yet")
                            .font(Theme.Typography.text(14, .semibold).monospacedDigit()).foregroundStyle(Theme.Colors.value)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else if unavailable {
                LoadFailed(what: "Your deeds didn't load.") { await load() }
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, Skin.current == .tabletop ? 14 : 0)
        .rowGroup()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("character.deeds")
        .task { await load() }
    }

    private func load() async {
        deeds = try? await container.api.deeds()
        unavailable = deeds == nil
    }

    /// "19.5 of 50 km", with the title won so far before it: "First Cut, 1 of 5 shapes".
    private func line(_ deed: DeedsState.Deed) -> String {
        let won = deed.title.map { "\($0), " } ?? ""
        guard let next = deed.next else { return won + format(deed.value, deed.unit) }
        let (value, _) = UnitFormatter(units: container.session.units).converted(deed.value, unit: deed.unit)
        return "\(won)\(number(value)) of \(format(next, deed.unit))"
    }

    private func number(_ value: Double) -> String {
        value >= 100 || value == value.rounded() ? "\(Int(value.rounded()).formatted())" : String(format: "%.1f", value)
    }

    private func format(_ value: Double, _ unit: String) -> String {
        let (value, unit) = UnitFormatter(units: container.session.units).converted(value, unit: unit)
        // "1 shape", not "1 shapes".
        return "\(number(value)) \(value == 1 && unit.count > 2 && unit.hasSuffix("s") ? String(unit.dropLast()) : unit)"
    }
}
