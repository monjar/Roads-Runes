import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

@MainActor
@Observable
final class CharacterViewModel {
    private(set) var bikes: [Bike] = []
    private(set) var riderProfile: RiderProfile?
    var error: String?
    private let container: AppContainer

    init(container: AppContainer) { self.container = container }

    var character: Character? { container.session.character }
    var units: Units { container.session.units }

    func load() async {
        await container.session.refreshCharacter()
        await container.session.refreshInventory()
        bikes = (try? await container.api.bikes()) ?? []
        riderProfile = try? await container.api.riderProfile()
    }

    func unlock(_ ability: AbilityState) async {
        do {
            let updated = try await container.api.unlockAbility(id: ability.ability.id)
            container.session.updateCharacter(updated)
            container.analytics.track(.abilityUnlocked, properties: ["ability": ability.ability.id])
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save(bike: BikeIn, id: UUID?) async {
        do {
            if let id { _ = try await container.api.updateBike(id: id, bike) } else { _ = try await container.api.createBike(bike) }
            bikes = (try? await container.api.bikes()) ?? bikes
        } catch {
            self.error = error.localizedDescription
        }
    }

    func delete(bike: Bike) async {
        do {
            try await container.api.deleteBike(id: bike.id)
            bikes.removeAll { $0.id == bike.id }
        } catch { self.error = error.localizedDescription }
    }

    func save(profile: RiderProfile) async {
        do {
            let kept = try await container.api.updateRiderProfile(profile)
            riderProfile = kept
            container.session.update(riderProfile: kept)
            error = nil
        } catch { self.error = "That wasn't saved. Check your signal, then try again." }
    }
}

/// Character (0.14.0): who you are and your level, a grid of the things you carry, then
/// a short list. Each opens a page of its own.
struct CharacterView: View {
    @Environment(AppContainer.self) private var container
    @State private var model: CharacterViewModel?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                if let model {
                    VStack(alignment: .leading, spacing: 22) {
                        if let character = model.character {
                            CharacterHeader(character: character, crestFrame: container.session.inventory?.look?.crestFrame)
                        }
                        if let error = model.error { ErrorLine(text: error) }
                        grid(model)
                        rows(model)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, Theme.Layout.tabBarClearance)
                }
            }
            .pageGround()
            .statusBarBacking()
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model?.load() }
        }
        .task {
            if model == nil { model = CharacterViewModel(container: container) }
            await model?.load()
        }
    }

    @ViewBuilder
    private func grid(_ model: CharacterViewModel) -> some View {
        let character = model.character
        let inventory = container.session.inventory
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 18) {
            tile("Skills", .spellBook, .sage, detail: skillsLine(character), calls: (character?.unspentAbilityPoints ?? 0) > 0, id: "character.skills") {
                SkillsScreen(model: model)
            }
            // Each only on a server that has it: a 0.7.0 server's sheet carries `inscribed`,
            // a 0.6.2 server's character carries `titlePinned`. An older one has neither.
            if let inscribed = character?.sheet?.inscribed {
                tile("Runes", .runeStone, .scribe, detail: inscribed.isEmpty ? "None inscribed" : "\(inscribed.count) inscribed", id: "character.runes") { RunesScreen() }
            }
            // A 0.7.2 server has a bag: the inventory answered, or the sheet names the gear worn.
            if inventory != nil || character?.sheet?.gear != nil {
                tile("Gear", .tinBell, .terracotta, detail: inventory.map(gearLine), calls: inventory?.bagIsFull == true, id: "character.gear") { GearScreen() }
                tile("The stall", .shop, .wizard, detail: "Spend coins", id: "character.stall") { StallScreen() }
            }
            if character?.titlePinned != nil {
                tile("Titles", .laurels, .gold, detail: "And deeds", id: "character.titles") { TitlesScreen() }
            }
            tile("Friends", .village, .sage, detail: "And parties", id: "character.friends") { FriendsView() }
        }
    }

    private func rows(_ model: CharacterViewModel) -> some View {
        VStack(spacing: 0) {
            if let character = model.character, character.streakDays != nil {
                rule(first: true)
                StreakRow(character: character, units: container.session.units)
            }
            rule()
            NavigationLink { RidingProfileScreen(model: model) } label: {
                InfoRow(icon: .cycling, tone: .green, title: "Riding profile", detail: (model.bikes.first { $0.isDefault } ?? model.bikes.first)?.name, chevron: true)
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("character.riding")
            rule()
            NavigationLink { SettingsView() } label: { InfoRow(drawing: AnyShape(CogShape()), tone: .green, title: "Settings", chevron: true) }
                .buttonStyle(.pressable)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("character.settings")
        }
        .rowGroup()
    }

    /// A line above each row; none over the first on Tabletop's card.
    @ViewBuilder
    private func rule(first: Bool = false) -> some View {
        if !(first && Skin.current == .tabletop) { RowRule() }
    }

    private func skillsLine(_ character: Character?) -> String? {
        guard let character else { return nil }
        if character.unspentAbilityPoints > 0 { return "\(character.unspentAbilityPoints) to spend" }
        return "\(character.abilities.filter(\.unlocked).count) of \(character.abilities.count)"
    }

    private func gearLine(_ inventory: InventoryState) -> String {
        if inventory.bagIsFull { return "Bag full" }
        return "\(inventory.slots.filter { $0.open && $0.item != nil }.count) worn"
    }

    /// A tile and what it opens; a gold dot when it wants something.
    private func tile(_ title: String, _ icon: GameIcon, _ tint: GridTile.Tint, detail: String?, calls: Bool = false, id: String,
                      @ViewBuilder to screen: @escaping () -> some View) -> some View {
        NavigationLink(destination: screen) {
            GridCell(face: .icon(icon), title: title, detail: detail, tint: tint, badge: calls).contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// Character sheet (0.11.0): who you are and your level, then one row for each thing
/// behind it. The rider's own things, their profile, bikes and friends, come last.

struct BikeEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let bike: Bike?
    let onSave: (BikeIn) -> Void
    let onDelete: () -> Void
    @State private var name = ""
    @State private var type: BikeType = .gravel
    @State private var allowGravel = true
    @State private var allowTrails = false
    @State private var technical = 1.0
    @State private var isDefault = false
    @State private var confirmingDelete = false

    var body: some View {
        InnerPage(title: bike == nil ? "New bike" : "Your bike", hint: .bike, detail: "Routes stick to what your bike can ride.", closes: true) {
            BikeFields(name: $name, type: $type, gravel: $allowGravel, trails: $allowTrails)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Roughest ground").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                        Spacer()
                        Text(roughest).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.value)
                    }
                    .accessibilityHidden(true)
                    Slider(value: $technical, in: 0...3, step: 1).tint(Theme.Colors.sageDeep)
                        .accessibilityLabel("Roughest ground").accessibilityValue(roughest)
                }
                RowRule()
                Toggle(isOn: $isDefault) {
                    Text("My usual bike").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                }
                .tint(Theme.Colors.sageDeep)
            }
            .card()
        } actions: {
            Button("Save") {
                onSave(BikeIn(name: name, bikeType: type, allowGravel: allowGravel, allowTrails: allowTrails, maxTechnicalSurface: Int(technical), isDefault: isDefault))
                dismiss()
            }
            .buttonStyle(.primary)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("bike.save")
            if bike != nil {
                Button("Delete bike", role: .destructive) { confirmingDelete = true }.buttonStyle(.quiet)
                    .confirmationDialog("Delete \(name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Delete bike", role: .destructive) { onDelete(); dismiss() }
                        Button("Keep bike", role: .cancel) {}
                    } message: {
                        Text("Journeys made on it stay in your Journal.")
                    }
            }
        }
        .onAppear {
            if let bike {
                name = bike.name; type = bike.bikeType; allowGravel = bike.allowGravel; allowTrails = bike.allowTrails
                technical = Double(bike.maxTechnicalSurface); isDefault = bike.isDefault
            }
        }
    }

    private var roughest: String { ["Smooth", "A little rough", "Rough", "Very rough"][min(3, max(0, Int(technical)))] }
}

