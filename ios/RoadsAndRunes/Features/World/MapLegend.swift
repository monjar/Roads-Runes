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
        Entry(mark: .quest, name: "Quest", what: "Where a quest goes. Tap it to read it."),
        Entry(mark: .chest(tier: 1), name: "Chest", what: "Get close, then tap Open for coins."),
        Entry(mark: .creature(Sigil(body: "hulk", feature: "horns", mark: "water")), name: "Creature",
              what: "Ride near it to defeat it. Tap it to see what it is weak to."),
        Entry(mark: .creature(Sigil(body: "wyrm", feature: "wings", mark: "wall"), bounty: true), name: "Bounty",
              what: "Today's bounty: a creature worth double coins."),
        Entry(mark: .creature(Sigil(body: "beast", feature: "antlers", mark: "mist"), tier: 3), name: "Elder",
              what: "A stronger creature with a bigger reward. Two rings, or a crown for the strongest."),
        Entry(mark: .legend(icon: "fogDragon"), name: "Legend",
              what: "A great creature that takes several journeys. Tap it to see its health and what it is weak to."),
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
        NavigationStack {
            List {
                section(Self.entries)
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        HStack(spacing: -4) {
                            TileSwatch(standing: .new, size: 22)
                            TileSwatch(standing: .explored, size: 22)
                        }
                        .frame(width: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tiles").font(Theme.Typography.text(15, .semibold)).foregroundStyle(Theme.Colors.ink)
                            Text("\(MapTiles.whatIsATile) Orange ones are new to you, green ones are explored. Some quests and creatures ask for new tiles.")
                                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Toggle("Show tiles", isOn: Bindable(container.mapPreferences).showTiles)
                        .font(Theme.Typography.text(15, .semibold))
                        .tint(Theme.Colors.sage)
                        .accessibilityIdentifier("legend.showTiles")
                } header: {
                    Text("Explored ground")
                }
                .listRowBackground(Theme.Colors.surface)
                Section {
                    Toggle("Show everything", isOn: Bindable(container.mapPreferences).showEverything)
                        .font(Theme.Typography.text(15, .semibold))
                        .tint(Theme.Colors.sage)
                        .listRowBackground(Theme.Colors.surface)
                        .accessibilityIdentifier("legend.showEverything")
                    rows(Self.more)
                } header: {
                    Text("More to find")
                } footer: {
                    Text("Also draws the rune shapes you have ridden and the way to the nearest unexplored tile.")
                }
                Section("Tips") {
                    Text("Press and hold anywhere on the map to drop a pin and ride there.")
                    Text("The orange button plans a ride from where you are.")
                }
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Colors.inkSoft)
                .listRowBackground(Theme.Colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Colors.cream)
            .navigationTitle("On the map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("legend.done")
                }
            }
        }
        .accessibilityIdentifier("mapLegend")
    }

    private func section(_ entries: [Entry]) -> some View { Section { rows(entries) } }

    private func rows(_ entries: [Entry]) -> some View {
        ForEach(entries) { entry in
            HStack(spacing: 14) {
                MarkView(entry.mark).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(Theme.Typography.text(15, .semibold)).foregroundStyle(Theme.Colors.ink)
                    Text(entry.what).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .listRowBackground(Theme.Colors.surface)
        }
    }
}
