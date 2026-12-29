import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

// The pieces a skin changes the shape of, not only the colour: corners, cards, the
// page behind them, a row's icon, a grid of things. Screens are laid out once and
// built from these (docs/SKINS.md).

// MARK: - Shapes

/// A button's or a chip's shape: a capsule, a square-cut plate, a rounded tile.
struct PillShape: InsettableShape {
    var skin: Skin = .current
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        let radius: CGFloat
        switch skin {
        case .today: radius = min(box.width, box.height) / 2
        case .lanternlight: radius = 3
        case .tabletop: radius = min(16, min(box.width, box.height) * 0.34)
        case .clear: radius = 12
        }
        return Path(roundedRect: box, cornerRadius: max(0, min(radius, min(box.width, box.height) / 2)), style: .continuous)
    }

    func inset(by amount: CGFloat) -> PillShape { PillShape(skin: skin, inset: inset + amount) }
}

/// A small round button's shape; Tabletop's are rounded squares.
struct KnobShape: InsettableShape {
    var skin: Skin = .current
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        guard skin == .tabletop else { return Path(ellipseIn: box) }
        return Path(roundedRect: box, cornerRadius: min(box.width, box.height) * 0.3, style: .continuous)
    }

    func inset(by amount: CGFloat) -> KnobShape { KnobShape(skin: skin, inset: inset + amount) }
}

/// A flat-sided hexagon with its points left and right (Tabletop's tiles).
struct HexShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let dx = rect.width * 0.25
        path.move(to: CGPoint(x: rect.minX + dx, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - dx, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX - dx, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + dx, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Cards

/// A card's ground. Today: one flat colour. Lanternlight: dark, in a double hairline.
/// Tabletop: white card with a hard lower edge. Words on it are told they are on a card.
struct PanelStyle<S: InsettableShape>: ViewModifier {
    let shape: S
    var fill: Color?
    var selected = false

    func body(content: Content) -> some View {
        let skin = Skin.current
        let ground = fill ?? Theme.Colors.surface
        content
            .onCard()
            .background {
                ZStack {
                    if skin == .tabletop {
                        shape.fill(Theme.Colors.edge).offset(y: 4)
                    }
                    shape.fill(ground)
                    if skin == .lanternlight {
                        shape.strokeBorder(selected ? Theme.Colors.goldLine : Theme.Colors.edge, lineWidth: 1)
                        shape.inset(by: 3).strokeBorder((selected ? Theme.Colors.goldLine : Theme.Colors.edge).opacity(0.5), lineWidth: 1)
                    } else if selected {
                        shape.strokeBorder(skin == .tabletop ? Color(hex: 0xFFC93C) : Theme.Colors.sageDeep, lineWidth: skin == .tabletop ? 4 : 2)
                    }
                }
            }
            .padding(.bottom, skin == .tabletop ? 4 : 0)
    }
}

extension View {
    /// Words and controls inside a card: only Tabletop's cards differ from its page.
    @ViewBuilder
    func onCard() -> some View {
        if Skin.current == .tabletop { environment(\.colorScheme, .light) } else { self }
    }

    /// And back again, for something drawn in the page's own colour on top of a card.
    @ViewBuilder
    func onPage() -> some View {
        environment(\.colorScheme, SkinStore.shared.colorScheme)
    }

    /// A card with this corner; Lanternlight's are cut square and Tabletop's never very round.
    func panel(radius: CGFloat = Theme.Radius.row, fill: Color? = nil, selected: Bool = false) -> some View {
        modifier(PanelStyle(shape: RoundedRectangle(cornerRadius: Theme.Radius.fitted(radius), style: .continuous), fill: fill, selected: selected))
    }

    /// A pill-shaped card.
    func pillPanel(fill: Color? = nil) -> some View {
        modifier(PanelStyle(shape: PillShape(), fill: fill))
    }

    /// The page behind a screen.
    func pageGround() -> some View { background { PageGround().ignoresSafeArea() } }

    /// Rows that belong together: on the page with lines between them, or, in Tabletop, on one card.
    @ViewBuilder
    func rowGroup() -> some View {
        if Skin.current == .tabletop {
            padding(.horizontal, 14).padding(.vertical, 2).panel(radius: 20)
        } else {
            self
        }
    }

    /// Something floating over a map: a search field, a note, a round button's ground.
    func floating<S: InsettableShape>(in shape: S) -> some View {
        let skin = Skin.current
        return onCard().background {
            ZStack {
                if skin == .tabletop { shape.fill(Theme.Colors.edge).offset(y: 3) }
                shape.fill(Theme.Colors.floating)
                    .shadow(color: .black.opacity(skin == .tabletop ? 0 : 0.2), radius: skin == .clear ? 4 : 5, y: skin == .clear ? 1 : 2)
                if skin == .lanternlight { shape.strokeBorder(Theme.Colors.edge, lineWidth: 1) }
            }
        }
    }

    /// A map set in a page: cut to the skin's corners, hairlined or white-edged.
    func mapFrame(radius: CGFloat = 28) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.fitted(radius), style: .continuous)
        return background(Theme.Colors.surface).clipShape(shape).overlay {
            switch Skin.current {
            case .today, .clear: EmptyView()
            case .lanternlight: shape.strokeBorder(Theme.Colors.goldLine, lineWidth: 1)
            case .tabletop: shape.strokeBorder(.white, lineWidth: 4)
            }
        }
    }

    /// The amber light round a lit thing, at night only.
    @ViewBuilder
    func lampGlow(_ radius: CGFloat = 8, _ strength: Double = 0.45) -> some View {
        if Skin.current == .lanternlight, !SkinStore.shared.isLanternDay {
            shadow(color: Color(hex: 0xFF9632, alpha: strength), radius: radius)
        } else {
            self
        }
    }
}

