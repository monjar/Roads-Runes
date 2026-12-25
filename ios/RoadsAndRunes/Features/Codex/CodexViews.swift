import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The Codex (docs/WORLD.md): what the world is, the creatures in it, the runes,
/// the people who write the board, and the places found. It lives in
/// the Journal; the character sheet opens the same pages.
struct CodexBrowser<Places: View>: View {
    @Environment(AppContainer.self) private var container
    let codex: Codex?
    /// Fights by effort are on: a creature's page says what it is weak to.
    let showWants: Bool
    @ViewBuilder let places: () -> Places
    @State private var showingPrologue = false

    /// The creatures, then a row for each other chapter: every one a page of its own (0.14.0).
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let codex { creatures(codex) } else { ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity) }
            VStack(spacing: 0) {
                if Skin.current != .tabletop { RowRule() }
                chapter("Legends", id: "legends", icon: .fogDragon, detail: legendsLine) { legends() }
                if let codex {
                    RowRule()
                    chapter("Runes", id: "runes", icon: .runeStone, detail: "\(codex.counts.runesHeld) of \(codex.counts.runesTotal) found") { runes(codex) }
                    RowRule()
                    chapter("People", id: "people", icon: .quillInk, detail: "Who writes the board") { people(codex) }
                    RowRule()
                    chapter("The world", id: "world", icon: .openBook, detail: "What it is, and how it began") { world(codex) }
                }
                RowRule()
                chapter("Places", id: "places", icon: .pin, detail: "The ones you have found") { places() }
            }
            .rowGroup()
        }
        .task { if container.legends.state == nil { await container.legends.refresh() } }
    }

    private var legendsLine: String {
        let met = container.legends.state?.met.count ?? 0
        return met == 0 ? "None met yet" : "\(met) met"
    }

    private func chapter(_ title: String, id: String, icon: GameIcon, detail: String, @ViewBuilder page: @escaping () -> some View) -> some View {
        NavigationLink {
            InnerPage(title: title) { page() }
        } label: { InfoRow(icon: icon, title: title, detail: detail, chevron: true) }
            .buttonStyle(.pressable)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("codex.chapter.\(id)")
    }

    // MARK: The world

    @ViewBuilder
    private func world(_ codex: Codex) -> some View {
        Button { showingPrologue = true } label: { Label("Read the prologue", systemImage: "book.pages") }
            .buttonStyle(.surfacePill)
            .sheet(isPresented: $showingPrologue) {
                PrologueView(finish: "Close") { showingPrologue = false }
            }
        ForEach(codex.entries(in: "WORLD")) { entry in
            CodexPageCard(title: entry.title, paragraphs: entry.body, byline: entry.byName)
        }
    }

    // MARK: Creatures

    @ViewBuilder
    private func creatures(_ codex: Codex) -> some View {
        SectionHeader(title: "Creatures", subtitle: "\(codex.counts.creaturesSeen) met of \(codex.counts.creaturesTotal)")
            .accessibilityIdentifier("codex.creatures.count")
        if codex.creatures.allSatisfy({ $0.state == .unseen }) {
            Text("Get close to one on the map to add it here.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
            ForEach(Array(codex.creatures.enumerated()), id: \.element.id) { index, creature in
                NavigationLink { CreaturePage(creature: creature, runes: codex.runes, showWants: showWants) } label: {
                    CreatureTile(creature: creature, tint: .at(index))
                }
                .buttonStyle(.pressable)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("codex.creature")
            }
        }
    }

    // MARK: Legends (0.8.0)

    /// The legend awake and those defeated, each with its page. The server keeps them, not the codex.
    @ViewBuilder
    private func legends() -> some View {
        let store = container.legends
        let met = store.state?.met ?? []
        Text("Defeated \(store.defeated.count) · met \(met.count)")
            .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            .accessibilityIdentifier("codex.legends.count")
            .task { if store.state == nil { await store.refresh() } }
        if met.isEmpty {
            EmptyState(icon: .fogDragon, title: "No legends met yet",
                       message: store.state?.creaturesUntilNext.map(LegendCopy.untilNext) ?? "Defeat creatures and a legend will wake.")
        }
        RowList(met) { legend in
            NavigationLink { LegendCodexPage(legend: legend) } label: {
                InfoRow(icon: GameIcon.named(legend.icon, or: .forLegend(legend.speciesId ?? "")), title: legend.name,
                        value: legend.status == LegendStatus.defeated ? "Defeated" : (legend.status == LegendStatus.dormant ? "Asleep" : "Awake now"),
                        chevron: true)
            }
            .buttonStyle(.pressable)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("codex.legend")
        }
    }

    // MARK: Runes

    @ViewBuilder
    private func runes(_ codex: Codex) -> some View {
        Text("\(codex.counts.runesHeld) of \(codex.counts.runesTotal) found")
            .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
        ForEach(codex.sixes) { six in
            let inSix = codex.runes.filter { $0.six == six.id }.sorted { $0.order < $1.order }
            if !inSix.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(six.name.prefix(1).uppercased() + six.name.dropFirst()).font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                    Text(six.how).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                        ForEach(Array(inSix.enumerated()), id: \.element.id) { index, rune in
                            NavigationLink { RunePage(rune: rune, six: six) } label: { RuneTile(rune: rune, tint: .at(index)) }
                                .buttonStyle(.pressable)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }

    // MARK: People

    @ViewBuilder
    private func people(_ codex: Codex) -> some View {
        ForEach(codex.people) { person in
            VStack(alignment: .leading, spacing: 6) {
                Text(person.name).font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
                Eyebrow(text: person.role, color: Theme.Colors.terracottaDeep)
                Text(person.page).font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft)
                if let line = person.lines.first {
                    Text("“\(line)”").font(Theme.Typography.caption.italic()).foregroundStyle(Theme.Colors.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        ForEach(codex.entries(in: "PEOPLE")) { entry in
            CodexPageCard(title: entry.title, paragraphs: entry.body, byline: entry.byName,
                          mark: entry.characterClass.flatMap { Mark.crest(CharacterClass.lenient($0)) })
        }
    }
}

/// One page of the codex, signed.
struct CodexPageCard: View {
    let title: String
    let paragraphs: [String]
    let byline: String
    var mark: Mark?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let mark { MarkView(mark).frame(width: 40, height: 40) }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph).font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("— \(byline)").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct CreatureTile: View {
    let creature: CodexCreature
    var tint: GridTile.Tint = .sage

    var body: some View {
        let met = creature.state != .unseen
        GridCell(face: .creature(creature.sigil), title: met ? creature.name : "Not met",
                 detail: met ? (creature.seenOffCount > 0 ? "Defeated" : "Met") : nil, tint: tint, found: met)
    }
}

struct RuneTile: View {
    let rune: CodexRune
    var tint: GridTile.Tint = .sage

    var body: some View {
        GridCell(face: .rune(rune.id), title: rune.name, detail: detail, tint: tint, found: rune.state == .held)
            .accessibilityElement(children: .combine)
            .accessibilityValue(rune.state == .held ? "Found" : "Not yet found")
    }

    private var detail: String? {
        if rune.state == .held { return rune.found > 1 ? "Found \(rune.found)" : "Found" }
        // A Hard rune is findable now: who leaves it (0.8.0).
        if let legend = HardRunes.leftBy[rune.id] { return "From \(legend.name)" }
        return rune.id == "ingwaz" ? "From a lair" : nil
    }
}

/// A creature's page: its picture, what is known of it, its elders.
struct CreaturePage: View {
    let creature: CodexCreature
    let runes: [CodexRune]
    let showWants: Bool

    private var met: Bool { creature.state != .unseen }

    var body: some View {
        HeroPage(face: .creature(creature.sigil), field: Skin.current == .today ? Color(hex: 0x8E4519) : Theme.Colors.terracottaDeep, dim: !met) {
            VStack(alignment: .leading, spacing: 8) {
                Text(met ? creature.name : "Not met yet").font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(met ? creature.page : creature.hint).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if met {
                FactList(facts: facts)
                // What it has left behind, counted (0.7.2): "Left behind: a green scale ×3".
                if let trophies = creature.trophies, trophies.count >= 1 {
                    Text(trophies.line).font(Theme.Typography.bodyStrong).foregroundStyle(Theme.Colors.ink)
                        .accessibilityIdentifier("codex.trophies")
                }
                if let runeName, let action = LoreCopy.shapeAction(runeForm) {
                    Text("\(runeName) is its rune. \(action) near it to use it.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                elders
            }
        }
    }

    private var runeName: String? { runes.first { $0.id == creature.rune }?.name ?? creature.rune?.capitalized }
    private var runeForm: String? { runes.first { $0.id == creature.rune }?.roadForm }

    private var facts: [Fact] {
        var facts: [Fact] = []
        if showWants {
            facts.append(Fact(icon: .sword, label: "Weak to", value: LoreCopy.kinds(creature.wants)))
            if !creature.minds.isEmpty { facts.append(Fact(icon: .resist, label: "Resists", value: LoreCopy.kinds(creature.minds))) }
        }
        facts.append(Fact(icon: .sparkles, label: "Leaves", value: creature.leaves.capitalizedFirst))
        facts.append(Fact(icon: .trophy, label: "Defeated", value: creature.seenOffCount == 1 ? "1 time" : "\(creature.seenOffCount) times"))
        return facts
    }

    @ViewBuilder
    private var elders: some View {
        if !creature.elders.isEmpty {
            SectionHeader(title: "Elders")
            VStack(spacing: 0) {
                ForEach(creature.elders, id: \.tier) { elder in
                    RowRule()
                    InfoRow(icon: elder.seen ? .forSigil(Sigil(creature.sigil)) : .mystery, title: elder.seen ? elder.name : "Not met yet",
                            detail: elder.seen && !elder.flavour.isEmpty ? elder.flavour : nil, dim: !elder.seen)
                }
            }
        }
    }
}

/// A rune's page: the stone, what it means, and the shape that uses it.
struct RunePage: View {
    let rune: CodexRune
    let six: CodexSix

    var body: some View {
        HeroPage(face: .rune(rune.id), field: Theme.Colors.sageDeep, dim: rune.state != .held) {
            VStack(alignment: .leading, spacing: 8) {
                Text(rune.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(rune.gloss).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            }
            FactList(facts: [
                Fact(icon: .runeStone, label: "One of", value: six.name.capitalizedFirst),
                Fact(icon: .trophy, label: "Found", value: rune.state == .held ? (rune.found > 1 ? "\(rune.found) times" : "Once") : "Not yet"),
            ])
            if let action = LoreCopy.shapeAction(rune.roadForm) {
                Text("To use it, \(action.prefix(1).lowercased() + action.dropFirst()) near a creature.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if rune.state != .held {
                // The Hard Six can be found now (0.8.0): which legend leaves each, and the lair's chest.
                Text(HardRunes.howToFind(rune.id) ?? six.how).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("codex.rune.howToFind")
            }
        }
    }
}

/// The codex on its own, opened from the character sheet.
struct CodexScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var codex: Codex?
    @State private var error: String?

    var body: some View {
        InnerPage(title: "Codex") {
            if let error { ErrorLine(text: error) }
            CodexBrowser(codex: codex, showWants: container.session.isEnabled("effort_combat")) {
                Text("The places you have found are in the Journal.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
        }
        .task {
            do { codex = try await container.api.codex() } catch { self.error = error.localizedDescription }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
