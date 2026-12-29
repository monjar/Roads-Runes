import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// A page about one thing: its picture on top, a sheet of facts risen over the picture's
/// foot, and what can be done about it pinned at the bottom. Creatures, legends, runes
/// and gear all have one.
struct HeroPage<Facts: View, Actions: View>: View {
    @Environment(\.dismiss) private var dismiss
    let face: GridTile.Face
    /// What the page is for, behind the "?" in its corner.
    let hint: PageHint
    var field: Color = Theme.Colors.scribe
    /// Not met, not found: the picture is dim.
    var dim = false
    /// Opened over the map (a cross) rather than pushed from a list (an arrow).
    var closes = false
    var closeId = "page.back"
    var onClose: (() -> Void)?
    @ViewBuilder let facts: () -> Facts
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top
            // Two fifths of the whole screen, the part behind the clock included.
            let picture = min(380, max(230, (geo.size.height + top + geo.safeAreaInsets.bottom) * 0.42))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    HeroPicture(face: face, field: field, size: picture * 0.44, dim: dim, drop: top * 0.35).frame(height: picture)
                    VStack(alignment: .leading, spacing: 14, content: facts)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.top, 26)
                        .padding(.bottom, 24)
                        .frame(minHeight: max(0, geo.size.height - picture + 28), alignment: .top)
                        .sheetSurface()
                        .marksSheetTop()
                        .padding(.top, -28)
                }
            }
            // The picture's own ground above it when the page is pulled down, the sheet's below.
            .background {
                VStack(spacing: 0) {
                    behind.frame(height: geo.size.height * 0.5)
                    Theme.Colors.sheet
                }
                .ignoresSafeArea()
            }
            .ignoresSafeArea(edges: .top)
        }
        .clockShade()
        .pageGround()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6, content: actions)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .actionBacking()
        }
        .overlay(alignment: .topLeading) {
            IconCircleButton(symbol: closes ? "xmark" : "chevron.left") {
                if let onClose { onClose() } else { dismiss() }
            }
            .accessibilityLabel(closes ? "Close" : "Back")
            .accessibilityIdentifier(closeId)
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .overlay(alignment: .topTrailing) { HintButton(hint).padding(.horizontal, 18).padding(.top, 8) }
        .pushedPage()
    }

    /// The picture's own ground, where it is one flat colour.
    private var behind: Color {
        switch Skin.current {
        case .today: return field
        case .lanternlight, .tabletop: return .clear
        case .clear: return Theme.Colors.surface
        }
    }
}

extension HeroPage where Actions == EmptyView {
    init(face: GridTile.Face, hint: PageHint, field: Color = Theme.Colors.scribe, dim: Bool = false, @ViewBuilder facts: @escaping () -> Facts) {
        self.init(face: face, hint: hint, field: field, dim: dim, facts: facts, actions: { EmptyView() })
    }
}

/// A fact about a thing: "Weak to" on the left, "Distance, rune shape" on the right.
struct Fact: Identifiable {
    var icon: GameIcon?
    let label: String
    let value: String
    var spot = ""
    var id: String { spot.isEmpty ? label : spot }
}

/// Facts as lines with rules between them, or as small tiles two by two on Tabletop.
struct FactList: View {
    let facts: [Fact]
    var tiles = false

    var body: some View {
        if tiles, Skin.current == .tabletop {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(facts) { fact in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(fact.label).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        Text(fact.value).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color(hex: 0xEAF1FC), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(fact.spot)
                }
            }
        } else {
            VStack(spacing: 0) {
                ForEach(facts) { fact in
                    RowRule()
                    InfoRow(icon: fact.icon, title: fact.label, value: fact.value)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(fact.spot)
                }
            }
        }
    }
}

/// Rows with a line between each two; on Tabletop, on one white card.
struct RowList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    init(_ items: [Item], @ViewBuilder row: @escaping (Item) -> Row) {
        self.items = items
        self.row = row
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 || Skin.current != .tabletop { RowRule() }
                row(item)
            }
        }
        .rowGroup()
    }
}

extension GridTile.Face {
    /// A creature's or a legend's drawing.
    static func creature(_ sigil: CreatureSigil?) -> GridTile.Face { .icon(.forSigil(Sigil(sigil))) }
    static func legend(icon: String?, speciesId: String?) -> GridTile.Face { .icon(GameIcon.named(icon, or: .forLegend(speciesId ?? ""))) }
}
