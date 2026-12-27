import XCTest
@testable import RoadsAndRunesCore

final class MapTileTests: XCTestCase {
    private let indexing = FakeCellIndexing()
    private let centre = Coordinate(latitude: 51.5, longitude: -0.05)

    func testTilesRoundAPlaceAreNewOrExploredAndAllWithinReach() {
        let here = indexing.cell(at: centre, resolution: 9)
        let tiles = MapTiles.round(centre, within: 700, known: [here, "0_0"], resolution: 9, indexing: indexing)
        XCTAssertGreaterThan(tiles.count, 5)
        XCTAssertEqual(tiles.filter { $0.standing == .explored }.map(\.cell), [here])
        XCTAssertEqual(Set(tiles.map(\.cell)).count, tiles.count)
        for tile in tiles {
            XCTAssertLessThanOrEqual(GeoMath.distance(indexing.center(of: tile.cell), centre), 700)
            XCTAssertEqual(tile.outline.count, 4)
        }
    }

    /// Two points kilometres apart still go through every tile between them, and the ones
    /// known already are left out.
    func testNewTilesAlongALongStraight() {
        let end = Coordinate(latitude: 51.52, longitude: -0.05)
        let known = indexing.cell(at: centre, resolution: 9)
        let tiles = MapTiles.new(along: [centre, end], known: [known], resolution: 9, indexing: indexing)
        XCTAssertEqual(tiles.count, 10)
        XCTAssertFalse(tiles.contains { $0.cell == known })
        XCTAssertNil(BoundingBox(along: []))
        XCTAssertEqual(BoundingBox(along: [centre, end])?.contains(end), true)
    }

    /// No step of a quest leaves a player guessing.
    func testEveryKindOfStepSaysHow() {
        for kind in [ObjectiveType.visitLocation, .visitRegion, .exploreDistance, .exploreNewRoads, .reachElevation, .completeDistance,
                     .completeClimb, .visitPOI, .photoLocation, .writeNote, .visitMultipleLocations, .returnToStart, .rideDuration,
                     .sustainSpeed, .slayMonster, .openChest, .collect, .inscribeRune, .carry] {
            let step = Objective(id: UUID(), objectiveType: kind, title: "Step", required: true, order: 1, progress: ObjectiveProgress(current: 0, target: 1))
            XCTAssertNotNil(step.how(.metric), kind.rawValue)
        }
        let tiles = Objective(id: UUID(), objectiveType: .unknown, title: "Explore 10 new tiles in Greenwich", required: true, order: 1,
                              progress: ObjectiveProgress(current: 0, target: 10))
        XCTAssertEqual(tiles.how(.metric), MapTiles.whatIsATile(.metric))
        XCTAssertTrue(tiles.wantsNewTiles)
    }

    func testTilesOnARideAreMarkedSo() {
        let tiles = MapTiles.onTheWay(["25750_-25", "25751_-25"], indexing: indexing)
        XCTAssertEqual(tiles.map(\.standing), [.onTheWay, .onTheWay])
    }
}