/// The page: cream paper; the night with a lamp somewhere up on the right; a blue table marked in hexes.
struct PageGround: View {
    var body: some View {
        switch Skin.current {
        case .today, .clear:
            Theme.Colors.cream
        case .lanternlight:
            ZStack {
                Theme.Colors.cream
                GeometryReader { geo in
                    RadialGradient(
                        colors: SkinStore.shared.isLanternDay
                            ? [Color(hex: 0xFFD9A0, alpha: 0.55), Color(hex: 0xFFD9A0, alpha: 0)]
                            : [Color(hex: 0xA8651B, alpha: 0.42), Color(hex: 0x5A2F3A, alpha: 0.22), .clear],
                        center: UnitPoint(x: 0.74, y: 0.16), startRadius: 0, endRadius: geo.size.width * 0.62
                    )
                }
            }
        case .tabletop:
            ZStack {
                Color(hex: 0x2B63B8)
                HexField()
            }
        }
    }
}

/// Large faint hexes printed on the table.
struct HexField: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = 64
            let height = side * sqrt(3)
            var column = 0
            var x: CGFloat = -side
            while x < size.width + side {
                var y: CGFloat = column.isMultiple(of: 2) ? -height / 2 : 0
                while y < size.height + height {
                    let hex = HexShape().path(in: CGRect(x: x, y: y, width: side * 2, height: height).insetBy(dx: 7, dy: 7))
                    context.fill(hex, with: .color(Color(hex: 0x3570CB)))
                    y += height
                }
                x += side * 1.5
                column += 1
            }
        }
        .allowsHitTesting(false)
    }
}

/// The line between two rows.
struct RowRule: View {
    var body: some View {
        Rectangle().fill(Theme.Colors.line).frame(height: Skin.current == .tabletop ? 1.5 : 1)
            .opacity(Skin.current == .today ? 0.8 : 1)
    }
}

/// A cog, for Settings: the icon set has none.
struct CogShape: Shape {
    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY), radius = min(rect.width, rect.height) / 2
        func at(_ angle: Double, _ reach: CGFloat) -> CGPoint {
            CGPoint(x: centre.x + cos(angle) * radius * reach, y: centre.y + sin(angle) * radius * reach)
        }
        var path = Path()
        let step = 2 * Double.pi / 8
        for tooth in 0..<8 {
            let middle = Double(tooth) * step - .pi / 2
            for (offset, reach) in [(-0.30, 0.74), (-0.20, 1.0), (0.20, 1.0), (0.30, 0.74)] {
                let point = at(middle + offset * step * 1.15, reach)
                if tooth == 0, offset == -0.30 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        path.closeSubpath()
        // Cut through, not drawn over: the hole shows whatever is behind.
        return path.subtracting(Path(ellipseIn: CGRect(x: centre.x - radius * 0.32, y: centre.y - radius * 0.32, width: radius * 0.64, height: radius * 0.64)))
    }
}

// MARK: - Icons on rows and in grids

