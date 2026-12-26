import Foundation
import RoadsAndRunesCore

/// Tabletop's board (docs/SKINS.md): every tile a thick piece. Explored ground stands
/// tallest, with the map itself as its top; unexplored tiles are lower and blue, and the
/// table shows between them.
///
/// The map cannot be raised or dug into, so what is lower is drawn where it would be seen:
/// moved toward whoever is looking, by more the deeper it lies, and cut off where taller
/// ground hides it. That depends on which way the map is turned and how far it leans, and on
/// nothing else, so panning and zooming cost nothing. Pure; `MapLibreView` draws the shapes.
struct HexBoard: Sendable {
    typealias Point = SIMD2<Double>
    typealias Ring = [Point]

    /// One tile: its corners in metres on a flat plane, going round to the left.
    struct Tile: Sendable {
        let id: String
        let corners: Ring
        let explored: Bool
        /// The corners of each explored tile beside it.
        let land: [Ring]
    }

    /// In the order they are painted.
    enum Part: String, CaseIterable, Sendable {
        case rim, grooveLeft, grooveFront, grooveRight, sea, cliffLeft, cliffFront, cliffRight, sideLeft, sideFront, sideRight, top, ring, inner, star, hub

        /// The thin gaps between explored tiles.
        var isBetweenExplored: Bool {
            switch self {
            case .rim, .grooveLeft, .grooveFront, .grooveRight: return true
            default: return false
            }
        }

        var color: UInt32 {
            switch self {
            case .sea, .rim: return 0x1D3F80
            case .cliffLeft, .grooveLeft: return 0x926132
            case .cliffFront, .grooveFront: return 0xAB723A
            case .cliffRight, .grooveRight: return 0xB87B3F
            case .sideLeft: return 0x1F4885
            case .sideFront: return 0x24549C
            case .sideRight: return 0x275AA9
            case .top, .inner, .hub: return 0x3F7FDB
            case .ring: return 0x5F99EA
            case .star: return 0x4C8AE2
            }
        }
    }

    // All as parts of a tile's radius.
    /// Between a tile's edge and the next tile's: a seam. Blue ones have nothing on them to
    /// tell them apart, so theirs is a little wider.
    static let gap = 0.008
    static let blueGap = 0.018
    /// How far below explored ground an unexplored tile's top lies, and the table.
    static let blueDepth = 0.21
    static let tableDepth = 0.32

    /// Convex, all going round to the left. `rim` alone overlaps the ground it frames: it is
    /// cut into strips, so none of them has a hole.
    private(set) var shapes: [Part: [Ring]] = [:]

    /// `pitch` is how far the map leans back, in degrees. Looked at from straight above, a
    /// board has no sides to see.
    init(tiles: [Tile], bearing: Double, pitch: Double) {
        let angle = bearing * .pi / 180
        // How far toward the viewer something one deep is seen.
        let shift = tan(min(max(pitch, 0), 75) * .pi / 180)
        let blue = Self.blueDepth * shift, table = Self.tableDepth * shift
        let toward = Point(-sin(angle), -cos(angle))
        for tile in tiles {
            let centre = Self.centre(tile.corners), radius = Self.length(tile.corners[0] - centre)
            let outline = Self.rounded(Self.inset(tile.corners, by: tile.explored ? Self.gap : Self.blueGap))
            let taller = tile.land.map { Self.inset($0, by: Self.gap) }
            func add(_ part: Part, _ ring: Ring) {
                var left = [ring]
                for ground in taller { left = left.flatMap { Self.subtract(ground, from: $0) } }
                shapes[part, default: []] += left.filter { $0.count >= 3 }
            }
            /// The sides seen from here, from one depth down to another.
            func sides(_ parts: (Part, Part, Part), between: (Part, Part, Part)? = nil, from high: Double, to low: Double) {
                guard low - high > 1e-3 else { return }
                for (i, a) in outline.enumerated() {
                    let b = outline[(i + 1) % outline.count], along = b - a, size = Self.length(along)
                    guard size > 1e-6 else { continue }
                    let out = Point(along.y, -along.x) / size
                    guard (out * toward).sum() > 0.02 else { continue }
                    let across = toward.x * out.y - toward.y * out.x
                    // Just over the edge from here: another explored tile, or lower ground.
                    let beyond = (a + b) / 2 + out * radius * (Self.gap * 2 + 0.02)
                    let set = between.flatMap { inner in tile.land.contains { Self.holds($0, beyond) } ? inner : nil } ?? parts
                    let part = across > 0.4 ? set.2 : across < -0.4 ? set.0 : set.1
                    let up = toward * radius * high, down = toward * radius * low
                    add(part, [a + up, a + down, b + down, b + up])
                }
            }
            if tile.explored {
                shapes[.rim, default: []] += Self.frame(tile.corners, round: outline)
                sides((.cliffLeft, .cliffFront, .cliffRight), between: (.grooveLeft, .grooveFront, .grooveRight), from: 0, to: table)
            } else {
                shapes[.sea, default: []].append(tile.corners)
                sides((.sideLeft, .sideFront, .sideRight), from: blue, to: table)
                let drop = toward * radius * blue, middle = centre + drop
                func scaled(_ size: Double) -> Ring { outline.map { middle + ($0 - centre) * size } }
                add(.top, scaled(1))
                add(.ring, scaled(0.88))
                add(.inner, scaled(0.83))
                // A compass star, one point always up the screen.
                let right = Point(-toward.y, toward.x)
                func at(_ turn: Double, _ reach: Double) -> Point { middle + (toward * cos(turn) + right * sin(turn)) * radius * reach }
                for quarter in 0..<4 {
                    let turn = Double(quarter) * .pi / 2
                    shapes[.star, default: []].append([at(turn - .pi / 4, 0.13), at(turn, 0.44), at(turn + .pi / 4, 0.13), middle])
                }
                shapes[.hub, default: []].append((0..<12).map { at(Double($0) * .pi / 6, 0.08) })
            }
        }
    }

