import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The skills of the rider's class, and the class level that opens them (0.11.0). The
/// class level is said here and nowhere else on the sheet, which has one level: the rider's.
struct SkillsScreen: View {
    let model: CharacterViewModel

    var body: some View {
        let character = model.character
        let characterClass = character?.characterClass ?? .explorer
        let abilities = character?.abilities ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let error = model.error { ErrorLine(text: error) }
                if let character {
                    HStack(spacing: 12) {
                        ClassEmblem(characterClass: characterClass, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LoreCopy.classLevel(ClassStyle.name(characterClass), character.classLevel))
                                .font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
                            Text(next(character, characterClass)).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("skills.classLevel")
                    if character.unspentAbilityPoints > 0 {
                        Text(LoreCopy.skillPointsToSpend(character.unspentAbilityPoints))
                            .font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.terracottaDeep)
                    }
                }
                SectionHeader(title: "Skills", subtitle: "\(abilities.filter(\.unlocked).count) of \(abilities.count) learned")
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(abilities) { state in
                        SkillRow(state: state, color: ClassStyle.color(characterClass), className: ClassStyle.name(characterClass)) {
                            Task { await model.unlock(state) }
                        }
                    }
                }
                .card()
            }
            .padding(22)
            .padding(.bottom, Theme.Layout.tabBarClearance)
        }
        .background(Theme.Colors.cream)
        .navigationTitle("Skills")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func next(_ character: Character, _ characterClass: CharacterClass) -> String {
        guard let next = character.nextClassLevelXP, next > character.classXP else { return "Every level reached." }
        return "\((next - character.classXP).formatted()) XP to level \(character.classLevel + 1). Rides as \(characterClass == .explorer ? "an" : "a") \(ClassStyle.name(characterClass)) add to it."
    }
}

/// How far and on what the rider likes to ride, with their bikes (0.11.0): the part of
/// the sheet that is about the person, not the character.
struct RidingProfileScreen: View {
    let model: CharacterViewModel
    @State private var editingBike: Bike?
    @State private var addingBike = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let error = model.error { ErrorLine(text: error) }
                SectionHeader(title: "What suits you")
                VStack(alignment: .leading, spacing: 10) {
                    if let profile = model.riderProfile {
                        line("Usual distance", "\(Int(profile.comfortableDistanceKm * 0.7))–\(Int(profile.comfortableDistanceKm * 1.3)) km")
                        line("Climbing", level(profile.comfortableElevationGain / 1200))
                        line("Gravel", level(profile.gravelComfort))
                        line("Traffic", level(profile.trafficTolerance))
                        NavigationLink {
                            RiderProfileView(profile: profile) { updated in Task { await model.save(profile: updated) } }
                        } label: { Label("Change profile", systemImage: "slider.horizontal.3") }
                            .buttonStyle(.surfacePill)
                            .accessibilityIdentifier("riding.change")
                    } else {
                        Text("Learned from your rides.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                    Text("Routes and quests are fitted to this. Your level never changes it.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .card()
                SectionHeader(title: "Bikes")
                ForEach(model.bikes) { bike in
                    Button { editingBike = bike } label: { row(bike) }.buttonStyle(.pressable)
                }
                Button { addingBike = true } label: { Label("Add a bike", systemImage: "plus") }.buttonStyle(.surfacePill)
            }
            .padding(22)
            .padding(.bottom, Theme.Layout.tabBarClearance)
        }
        .background(Theme.Colors.cream)
        .navigationTitle("Riding profile")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingBike) { bike in BikeEditorView(bike: bike) { input in Task { await model.save(bike: input, id: bike.id) } } onDelete: { Task { await model.delete(bike: bike) } } }
        .sheet(isPresented: $addingBike) { BikeEditorView(bike: nil) { input in Task { await model.save(bike: input, id: nil) } } onDelete: {} }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft)
            Spacer()
            Text(value).font(Theme.Typography.text(14, .bold)).foregroundStyle(Theme.Colors.ink)
        }
        .accessibilityElement(children: .combine)
    }

    private func level(_ fraction: Double) -> String {
        switch fraction {
        case ..<0.34: return "Low"
        case ..<0.67: return "Medium"
        default: return "High"
        }
    }

    private func row(_ bike: Bike) -> some View {
        HStack(spacing: 12) {
            MarkView(.token(.cycling)).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(bike.name).font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
                Text("\(bike.bikeType.rawValue.capitalized)\(bike.isDefault ? " · default" : "")\(bike.allowGravel ? " · gravel ok" : "")")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.Colors.muted)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
    }
}
