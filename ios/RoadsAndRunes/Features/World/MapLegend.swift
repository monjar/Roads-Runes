import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// What every mark on the map is and what to do with it, drawn with the marks
/// themselves (docs/ROADMAP.md, 0.7.1). Opened from the "?" among the map's
/// buttons; nothing on the map explained itself before.
struct MapLegend: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss

    struct Entry: Identifiable {
        let mark: Mark
        let name: String
        let what: String
        var id: String { name }
    }

    /// What the map always shows.
    static let entries: [Entry] = [
        Entry(mark: .rider("RIDE"), name: "You", what: "Where you are now."),
        Entry(mark: .quest, name: "Quest", what: "Tap it to read it."),
        Entry(mark: .chest(tier: 1), name: "Chest", what: "Get close, then tap Open."),
        Entry(mark: .creature(Sigil(body: "hulk", feature: "horns", mark: "water")), name: "Creature",
              what: "Ride near it to defeat it."),
        Entry(mark: .creature(Sigil(body: "wyrm", feature: "wings", mark: "wall"), bounty: true), name: "Bounty",
              what: "Worth double coins, today only."),
        Entry(mark: .creature(Sigil(body: "beast", feature: "antlers", mark: "mist"), tier: 3), name: "Elder",
              what: "A stronger creature with a bigger reward."),
        Entry(mark: .legend(icon: "fogDragon"), name: "Legend",
              what: "A great creature that takes several journeys."),
        Entry(mark: .objective, name: "Objective", what: "Where a quest wants you to go."),
        Entry(mark: .place("PUB"), name: "Place", what: "A pub, café, park or landmark. Tap to ride there or light a lamp."),
        Entry(mark: .lamp, name: "Lamp", what: "Lit at a place, it calls a creature there for 50 coins."),
    ]

    /// What comes with "Show everything" (0.11.0).
    static let more: [Entry] = [
        Entry(mark: .coin, name: "Piece", what: "A coin or a small find. Ride past it to pick it up."),
        Entry(mark: .rune("raido"), name: "Rune stone", what: "Get close and pick it up to collect its rune. Always shown once in reach."),
        Entry(mark: .lair, name: "Lair", what: "Seven tiles round a park. Visit five of them in time to open its great chest."),
        Entry(mark: .mystery, name: "Hidden place", what: "Ride past it to find out what it is."),
        Entry(mark: .icon(.village, spot: .sage), name: "District",
              what: "The names of districts you've been through, shown when you zoom out. Explore half of one to make it yours."),
    ]

    var body: some View {
        let everything = Bindable(container.mapPreferences).showEverything
        InnerPage(title: "On the map", hint: nil, closes: true, backId: "legend.done") {
            RowList(Self.entries) { row($0) }
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    HStack(spacing: -4) {
                        TileSwatch(standing: .new, size: 22)
                        TileSwatch(standing: .explored, size: 22)
                    }
                    Text("\(MapTiles.whatIsATile(container.session.units)) \(TileSwatch.whichAreNew) Some quests and creatures ask for new tiles.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                toggle("Show tiles", nil, isOn: Bindable(container.mapPreferences).showTiles, id: "legend.showTiles")
                // Where the game itself draws the fog there is nothing to switch.
                if SkinStore.isOffered, !container.session.isEnabled("ink_fog") {
                    RowRule()
                    toggle("Show the fog", "Covers ground you haven't explored", isOn: Bindable(container.mapPreferences).showFog, id: "legend.showFog")
                }
            }
            .card()
            toggle("Show everything", "Hidden places, lamps and lairs too", isOn: everything, id: "legend.showEverything")
                .card()
            if everything.wrappedValue { RowList(Self.more) { row($0) } }
            Text("Press and hold anywhere on the map to drop a pin and ride there.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("mapLegend")
    }

    private func toggle(_ title: String, _ detail: String?, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                if let detail { Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted) }
            }
        }
        .tint(Theme.Colors.sageDeep)
        .accessibilityIdentifier(id)
    }

    /// The mark as the map draws it, so it can be told by eye.
    private func row(_ entry: Entry) -> some View {
        HStack(spacing: 12) {
            MarkView(entry.mark).frame(width: 38, height: 38)
            InfoRow(title: entry.name, detail: entry.what)
        }
        .accessibilityElement(children: .combine)
    }
}