/// The colour of a row's icon square on Tabletop; the other skins draw every one alike.
enum IconTone: CaseIterable {
    case green, teal, blue, purple, red, wood

    var color: Color {
        switch self {
        case .green: return Color(hex: 0x1F7F43)
        case .teal: return Color(hex: 0x0F7A86)
        case .blue: return Color(hex: 0x1F5FBF)
        case .purple: return Color(hex: 0x7A4FD0)
        case .red: return Color(hex: 0xE0432E)
        case .wood: return Color(hex: 0xA85D10)
        }
    }

    /// The same thing always gets the same colour.
    static func of(_ icon: GameIcon) -> IconTone {
        let sum = icon.rawValue.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return allCases[sum % allCases.count]
    }
}

/// A row's leading picture: bare ink, a lit ring, or a coloured square.
struct RowIcon: View {
    private let drawing: AnyShape
    private let ownTone: IconTone
    var tone: IconTone?
    var size: CGFloat = 36
    var dim = false

    init(_ icon: GameIcon, tone: IconTone? = nil, size: CGFloat = 36, dim: Bool = false) {
        drawing = AnyShape(IconShape(icon))
        ownTone = .of(icon)
        self.tone = tone
        self.size = size
        self.dim = dim
    }

    /// A drawing that is not in the icon set.
    init(drawing: AnyShape, tone: IconTone, size: CGFloat = 36) {
        self.drawing = drawing
        ownTone = tone
        self.size = size
    }

    /// A rune, drawn like the icons.
    init(rune: String, tone: IconTone? = nil, size: CGFloat = 36, dim: Bool = false) {
        drawing = AnyShape(RuneOutline(id: rune))
        ownTone = .teal
        self.tone = tone
        self.size = size
        self.dim = dim
    }

