import CoreGraphics
import Foundation

/// Draws a mark into a CoreGraphics context. Everything that shows a mark goes
/// through here: SwiftUI views (through `GraphicsContext.withCGContext`), the
/// UIKit map annotations (rendered once into an image) and the contact-sheet
/// test that writes every mark to a PNG. One drawing, so they cannot differ.
///
/// The context must be y-down (as SwiftUI's is). `drawFlipped` sets that up
/// for a plain bitmap context.
public enum MarkRenderer {
    /// Below this size a mark drops its hatching and fine detail and is drawn
    /// as a silhouette: map markers, the Watch's Always-On face, complications.
    public static let detailSize: CGFloat = 28

    public static func draw(_ mark: Mark, in ctx: CGContext, rect: CGRect, palette: InkPalette) {
        let detailed = min(rect.width, rect.height) >= detailSize
        let painter = Painter(ctx: ctx, palette: palette, detailed: detailed)
        if palette.finish == .piece, drawPiece(mark, painter, rect: rect) { return }
        switch mark {
        case let .rune(id):
            token(painter, rect: rect, ring: palette.ink)
            guard let source = GlyphBook.runes[id.lowercased()] else {
                icon(painter, .mystery, in: iconRect(rect), color: palette.onDisc)
                return
            }
            painter.layers(
                [Glyph.Layer(source, .stroke(0.62), palette.finish == .solid ? .paper : .ink)],
                grid: GlyphBook.runeGrid, in: runeRect(in: rect), wobble: nil
            )
        case let .crest(id) where palette.finish == .solid:
            token(painter, rect: rect, ring: palette.ink)
            icon(painter, .forClass(id), in: iconRect(rect), color: palette.paper)
        case let .crest(id):
            let accent = painter.palette.spot(Mark.spot(forCrest: id))
            painter.layers([Glyph.Layer(GlyphBook.shield, .fill, .accent)], grid: grid24, in: rect, wobble: nil, accent: accent)
            painter.layers([Glyph.Layer(GlyphBook.shield, .stroke(1.2), .ink)], grid: grid24, in: rect, wobble: nil)
            let inner = CGRect(x: rect.minX + rect.width * 0.27, y: rect.minY + rect.height * 0.2,
                               width: rect.width * 0.46, height: rect.height * 0.46)
            icon(painter, .forClass(id), in: inner, color: palette.paper)
        case let .creature(sigil, tier, bounty, unmet):
            creature(painter, icon: .forSigil(sigil), tier: tier, bounty: bounty, unmet: unmet, rect: rect)
        case let .chest(tier):
            let gilded = tier >= 3
            token(painter, rect: rect, ring: gilded ? palette.spot(.gold) : palette.ink, weight: gilded ? 1.5 : 1.0,
                  inner: tier == 2)
            icon(painter, .chest, in: iconRect(rect), color: palette.onDisc)
        case .coin:
            painter.layers([Glyph.Layer(GlyphBook.disc, .fill, .spot(.gold))], grid: grid24, in: rect, wobble: nil)
            icon(painter, .coins, in: rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.2), color: palette.onDisc)
        case .purse:
            icon(painter, .purse, in: rect, color: palette.ink)
        case let .kind(kind):
            icon(painter, .forKind(kind), in: rect, color: palette.ink)
        case let .place(kind):
            token(painter, rect: rect, ring: palette.ink)
            icon(painter, .forPlace(kind), in: iconRect(rect), color: palette.onDisc)
        case let .rider(activity):
            let fill = palette.spot(.terracotta)
            ctx.setFillColor(fill.cgColor)
            ctx.fillEllipse(in: discRect(rect))
            ctx.setStrokeColor(palette.paper.cgColor)
            ctx.setLineWidth(max(1, rect.width / 14))
            ctx.strokeEllipse(in: discRect(rect).insetBy(dx: rect.width / 28, dy: rect.width / 28))
            icon(painter, .forActivity(activity), in: iconRect(rect), color: palette.paper)
        case let .token(glyph, ring):
            token(painter, rect: rect, ring: ring.map(palette.spot) ?? palette.ink, weight: ring == .gold ? 1.5 : 1.0)
            icon(painter, glyph, in: iconRect(rect), color: palette.onDisc)
        case let .icon(glyph, spot):
            icon(painter, glyph, in: rect, color: spot.map(palette.spot) ?? palette.ink)
        case .worn:
            token(painter, rect: rect, ring: palette.inkSoft)
            icon(painter, .mystery, in: iconRect(rect), color: palette.finish == .solid ? palette.paper : palette.inkSoft)
        }
    }

    /// For a bitmap context (y up): flips it, draws, and puts it back.
    public static func drawFlipped(_ mark: Mark, in ctx: CGContext, rect: CGRect, canvasHeight: CGFloat, palette: InkPalette) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: canvasHeight)
        ctx.scaleBy(x: 1, y: -1)
        draw(mark, in: ctx, rect: rect, palette: palette)
        ctx.restoreGState()
    }

    // MARK: - Playing pieces (0.14.0)

    /// A thing on a token, as a piece on the board instead. False for what has no token.
    private static func drawPiece(_ mark: Mark, _ painter: Painter, rect: CGRect) -> Bool {
        let palette = painter.palette, dark = InkColor(hex: 0x2B1450)
        func piece(_ glyph: GameIcon, _ rim: InkColor, unmet: Bool = false, crowned: Bool = false) -> Bool {
            standing(painter, rect: rect, rim: unmet ? palette.spot(.stone) : rim) { box, extra, color in
                guard let path = PathCache.shared.path(glyph.path) else { return }
                stroked(painter.ctx, path.cgPath(grid: CGSize(width: GameIcon.grid, height: GameIcon.grid), in: box), extra, color ?? (unmet ? palette.hatch : dark))
            }
            if crowned {
                icon(painter, .crown, in: CGRect(x: rect.midX - rect.width * 0.16, y: rect.minY - rect.height * 0.05, width: rect.width * 0.32, height: rect.height * 0.32), color: palette.spot(.gold))
            }
            return true
        }
        let wood = InkColor(hex: 0xFFD9A0)
        switch mark {
        case let .rune(id):
            guard let source = GlyphBook.runes[id.lowercased()], let path = PathCache.shared.path(source) else { return false }
            standing(painter, rect: rect, rim: palette.spot(.wizard)) { box, extra, color in
                let ctx = painter.ctx
                ctx.saveGState()
                ctx.setStrokeColor((color ?? dark).cgColor)
                ctx.setLineWidth(max(1, box.width * 0.13) + extra)
                ctx.setLineJoin(.round); ctx.setLineCap(.round)
                ctx.addPath(path.cgPath(grid: GlyphBook.runeGrid, in: box.insetBy(dx: box.width * 0.1, dy: 0)))
                ctx.strokePath()
                ctx.restoreGState()
            }
            return true
        case let .creature(sigil, tier, bounty, unmet):
            return piece(.forSigil(sigil), bounty ? palette.spot(.gold) : palette.spot(.terracotta), unmet: unmet, crowned: tier >= 3)
        case let .chest(tier): return piece(.chest, tier >= 3 ? palette.spot(.gold) : wood)
        case let .place(kind): return piece(.forPlace(kind), InkColor(hex: 0x35B6E6))
        case let .token(glyph, ring): return piece(glyph, ring.map(palette.spot) ?? wood)
        case .worn: return piece(.mystery, palette.spot(.stone), unmet: true)
        default: return false
        }
    }

    /// The wooden base, then the drawing three times: white edge, coloured rim, itself.
    private static func standing(_ painter: Painter, rect: CGRect, rim: InkColor, _ draw: (CGRect, CGFloat, InkColor?) -> Void) {
        let ctx = painter.ctx, w = rect.width
        let base = CGRect(x: rect.midX - w * 0.27, y: rect.maxY - w * 0.17, width: w * 0.54, height: w * 0.14)
        ctx.setFillColor(InkColor(hex: 0x8A5726).cgColor)
        ctx.fillEllipse(in: base.offsetBy(dx: 0, dy: w * 0.025))
        ctx.setFillColor(InkColor(hex: 0xE0A868).cgColor)
        ctx.fillEllipse(in: base)
        let box = CGRect(x: rect.minX + w * 0.15, y: rect.minY + w * 0.1, width: w * 0.7, height: w * 0.7)
        draw(box, w * 0.19, painter.palette.paper)
        draw(box, w * 0.1, rim)
        draw(box, 0, nil)
    }

    private static func stroked(_ ctx: CGContext, _ path: CGPath, _ extra: CGFloat, _ color: InkColor) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(extra)
        ctx.setLineJoin(.round)
        ctx.drawPath(using: extra > 0 ? .fillStroke : .fill)
        ctx.restoreGState()
    }

    // MARK: - Pieces

    static let grid24 = CGSize(width: 24, height: 24)

    static func runeRect(in rect: CGRect) -> CGRect {
        rect.insetBy(dx: rect.width * 0.32, dy: rect.height * 0.26)
    }

    /// The disc of a token, a hair inside the rect so its ring is not clipped.
    static func discRect(_ rect: CGRect) -> CGRect {
        rect.insetBy(dx: rect.width * 0.025, dy: rect.height * 0.025)
    }

    /// Where an icon sits on a token.
    static func iconRect(_ rect: CGRect) -> CGRect {
        rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.2)
    }

    /// A thing in the world: paper, an ink ring (gold for a bounty or a gilded
    /// chest), a second ring inside it for something a step up.
    static func token(_ painter: Painter, rect: CGRect, ring: InkColor, weight: CGFloat = 1.0, inner: Bool = false) {
        let ctx = painter.ctx
        let scale = rect.width / 24
        if painter.palette.finish == .solid {
            solidDisc(painter, rect: rect, ring: ring, inner: inner)
            return
        }
        painter.layers([Glyph.Layer(GlyphBook.disc, .fill, .paper)], grid: grid24, in: rect, wobble: nil)
        ctx.saveGState()
        ctx.setStrokeColor(ring.cgColor)
        ctx.setLineWidth(max(0.8, weight * scale))
        ctx.strokeEllipse(in: rect.insetBy(dx: 0.6 * scale + weight * scale / 2, dy: 0.6 * scale + weight * scale / 2))
        if inner {
            ctx.setLineWidth(max(0.5, 0.6 * scale))
            ctx.strokeEllipse(in: rect.insetBy(dx: 2.2 * scale, dy: 2.2 * scale))
        }
        ctx.restoreGState()
    }

    /// Clear's token: a black disc in a thin white edge, so it stands off the map. A thing worth
    /// more has the bright ring, a step up a second white one, and a thing not met yet is grey.
    private static func solidDisc(_ painter: Painter, rect: CGRect, ring: InkColor, inner: Bool) {
        let ctx = painter.ctx, palette = painter.palette, scale = rect.width / 24
        let bright = ring == palette.spot(.gold), quiet = ring == palette.inkSoft || ring == palette.hatch
        ctx.saveGState()
        ctx.setFillColor(palette.paper.cgColor)
        ctx.fillEllipse(in: discRect(rect))
        ctx.setFillColor((bright ? ring : quiet ? palette.hatch : palette.ink).cgColor)
        ctx.fillEllipse(in: rect.insetBy(dx: 1.4 * scale, dy: 1.4 * scale))
        if bright {
            ctx.setFillColor(palette.ink.cgColor)
            ctx.fillEllipse(in: rect.insetBy(dx: 3 * scale, dy: 3 * scale))
        }
        if inner {
            ctx.setStrokeColor(palette.paper.cgColor)
            ctx.setLineWidth(max(0.5, 0.6 * scale))
            ctx.strokeEllipse(in: rect.insetBy(dx: 3.2 * scale, dy: 3.2 * scale))
        }
        ctx.restoreGState()
    }

    /// An icon filled in one colour.
    static func icon(_ painter: Painter, _ glyph: GameIcon, in rect: CGRect, color: InkColor) {
        guard let path = PathCache.shared.path(glyph.path) else { return }
        let ctx = painter.ctx
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.addPath(path.cgPath(grid: CGSize(width: GameIcon.grid, height: GameIcon.grid), in: rect))
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// A creature on its token: gold-ringed for a bounty, a second ring for an
    /// elder and a crown over the top one; an unmet one only as a pale shape.
    private static func creature(_ painter: Painter, icon glyph: GameIcon, tier: Int, bounty: Bool, unmet: Bool, rect: CGRect) {
        let palette = painter.palette
        let solid = palette.finish == .solid
        token(painter, rect: rect, ring: bounty ? palette.spot(.gold) : solid && unmet ? palette.hatch : palette.ink, weight: bounty ? 1.6 : 1.0, inner: tier >= 2)
        icon(painter, glyph, in: iconRect(rect), color: solid ? palette.paper : unmet ? palette.hatch : palette.ink)
        if tier >= 3 {
            let crown = CGRect(x: rect.midX - rect.width * 0.17, y: rect.minY - rect.height * 0.04,
                               width: rect.width * 0.34, height: rect.height * 0.34)
            icon(painter, .crown, in: crown, color: palette.spot(.gold))
        }
    }
}

