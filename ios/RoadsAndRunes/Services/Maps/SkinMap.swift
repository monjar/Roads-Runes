import MapLibre
import RoadsAndRunesArt
import UIKit

/// The map as a skin draws it (docs/SKINS.md): which bundled style, and the colours of
/// everything the app lays on top. The styles are written by `ios/Tools/skin_maps.py`.
struct SkinMap: Equatable {
    /// How ground not explored yet is covered.
    enum Cover { case hatch, clouds, hexes, plain }

    let name: String
    let ground: UInt32
    /// Ground not explored yet: its colour, how solid, its pattern, and the line where it stops.
    let cover: UInt32
    let coverAlpha: CGFloat
    let coverKind: Cover
    let edge: UInt32
    let edgeWidth: CGFloat
    let feather: CGFloat
    /// The route, unless an ink is worn; its edge; the ones not chosen.
    let route: UInt32
    let routeCasing: UInt32
    let routeGlow: CGFloat
    let other: UInt32
    let guide: UInt32
    /// Tiles: explored and new.
    let explored: UInt32
    let fresh: UInt32
    /// New tiles nobody is being sent to, where they are quieter than the ones on the way.
    var unread: UInt32?
    /// The rider, and words written on the map.
    let rider: UInt32
    let riderRing: UInt32
    let text: UInt32
    let halo: UInt32

    static var worn: SkinMap {
        switch Skin.current {
        case .today: return .today
        case .lanternlight: return SkinStore.shared.isLanternDay ? .day : .night
        case .tabletop: return .tabletop
        case .clear: return .clear
        }
    }

    var styleURL: URL? {
        Bundle.main.url(forResource: "skin-\(name)", withExtension: "json", subdirectory: "MapStyles")
            ?? Bundle.main.url(forResource: "skin-\(name)", withExtension: "json")
    }

    static let today = SkinMap(
        name: "today", ground: 0xFBF4E6, cover: 0xE3D6BE, coverAlpha: 0.93, coverKind: .hatch, edge: 0x201E1D, edgeWidth: 1.6, feather: 0,
        route: 0xA8521F, routeCasing: 0xFFF6E8, routeGlow: 0.12, other: 0x82796A, guide: 0x201E1D, explored: 0x56633F, fresh: 0xA8521F,
        rider: 0x56633F, riderRing: 0xF5EAD8, text: 0x474238, halo: 0xF5EAD8
    )
    static let night = SkinMap(
        name: "lantern-night", ground: 0x201B3B, cover: 0x241D3E, coverAlpha: 0.9, coverKind: .clouds, edge: 0x8A7DB5, edgeWidth: 0.8, feather: 26,
        route: 0xFF9C45, routeCasing: 0x17112E, routeGlow: 0.4, other: 0xA79CC7, guide: 0xFFF6E4, explored: 0x5FB4BE, fresh: 0xFFB454,
        rider: 0xFFB454, riderRing: 0x17112E, text: 0xEFE4CF, halo: 0x17112E
    )
    static let day = SkinMap(
        name: "lantern-day", ground: 0xF1ECF7, cover: 0xE2DAEE, coverAlpha: 0.9, coverKind: .clouds, edge: 0x9A8DB5, edgeWidth: 0.8, feather: 26,
        route: 0xC25E00, routeCasing: 0xFFFFFF, routeGlow: 0.2, other: 0x786889, guide: 0x231A40, explored: 0x2F7F8C, fresh: 0xC25E00,
        rider: 0x944700, riderRing: 0xFFFFFF, text: 0x3B3260, halo: 0xF6F3FA
    )
    static let tabletop = SkinMap(
        name: "tabletop", ground: 0x2B63B8, cover: 0x2B63B8, coverAlpha: 0.96, coverKind: .hexes, edge: 0x12305F, edgeWidth: 4, feather: 0,
        route: 0xF0523D, routeCasing: 0xFFFFFF, routeGlow: 0, other: 0x1D3F80, guide: 0x12305F, explored: 0x1F7F43, fresh: 0x2B63B8,
        rider: 0xF0523D, riderRing: 0xFFFFFF, text: 0x12305F, halo: 0xFFFDF3
    )
    static let clear = SkinMap(
        name: "clear", ground: 0xF6F7F5, cover: 0xD3D7D8, coverAlpha: 0.84, coverKind: .plain, edge: 0xD3D7D8, edgeWidth: 0, feather: 0,
        route: 0xD81E5B, routeCasing: 0xFFFFFF, routeGlow: 0, other: 0x5C6468, guide: 0x15181A, explored: 0x5C6468, fresh: 0xD81E5B, unread: 0x8B9498,
        rider: 0xD81E5B, riderRing: 0xFFFFFF, text: 0x15181A, halo: 0xFFFFFF
    )

