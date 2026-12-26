import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunes

/// Tabletop's raised tiles (docs/SKINS.md): where each side falls, that nothing is painted
/// over explored ground, and that the board covers what the map shows.
final class HexBoardTests: XCTestCase {
    private let indexing = H3CellIndexing()
    /// Hyde Park.
    private let here = Coordinate(latitude: 51.5073, longitude: -0.1657)
    private lazy var home = indexing.cell(at: here, resolution: ExplorationDefaults.h3Resolution)
    private lazy var box = BoundingBox(minLat: here.latitude - 0.012, minLon: here.longitude - 0.02, maxLat: here.latitude + 0.012, maxLon: here.longitude + 0.02)

    private func board(_ explored: Set<String>, bearing: Double = 0) -> HexBoard {
        HexBoard(tiles: indexing.boardTiles(in: box, explored: explored), bearing: bearing)
    }

    private func area(_ ring: [SIMD2<Double>]) -> Double {
        ring.indices.reduce(0) { sum, i in
            let a = ring[i], b = ring[(i + 1) % ring.count]
            return sum + (a.x * b.y - b.x * a.y) / 2
        }
    }

    func testTheBoardCoversTheWholeBox() {
        let tiles = indexing.boardTiles(in: box, explored: [home])
        XCTAssertEqual(tiles.filter(\.explored).count, 1)
        for lat in stride(from: box.minLat, through: box.maxLat, by: 0.004) {
            for lon in stride(from: box.minLon, through: box.maxLon, by: 0.004) {
                let id = indexing.cell(latitude: lat, longitude: lon, resolution: ExplorationDefaults.h3Resolution)
                XCTAssertTrue(tiles.contains { $0.id == id }, "nothing at \(lat), \(lon)")
            }
        }
        XCTAssertEqual(Set(tiles.map(\.id)).count, tiles.count)
    }

    func testAWorldTooWideForTilesHasNone() {
        let wide = BoundingBox(minLat: 50, minLon: -3, maxLat: 53, maxLon: 1)
        XCTAssertTrue(indexing.boardTiles(in: wide, explored: []).isEmpty)
    }

    func testOnlyNeighboursThatAreExploredAreLand() throws {
        let next = try XCTUnwrap(indexing.neighbours(of: home).first)
        let tiles = indexing.boardTiles(in: box, explored: [home, next])
        XCTAssertEqual(tiles.first { $0.id == home }?.land.count, 1)
        let other = try XCTUnwrap(indexing.neighbours(of: home).first { $0 != next && !indexing.neighbours(of: next).contains($0) })
        XCTAssertEqual(tiles.first { $0.id == other }?.land.count, 1)
    }

    /// Whichever way the map is turned, nothing but the thin gap round a tile lies on explored ground.
    func testNothingIsPaintedOverExploredGround() throws {
        let explored = Set([home] + indexing.neighbours(of: home).prefix(3))
        let tops = indexing.boardTiles(in: box, explored: explored).filter(\.explored).map { HexBoard.rounded(HexBoard.inset($0.corners, by: HexBoard.gap * 1.2)) }
        XCTAssertEqual(tops.count, 4)
        for bearing in stride(from: 0.0, to: 360, by: 47) {
            let board = board(explored, bearing: bearing)
            for part in HexBoard.Part.allCases where part != .rim {
                for shape in board.shapes[part] ?? [] {
                    for top in tops {
                        let shared = HexBoard.clip(shape, to: top)
                        XCTAssertLessThan(abs(area(shared)), 1, "\(part) covers explored ground at \(bearing)°")
                    }
                }
            }
        }
    }

    /// Sides fall toward whoever is looking: south with north up, east with west up.
    func testSidesFaceTheViewer() throws {
        let tile = try XCTUnwrap(indexing.boardTiles(in: box, explored: [home]).first { $0.id == home })
        let centre = tile.corners.reduce(SIMD2<Double>(), +) / Double(tile.corners.count)
        for (bearing, toward) in [(0.0, SIMD2(0.0, -1.0)), (270, SIMD2(1.0, 0.0)), (90, SIMD2(-1.0, 0.0))] {
            let cliffs = board([home], bearing: bearing)
            let points = [HexBoard.Part.cliffLeft, .cliffFront, .cliffRight].flatMap { cliffs.shapes[$0] ?? [] }.flatMap { $0 }
            XCTAssertFalse(points.isEmpty)
            let lean = points.map { (($0 - centre) * toward).sum() }.reduce(0, +) / Double(points.count)
            XCTAssertGreaterThan(lean, 0, "bearing \(bearing)")
        }
    }

    /// The gap between two explored tiles is drawn apart, so it can go under the streets' names.
    func testTheGapBetweenExploredTilesIsNotACliff() {
        let tiles = indexing.boardTiles(in: box, explored: Set([home] + indexing.neighbours(of: home)))
        let among = HexBoard(tiles: tiles.filter { $0.id == home }, bearing: 0).shapes
        for part in [HexBoard.Part.cliffLeft, .cliffFront, .cliffRight] { XCTAssertTrue((among[part] ?? []).isEmpty, "\(part)") }
        XCTAssertFalse(([HexBoard.Part.grooveLeft, .grooveFront, .grooveRight].flatMap { among[$0] ?? [] }).isEmpty)
        let alone = board([home]).shapes
        for part in [HexBoard.Part.grooveLeft, .grooveFront, .grooveRight] { XCTAssertTrue((alone[part] ?? []).isEmpty, "\(part)") }
        XCTAssertFalse(([HexBoard.Part.cliffLeft, .cliffFront, .cliffRight].flatMap { alone[$0] ?? [] }).isEmpty)
    }

    func testEveryShapeWindsTheSameWay() {
        let shapes = board([home], bearing: 30).shapes
        XCTAssertFalse(shapes.isEmpty)
        for (part, rings) in shapes { for ring in rings { XCTAssertGreaterThan(area(ring), 0, "\(part)") } }
    }

    func testSubtractingLeavesTheRest() {
        let square: [SIMD2<Double>] = [[0, 0], [4, 0], [4, 4], [0, 4]], middle: [SIMD2<Double>] = [[1, 1], [3, 1], [3, 3], [1, 3]]
        XCTAssertEqual(HexBoard.subtract(middle, from: square).map(area).reduce(0, +), 12, accuracy: 1e-9)
        XCTAssertEqual(HexBoard.subtract(square, from: middle).map(area).reduce(0, +), 0, accuracy: 1e-9)
        XCTAssertEqual(HexBoard.subtract([[9, 9], [10, 9], [10, 10]], from: square), [square])
    }

    func testAPlaceComesBackFromTheBoardWhereItWas() {
        let plane = HexBoard.Plane(origin: here)
        let back = plane.coordinate(plane.point(Coordinate(latitude: 51.52, longitude: -0.2)))
        XCTAssertEqual(back.latitude, 51.52, accuracy: 1e-9)
        XCTAssertEqual(back.longitude, -0.2, accuracy: 1e-9)
    }
}
