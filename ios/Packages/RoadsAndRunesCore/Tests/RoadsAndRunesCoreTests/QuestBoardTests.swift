import XCTest
@testable import RoadsAndRunesCore

/// The Quests tab's few cards (0.11.0): each quest once, three new ones, one story step.
final class QuestBoardTests: XCTestCase {
    private func quest(_ title: String, _ status: QuestStatus = .available, story: Bool = false, party: Bool = false) -> Quest {
        var quest = SampleData.sampleQuest
        quest.id = UUID()
        quest.title = title
        quest.status = status
        quest.storyQuestId = story ? UUID() : nil
        quest.partyId = party ? UUID() : nil
        return quest
    }

    private func everything(_ board: QuestBoard) -> [UUID] {
        ([board.current, board.story].compactMap { $0 } + board.fresh + board.spare + board.waiting + board.party).map(\.id)
    }

    func testEachQuestIsShownOnce() {
        let taken = quest("Taken", .accepted)
        let new = (1...5).map { quest("New \($0)") }
        let steps = [quest("Step", story: true), quest("Festival step", story: true)]
        let shared = quest("Shared", party: true)
        // The server may send one twice: taken, and still on the board near you.
        let board = QuestBoard(active: [taken], available: new + steps + [shared, taken, new[0]])
        let shown = everything(board)
        XCTAssertEqual(shown.count, Set(shown).count, "a quest is shown twice")
        XCTAssertEqual(shown.count, 9, "a quest is missing")
        XCTAssertEqual(board.fresh.map(\.title), ["New 1", "New 2", "New 3"])
        XCTAssertEqual(board.spare.map(\.title), ["New 4", "New 5"])
        XCTAssertEqual(board.party.map(\.title), ["Shared"])
    }

    func testTheQuestUnderWayIsTheOneInHand() {
        let board = QuestBoard(active: [quest("Set aside", .accepted), quest("Under way", .active)], available: [])
        XCTAssertEqual(board.current?.title, "Under way")
        XCTAssertEqual(board.waiting.map(\.title), ["Set aside"])
        XCTAssertNil(QuestBoard(active: [], available: []).current)
    }

    func testTheFestivalsStepComesFirst() {
        let steps = [quest("Step", story: true), quest("Festival step", story: true)]
        let board = QuestBoard(active: [], available: steps, festival: [steps[1].id])
        XCTAssertEqual(board.story?.title, "Festival step", "it ends, the other waits")
        XCTAssertEqual(board.waiting.map(\.title), ["Step"], "and the other can still be found")
    }

    func testAQuestIsToldInOneSentence() {
        var quest = SampleData.sampleQuest
        quest.narrative.summary = "Ride to the Old Mill and back"
        XCTAssertEqual(quest.sentence, "Ride to the Old Mill and back")
        quest.narrative.summary = nil
        XCTAssertEqual(quest.sentence, "Reach Old Station", "an older server: its first goal")
        quest.objectives = []
        XCTAssertEqual(quest.sentence, quest.title)
    }

    func testASealedQuestKeepsItsGoalToItself() {
        var quest = SampleData.sampleQuest
        quest.questType = "SEALED"
        quest.narrative.summary = nil
        XCTAssertFalse(quest.sentence.contains("Old Station"), quest.sentence)
        quest.status = .completed
        XCTAssertTrue(quest.sentence.contains("Old Station"), quest.sentence)
    }

    func testDistanceAndCoins() {
        var quest = SampleData.sampleQuest
        quest.recommendedDistanceKm = 12
        quest.rewards.ac = 40
        XCTAssertEqual(quest.facts(units: .metric), "12.0 km · 40 coins")
        quest.rewards.ac = 1
        XCTAssertTrue(quest.facts(units: .metric).hasSuffix("1 coin"))
        quest.rewards.ac = nil
        XCTAssertTrue(quest.facts(units: .metric).hasSuffix("350 XP"), "an older server says no coins")
    }
}
