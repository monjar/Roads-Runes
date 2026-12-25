import Foundation

/// A WGS84 coordinate. Deliberately a plain value type so the package never
/// depends on CoreLocation or a map SDK.
public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Builds a coordinate from a GeoJSON-ordered `[lon, lat(, ele)]` array.
    /// Returns `nil` when the array has fewer than two elements.
    public init?(geoJSON: [Double]) {
        guard geoJSON.count >= 2 else { return nil }
        self.init(latitude: geoJSON[1], longitude: geoJSON[0])
    }

    /// GeoJSON ordering: `[longitude, latitude]`.
    public var geoJSON: [Double] { [longitude, latitude] }

    public var isValid: Bool {
        latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180
    }
}

/// A bounding box in degrees, matching the API's `mapRegion` / `boundingBox`.
public struct BoundingBox: Codable, Hashable, Sendable {
    public var minLat: Double
    public var minLon: Double
    public var maxLat: Double
    public var maxLon: Double

    public init(minLat: Double, minLon: Double, maxLat: Double, maxLon: Double) {
        self.minLat = minLat
        self.minLon = minLon
        self.maxLat = maxLat
        self.maxLon = maxLon
    }

    /// The square `meters` each way round a point.
    public init(around centre: Coordinate, meters: Double) {
        let dLat = meters / 111_195
        let dLon = meters / (111_195 * max(0.2, cos(centre.latitude * .pi / 180)))
        self.init(minLat: centre.latitude - dLat, minLon: centre.longitude - dLon,
                  maxLat: centre.latitude + dLat, maxLon: centre.longitude + dLon)
    }

    /// Everything a line goes through, with a tile's width to spare; nil for no line.
    public init?(along path: [Coordinate], margin: Double = 400) {
        guard let first = path.first else { return nil }
        var box = BoundingBox(around: first, meters: margin)
        for point in path.dropFirst() {
            let near = BoundingBox(around: point, meters: margin)
            box = BoundingBox(minLat: min(box.minLat, near.minLat), minLon: min(box.minLon, near.minLon),
                              maxLat: max(box.maxLat, near.maxLat), maxLon: max(box.maxLon, near.maxLon))
        }
        self = box
    }

    public func contains(_ coordinate: Coordinate) -> Bool {
        coordinate.latitude >= minLat && coordinate.latitude <= maxLat
            && coordinate.longitude >= minLon && coordinate.longitude <= maxLon
    }

    public var center: Coordinate {
        Coordinate(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
    }

    public static func enclosing(_ coordinates: [Coordinate]) -> BoundingBox? {
        guard let first = coordinates.first else { return nil }
        var box = BoundingBox(minLat: first.latitude, minLon: first.longitude, maxLat: first.latitude, maxLon: first.longitude)
        for c in coordinates.dropFirst() {
            box.minLat = min(box.minLat, c.latitude)
            box.maxLat = max(box.maxLat, c.latitude)
            box.minLon = min(box.minLon, c.longitude)
            box.maxLon = max(box.maxLon, c.longitude)
        }
        return box
    }
}