    var body: some View {
        Group {
            switch Skin.current {
            case .today:
                drawing.fill(dim ? Theme.Colors.hatch : Theme.Colors.ink).padding(size * 0.14)
            case .lanternlight:
                drawing.fill(dim ? Theme.Colors.hatch : Theme.Colors.lamp).padding(size * 0.21)
                    .background(Circle().fill(Theme.Colors.well))
                    .overlay(Circle().strokeBorder(dim ? Theme.Colors.edge : Theme.Colors.lamp, lineWidth: 1.5))
                    .lampGlow(dim ? 0 : 6, dim ? 0 : 0.3)
            case .tabletop:
                drawing.fill(.white).padding(size * 0.17)
                    .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(dim ? Theme.Colors.hatch : (tone ?? ownTone).color))
            case .clear:
                drawing.fill(dim ? Theme.Colors.hatch : Theme.Colors.ink).padding(size * 0.1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A thing in a grid: a coloured coin, a lit ring, a hex on a wooden edge. Not found yet: dashed, dim, face down.
struct GridTile: View {
    enum Tint: CaseIterable {
        case sage, scribe, terracotta, wizard, gold

        static func at(_ index: Int) -> Tint { allCases[((index % 5) + 5) % 5] }

        var today: Color {
            switch self {
            case .sage: return Color(hex: 0xAEBF92)
            case .scribe: return Color(hex: 0xA3BCC9)
            case .terracotta: return Color(hex: 0xF0B48A)
            case .wizard: return Color(hex: 0xB9AFD9)
            case .gold: return Color(hex: 0xE3BC5A)
            }
        }

        var tabletop: Color {
            switch self {
            case .sage: return Color(hex: 0xFFF1D2)
            case .scribe: return Color(hex: 0xBFE07A)
            case .terracotta: return Color(hex: 0xFFD9A0)
            case .wizard: return Color(hex: 0xA9E5E0)
            case .gold: return Color(hex: 0xFFF1D2)
            }
        }
    }

    /// A drawing for the middle: an icon, or a rune by its id.
    enum Face: Equatable {
        case icon(GameIcon)
        case rune(String)
    }

    let face: Face
    var tint: Tint = .sage
    var found = true
    var size: CGFloat = 70

    var body: some View {
        Group {
            switch Skin.current {
            case .today:
                picture(found ? Color(hex: 0x201E1D) : Theme.Colors.hatch).padding(size * 0.2)
                    .background(Circle().fill(found ? tint.today : .clear))
                    .overlay {
                        if found {
                            Circle().strokeBorder(Theme.Colors.ink, lineWidth: 1.5)
                        } else {
                            Circle().strokeBorder(Theme.Colors.hatch, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                    }
                    .frame(width: size, height: size)
            case .lanternlight:
                picture(found ? Theme.Colors.lamp : Theme.Colors.hatch).padding(size * 0.2)
                    .background(Circle().fill(Theme.Colors.well))
                    .overlay(Circle().strokeBorder(found ? Theme.Colors.lamp : Theme.Colors.edge, lineWidth: 1.5))
                    .frame(width: size, height: size)
                    .lampGlow(found ? 9 : 0, found ? 0.3 : 0)
            case .tabletop:
                let width = size * 1.3, height = size * 1.12
                ZStack {
                    HexShape().fill(found ? Color(hex: 0xA5621F) : Theme.Colors.edge).offset(y: 4)
                    HexShape().fill(found ? tint.tabletop : Color(hex: 0x3F7FDE))
                    if found {
                        picture(Color(hex: 0x1D3F80)).frame(width: size * 0.66, height: size * 0.66)
                    } else {
                        IconShape(.compass).fill(Color(hex: 0x7FB0F5)).frame(width: size * 0.56, height: size * 0.56)
                    }
                }
                .frame(width: width, height: height)
                .padding(.bottom, 4)
            case .clear:
                picture(found ? Theme.Colors.ink : Theme.Colors.sageLight).padding(size * 0.19)
                    .frame(width: size, height: size)
                    .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func picture(_ color: Color) -> some View {
        switch found ? face : .icon(.mystery) {
        case .icon(let icon): IconShape(icon).fill(color)
        case .rune(let id): RuneGlyph(id).stroke(color, style: StrokeStyle(lineWidth: max(2, size * 0.055), lineCap: .butt, lineJoin: .miter)).padding(.horizontal, size * 0.06)
        }
    }
}

/// A grid tile with its name and one line under it.
struct GridCell: View {
    let face: GridTile.Face
    let title: String
    var detail: String?
    var tint: GridTile.Tint = .sage
    var found = true
    var badge = false

    var body: some View {
        VStack(spacing: 6) {
            GridTile(face: face, tint: tint, found: found)
                .overlay(alignment: .topTrailing) {
                    if badge { Circle().fill(Theme.Colors.gold).frame(width: 12, height: 12).overlay(Circle().stroke(Theme.Colors.cream, lineWidth: 2)).offset(x: 2, y: 0) }
                }
            VStack(spacing: 2) {
                Text(title).font(Theme.Typography.text(13, .semibold)).foregroundStyle(Theme.Colors.ink)
                if let detail {
                    Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                }
            }
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One line of a list: a picture, a name, a quiet line under it, what it is worth, a chevron.
struct InfoRow: View {
    var icon: GameIcon?
    /// Instead of `icon`, for a drawing that is not in the icon set.
    var drawing: AnyShape?
    var tone: IconTone?
    let title: String
    var detail: String?
    var value: String?
    var valueColor: Color?
    var chevron = false
    var dim = false

    var body: some View {
        HStack(spacing: 12) {
            if let icon { RowIcon(icon, tone: tone, dim: dim) } else if let drawing { RowIcon(drawing: drawing, tone: tone ?? .green) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.rowTitle).foregroundStyle(dim ? Theme.Colors.muted : Theme.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let value {
                Text(value).font(Theme.Typography.text(14, .semibold)).foregroundStyle(valueColor ?? Theme.Colors.value)
                    .lineLimit(2).multilineTextAlignment(.trailing)
            }
            if chevron { RowChevron() }
        }
        .padding(.vertical, 11)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// A row whose value is chosen from a few: a menu, not a page of its own.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, name: String)]
    @Binding var selection: Value

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
            }
        } label: {
            InfoRow(title: title, value: options.first { $0.value == selection }?.name, chevron: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(options.first { $0.value == selection }?.name ?? "")
    }
}

struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Colors.hatch)
            .accessibilityHidden(true)
    }
}

// MARK: - Numbers

/// A few numbers side by side: one box with lines between, plain figures between rules, or a row of small cards.
struct StatStrip: View {
    struct Item: Identifiable {
        let value: String
        let label: String
        var id: String { label }
        init(_ value: String, _ label: String) { self.value = value; self.label = label }
    }

    let items: [Item]
    init(_ items: [Item]) { self.items = items }

    var body: some View {
        switch Skin.current {
        case .today:
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Rectangle().fill(Theme.Colors.line).frame(width: 1, height: 38) }
                    figure(item, .center).frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 14)
            .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        case .lanternlight:
            VStack(spacing: 12) {
                RowRule()
                HStack(spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        figure(item, .leading)
                        if index < items.count - 1 { Spacer(minLength: 0) }
                    }
                }
                RowRule()
            }
        case .tabletop:
            HStack(spacing: 8) {
                ForEach(items) { item in
                    figure(item, .center).padding(.vertical, 10).frame(maxWidth: .infinity)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(hex: 0xD5E1F5), lineWidth: 2))
                        .panel(radius: 14)
                }
            }
        case .clear:
            // The number is the thing: large, under its own small word, with nothing round it.
            HStack(alignment: .top, spacing: 12) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.label).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(item.value).font(Theme.Typography.figure(25)).foregroundStyle(Theme.Colors.ink)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func figure(_ item: Item, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(item.value).font(Theme.Typography.number).foregroundStyle(Theme.Colors.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(item.label).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Buttons' grounds

/// The main button's plate.
struct PrimaryPlate: View {
    var pressed = false

    var body: some View {
        switch Skin.current {
        case .today:
            Capsule().fill(Theme.Colors.primary)
        case .lanternlight:
            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(Theme.Colors.primary)
                RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.Colors.primaryEdge, lineWidth: 1).padding(4)
            }
            .lampGlow(10, 0.3)
        case .tabletop:
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.Colors.primaryEdge).offset(y: 4)
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.Colors.primary).offset(y: pressed ? 3 : 0)
            }
        case .clear:
            PillShape().fill(Theme.Colors.primary)
        }
    }
}

/// The second button's plate.
struct SecondaryPlate: View {
    var body: some View {
        switch Skin.current {
        case .today:
            Capsule().fill(Theme.Colors.surface)
        case .lanternlight:
            RoundedRectangle(cornerRadius: 3).fill(Theme.Colors.surface.opacity(0.6))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.Colors.hatch, lineWidth: 1))
        case .tabletop:
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.Colors.edge).offset(y: 4)
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white)
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(hex: 0xD5E1F5), lineWidth: 2)
            }
        case .clear:
            PillShape().fill(Theme.Colors.surface)
        }
    }
}

