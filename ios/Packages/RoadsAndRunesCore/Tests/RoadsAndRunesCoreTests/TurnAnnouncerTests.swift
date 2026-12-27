import XCTest
@testable import RoadsAndRunesCore

/// Turns that are heard (0.16.0): with the phone in a pocket there was no sound for one.
final class TurnAnnouncerTests: XCTestCase {
    private let t0 = SampleData.referenceDate

    private func instruction(_ index: Int, _ sign: InstructionSign) -> Instruction {
        Instruction(index: index, text: "Turn", streetName: "Mill Lane", sign: sign, distanceMeters: 400, durationSeconds: 60, coordinateIndex: index, latitude: 51.5, longitude: -0.04)
    }

    private func progress(_ instruction: Instruction?, in meters: Double?, offRoute: Bool = false, crossTrack: Double = 3) -> ProgressUpdate {
        ProgressUpdate(distanceAlongRoute: 100, distanceRemaining: 2000, nearestSegmentIndex: 1, crossTrackDistance: crossTrack, snappedPosition: SampleData.origin,
                       nextInstruction: instruction, distanceToNextInstruction: meters, isOffRoute: offRoute, fractionComplete: 0.1)
    }

    func testATurnIsSaidAsItComesUpAndAgainWhenItIsHereAndNotRepeated() {
        var turns = TurnAnnouncer()
        let left = instruction(1, .left)
        XCTAssertNil(turns.update(progress: progress(left, in: 400)))
        XCTAssertEqual(turns.update(progress: progress(left, in: 148)), .turn(.left, meters: 148))
        XCTAssertNil(turns.update(progress: progress(left, in: 120)))
        XCTAssertNil(turns.update(progress: progress(left, in: 60)))
        XCTAssertEqual(turns.update(progress: progress(left, in: 30)), .turn(.left, meters: nil))
        XCTAssertNil(turns.update(progress: progress(left, in: 10)))
        XCTAssertNil(turns.update(progress: progress(left, in: 140)), "GPS wander back does not say it again")
        XCTAssertEqual(turns.update(progress: progress(instruction(2, .right), in: 90)), .turn(.right, meters: 90))
    }

    func testNothingIsSaidAwayFromTheRouteOrForNoTurn() {
        var turns = TurnAnnouncer()
        let left = instruction(1, .left)
        XCTAssertNil(turns.update(progress: progress(left, in: 100, offRoute: true)))
        XCTAssertNil(turns.update(progress: progress(left, in: 100, crossTrack: 55)), "not decided yet, but not on it either")
        XCTAssertNil(turns.update(progress: progress(instruction(3, .continue), in: 20)))
        XCTAssertNil(turns.update(progress: progress(instruction(4, .finish), in: 20)))
        XCTAssertNil(turns.update(progress: progress(nil, in: nil)))
        XCTAssertEqual(turns.update(progress: progress(left, in: 100)), .turn(.left, meters: 100), "back on the route, it still counts")
    }

    func testOnFootATurnIsCalledCloserToIt() {
        var walk = TurnAnnouncer(activity: .walk)
        let left = instruction(1, .left)
        XCTAssertNil(walk.update(progress: progress(left, in: 120)))
        XCTAssertEqual(walk.update(progress: progress(left, in: 48)), .turn(.left, meters: 48))
        XCTAssertNil(walk.update(progress: progress(left, in: 30)))
        XCTAssertEqual(walk.update(progress: progress(left, in: 18)), .turn(.left, meters: nil))
    }

    func testANewRouteNumbersItsTurnsAgain() {
        var turns = TurnAnnouncer()
        XCTAssertNotNil(turns.update(progress: progress(instruction(1, .left), in: 20)))
        turns.reset()
        XCTAssertNotNil(turns.update(progress: progress(instruction(1, .right), in: 20)))
    }

