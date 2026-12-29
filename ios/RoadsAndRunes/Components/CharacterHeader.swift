import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

extension Character {
    /// How far through this level: 0 to 1.
    var levelFraction: Double {
        guard let next = nextOverallLevelXP, next > overallLevelFloorXP else { return 1 }
        return min(1, max(0, Double(overallXP - overallLevelFloorXP) / Double(next - overallLevelFloorXP)))
    }

    var xpLine: String {
        nextOverallLevelXP.map { "\(overallXP.formatted()) / \($0.formatted()) XP" } ?? "\(overallXP.formatted()) XP, the top level"
    }
}

/// The top of the Character screen (0.14.0): the name, the class and level, the crest,
/// and under them the level's bar with the purse. The bar opens what each level gives.
struct CharacterHeader: View {
    let character: Character
    /// The crest frame worn (0.9.0); nil is the crest alone.
    var crestFrame: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(character.name).font(Theme.Typography.display).foregroundStyle(Theme.Colors.ink).lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(ClassStyle.name(character.characterClass)), level \(character.overallLevel)")
                        .font(Theme.Typography.text(16)).foregroundStyle(Theme.Colors.muted)
                    if let title = character.title {
                        Text(title).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.terracottaDeep)
                            .accessibilityLabel("Title: \(title)")
                            .accessibilityIdentifier("character.title")
                    }
                }
                Spacer(minLength: 8)
                HintButton(.character)
                crest
            }
            progress
        }
    }

    /// Lanternlight's crest stands in a ring that fills with the level.
    private var crest: some View {
        FramedCrest(characterClass: character.characterClass, size: crestFrame == nil ? 84 : 74, frameId: crestFrame)
            .overlay {
                if Skin.current == .lanternlight, crestFrame == nil {
                    Circle().stroke(Theme.Colors.edge, lineWidth: 5)
                    Circle().trim(from: 0, to: character.levelFraction)
                        .stroke(Theme.Colors.lamp, style: StrokeStyle(lineWidth: 5)).rotationEffect(.degrees(-90)).lampGlow(6)
                }
            }
            .accessibilityIdentifier("character.crest")
    }

    private var progress: some View {
        VStack(spacing: 8) {
            NavigationLink { LevelsScreen() } label: {
                ProgressTrack(fraction: character.levelFraction, height: 10, label: "To the next level").padding(.vertical, 4).contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Level \(character.overallLevel), \(character.xpLine)")
            .accessibilityHint("Shows what each level gives")
            .accessibilityIdentifier("character.levels")
            HStack {
                Text(character.xpLine).accessibilityHidden(true)
                Spacer()
                if let coins = character.activeCoins {
                    // The purse opens its coin history (0.7.2).
                    NavigationLink { CoinHistoryScreen() } label: {
                        HStack(spacing: 4) {
                            Text(LoreCopy.purse(coins))
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        }
                        .padding(.vertical, 12).padding(.leading, 24)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .padding(.vertical, -12)
                    .accessibilityHint("Shows your coin history")
                    .accessibilityIdentifier("character.coins")
                }
            }
            .font(Theme.Typography.text(13.5)).foregroundStyle(Theme.Colors.muted)
        }
        .modifier(OnTabletopCard())
    }
}

/// On Tabletop the bar stands on a card; elsewhere straight on the page.
private struct OnTabletopCard: ViewModifier {
    func body(content: Content) -> some View {
        if Skin.current == .tabletop {
            content.padding(.horizontal, 16).padding(.vertical, 12).panel(radius: 18)
        } else {
            content
        }
    }
}

/// "◎ 120": the purse, wherever the character is shown.
struct CoinPill: View {
    let coins: Int
    var foreground: Color = Theme.Colors.ink

    var body: some View {
        HStack(spacing: 5) {
            MarkView(.coin).frame(width: 14, height: 14)
            Text(coins.formatted()).font(Theme.Typography.text(12, .semibold))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .overlay(PillShape().stroke(foreground.opacity(0.35), lineWidth: 1))
        .accessibilityLabel(LoreCopy.purse(coins))
    }
}