/// The plain words under the main button: "Show another way", "Pledge it for today".
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.text(15, .semibold))
            .foregroundStyle(Theme.Colors.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .dimmedWhenDisabled()
    }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}

// MARK: - A big picture at the top of a page

/// A creature's, a legend's, an item's picture: a mark on a ringed field, a mark lit
/// from within, a playing piece on a hex.
struct HeroPicture: View {
    let face: GridTile.Face
    var field: Color = Theme.Colors.scribe
    var size: CGFloat = 150
    var dim = false
    /// How far down the drawing sits, to clear the clock.
    var drop: CGFloat = 0

    var body: some View {
        ZStack {
            switch Skin.current {
            case .today:
                field
                RingField(color: Color(hex: 0xF5EAD8), opacity: 0.16)
                mark(Color(hex: 0xF5EAD8)).frame(width: size, height: size).opacity(dim ? 0.45 : 1).offset(y: drop)
            case .lanternlight:
                PageGround()
                RadialGradient(colors: [Color(hex: 0xFF9632, alpha: dim ? 0.12 : 0.34), .clear], center: .center, startRadius: 0, endRadius: size * 1.1)
                mark(dim ? Theme.Colors.hatch : Theme.Colors.lamp).frame(width: size, height: size).lampGlow(18, dim ? 0 : 0.5).offset(y: drop)
            case .tabletop:
                PageGround()
                ZStack {
                    HexShape().fill(Color(hex: 0x12305F, alpha: 0.6)).frame(width: size * 1.9, height: size * 0.82).offset(y: size * 0.56)
                    HexShape().fill(Color(hex: 0xB9732F)).frame(width: size * 1.9, height: size * 0.82).offset(y: size * 0.44)
                    HexShape().fill(Color(hex: 0xFFD9A0)).frame(width: size * 1.9, height: size * 0.82).offset(y: size * 0.32)
                    PieceMark(face: face, dim: dim).frame(width: size, height: size).offset(y: -size * 0.1)
                }
                .offset(y: drop)
            case .clear:
                Theme.Colors.surface
                mark(dim ? Theme.Colors.sageLight : Theme.Colors.ink).frame(width: size * 1.1, height: size * 1.1).offset(y: drop)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func mark(_ color: Color) -> some View {
        switch face {
        case .icon(let icon): IconShape(icon).fill(color)
        case .rune(let id): RuneGlyph(id).stroke(color, style: StrokeStyle(lineWidth: size * 0.06, lineJoin: .miter)).padding(.horizontal, size * 0.12)
        }
    }
}

/// A playing piece: the drawing cut out like a sticker, standing on a wooden base.
struct PieceMark: View {
    let face: GridTile.Face
    var dim = false
    var fill = Color(hex: 0x2B1450)
    var rim = Color(hex: 0xFFD9A0)

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Ellipse().fill(Color(hex: 0x8A5726)).frame(width: side * 0.62, height: side * 0.16).offset(y: side * 0.5)
                Ellipse().fill(Color(hex: 0xD9995A)).frame(width: side * 0.62, height: side * 0.15).offset(y: side * 0.46)
                outline(side * 0.16, .white)
                outline(side * 0.08, dim ? Color(hex: 0xC9DBF7) : rim)
                shape.fill(dim ? Color(hex: 0x8AA6D3) : fill)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func outline(_ width: CGFloat, _ color: Color) -> some View {
        ZStack {
            shape.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            shape.fill(color)
        }
    }

    private var shape: AnyShape {
        switch face {
        case .icon(let icon): return AnyShape(IconShape(icon))
        case .rune(let id): return AnyShape(RuneOutline(id: id))
        }
    }
}

/// Rings round the middle of a field.
struct RingField: View {
    var color: Color
    var opacity: Double

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            var radius: CGFloat = 60
            while radius < max(size.width, size.height) {
                context.stroke(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)), with: .color(color.opacity(opacity)), lineWidth: 1)
                radius += 17
            }
        }
        .allowsHitTesting(false)
    }
}

