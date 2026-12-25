import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Everything on the quest board that is not today's few cards (0.11.0): other ways to
/// ride, what runs this week, the story so far, and the quests set aside or finished.
/// A part with nothing in it is not shown.
struct QuestsMoreView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let model: QuestsViewModel
    @State private var selectedQuest: Quest?
    @State private var showingStory = false
    @State private var showingRunes = false
    @State private var planningCustom = false
    @State private var bountyDestination: Place?

    private var riding: Bool { container.rideRecorder.isActive }

    var body: some View {
        let board = model.board
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    IconCircleButton(symbol: "chevron.left", background: Theme.Colors.surface) { dismiss() }
                        .accessibilityLabel("Back")
                        .accessibilityIdentifier("questsMore.back")
                    Text("More").font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                }
                section("Your other quests", board.waiting)
                section("Party", board.party)

                SectionHeader(title: "Other ways to go")
                if let bounty = model.bounty {
                    BountyCard(
                        bounty: bounty,
                        distanceMeters: container.location.lastFix.map { GeoMath.distance($0.coordinate, bounty.coordinate) },
                        units: model.units,
                        onPlan: { bountyDestination = WorldViewModel.place(for: bounty) }
                    )
                    .disabled(riding)
                }
                // Pick a time, the board picks the way (0.7.3): planned by the quick start.
                SealedQuestCard { minutes in
                    QuickStartCoordinator.shared.handle(.sealed(minutes: minutes), autoStart: false)
                }
                .disabled(riding)
                Button { planningCustom = true } label: { CustomAdventureCard() }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("customAdventure")
                    .disabled(riding)
                if container.session.character?.sheet?.inscribed != nil {
                    QuestShortcut(title: "Rune rides", detail: "Ride a rune's shape", icon: .runeStone, id: "quests.runeRides") { showingRunes = true }
                }
                // A treasure map's clue (0.8.0): kept here, never a marker on the map.
                ForEach(container.legends.clues) { clue in TreasureClueCard(clue: clue) }

                if model.weekNotice != nil || model.seasonArc != nil {
                    SectionHeader(title: "For a while")
                    if let notice = model.weekNotice { WeekNoticeCard(notice: notice) }
                    // The festival's arc (0.9.0), while its window is open.
                    if let season = model.seasonArc { SeasonArcCard(arc: season, onOpenQuest: open) }
                }
                if container.session.isEnabled("story_quests") {
                    SectionHeader(title: "Your story")
                    QuestShortcut(title: "Story progress", icon: .openBook, id: "quests.story") { showingStory = true }
                }
                section("Finished", model.completed)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, Theme.Layout.tabBarClearance)
        }
        .background(Theme.Colors.cream)
        .statusBarBacking()
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selectedQuest) { quest in QuestDetailView(quest: quest) }
        .navigationDestination(isPresented: $showingRunes) { RunesScreen() }
        .navigationDestination(isPresented: $showingStory) {
            StoryArcsView(onOpenQuest: { questId in
                showingStory = false
                open(questId)
            })
        }
        .fullScreenCover(isPresented: $planningCustom) { PathfinderView() }
        .fullScreenCover(item: $bountyDestination) { place in PathfinderView(.place(place)) }
        .onChange(of: selectedQuest) { _, quest in
            if quest == nil { Task { await model.load() } }
        }
    }

    private func open(_ questId: UUID) {
        if let quest = model.all.first(where: { $0.id == questId }) { selectedQuest = quest }
    }

    @ViewBuilder
    private func section(_ title: String, _ quests: [Quest]) -> some View {
        if !quests.isEmpty {
            SectionHeader(title: title, subtitle: "\(quests.count)")
            ForEach(quests) { quest in
                Button { selectedQuest = quest } label: { QuestCard(quest: quest, compact: true, units: model.units) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("moreQuestRow")
            }
        }
    }
}
