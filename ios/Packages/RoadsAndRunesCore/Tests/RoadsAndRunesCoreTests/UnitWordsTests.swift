@testable import RoadsAndRunesCore
import XCTest

/// Miles for whoever asked for miles, everywhere (0.16.0).
final class UnitWordsTests: XCTestCase {
    private let km = UnitFormatter(units: .metric)
    private let mi = UnitFormatter(units: .imperial)

    func testADistanceInASentenceIsRound() {
        XCTAssertEqual(km.about(meters: 60), "60 m")
        XCTAssertEqual(mi.about(meters: 60), "200 ft")
        XCTAssertEqual(mi.about(meters: 30), "100 ft")
        XCTAssertEqual(mi.about(meters: 350), "0.2 mi")
    }

    func testTheStreaksGoalAndGroundCovered() {
        XCTAssertEqual(km.streakGoal, "1 km")
        XCTAssertEqual(mi.streakGoal, "0.6 mi")
        XCTAssertEqual(km.area(squareKilometers: 0.84), "0.8 km²")
        XCTAssertEqual(mi.area(squareKilometers: 2.6), "1.0 sq mi")
        XCTAssertEqual(km.area(squareKilometers: 12.4), "12 km²")
    }

    func testTheServersUnitsAreTurnedAndOthersAreLeft() {
        XCTAssertEqual(mi.converted(50, unit: "km").value, 31.07, accuracy: 0.01)
        XCTAssertEqual(mi.converted(50, unit: "km").unit, "mi")
        XCTAssertEqual(mi.converted(100, unit: "m").value, 328.1, accuracy: 0.1)
        XCTAssertEqual(mi.converted(3, unit: "tiles").unit, "tiles")
        XCTAssertEqual(km.converted(50, unit: "km").value, 50)
    }

    func testNoObjectiveExplainsItselfInMetresToARiderInMiles() {
        for kind in [ObjectiveType.visitLocation, .returnToStart, .collect, .exploreNewRoads] {
            let objective = Objective(id: UUID(), objectiveType: kind, title: "Step", required: true, order: 1, progress: ObjectiveProgress(current: 0, target: 1))
            let line = objective.how(.imperial) ?? ""
            XCTAssertFalse(line.isEmpty)
            XCTAssertNil(line.range(of: #"\d+ k?m\b"#, options: .regularExpression), line)
        }
    }
}
