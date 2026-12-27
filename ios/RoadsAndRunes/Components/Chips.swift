import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

struct DifficultyChip: View {
    let difficulty: String
    var forYou = false

    var body: some View {
        Text(forYou ? "\(difficulty.capitalized) for you" : difficulty.capitalized)
            .font(Theme.Typography.captionStrong)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.Colors.difficultyTint(difficulty), in: PillShape())
            .foregroundStyle(Theme.Colors.difficulty(difficulty))
    }
}

struct StatChip: View {
    let icon: String
    let text: String

    var body: some View {
        Label(text, systemImage: icon)
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.Colors.muted)
    }
}

/// Caprasimo section title with an optional quiet trailing note.
struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
            Spacer(minLength: 8)
            if let subtitle {
                Text(subtitle).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).multilineTextAlignment(.trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyState: View {
    let icon: GameIcon
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            IconShape(icon).foregroundStyle(Theme.Colors.hatch).frame(width: 40, height: 40)
            Text(title).font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
            Text(message).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.lg)
    }
}

/// Segmented control as a surface pill with an ink thumb (Journal tabs).
struct SegmentedPill<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option
    /// An accessibility identifier for a segment, where one is wanted.
    var identifier: (Option) -> String? = { _ in nil }

    var body: some View {
        let skin = Skin.current
        HStack(spacing: skin == .today ? 4 : 2) {
            ForEach(options, id: \.self) { option in
                let button = Button {
                    withAnimation(.snappy) { selection = option }
                } label: { segment(title(option), chosen: selection == option, skin: skin) }
                    .buttonStyle(.pressable)
                    .accessibilityAddTraits(selection == option ? .isSelected : [])
                if let id = identifier(option) {
                    button.accessibilityIdentifier(id)
                } else {
                    button
                }
            }
        }
        // Five names share one line: they grow as far as they fit.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(skin == .lanternlight ? 0 : skin == .clear ? 3 : 5)
        .background {
            switch skin {
            case .today: Capsule().fill(Theme.Colors.surface)
            case .lanternlight: VStack { Spacer(); RowRule() }
            case .tabletop: RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.Colors.edge)
            case .clear: RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.Colors.surface)
            }
        }
    }

    @ViewBuilder
    private func segment(_ title: String, chosen: Bool, skin: Skin) -> some View {
        let words = Text(title)
            .font(Theme.Typography.text(13, .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        switch skin {
        case .today:
            words.foregroundStyle(chosen ? Theme.Colors.cream : Theme.Colors.inkSoft)
                .background(chosen ? Theme.Colors.ink : .clear, in: Capsule())
        case .lanternlight:
            words.foregroundStyle(chosen ? Theme.Colors.lamp : Theme.Colors.muted)
                .overlay(alignment: .bottom) { if chosen { Rectangle().fill(Theme.Colors.lamp).frame(height: 2) } }
        case .tabletop:
            words.foregroundStyle(chosen ? Color(hex: 0x1D3F80) : .white)
                .background(chosen ? .white : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .clear:
            words.foregroundStyle(chosen ? Theme.Colors.ink : Theme.Colors.muted)
                .background {
                    if chosen {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white)
                            .shadow(color: .black.opacity(0.16), radius: 1.5, y: 1)
                    }
                }
        }
    }
}

/// Filter chip: ink when selected, surface otherwise ("All 41", "Natural 14").
struct FilterChip: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(text) }
            .buttonStyle(InkPillButtonStyle(selected: selected))
    }
}

/// Inline error line in the design's terracotta-deep link colour.
struct ErrorLine: View {
    let text: String

    var body: some View {
        Text(text).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.terracottaDeep)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A page, or part of one, that could not be fetched: what happened, and the way to ask again.
struct LoadFailed: View {
    let what: String
    let retry: () async -> Void
    @State private var trying = false

    var body: some View {
        VStack(spacing: 12) {
            Text("\(what) Check your signal, then try again.")
                .font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(trying ? "Trying…" : "Try again") {
                trying = true
                Task { await retry(); trying = false }
            }
            .buttonStyle(.surfacePill)
            .disabled(trying)
            .accessibilityIdentifier("load.retry")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}
