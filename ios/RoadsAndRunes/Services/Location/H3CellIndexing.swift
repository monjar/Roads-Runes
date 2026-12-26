import Foundation
import H3
import RoadsAndRunesCore

/// `CellIndexing` implementation backed by the uber/h3 C library.
/// Isolated here so the rest of the app depends only on the protocol.
struct H3CellIndexing: CellIndexing {
    func cell(latitude: Double, longitude: Double, resolution: Int) -> String {
        var coord = LatLng(lat: degsToRads(latitude), lng: degsToRads(longitude))
        var index: H3Index = 0
        let error = latLngToCell(&coord, Int32(resolution), &index)
        guard error == 0 else { return "" }
        return Self.string(from: index)
    }

    func neighbours(of cell: String) -> [String] {
        let index = Self.index(from: cell)
        guard index != 0 else { return [] }
        var maxSize: Int64 = 0
        guard maxGridDiskSize(1, &maxSize) == 0 else { return [] }
        var out = [H3Index](repeating: 0, count: Int(maxSize))
        guard gridDisk(index, 1, &out) == 0 else { return [] }
        return out.filter { $0 != 0 && $0 != index }.map(Self.string(from:))
    }

    func boundary(of cell: String) -> [Coordinate] {
        let index = Self.index(from: cell)
        guard index != 0 else { return [] }
        var cellBoundary = CellBoundary()
        guard cellToBoundary(index, &cellBoundary) == 0 else { return [] }
        let count = Int(cellBoundary.numVerts)
        return withUnsafeBytes(of: &cellBoundary.verts) { raw -> [Coordinate] in
            let verts = raw.bindMemory(to: LatLng.self)
            return (0..<count).map { i in
                Coordinate(latitude: radsToDegs(verts[i].lat), longitude: radsToDegs(verts[i].lng))
            }
        }
    }

    /// The read ground as outlines: the cells joined (`cellsToLinkedMultiPolygon`),
    /// one outer ring per connected patch. Holes inside a patch are left out: the
    /// wash only needs where the paper stops.
    func outlines(of cells: [String]) -> [[Coordinate]] {
        let indexes = cells.map(Self.index(from:)).filter { $0 != 0 }
        guard !indexes.isEmpty else { return [] }
        var polygon = LinkedGeoPolygon()
        let error = indexes.withUnsafeBufferPointer { buffer in
            cellsToLinkedMultiPolygon(buffer.baseAddress, Int32(buffer.count), &polygon)
        }
        guard error == 0 else { return [] }
        let rings = withUnsafeMutablePointer(to: &polygon) { head -> [[Coordinate]] in
            var out: [[Coordinate]] = []
            var current: UnsafeMutablePointer<LinkedGeoPolygon>? = head
            while let poly = current {
                if let loop = poly.pointee.first {
                    var ring: [Coordinate] = []
                    var vertex = loop.pointee.first
                    while let v = vertex {
                        ring.append(Coordinate(latitude: radsToDegs(v.pointee.vertex.lat), longitude: radsToDegs(v.pointee.vertex.lng)))
                        vertex = v.pointee.next
                    }
                    if let first = ring.first { ring.append(first) }
                    out.append(ring)
                }
                current = poly.pointee.next
            }
            return out
        }
        destroyLinkedMultiPolygon(&polygon)
        return rings
    }

    /// The most tiles a board is drawn with; wider views keep the flat pattern.
    static let mostBoardTiles = 3000

    /// Every tile in a box, for Tabletop's board (`HexBoard`), in metres round the box's
    /// middle. Empty when the box is too wide to be worth it.
    func boardTiles(in box: BoundingBox, explored: Set<String>) -> [HexBoard.Tile] {
        let plane = HexBoard.plane(for: box), resolution = Int32(ExplorationDefaults.h3Resolution)
        let low = plane.point(Coordinate(latitude: box.minLat, longitude: box.minLon)), high = plane.point(Coordinate(latitude: box.maxLat, longitude: box.maxLon))
        var middle = LatLng(lat: degsToRads((box.minLat + box.maxLat) / 2), lng: degsToRads((box.minLon + box.maxLon) / 2))
        var home: H3Index = 0
        guard latLngToCell(&middle, resolution, &home) == 0, let first = corners(home, plane) else { return [] }
        let radius = HexBoard.length(first[0] - HexBoard.centre(first)), size = high - low
        // Rings of tiles are a tile's height apart, or a little less at their corners.
        let rings = Int32((HexBoard.length(size) / 2 / (radius * 1.45)).rounded(.up)) + 1
        guard size.x * size.y / (radius * radius * 2.598) < Double(Self.mostBoardTiles), rings < 200 else { return [] }
        var room: Int64 = 0
        guard maxGridDiskSize(rings, &room) == 0 else { return [] }
        var disk = [H3Index](repeating: 0, count: Int(room))
        guard gridDisk(home, rings, &disk) == 0 else { return [] }

        let known = Set(explored.lazy.map(Self.index(from:)))
        var outlines: [H3Index: HexBoard.Ring] = [:]
        func outline(_ cell: H3Index) -> HexBoard.Ring? {
            if let made = outlines[cell] { return made }
            let made = corners(cell, plane)
            outlines[cell] = made
            return made
        }
        // Explored tiles and what is round them: nothing else has land beside it.
        var land: [H3Index: [H3Index]] = [:]
        for cell in disk where cell != 0 && known.contains(cell) {
            var near = [H3Index](repeating: 0, count: 7)
            guard gridDisk(cell, 1, &near) == 0 else { continue }
            for other in near where other != 0 && other != cell { land[other, default: []].append(cell) }
        }
        return disk.compactMap { cell in
            guard cell != 0, let ring = outline(cell) else { return nil }
            let centre = HexBoard.centre(ring)
            guard centre.x > low.x - radius, centre.x < high.x + radius, centre.y > low.y - radius, centre.y < high.y + radius else { return nil }
            return HexBoard.Tile(id: Self.string(from: cell), corners: ring, explored: known.contains(cell), land: (land[cell] ?? []).compactMap(outline))
        }
    }

    private func corners(_ cell: H3Index, _ plane: HexBoard.Plane) -> HexBoard.Ring? {
        var shape = CellBoundary()
        guard cellToBoundary(cell, &shape) == 0 else { return nil }
        let count = Int(shape.numVerts)
        return withUnsafeBytes(of: &shape.verts) { raw in
            let points = raw.bindMemory(to: LatLng.self)
            return (0..<count).map { plane.point(Coordinate(latitude: radsToDegs(points[$0].lat), longitude: radsToDegs(points[$0].lng))) }
        }
    }

    func center(of cell: String) -> Coordinate {
        let index = Self.index(from: cell)
        var latLng = LatLng(lat: 0, lng: 0)
        guard index != 0, cellToLatLng(index, &latLng) == 0 else { return Coordinate(latitude: 0, longitude: 0) }
        return Coordinate(latitude: radsToDegs(latLng.lat), longitude: radsToDegs(latLng.lng))
    }

    private static func string(from index: H3Index) -> String {
        String(index, radix: 16)
    }

    private static func index(from string: String) -> H3Index {
        H3Index(string, radix: 16) ?? 0
    }
}