/// The cycling difficulty profile (spec §30). Deliberately separate from the RPG character.
struct RiderProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @State var profile: RiderProfile
    let units: Units
    let onSave: (RiderProfile) -> Void

    var body: some View {
        InnerPage(title: "What suits you", hint: .suitsYou, detail: "Used to choose routes that are safe and comfortable for you.") {
            VStack(alignment: .leading, spacing: 18) {
                slider("Usual distance", value: $profile.comfortableDistanceKm, range: 5...200) { words(distance: $0) }
                slider("Climbing", value: $profile.comfortableElevationGain, range: 0...3000) { UnitFormatter(units: units).elevation(meters: $0) }
                slider("Steepest hill", value: $profile.maxPreferredGradient, range: 2...25) { "\(Int($0))%" }
            }
            .card()
            VStack(alignment: .leading, spacing: 18) {
                fraction("Gravel", value: $profile.gravelComfort)
                fraction("Rough trails", value: $profile.technicalTrailComfort)
                fraction("Bike lanes", value: $profile.cyclewayPreference)
                fraction("Busy roads", value: $profile.trafficTolerance)
            }
            .card()
        } actions: {
            Button("Save") { onSave(profile); dismiss() }.buttonStyle(.primary).accessibilityIdentifier("riding.save")
        }
    }

    private func words(distance km: Double) -> String {
        let formatter = UnitFormatter(units: units)
        return "\(Int(formatter.distanceValue(meters: km * 1000).rounded())) \(formatter.distanceUnitLabel)"
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, words: (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                Spacer()
                Text(words(value.wrappedValue)).font(Theme.Typography.text(14, .semibold).monospacedDigit()).foregroundStyle(Theme.Colors.value)
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range).tint(Theme.Colors.terracotta)
                .accessibilityLabel(title).accessibilityValue(words(value.wrappedValue))
        }
    }

    private func fraction(_ title: String, value: Binding<Double>) -> some View {
        slider(title, value: value, range: 0...1) { amount in
            switch amount {
            case ..<0.15: return "Avoid"
            case ..<0.45: return "A little"
            case ..<0.75: return "Some"
            default: return "Love it"
            }
        }
    }
}
