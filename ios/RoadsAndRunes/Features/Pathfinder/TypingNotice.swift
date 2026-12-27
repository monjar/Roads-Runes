import Foundation
import RoadsAndRunesCore
import SwiftUI

/// Whether what a rider types may be read by the AI (0.16.0). Asked once, before the first
/// sentence is sent; until then, and after a "no", nothing typed leaves the phone and the
/// planner works by its buttons alone.
enum TypingConsent: String {
    case unasked, allowed, declined

    private static let key = "pathfinder.typing"

    static func read(_ defaults: UserDefaults = .standard) -> TypingConsent {
        TypingConsent(rawValue: defaults.string(forKey: key) ?? "") ?? .unasked
    }

    func keep(in defaults: UserDefaults = .standard) { defaults.set(rawValue, forKey: Self.key) }

    /// Whoever signs in next is asked for themselves.
    static func forget(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
}

/// Who reads what is typed, and what they are sent.
struct TypingNotice: View {
    let onAnswer: (TypingConsent) -> Void
    @Environment(\.dismiss) private var dismiss

    static let words = "Claude, an AI made by Anthropic, reads what you type to the Pathfinder, with the names of the places in your plan. It isn't sent your name, your heart rate or your recorded routes."

    var body: some View {
        InnerPage(title: "An AI reads this", detail: Self.words, closes: true) {
            Text("You can plan without typing: every button in the planner still works.")
                .font(Theme.Typography.body).foregroundStyle(Theme.Colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: Config.privacyPolicyURL) { InfoRow(title: "Privacy policy", chevron: true) }
                .accessibilityIdentifier("typing.privacy")
        } actions: {
            Button("OK") { answer(.allowed) }.buttonStyle(.primary).accessibilityIdentifier("typing.ok")
            Button("Keep typing off") { answer(.declined) }.buttonStyle(.quiet).accessibilityIdentifier("typing.no")
        }
        // Tall enough that all of it is read before OK, on the smallest phone too.
        .presentationDetents([.height(540), .large])
    }

    private func answer(_ consent: TypingConsent) {
        dismiss()
        onAnswer(consent)
    }
}
