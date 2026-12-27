import Foundation

/// One of the hexagons the map is counted in, ready to draw. Shown when tiles matter:
/// round a creature that wants new ones, and along a ride that explores them.
public struct MapTile: Hashable, Identifiable, Sendable {
    public enum Standing: String, Sendable {
        /// Not been to yet.
        case new
        /// Been to already.
        case explored
        /// New, and the ride on screen goes through it.
        case onTheWay
    }

    public var cell: String
    public var outline: [Coordinate]
    public var standing: Standing

    public var id: String { cell }

    public init(cell: String, outline: [Coordinate], standing: Standing) {
        self.cell = cell
        self.outline = outline
        self.standing = standing
    }
}

public enum MapTiles {
    /// What a tile is, for whoever has never been told.
    public static func whatIsATile(_ units: Units) -> String {
        "A tile is one hexagon on the map, about \(UnitFormatter(units: units).about(meters: 350)) across. Ride into a new one to explore it."
    }

    /// Every tile whose middle lies within `meters` of a point, new or explored.
    public static func round(_ centre: Coordinate, within meters: Double, known: Set<String>, resolution: Int, indexing: any CellIndexing) -> [MapTile] {
        cells(round: centre, within: meters, resolution: resolution, indexing: indexing).sorted().map {
            MapTile(cell: $0, outline: indexing.boundary(of: $0), standing: known.contains($0) ? .explored : .new)
        }
    }

    public static func onTheWay(_ cells: [String], indexing: any CellIndexing) -> [MapTile] {
        cells.map { MapTile(cell: $0, outline: indexing.boundary(of: $0), standing: .onTheWay) }
    }

    /// The tiles a line goes through that are not known yet, each once, in order.
    public static func new(along path: [Coordinate], known: Set<String>, resolution: Int, indexing: any CellIndexing) -> [MapTile] {
        var seen = known
        var cells: [String] = []
        func visit(_ point: Coordinate) {
            let cell = indexing.cell(at: point, resolution: resolution)
            if seen.insert(cell).inserted { cells.append(cell) }
        }
        if let first = path.first { visit(first) }
        for (a, b) in zip(path, path.dropFirst()) {
            // A long straight has few points: look every 40 m, or a tile is stepped over.
            let steps = max(1, Int((GeoMath.distance(a, b) / 40).rounded(.up)))
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                visit(Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t, longitude: a.longitude + (b.longitude - a.longitude) * t))
            }
        }
        return onTheWay(cells, indexing: indexing)
    }

    /// The cells whose centres lie within `meters` of a point, grown ring by ring.
    public static func cells(round centre: Coordinate, within meters: Double, resolution: Int, indexing: any CellIndexing) -> Set<String> {
        let first = indexing.cell(at: centre, resolution: resolution)
        var inside: Set<String> = [first]
        var frontier = [first]
        while !frontier.isEmpty, inside.count < 2000 {
            var next: [String] = []
            for cell in frontier {
                for n in indexing.neighbours(of: cell) where !inside.contains(n) && GeoMath.distance(indexing.center(of: n), centre) <= meters {
                    inside.insert(n)
                    next.append(n)
                }
            }
            frontier = next
        }
        return inside
    }
}
