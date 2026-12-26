import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The Look (0.9.0), from Character: the route ink the World and the Journal draw
/// your journeys in, the frame round your marker on the map, and the frame round
/// your crest. More come from the stall; crest frames from deeds too.
struct LookScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var wearing: String?
    @State private var error: String?

    private var inventory: InventoryState? { container.session.inventory }
    private var look: Look { inventory?.look ?? .plain }

    var body: some View {
        InnerPage(title: "Look") {
            preview
            if let error { ErrorLine(text: error) }
            if inventory != nil, inventory?.look == nil, inventory?.cosmetics == nil {
                EmptyState(icon: .inkSwirl, title: "Looks aren't here yet", message: "They arrive with the next server update.")
                    .accessibilityIdentifier("look.missing")
            } else {
                inkSection
                markerSection
                crestSection
                Text("More inks and frames come to the stall. Crest frames also come from your deeds.")
                    .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await container.session.refreshInventory() }
        .refreshable { await container.session.refreshInventory() }
    }

    // MARK: Preview

    private var preview: some View {
        HStack(spacing: 18) {
            FramedCrest(characterClass: container.session.character?.characterClass ?? .explorer, size: 72, frameId: look.crestFrame)
                .accessibilityIdentifier("look.crest")
            VStack(alignment: .leading, spacing: 10) {
                RouteSample(color: Color(uiColor: LookStyle.routeColor(inventory)))
                    .frame(height: 34)
                    .accessibilityIdentifier("look.inkSample")
                HStack(spacing: 8) {
                    MarkerFrameSample(frame: LookStyle.MarkerFrame(look.markerFrame), size: 34)
                    Text("Your marker on the map").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: Theme.Radius.card)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("look.preview")
    }

    // MARK: Choices

    /// The owned looks of a kind, with the plain one first when the server did not list it.
    private func choices(_ kind: CosmeticKind) -> [Cosmetic] {
        var owned = inventory?.cosmetics(kind) ?? []
        let plain = Cosmetic(itemId: "\(kind.prefix):\(Self.plainId(kind))", kind: kind.rawValue,
                             name: kind == .ink ? "Ink" : "Plain", color: kind == .ink ? "#2E2A24" : nil)
        if !owned.contains(where: { CosmeticKind.bareId($0.itemId) == Self.plainId(kind) }) {
            owned.insert(plain, at: 0)
        }
        return owned
    }

    /// The look everyone has, worn until another is chosen.
    private static func plainId(_ kind: CosmeticKind) -> String {
        switch kind {
        case .ink: return CosmeticCatalog.plainInk
        case .markerFrame: return CosmeticCatalog.plainMarkerFrame
        case .crestFrame: return CosmeticCatalog.plainCrestFrame
        }
    }

    private func isWorn(_ cosmetic: Cosmetic, _ kind: CosmeticKind) -> Bool {
        if look.wears(cosmetic.itemId, as: kind) { return true }
        // Nothing worn is the plain one.
        return look.value(kind) == nil && CosmeticKind.bareId(cosmetic.itemId) == Self.plainId(kind)
    }

    private var inkSection: some View {
        let inks = VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 14) {
                ForEach(choices(.ink)) { cosmetic in
                    let worn = isWorn(cosmetic, .ink)
                    choice(cosmetic, .ink, worn: worn) {
                        VStack(spacing: 6) {
                            RouteSample(color: LookStyle.swatch(cosmetic), cased: false)
                                .frame(height: 26)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                                .background(inkGround, in: inkShape)
                                .overlay { if worn { inkShape.strokeBorder(inkEdge, lineWidth: 3) } }
                                .overlay { if wearing == cosmetic.itemId { ProgressView().tint(Theme.Colors.ink) } }
                            Text(cosmetic.name).font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.ink)
                                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: CosmeticKind.ink.name)
            if Skin.current == .lanternlight { inks } else { inks.card() }
        }
    }

    private var inkShape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.fitted(16), style: .continuous) }
    private var inkGround: Color {
        switch Skin.current {
        case .today, .clear: return Theme.Colors.cream
        case .lanternlight: return Theme.Colors.surface
        case .tabletop: return Color(hex: 0xEAF1FC)
        }
    }
    private var inkEdge: Color {
        switch Skin.current {
        case .today, .clear: return Theme.Colors.ink
        case .lanternlight: return Theme.Colors.terracotta
        case .tabletop: return Color(hex: 0xFFC93C)
        }
    }

    private var markerSection: some View {
        section(.markerFrame, plain: "A simple ring", other: "Round your marker on the map") { cosmetic in
            MarkerFrameSample(frame: LookStyle.MarkerFrame(cosmetic.itemId), size: 40)
        }
    }

    private var crestSection: some View {
        section(.crestFrame, plain: "Your crest as it is", other: "Round your crest on your character") { cosmetic in
            FramedCrest(characterClass: container.session.character?.characterClass ?? .explorer, size: 34, frameId: cosmetic.itemId)
        }
    }

    private func section(_ kind: CosmeticKind, plain: String, other: String, @ViewBuilder sample: @escaping (Cosmetic) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: kind.name)
            RowList(choices(kind)) { cosmetic in
                let worn = isWorn(cosmetic, kind)
                choice(cosmetic, kind, worn: worn) {
                    HStack(spacing: 12) {
                        sample(cosmetic).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cosmetic.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                            Text(CosmeticKind.bareId(cosmetic.itemId) == Self.plainId(kind) ? plain : other)
                                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if wearing == cosmetic.itemId {
                            ProgressView().tint(Theme.Colors.ink)
                        } else {
                            Text(worn ? "Worn" : "Wear").font(Theme.Typography.text(14, .semibold))
                                .foregroundStyle(worn ? Theme.Colors.value : Theme.Colors.muted)
                        }
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private func choice(_ cosmetic: Cosmetic, _ kind: CosmeticKind, worn: Bool, @ViewBuilder label: () -> some View) -> some View {
        Button { Task { await wear(cosmetic, kind) } } label: { label() }
            .buttonStyle(.pressable)
            .disabled(wearing != nil)
            // Not disabled: that greyed out the very one you wear.
            .allowsHitTesting(!worn)
            .accessibilityLabel("\(cosmetic.name)\(worn ? ", worn" : "")")
            .accessibilityIdentifier("look.\(kind.prefix).\(CosmeticKind.bareId(cosmetic.itemId))")
    }

    private func wear(_ cosmetic: Cosmetic, _ kind: CosmeticKind) async {
        wearing = cosmetic.itemId
        defer { wearing = nil }
        do {
            container.session.take(inventory: try await container.api.setLook(LookChoice(kind, cosmetic.itemId)))
            error = nil
            UISelectionFeedbackGenerator().selectionChanged()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A short curve of route in an ink, for the Look screen.
struct RouteSample: View {
    let color: Color
    var cased = true

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 4, y: size.height * 0.7))
            path.addCurve(to: CGPoint(x: size.width - 4, y: size.height * 0.35),
                          control1: CGPoint(x: size.width * 0.35, y: -size.height * 0.2),
                          control2: CGPoint(x: size.width * 0.6, y: size.height * 1.3))
            if cased { context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 9, lineCap: .round)) }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}
