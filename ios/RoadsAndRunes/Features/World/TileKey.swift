import RoadsAndRunesCore
import SwiftUI

/// A tile as the map draws it, small enough to stand in a line of text.
struct TileSwatch: View {
    let standing: MapTile.Standing
    var size: CGFloat = 18

    var body: some View {
        Image(systemName: "hexagon.fill")
            .font(.system(size: size))
            .foregroundStyle(ground)
            .overlay {
                Image(systemName: "hexagon")
                    .font(.system(size: size))
                    .foregroundStyle(edge)
            }
            .accessibilityHidden(true)
    }

    private var ground: Color {
        switch (Skin.current, standing) {
        case (.tabletop, .new): return Color(hex: 0x3F7FDB)
        case (.tabletop, .explored): return Color(hex: 0xBFE07A)
        case (.clear, .new): return Color(hex: 0xD3D7D8)
        case (.clear, .explored): return Color(hex: 0xF6F7F5)
        case (_, .explored): return Theme.Colors.sage.opacity(0.45)
        case (_, .onTheWay): return Theme.Colors.terracotta.opacity(0.45)
        case (_, .new): return Theme.Colors.terracotta.opacity(0.18)
        }
    }

    private var edge: Color {
        switch (Skin.current, standing) {
        case (.tabletop, .new): return Color(hex: 0x1D3F80)
        case (.tabletop, .explored): return Color(hex: 0x926132)
        case (.clear, .new), (.clear, .explored): return Theme.Colors.hatch
        case (_, .explored): return Theme.Colors.sageDeep
        case (_, .onTheWay), (_, .new): return Theme.Colors.terracottaDeep
        }
    }

    /// "The blue ones are new to you.": in the words of the map worn.
    static var whichAreNew: String {
        switch Skin.current {
        case .today, .lanternlight: return "The bright ones are new to you."
        case .tabletop: return "The blue ones are new to you."
        case .clear: return "The grey ones are new to you."
        }
    }
}

/// What the hexagons round a creature are, and how many are still new.
struct TileKey: View {
    let new: Int
    let explored: Int
    let units: Units

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    TileSwatch(standing: .new)
                    Text("\(new) new to you")
                }
                if explored > 0 {
                    HStack(spacing: 6) {
                        TileSwatch(standing: .explored)
                        Text("\(explored) explored")
                    }
                }
            }
            .font(Theme.Typography.text(13, .semibold))
            .foregroundStyle(Theme.Colors.ink)
            Text(MapTiles.whatIsATile(units))
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tileKey")
    }
}