    // MARK: Shapes

    static func centre(_ ring: Ring) -> Point { ring.reduce(Point(), +) / Double(ring.count) }
    static func length(_ p: Point) -> Double { (p * p).sum().squareRoot() }

    /// Whether a convex shape holds a point.
    static func holds(_ ring: Ring, _ point: Point) -> Bool {
        ring.indices.allSatisfy { i in
            let a = ring[i], along = ring[(i + 1) % ring.count] - a, to = point - a
            return along.x * to.y - along.y * to.x >= 0
        }
    }

    static func inset(_ ring: Ring, by part: Double) -> Ring {
        let middle = centre(ring)
        return ring.map { $0 + (middle - $0) * part }
    }

    /// Each corner taken off in two short cuts.
    static func rounded(_ ring: Ring, by part: Double = 0.05) -> Ring {
        ring.indices.flatMap { i -> Ring in
            let p = ring[i], a = ring[(i + ring.count - 1) % ring.count], b = ring[(i + 1) % ring.count]
            let from = p + (a - p) * part, to = p + (b - p) * part
            return [from, from * 0.25 + p * 0.5 + to * 0.25, to]
        }
    }

    /// What lies between a tile's own edge and a smaller outline inside it, as strips. Three
    /// points of the outline belong to each corner.
    private static func frame(_ corners: Ring, round outline: Ring) -> [Ring] {
        corners.indices.flatMap { i -> [Ring] in
            let next = (i + 1) % corners.count
            return [
                [corners[i], corners[next], outline[next * 3], outline[i * 3 + 2]],
                [corners[i], outline[i * 3 + 2], outline[i * 3 + 1]],
                [corners[i], outline[i * 3 + 1], outline[i * 3]],
            ]
        }
    }

    /// The part of `ring` on one side of the line from `a` to `b`.
    private static func half(_ ring: Ring, _ a: Point, _ b: Point, keepLeft: Bool) -> Ring {
        let along = b - a, size = length(along), sign = keepLeft ? 1.0 : -1.0
        guard size > 0 else { return ring }
        func side(_ p: Point) -> Double { sign * (along.x * (p.y - a.y) - along.y * (p.x - a.x)) / size }
        var out: Ring = []
        for (i, p) in ring.enumerated() {
            let q = ring[(i + 1) % ring.count], here = side(p), there = side(q)
            if here >= 0 { out.append(p) }
            if (here > 0 && there < 0) || (here < 0 && there > 0) { out.append(p + (q - p) * (here / (here - there))) }
        }
        return out.count >= 3 ? out : []
    }

    /// What two convex shapes share.
    static func clip(_ ring: Ring, to other: Ring) -> Ring {
        var left = ring
        for (i, a) in other.enumerated() where !left.isEmpty { left = half(left, a, other[(i + 1) % other.count], keepLeft: true) }
        return left
    }

    /// `ring` without what `other` covers, as convex pieces; whole when they do not meet.
    static func subtract(_ other: Ring, from ring: Ring) -> [Ring] {
        guard !clip(ring, to: other).isEmpty else { return [ring] }
        var pieces: [Ring] = [], rest = ring
        for (i, a) in other.enumerated() where !rest.isEmpty {
            let b = other[(i + 1) % other.count], outside = half(rest, a, b, keepLeft: false)
            if !outside.isEmpty { pieces.append(outside) }
            rest = half(rest, a, b, keepLeft: true)
        }
        return pieces
    }

    // MARK: The plane

    /// Mercator round one place, in metres there: what the map draws, so shapes keep their form.
    struct Plane: Sendable {
        private let longitude: Double, northing: Double, scale: Double

        init(origin: Coordinate) {
            longitude = origin.longitude
            northing = Self.northing(origin.latitude)
            scale = 6_371_008.8 * cos(origin.latitude * .pi / 180)
        }

        private static func northing(_ latitude: Double) -> Double { asinh(tan(latitude * .pi / 180)) }

        func point(_ place: Coordinate) -> Point {
            Point((place.longitude - longitude) * .pi / 180 * scale, (Self.northing(place.latitude) - northing) * scale)
        }

        func coordinate(_ point: Point) -> Coordinate {
            Coordinate(latitude: atan(sinh(point.y / scale + northing)) * 180 / .pi, longitude: longitude + point.x / scale * 180 / .pi)
        }
    }

    static func plane(for box: BoundingBox) -> Plane {
        Plane(origin: Coordinate(latitude: (box.minLat + box.maxLat) / 2, longitude: (box.minLon + box.maxLon) / 2))
    }
}
