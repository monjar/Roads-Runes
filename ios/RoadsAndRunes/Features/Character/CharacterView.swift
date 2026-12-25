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
        try? await container.api.deleteBike(id: bike.id)
        bikes.removeAll { $0.id == bike.id }
    }

    func save(profile: RiderProfile) async {
        riderProfile = try? await container.api.updateRiderProfile(profile)
    }
}

/// Character sheet (0.11.0): who you are and your level, then one row for each thing
/// behind it. The rider's own things, their profile, bikes and friends, come last.
struct CharacterView: View {
    @Environment(AppContainer.self) private var container
    @State private var model: CharacterViewModel?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                Theme.Colors.cream.ignoresSafeArea()
                ClassStyle.color(model?.character?.characterClass ?? .explorer)
                    .frame(height: 260)
                    .frame(maxWidth: .infinity)
                    .ignoresSafeArea(edges: .top)
                ScrollView(showsIndicators: false) {
                    if let model {
                        VStack(spacing: 0) {
                            if let character = model.character {
                                CharacterHeader(character: character, crestFrame: container.session.inventory?.look?.crestFrame)
                            }
                            sheet(model)
                        }
                    }
                }
            }
            // The class's colour behind the clock, so scrolled rows do not show through it.
            .overlay(alignment: .top) {
                ClassStyle.color(model?.character?.characterClass ?? .explorer)
                    .ignoresSafeArea(edges: .top).frame(height: 0).allowsHitTesting(false)
            }
            // Settings where a phone keeps them: a gear at the top, not the bottom of a long sheet.
            .overlay(alignment: .topTrailing) {
                NavigationLink { SettingsView() } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.Colors.ink)
                        .frame(width: 40, height: 40)
                        .background(Theme.Colors.cream.opacity(0.92), in: Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("character.settings")
                .padding(.trailing, 18)
                .padding(.top, 4)
            }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model?.load() }
        }
        .task {
            if model == nil { model = CharacterViewModel(container: container) }
            await model?.load()
        }
    }

    @ViewBuilder
    private func sheet(_ model: CharacterViewModel) -> some View {
        let character = model.character
        let inventory = container.session.inventory
        VStack(alignment: .leading, spacing: 10) {
            if let error = model.error { ErrorLine(text: error) }
            row("Skills", icon: .spellBook, detail: skillsLine(character), calls: (character?.unspentAbilityPoints ?? 0) > 0, id: "character.skills") {
                SkillsScreen(model: model)
            }
            // Each only on a server that has it: a 0.7.0 server's sheet carries `inscribed`,
            // a 0.6.2 server's character carries `titlePinned`. An older one has neither.
            if let inscribed = character?.sheet?.inscribed {
                row("Runes", icon: .runeStone, detail: inscribed.isEmpty ? nil : "\(inscribed.count) inscribed", id: "character.runes") { RunesScreen() }
            }
            // A 0.7.2 server has a bag: the inventory answered, or the sheet names the gear worn.
            if inventory != nil || character?.sheet?.gear != nil {
                row("Gear", icon: .tinBell, detail: inventory.map(gearLine), calls: inventory?.bagIsFull == true, id: "character.gear") { GearScreen() }
                row("The stall", icon: .shop, id: "character.stall") { StallScreen() }
            }
            if character?.titlePinned != nil {
                row("Titles and deeds", icon: .laurels, id: "character.titles") { TitlesScreen() }
            }

            Text("The rider").font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.muted).padding(.top, 10)
            row("Riding profile", icon: .cycling, detail: (model.bikes.first { $0.isDefault } ?? model.bikes.first)?.name, id: "character.riding") {
                RidingProfileScreen(model: model)
            }
            row("Friends", symbol: "person.2.fill", id: "character.friends") { FriendsView() }
            row("Health & Strava", symbol: "heart.fill", id: "character.integrations") { IntegrationsView() }
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, Theme.Layout.tabBarClearance)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheetSurface()
        .offset(y: -26)
    }

    private func skillsLine(_ character: Character?) -> String? {
        guard let character else { return nil }
        if character.unspentAbilityPoints > 0 { return LoreCopy.skillPointsToSpend(character.unspentAbilityPoints) }
        return "\(character.abilities.filter(\.unlocked).count) of \(character.abilities.count)"
    }

    private func gearLine(_ inventory: InventoryState) -> String {
        if inventory.bagIsFull { return "Bag full" }
        let open = inventory.slots.filter(\.open)
        return "\(open.filter { $0.item != nil }.count) of \(open.count) worn"
    }

    /// A game thing's row: its icon, not a system symbol.
    private func row(_ title: String, icon: GameIcon, detail: String? = nil, calls: Bool = false, id: String,
                     @ViewBuilder to screen: @escaping () -> some View) -> some View {
        row(title, detail: detail, calls: calls, id: id, to: screen) { IconShape(icon).foregroundStyle(Theme.Colors.ink).frame(width: 22, height: 22) }
    }

    private func row(_ title: String, symbol: String, id: String, @ViewBuilder to screen: @escaping () -> some View) -> some View {
        row(title, detail: nil, calls: false, id: id, to: screen) { Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.Colors.ink) }
    }

    /// One line: what it is, where it stands, and in terracotta when it wants something.
    private func row(_ title: String, detail: String?, calls: Bool, id: String, @ViewBuilder to screen: @escaping () -> some View,
                     @ViewBuilder leading: () -> some View) -> some View {
        NavigationLink(destination: screen) {
            HStack(spacing: 12) {
                leading().frame(width: 24)
                Text(title).font(Theme.Typography.text(15, .semibold)).foregroundStyle(Theme.Colors.ink)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail).font(calls ? Theme.Typography.captionStrong : Theme.Typography.caption)
                        .foregroundStyle(calls ? Theme.Colors.terracottaDeep : Theme.Colors.muted)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.Colors.muted)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier(id)
    }
}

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

    var body: some View {
        NavigationStack {
            Form {
                FormSection {
                    TextField("Name", text: $name)
                    Picker("Type", selection: $type) {
                        ForEach([BikeType.road, .gravel, .mountain, .hybrid, .folding, .other], id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Toggle("Gravel OK", isOn: $allowGravel)
                    Toggle("Trails OK", isOn: $allowTrails)
                    VStack(alignment: .leading) {
                        Text("Max technical surface \(Int(technical))")
                        Slider(value: $technical, in: 0...3, step: 1)
                    }
                    Toggle("Default bike", isOn: $isDefault)
                }
                if bike != nil {
                    FormSection {
                        Button("Delete bike", role: .destructive) { onDelete(); dismiss() }
                            .themedDestructive()
                    }
                }
            }
            .themedForm(clearsTabBar: false)
            .navigationTitle(bike == nil ? "New bike" : "Edit bike")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(BikeIn(name: name, bikeType: type, allowGravel: allowGravel, allowTrails: allowTrails, maxTechnicalSurface: Int(technical), isDefault: isDefault))
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let bike {
                    name = bike.name; type = bike.bikeType; allowGravel = bike.allowGravel; allowTrails = bike.allowTrails
                    technical = Double(bike.maxTechnicalSurface); isDefault = bike.isDefault
                }
            }
        }
    }
}