/// A rune's strokes with their thickness, so they can be filled and outlined like an icon.
private struct RuneOutline: Shape {
    let id: String
    func path(in rect: CGRect) -> Path {
        RuneGlyph(id).path(in: rect).strokedPath(StrokeStyle(lineWidth: rect.width * 0.09, lineJoin: .miter))
    }
}

// MARK: - A page's title

/// A pushed page's top: a round back button and, under it, the page's name.
struct PageTitle: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var detail: String?
    var back = true
    var close = false
    var backId = "page.back"
    var hint: PageHint?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if back {
                HStack {
                    IconCircleButton(symbol: close ? "xmark" : "chevron.left", size: 44) { dismiss() }
                        .accessibilityLabel(close ? "Close" : "Back")
                        .accessibilityIdentifier(backId)
                    Spacer()
                    if let hint { HintButton(hint) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.Typography.display).foregroundStyle(Theme.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail).font(Theme.Typography.text(15)).foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The name at the top of a tab, with its "?".
struct TabTitle: View {
    let title: String
    let hint: PageHint

    var body: some View {
        HStack {
            Text(title).font(Theme.Typography.display).foregroundStyle(Theme.Colors.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            HintButton(hint)
        }
    }
}

/// A class's crest outside today's look: an amber icon in a lit ring, a white one on a coloured hex, or on black.
struct SkinCrest: View {
    let characterClass: CharacterClass

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let icon = GameIcon.crest(characterClass.rawValue)
            Group {
                if Skin.current == .tabletop {
                    IconShape(icon).fill(.white).padding(side * 0.24)
                        .background {
                            HexShape().fill(Theme.Colors.edge).offset(y: side * 0.05)
                            HexShape().fill(ground)
                        }
                } else if Skin.current == .clear {
                    IconShape(icon).fill(.white).padding(side * 0.2).background(Circle().fill(Theme.Colors.ink))
                } else {
                    IconShape(icon).fill(Theme.Colors.lamp).padding(side * 0.22)
                        .background(Circle().fill(Theme.Colors.well))
                        .overlay(Circle().strokeBorder(Theme.Colors.lamp, lineWidth: max(1.5, side * 0.045)))
                }
            }
            .frame(width: side, height: side)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }

    private var ground: Color {
        switch characterClass {
        case .wizard: return IconTone.purple.color
        case .warrior: return IconTone.red.color
        case .scribe: return IconTone.teal.color
        case .explorer: return IconTone.green.color
        default: return IconTone.blue.color
        }
    }
}
