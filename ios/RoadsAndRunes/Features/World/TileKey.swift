import RoadsAndRunesCore
import SwiftUI

/// A tile as the map draws it, small enough to stand in a line of text.
struct TileSwatch: View {
    let standing: MapTile.Standing
    var size: CGFloat = 18

    var body: some View {
        Image(systemName: "hexagon.fill")
            .font(.system(size: size))
            .foregroundStyle(standing == .explored ? Theme.Colors.sage.opacity(0.45) : Theme.Colors.terracotta.opacity(standing == .onTheWay ? 0.45 : 0.18))
            .overlay {
                Image(systemName: "hexagon")
                    .font(.system(size: size))
                    .foregroundStyle(standing == .explored ? Theme.Colors.sageDeep : Theme.Colors.terracottaDeep)
            }
            .accessibilityHidden(true)
    }
}

/// What the hexagons round a creature are, and how many are still new.
struct TileKey: View {
    let new: Int
    let explored: Int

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
            Text(MapTiles.whatIsATile)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tileKey")
    }
}
