import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

enum DiscoveryIcon {
    /// A kind of place's face: the same token on the map, the cards and the Journal.
    static func mark(for category: DiscoveryCategory) -> Mark {
        .place(category.rawValue)
    }

    static func group(for category: DiscoveryCategory) -> String {
        switch category {
        case .nature, .trail, .viewpoint: return "Natural"
        case .historical, .landmark: return "Historical"
        case .cultural, .food, .pub, .cafe: return "Cultural"
        case .cycling: return "Cycling"
        default: return "Other"
        }
    }
}

/// Discovery as a row: category circle, name, category.
struct DiscoveryCard: View {
    let discovery: DiscoverySummary
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            MarkView(DiscoveryIcon.mark(for: discovery.category))
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(discovery.name).font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink).lineLimit(1)
                Text(subtitle ?? discovery.category.rawValue.capitalized).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            if discovery.discoveredByUser {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.Colors.sageDeep)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .panel(radius: Theme.Radius.row)
    }
}

/// Discovery in the Journal's collection grid (design 14b).
struct DiscoveryTile: View {
    let name: String
    let category: DiscoveryCategory
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MarkView(DiscoveryIcon.mark(for: category))
            .frame(width: 26, height: 26)
            Text(name).font(Theme.Typography.voice(16, relativeTo: .headline)).foregroundStyle(Theme.Colors.ink).lineLimit(2)
            Text(subtitle).font(Theme.Typography.text(11.5, relativeTo: .caption2)).foregroundStyle(Theme.Colors.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel(radius: Theme.Radius.row)
    }
}