    // MARK: What covers unexplored ground

    /// A small picture that repeats without a seam. Drawn once for each skin.
    func coverImage() -> UIImage {
        switch coverKind {
        case .plain: return Self.tile(8, 8) { self.fill($0, $1) }
        case .hatch: return Self.tile(12, 12) { context, size in
            self.fill(context, size)
            context.setStrokeColor(UIColor(hex: 0xCDBD9E, alpha: 0.55).cgColor)
            context.setLineWidth(1)
            for offset in [-12.0, 0, 12] {
                context.move(to: CGPoint(x: offset, y: 12)); context.addLine(to: CGPoint(x: offset + 12, y: 0))
            }
            context.strokePath()
        }
        case .clouds: return Self.tile(256, 256) { context, size in
            self.fill(context, size)
            // Soft banks of fog, each drawn nine times so the edges meet.
            var seed: UInt64 = 11
            func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 33) % 1000) / 1000 }
            let light = UIColor(hex: self.name == "lantern-day" ? 0xFFFFFF : 0x6F668F)
            for _ in 0..<26 {
                let centre = CGPoint(x: next() * 256, y: next() * 256), radius = 26 + next() * 58, strength = 0.07 + next() * 0.14
                let colors = [light.withAlphaComponent(strength).cgColor, light.withAlphaComponent(0).cgColor] as CFArray
                guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) else { continue }
                for dx in [-256.0, 0, 256] { for dy in [-256.0, 0, 256] {
                    let at = CGPoint(x: centre.x + dx, y: centre.y + dy)
                    context.drawRadialGradient(gradient, startCenter: at, startRadius: 0, endCenter: at, endRadius: radius, options: [])
                } }
            }
        }
        case .hexes:
            let side: CGFloat = 40, height = (side * 3.0.squareRoot()).rounded()
            return Self.tile(side * 3, height) { context, size in
                self.fill(context, size)
                func hex(_ centre: CGPoint, _ radius: CGFloat) {
                    for corner in 0..<6 {
                        let angle = CGFloat(corner) * .pi / 3
                        let point = CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
                        if corner == 0 { context.move(to: point) } else { context.addLine(to: point) }
                    }
                    context.closePath()
                }
                let centres = [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height),
                               CGPoint(x: size.width / 2, y: size.height / 2)]
                for centre in centres { hex(centre, side - 3) }
                context.setFillColor(UIColor(hex: 0x3F7FDE).cgColor)
                context.fillPath()
                for centre in centres { hex(centre, side - 10) }
                context.setStrokeColor(UIColor(hex: 0x6AA0F0, alpha: 0.7).cgColor)
                context.setLineWidth(1.5)
                context.strokePath()
            }
        }
    }

    private func fill(_ context: CGContext, _ size: CGSize) {
        context.setFillColor(UIColor(hex: cover).cgColor)
        context.fill(CGRect(origin: .zero, size: size))
    }

    private static func tile(_ width: CGFloat, _ height: CGFloat, _ draw: @escaping (CGContext, CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext, size) }
    }
}
