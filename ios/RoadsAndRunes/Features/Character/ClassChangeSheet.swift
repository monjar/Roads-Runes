import RoadsAndRunesCore
import SwiftUI

/// Change class from Settings. The first change is free — a class picked before a
/// single ride is a guess — and after that it costs coins and waits a day, so a
/// class is a choice rather than a toggle. Level, XP, coins and discoveries stay;
/// each class keeps its own level for when the rider comes back to it.
struct ClassChangeSheet: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    @State private var classes: [ClassInfo] = []
    @State private var selected: CharacterClass?
    @State private var saving = false
    @State private var error: String?

    private var character: Character? { container.session.character }

    var body: some View {
        InnerPage(title: "Choose your new class", hint: .changeClass, detail: terms, closes: true) {
            VStack(spacing: 10) {
                ForEach(classes) { info in
                    let value = info.characterClass
                    let current = value == character?.characterClass
                    Button {
                        if info.enabled, !current { withAnimation(.snappy) { selected = value } }
                    } label: {
                        ClassOption(characterClass: value, name: info.name, line: line(info, current: current), selected: selected == value && info.enabled)
                            .opacity(info.enabled ? 1 : 0.55)
                    }
                    .buttonStyle(.pressable)
                    .allowsHitTesting(!current)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(selected == value ? .isSelected : [])
                    .accessibilityIdentifier("classChange.\(value.rawValue.lowercased())")
                }
            }
            if let error { ErrorLine(text: error) }
        } actions: {
            Button(saving ? "Changing…" : buttonTitle) {
                guard let selected else { return }
                saving = true
                Task {
                    error = await container.session.changeClass(to: selected)
                    saving = false
                    if error == nil { dismiss() }
                }
            }
            .buttonStyle(.primary)
            .disabled(selected == nil || saving || !allowedNow)
            .accessibilityIdentifier("classChange.confirm")
        }
        .task {
            classes = (try? await container.api.classes()) ?? []
        }
    }

    /// "Level 6, now", "Level 3, kept for you", "Starts at level 1".
    private func line(_ info: ClassInfo, current: Bool) -> String {
        if !info.enabled { return "Coming soon" }
        if current { return "Level \(character?.classLevel ?? 1), now" }
        if let level = character?.classProgress?[info.characterClass.rawValue]?.classLevel { return "Level \(level), kept for you" }
        return "Starts at level 1"
    }

    private var allowedNow: Bool {
        guard let next = character?.nextClassChangeAt else { return true }
        return next <= Date()
    }

    private var terms: String {
        guard let character else { return "" }
        let cost = character.classChangeCostAC ?? 0
        if let next = character.nextClassChangeAt, next > Date() {
            return "You changed class recently. You can change again \(next.formatted(.relative(presentation: .named)))."
        }
        let price = cost == 0 ? "This change is free" : "This change costs \(LoreCopy.purse(cost)) (you have \(character.activeCoins ?? 0))"
        return "\(price). \(ClassStyle.name(character.characterClass)) keeps its level."
    }

    private var buttonTitle: String {
        guard let selected else { return "Choose a class" }
        let cost = character?.classChangeCostAC ?? 0
        let become = "Become \(selected == .explorer ? "an" : "a") \(ClassStyle.name(selected))"
        return cost == 0 ? become : "\(become) for \(LoreCopy.purse(cost))"
    }
}

/// A class to choose: its crest, its name, a line, and a tick on the chosen one.
struct ClassOption: View {
    let characterClass: CharacterClass
    let name: String
    let line: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 14) {
            ClassEmblem(characterClass: characterClass, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                Text(line).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.Colors.value).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 26, selected: selected)
        .contentShape(Rectangle())
    }
}