/// The cycling difficulty profile (spec §30). Deliberately separate from the RPG character.
struct RiderProfileView: View {
    @State var profile: RiderProfile
    let onSave: (RiderProfile) -> Void

    var body: some View {
        Form {
            FormSection("Comfort") {
                slider("Comfortable distance", value: $profile.comfortableDistanceKm, range: 5...200, unit: "km")
                slider("Comfortable climbing", value: $profile.comfortableElevationGain, range: 0...3000, unit: "m")
                slider("Max preferred gradient", value: $profile.maxPreferredGradient, range: 2...25, unit: "%")
            }
            FormSection("Preferences") {
                fraction("Traffic tolerance", value: $profile.trafficTolerance)
                fraction("Gravel comfort", value: $profile.gravelComfort)
                fraction("Technical trail comfort", value: $profile.technicalTrailComfort)
                fraction("Cycleway preference", value: $profile.cyclewayPreference)
            }
            FormSection {
                Text("Used for route recommendations and safety. Levelling up never changes these.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
        }
        .themedForm()
        .navigationTitle("Riding profile")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(profile) } } }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
        VStack(alignment: .leading) {
            Text("\(title): \(Int(value.wrappedValue)) \(unit)")
            Slider(value: value, in: range)
        }
    }

    private func fraction(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            Text("\(title): \(Int(value.wrappedValue * 100))%")
            Slider(value: value, in: 0...1)
        }
    }
}
