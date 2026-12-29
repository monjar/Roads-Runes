import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// A legend's page (0.8.0): its mark in a frame, its health as three phase bars
/// with a notch for each journey, what this phase is weak to and resists with
/// numbers, the journeys so far, "Plan a ride here", its one free move, and how
/// it heals and sleeps. Opened from its mark on the World map and from Next up.
struct LegendPage: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let legendId: UUID
    @State private var planning: Place?
    @State private var confirmingMove = false
    @State private var moved = false

    /// The page with its journeys once loaded; the list's copy until then.
    private var legend: Legend? {
        if let page = container.legends.page, page.id == legendId { return page }
        return container.legends.awake.flatMap { $0.id == legendId ? $0 : nil }
    }

    var body: some View {
        Group {
            if let legend {
                page(legend)
            } else {
                InnerPage(title: "It has gone quiet", hint: .legend, detail: "It isn't awake any more. Another will wake soon.", corner: .fogDragon, closes: true, backId: "legendPage.done") { EmptyView() }
            }
        }
        .task { await container.legends.loadPage(id: legendId) }
        .fullScreenCover(item: $planning) { place in PathfinderView(.place(place)) }
        // A ride planned from here has begun: this page would stand in front of its screen.
        .onChange(of: container.rideRecorder.isActive) { _, riding in
            if riding { dismiss() }
        }
        .accessibilityIdentifier("legendPage")
    }

    private func page(_ legend: Legend) -> some View {
        HeroPage(face: .legend(icon: legend.icon, speciesId: legend.speciesId), hint: .legend, field: Theme.Colors.wizard, closes: true, closeId: "legendPage.done", onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 8) {
                Text(legend.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let flavour = legend.flavour, !flavour.isEmpty {
                    Text(flavour).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let line = whereLine(legend) {
                    Text(line).font(Theme.Typography.bodyStrong).foregroundStyle(Theme.Colors.ink)
                }
            }
            VStack(spacing: 7) {
                ProgressTrack(fraction: Double(legend.healthLeft) / Double(max(1, legend.healthMax)), height: 10, label: "Health")
                HStack {
                    Text("Health \(legend.healthLeft.formatted()) / \(legend.healthMax.formatted())")
                    Spacer()
                    Text(legend.phaseLine)
                }
                .font(Theme.Typography.caption.monospacedDigit()).foregroundStyle(Theme.Colors.muted)
            }
            .accessibilityElement(children: .combine)
            FactList(facts: facts(legend))
            if let phase = legend.currentPhase { hurting(phase) }
            journeys(legend)
            if let error = container.legends.error { ErrorLine(text: error) }
            Text(LegendCopy.healsAndSleeps(healsPerWeek: legend.healsPerWeek, sleepsAfterDays: legend.sleepsAfterDays))
                .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("legendPage.heals")
            if legend.moved {
                Text(moved ? "Moved. It's waiting somewhere new." : "You've moved it once. It stays here now.")
                    .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
                    .accessibilityIdentifier("legendPage.moved")
            }
            if let page = legend.page, !page.isEmpty {
                Text(page).font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            Button("Plan a route to it") { planning = WorldViewModel.place(for: legend) }
                .buttonStyle(.primary)
                .disabled(container.rideRecorder.isActive)
                .accessibilityIdentifier("legendPage.plan")
            if !legend.moved {
                Button(container.legends.moving ? "Moving…" : "Can't reach it? Move it once") { confirmingMove = true }
                    .buttonStyle(.quiet)
                    .disabled(container.legends.moving)
                    .accessibilityIdentifier("legendPage.move")
                    .confirmationDialog("Move \(legend.name)? You can only do this once.", isPresented: $confirmingMove, titleVisibility: .visible) {
                        Button("Move it") {
                            Task { moved = await container.legends.move(legend) }
                        }
                        .accessibilityIdentifier("legendPage.moveConfirm")
                        Button("Keep it here", role: .cancel) {}
                    }
            }
        }
    }

    private func facts(_ legend: Legend) -> [Fact] {
        var facts: [Fact] = []
        if let phase = legend.currentPhase {
            if !phase.weakTo.isEmpty { facts.append(Fact(icon: .sword, label: "Weak to", value: LoreCopy.kinds(phase.weakTo))) }
            if !phase.resists.isEmpty { facts.append(Fact(icon: .resist, label: "Resists", value: LoreCopy.kinds(phase.resists))) }
        }
        if let rune = legend.rune { facts.append(Fact(icon: .runeStone, label: "Leaves behind", value: "\(rune.capitalized) rune", spot: "legendPage.rune")) }
        return facts
    }

    /// "At Stave Hill, 2.4 km away".
    private func whereLine(_ legend: Legend) -> String? {
        var parts: [String] = []
        if let anchor = legend.anchorName, !anchor.isEmpty { parts.append("At \(anchor)") }
        if let here = container.location.lastFix?.coordinate {
            parts.append("\(UnitFormatter(units: container.session.units).distance(meters: GeoMath.distance(here, legend.coordinate))) away")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// What one of each thing takes off it, and how phases break.
    private func hurting(_ phase: LegendPhase) -> some View {
        let sheet = container.session.character?.sheet ?? .neutral
        let constants = container.session.config?.combat ?? CombatConstants()
        return VStack(alignment: .leading, spacing: 8) {
            Text("To hurt it, pass close by").font(Theme.Typography.bodyStrong).foregroundStyle(Theme.Colors.ink)
            ForEach(phase.weakTo + phase.resists, id: \.self) { kind in
                HStack(spacing: 10) {
                    IconShape(.forKind(kind)).fill(Theme.Colors.ink).frame(width: 20, height: 20)
                    Text(LegendCopy.effort(kind, perUnit: phase.perUnit(kind, sheet: sheet, constants: constants, activity: container.session.defaultActivity), units: container.session.units))
                        .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft)
                }
                .accessibilityElement(children: .combine)
            }
            if phase.stopIsNote {
                Text("A stop of a few minutes beside it counts as a note.").font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft)
            }
            // One phase a journey and a day; today's already broke, if it did.
            Text(legend?.phaseBrokenToday == true ? "A phase broke today. The next one can break tomorrow." : "Only one phase breaks a journey, and one a day.")
                .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("legendPage.thisPhase")
    }

    @ViewBuilder
    private func journeys(_ legend: Legend) -> some View {
        let hurt = (legend.journeys ?? []).filter { $0.damage > 0 }
        if !hurt.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Journeys so far").font(Theme.Typography.bodyStrong).foregroundStyle(Theme.Colors.ink)
                ForEach(Array(hurt.enumerated()), id: \.offset) { _, journey in
                    HStack {
                        Text(LegendCopy.journey(journey)).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft)
                        Spacer()
                        Text("Phase \(journey.phase)").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("legendPage.journeys")
        }
    }
}

/// One phase's bar: health left from the left, a notch for each journey.
struct PhaseBar: View {
    let fraction: Double
    var notches: [Double] = []
    var current = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                PillShape().fill(Theme.Colors.track)
                PillShape().fill(current ? Theme.Colors.terracotta : Theme.Colors.hatch)
                    .frame(width: max(0, width * min(1, max(0, fraction))))
                // Where each journey left it: the share taken so far, measured from the full end.
                ForEach(Array(notches.enumerated()), id: \.offset) { _, taken in
                    Rectangle().fill(Theme.Colors.ink)
                        .frame(width: 2, height: geometry.size.height + 4)
                        .offset(x: max(0, min(width - 2, width * (1 - taken) - 1)))
                }
            }
        }
    }
}

