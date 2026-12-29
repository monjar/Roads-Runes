import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The skills of the rider's class, and the class level that opens them (0.11.0). The
/// class level is said here and nowhere else on the sheet, which has one level: the rider's.
struct SkillsScreen: View {
    let model: CharacterViewModel
    /// The skill the button learns, when there is more than one to choose from.
    @State private var chosen: String?
    @State private var learning = false

    private var abilities: [AbilityState] { model.character?.abilities ?? [] }
    private var learnable: [AbilityState] { abilities.filter(\.canUnlock) }
    private var next: AbilityState? { learnable.first { $0.id == chosen } ?? learnable.first }

    var body: some View {
        let characterClass = model.character?.characterClass ?? .explorer
        InnerPage(title: "Skills", hint: .skills, detail: model.character.map { line($0, characterClass) }) {
            if let error = model.error { ErrorLine(text: error) }
            if let points = model.character?.unspentAbilityPoints, points > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(points) \(points == 1 ? "point" : "points") to spend").font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                    Text(learnable.count > 1 ? "Tap the skill you want." : "You earn more as your class levels up.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                }
                .card()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("skills.points")
            }
            RowList(abilities) { row($0, className: ClassStyle.name(characterClass)) }
        } actions: {
            if let next {
                Button("Learn \(next.ability.name)") {
                    learning = true
                    Task { await model.unlock(next); learning = false }
                }
                .buttonStyle(.primary)
                .disabled(learning)
                .accessibilityIdentifier("skill.\(next.id).learn")
            }
        }
    }

    @ViewBuilder
    private func row(_ state: AbilityState, className: String) -> some View {
        let opens = !state.unlocked && !state.canUnlock
        let picked = learnable.count > 1 && state.id == next?.id
        let content = HStack(spacing: 8) {
            InfoRow(icon: opens ? .hourglass : .spellBook, title: state.ability.name,
                    detail: opens ? "Opens at \(LoreCopy.classLevel(className, state.ability.requiredClassLevel))" : detail(state),
                    value: opens ? nil : value(state), dim: opens)
            if picked {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.Colors.value).accessibilityHidden(true)
            }
        }
        if state.canUnlock {
            Button { chosen = state.id } label: { content }.buttonStyle(.pressable)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(picked ? .isSelected : [])
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    /// The server says whether it acts on a skill; one from before 0.6.0 does not, and
    /// read only these two effects.
    private func detail(_ state: AbilityState) -> String {
        let working = state.ability.working ?? state.ability.effects.contains { ["QUEST_POI_VISIBILITY", "UNLOCK_TEMPLATE"].contains($0.type) }
        return working ? state.ability.description : "\(state.ability.description) Coming soon."
    }

    private func value(_ state: AbilityState) -> String {
        if state.ability.maxRank > 1 { return "\(state.rank) of \(state.ability.maxRank)" }
        return state.unlocked ? "Learned" : "New"
    }

    private func line(_ character: Character, _ characterClass: CharacterClass) -> String {
        let level = "\(LoreCopy.classLevel(ClassStyle.name(characterClass), character.classLevel))."
        guard let next = character.nextClassLevelXP, next > character.classXP else { return "\(level) Every level reached." }
        return "\(level) \((next - character.classXP).formatted()) XP to the next."
    }
}

/// How far and on what the rider likes to ride, with their bikes (0.11.0): the part of
/// the sheet that is about the person, not the character.
struct RidingProfileScreen: View {
    let model: CharacterViewModel
    @State private var editingBike: Bike?
    @State private var addingBike = false

    var body: some View {
        InnerPage(title: "Riding profile", hint: .profile, detail: "Routes and quests are fitted to this. Your level never changes it.") {
            if let error = model.error { ErrorLine(text: error) }
            if let profile = model.riderProfile {
                NavigationLink {
                    RiderProfileView(profile: profile, units: model.units) { updated in Task { await model.save(profile: updated) } }
                } label: {
                    VStack(spacing: 0) {
                        if Skin.current != .tabletop { RowRule() }
                        InfoRow(icon: .road, title: "Usual distance", value: usual(profile.comfortableDistanceKm), chevron: true)
                        RowRule()
                        InfoRow(icon: .climb, title: "Hills", value: word(profile.comfortableElevationGain / 1200, "Gentle", "Some", "Big ones"), chevron: true)
                        RowRule()
                        InfoRow(icon: .trail, title: "Gravel", value: word(profile.gravelComfort, "Avoid", "Some", "Happy"), chevron: true)
                        RowRule()
                        InfoRow(icon: .village, title: "Busy roads", value: word(profile.trafficTolerance, "Avoid", "Some", "Fine"), chevron: true)
                    }
                    .rowGroup()
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("riding.change")
            } else {
                Text("Learned from your rides.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            if !model.bikes.isEmpty {
                SectionHeader(title: "Bikes")
                RowList(model.bikes) { bike in
                    Button { editingBike = bike } label: {
                        InfoRow(icon: .cycling, title: bike.name, detail: "\(bike.bikeType.rawValue.capitalized)\(bike.isDefault ? ", the one you ride" : "")", chevron: true)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .combine)
                }
            }
        } actions: {
            Button("Add a bike") { addingBike = true }.buttonStyle(.secondaryWide).accessibilityIdentifier("riding.addBike")
        }
        .sheet(item: $editingBike) { bike in BikeEditorView(bike: bike) { input in Task { await model.save(bike: input, id: bike.id) } } onDelete: { Task { await model.delete(bike: bike) } } }
        .sheet(isPresented: $addingBike) { BikeEditorView(bike: nil) { input in Task { await model.save(bike: input, id: nil) } } onDelete: {} }
    }

    /// "6 to 10 km", round the distance that suits them.
    private func usual(_ km: Double) -> String {
        let formatter = UnitFormatter(units: model.units)
        let whole = { (part: Double) in Int(formatter.distanceValue(meters: km * 1000 * part).rounded()) }
        return "\(whole(0.7)) to \(whole(1.3)) \(formatter.distanceUnitLabel)"
    }

    private func word(_ fraction: Double, _ low: String, _ middle: String, _ high: String) -> String {
        switch fraction {
        case ..<0.34: return low
        case ..<0.67: return middle
        default: return high
        }
    }
}