/// Inks layers onto the context. Paths are parsed once and kept.
struct Painter {
    let ctx: CGContext
    let palette: InkPalette
    let detailed: Bool

    func layers(
        _ layers: [Glyph.Layer], grid: CGSize, in rect: CGRect, wobble: Wobble?,
        accent: InkColor? = nil, offset: CGPoint = .zero
    ) {
        let scale = min(rect.width / grid.width, rect.height / grid.height)
        for layer in layers where detailed || !layer.detail {
            guard var path = PathCache.shared.path(layer.source) else { continue }
            if offset != .zero { path = path.translated(by: offset) }
            let cg = path.cgPath(grid: grid, in: rect, wobble: wobble)
            let color = resolve(layer.ink, accent: accent).cgColor
            ctx.saveGState()
            switch layer.style {
            case let .stroke(weight), let .round(weight):
                ctx.setStrokeColor(color)
                ctx.setLineWidth(max(0.6, weight * scale))
                if case .round = layer.style {
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                } else {
                    ctx.setLineCap(.butt)
                    ctx.setLineJoin(.miter)
                    ctx.setMiterLimit(3)
                }
                ctx.addPath(cg)
                ctx.strokePath()
            case .fill:
                ctx.setFillColor(color)
                // The second block of a two-block print sits a hair off the first.
                if detailed, isSpot(layer.ink) { ctx.translateBy(x: scale * 0.12, y: scale * 0.12) }
                ctx.addPath(cg)
                ctx.fillPath(using: .evenOdd)
            case let .hatch(spacing, weight):
                ctx.addPath(cg)
                ctx.clip(using: .evenOdd)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(max(0.4, weight * scale))
                let bounds = cg.boundingBoxOfPath
                let step = max(1.5, spacing * scale)
                var x = bounds.minX - bounds.height
                while x < bounds.maxX {
                    ctx.move(to: CGPoint(x: x, y: bounds.maxY))
                    ctx.addLine(to: CGPoint(x: x + bounds.height, y: bounds.minY))
                    x += step
                }
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }

    private func isSpot(_ ink: Glyph.Ink) -> Bool {
        switch ink {
        case .spot, .accent: return true
        default: return false
        }
    }

    func resolve(_ ink: Glyph.Ink, accent: InkColor?) -> InkColor {
        switch ink {
        case .ink: return palette.ink
        case .inkSoft: return palette.inkSoft
        case .paper: return palette.paper
        case .paperDeep: return palette.paperDeep
        case .hatch: return palette.hatch
        case let .spot(spot): return palette.spot(spot)
        case .accent: return accent ?? palette.ink
        }
    }
}

/// Parsed paths, kept: a mark is drawn many times and its text never changes.
final class PathCache: @unchecked Sendable {
    static let shared = PathCache()
    private var store: [String: InkPath] = [:]
    private let lock = NSLock()

    func path(_ source: String) -> InkPath? {
        lock.lock()
        defer { lock.unlock() }
        if let found = store[source] { return found }
        guard let parsed = try? InkPath(source) else { return nil }
        store[source] = parsed
        return parsed
    }
}

extension InkPath {
    func translated(by offset: CGPoint) -> InkPath {
        func t(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + offset.x, y: p.y + offset.y) }
        return InkPath(elements: elements.map { element in
            switch element {
            case let .move(p): return .move(t(p))
            case let .line(p): return .line(t(p))
            case let .quad(p, c): return .quad(t(p), control: t(c))
            case let .cubic(p, c1, c2): return .cubic(t(p), control1: t(c1), control2: t(c2))
            case .close: return .close
            }
        })
    }
}

public extension MarkRenderer {
    /// The mark as a bitmap, for UIKit (map annotations) and anything else that
    /// wants an image. `scale` is the screen's.
    static func cgImage(_ mark: Mark, size: CGFloat, scale: CGFloat, palette: InkPalette) -> CGImage? {
        let pixels = Int((size * scale).rounded(.up))
        guard pixels > 0, let ctx = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        drawFlipped(mark, in: ctx, rect: CGRect(x: 0, y: 0, width: size, height: size), canvasHeight: size, palette: palette)
        return ctx.makeImage()
    }
}