// MARK: - Lairs

/// A lair on the World map (0.8.0): what to do and by when, how far along, and what it pays.
struct LairCard: View {
    let lair: WorldObject
    var distanceMeters: Double?
    let units: Units
    let onPlan: () -> Void
    let onClose: () -> Void

    var body: some View {
        let info = lair.lair ?? LairInfo(cells: [])
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                MarkView(.lair).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow(text: "Lair", color: Theme.Colors.sageDeep)
                    Text(lair.shownName).font(Theme.Typography.voice(20, relativeTo: .title3)).foregroundStyle(Theme.Colors.ink).lineLimit(2)
                    if let distanceMeters {
                        Text("\(UnitFormatter(units: units).distance(meters: distanceMeters)) away")
                            .font(Theme.Typography.text(13, .semibold)).foregroundStyle(Theme.Colors.muted)
                    }
                }
                Spacer(minLength: 0)
                IconCircleButton(symbol: "xmark", background: Theme.Colors.surface, size: 34, action: onClose)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("lair.close")
            }
            Text(LairCopy.task(info)).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.ink)
                .accessibilityIdentifier("lair.task")
            HStack(spacing: 10) {
                ProgressTrack(fraction: Double(info.visitedCount) / Double(max(1, info.need)), fill: Theme.Colors.sage)
                Text(LairCopy.progress(visited: info.visitedCount, need: info.need))
                    .font(Theme.Typography.captionStrong.monospacedDigit()).foregroundStyle(Theme.Colors.sageDeep)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lair.progress")
            HStack(alignment: .top, spacing: 8) {
                MarkView(.greatChest).frame(width: 22, height: 22)
                Text(LairCopy.reward).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: onPlan) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                    Text(LegendCopy.planButton)
                }
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("lair.plan")
        }
        .padding(18)
        .floating(in: RoundedRectangle(cornerRadius: Theme.Radius.fitted(Theme.Radius.card), style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lairCard")
    }
}

// MARK: - Treasure maps

/// What a treasure map said when it was used: the clue, and where it will be kept.
struct TreasureClueSheet: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let clue: TreasureClue

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                MarkView(.treasureMap, label: "Treasure map").frame(width: 96, height: 96)
                Spacer()
            }
            Eyebrow(text: "The clue", color: Theme.Colors.terracottaDeep)
            Text(clue.clue).font(Theme.Typography.voice(22, relativeTo: .title2)).foregroundStyle(Theme.Colors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("treasureSheet.clue")
            Text("\(TreasureCopy.howTo(container.session.units)) The clue is kept on the Quests tab.")
                .font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(LoreCopy.done) { dismiss() }
                .buttonStyle(.primary)
                .accessibilityIdentifier("treasureSheet.done")
        }
        .padding(24)
        .pageGround()
        .presentationDetents([.medium])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("treasureSheet")
    }
}

// MARK: - Codex

/// A legend's Codex page: met, or defeated, with its page.
struct LegendCodexPage: View {
    let legend: LegendSummary

    var body: some View {
        HeroPage(face: .legend(icon: legend.icon, speciesId: legend.speciesId), hint: .legend, field: Theme.Colors.wizard) {
            VStack(alignment: .leading, spacing: 8) {
                Text(legend.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let flavour = legend.flavour, !flavour.isEmpty {
                    Text(flavour).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            FactList(facts: [
                Fact(icon: .trophy, label: "A legend", value: legend.status == LegendStatus.defeated ? "Defeated" : "Met"),
            ] + (legend.rune.map { [Fact(icon: .runeStone, label: legend.status == LegendStatus.defeated ? "Left" : "Leaves", value: "The \($0.capitalized) rune")] } ?? []))
            if let page = legend.page, !page.isEmpty {
                Text(page).font(Theme.Typography.body).foregroundStyle(Theme.Colors.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("codex.legendPage")
    }
}