    func testWhatIsSaidForEachTurnIsFiveWordsOrFewer() {
        XCTAssertEqual(RideEvent.turn(.left, meters: 148).spoken(), "Left in 150 metres.")
        XCTAssertEqual(RideEvent.turn(.slightRight, meters: 83).spoken(), "Bear right in 80 metres.")
        XCTAssertEqual(RideEvent.turn(.left, meters: 150).spoken(units: .imperial), "Left in 500 feet.")
        XCTAssertEqual(RideEvent.turn(.right, meters: nil).spoken(), "Turn right.")
        XCTAssertEqual(RideEvent.turn(.roundabout, meters: nil).spoken(), "Roundabout.")
        XCTAssertNil(RideEvent.turn(.continue, meters: nil).spoken())
        for sign in InstructionSign.allCases {
            for meters in [nil, 120.0] {
                let words = RideEvent.turn(sign, meters: meters).spoken()?.split(separator: " ").count ?? 0
                XCTAssertLessThanOrEqual(words, 5, sign.rawValue)
            }
        }
    }

    func testLeftAndRightSoundDifferentAndHereSoundsMoreThanSoon() {
        let left = RideEvent.turn(.left, meters: 100), right = RideEvent.turn(.sharpRight, meters: 100)
        XCTAssertEqual(left.chime, .turnLeft)
        XCTAssertEqual(right.chime, .turnRight)
        XCTAssertGreaterThan(RideChime.turnLeft.notes()[0].frequency, RideChime.turnLeft.notes()[1].frequency)
        XCTAssertLessThan(RideChime.turnRight.notes()[0].frequency, RideChime.turnRight.notes()[1].frequency)
        let now = RideEvent.turn(.left, meters: nil)
        XCTAssertEqual(RideChime.turnLeft.notes(step: now.chimeStep).count, 2 * RideChime.turnLeft.notes(step: left.chimeStep).count)
        XCTAssertNil(left.pill(), "the turn card is on the screen already")
    }

    func testATurnGoesFirstAndDoesNotWaitForTheGap() {
        var announcer = RideAnnouncer(minimumGap: 4)
        announcer.offer(.newPlace(name: "Nunhead Reservoir"), at: t0)
        XCTAssertNotNil(announcer.nextLine(now: t0))
        announcer.offer(.claimed(name: "Bog Wraith", kind: .monster, coins: 60, set: nil), at: t0.addingTimeInterval(1))
        announcer.offer(.turn(.left, meters: 100), at: t0.addingTimeInterval(1))
        announcer.offer(.turn(.left, meters: nil), at: t0.addingTimeInterval(2))
        XCTAssertEqual(announcer.nextLine(now: t0.addingTimeInterval(2)), "Turn left.", "that it was coming is old news")
        XCTAssertNil(announcer.nextLine(now: t0.addingTimeInterval(3)), "the rest keep their distance")
        XCTAssertEqual(announcer.nextLine(now: t0.addingTimeInterval(7)), "Bog Wraith defeated! 60 coins.")
    }

    func testATurnTooLateToTakeIsNotSaid() {
        var announcer = RideAnnouncer()
        announcer.offer(.turn(.left, meters: nil), at: t0)
        XCTAssertNil(announcer.nextLine(now: t0.addingTimeInterval(5)))
    }

    // MARK: Which journey an End is for

    func testACommandSaysWhichJourneyItIsFor() throws {
        let id = UUID()
        let message = try WatchMessages.command(.end, journeyId: id)
        XCTAssertEqual(try WatchMessages.command(from: message), .end)
        XCTAssertEqual(WatchMessages.journeyId(from: message), id)
        XCTAssertNil(WatchMessages.journeyId(from: try WatchMessages.command(.end)), "an older Watch")
        let update = WatchNavigationUpdate(state: .active, distanceMeters: 1, elapsedSeconds: 1, elevationGainMeters: 0, journeyId: id)
        XCTAssertEqual(try WatchMessages.navigationUpdate(from: WatchMessages.navigationUpdate(update)).journeyId, id)
    }
}
