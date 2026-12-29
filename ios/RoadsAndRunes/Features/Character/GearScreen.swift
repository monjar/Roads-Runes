import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// What the gear screens do, kept in one place: the bag lives on the session, so
/// the sheet, the slot and the item all see the same thing after a change.
@MainActor
@Observable
final class GearModel {
    var error: String?
    /// The item, slot or consumable being changed right now.
    private(set) var busy: String?
    /// A line about what just happened ("Map piece used: …"), for a few seconds.
    private(set) var notice: String?
    /// The server has no bag (one from before 0.7.2).
    private(set) var missing = false
    /// A treasure map's clue, just given (0.8.0): shown in a sheet, then kept on the Quests tab.
    var openedClue: TreasureClue?
    private(set) var loaded = false
    private let container: AppContainer
    private var noticeTask: Task<Void, Never>?

    init(container: AppContainer) { self.container = container }

    var inventory: InventoryState? { container.session.inventory }
    var level: Int { container.session.character?.overallLevel ?? 1 }

    func load() async {
        do {
            container.session.take(inventory: try await container.api.inventory())
            error = nil
        } catch let failure as APIError where failure.isNotFound {
            missing = true
        } catch {
            if inventory == nil { self.error = error.localizedDescription }
        }
        loaded = true
    }

    func wear(_ item: GearItem) async {
        await change(item.id.uuidString) { try await self.container.api.wearGear(GearChoice(slot: item.slot, itemId: item.id)) }
    }

    func takeOff(_ item: GearItem) async {
        await change(item.id.uuidString) { try await self.container.api.wearGear(GearChoice(slot: item.slot, itemId: nil)) }
    }

    func sell(_ item: GearItem) async {
        busy = item.id.uuidString
        defer { busy = nil }
        do {
            let result = try await container.api.sellItem(id: item.id)
            if let after = result.inventory { container.session.take(inventory: after) } else { await container.session.refreshInventory() }
            let coins = result.soldFor ?? item.sellPrice ?? 0
            show("Sold \(item.name): \(LoreCopy.earned(coins)).")
            error = nil
            await container.session.refreshCharacter()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A map piece, a sealed chest or a treasure map. A map piece looks round where
    /// the player is; a treasure map buries its treasure near there.
    func use(_ stack: ConsumableStack) async {
        let here = container.location.lastFix?.coordinate
        if ConsumableId.needsLocation(stack.id), here == nil {
            error = container.location.authorization == .denied
                ? "Location is off. Turn it on for Roads & Runes in your phone's Settings."
                : "Can't find your location yet. Try again in a moment."
            return
        }
        busy = stack.id
        defer { busy = nil }
        do {
            let result = try await container.api.useConsumable(id: stack.id, ConsumableUseRequest(at: here))
            if let after = result.inventory { container.session.take(inventory: after) } else { await container.session.refreshInventory() }
            show(Self.line(for: result, used: stack))
            error = nil
            // Signature haptics at rest (0.8.0): a sealed chest knocks and rattles, a Rare find shimmers.
            if stack.id == ConsumableId.sealedChestCommon || stack.id == ConsumableId.sealedChestRare {
                SignatureHapticsPlayer.shared.play(.chest)
                if SignatureHaptic.forFind(rarity: result.itemFound?.rarity) != nil {
                    try? await Task.sleep(for: .milliseconds(900))
                    SignatureHapticsPlayer.shared.play(find: result.itemFound?.rarity)
                }
            }
            // A treasure map's clue: read now, kept on the Quests tab. Never a place on the map.
            if let clue = result.treasureClue {
                container.legends.opened(clue)
                openedClue = clue
            }
            if result.itemFound?.soldOnTheSpot == true { await container.session.refreshCharacter() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// "Map piece used: 19 tiles revealed round The Crown." / "The sealed chest held a Rowan Twig (Rare)."
    static func line(for result: ConsumableUseResult, used stack: ConsumableStack) -> String {
        if let found = result.itemFound {
            let rarity = ItemRarity.name(found.rarity).map { " (\($0))" } ?? ""
            if found.soldOnTheSpot {
                return "The sealed chest held \(found.name)\(rarity). Your bag was full, so it was sold: \(LoreCopy.earned(found.soldFor ?? 0))."
            }
            return "The sealed chest held \(found.name)\(rarity). It's in your bag."
        }
        if result.treasureClue != nil {
            return "Treasure map used. Follow its clue to the buried treasure."
        }
        if let tiles = result.revealedTiles {
            let place = result.placeName.map { " round \($0)" } ?? ""
            return "Map piece used: \(tiles) \(tiles == 1 ? "tile" : "tiles") revealed\(place)."
        }
        return "\(stack.name) used."
    }

    private func change(_ id: String, _ call: @escaping () async throws -> InventoryState) async {
        busy = id
        defer { busy = nil }
        do {
            container.session.take(inventory: try await call())
            error = nil
            await container.session.refreshCharacter()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func show(_ line: String) {
        notice = line
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}

/// Gear (0.7.2): the five slots and what is worn in them, the bag, and the lamps,
/// map pieces, rest tokens and sealed chests carried. Only worn gear works.
struct GearScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var model: GearModel?
    @State private var selected: GearItem?
    @State private var using: ConsumableStack?

    var body: some View {
        InnerPage(title: "Gear", hint: .gear) {
            if let model {
                content(model)
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        }
        .task {
            if model == nil { model = GearModel(container: container) }
            await model?.load()
        }
        .navigationDestination(item: $selected) { item in
            if let model { ItemPage(itemId: item.id, model: model) }
        }
        .navigationDestination(item: $using) { stack in
            if let model { ConsumablePage(id: stack.id, first: stack, model: model) }
        }
        .sheet(item: Binding(get: { model?.openedClue }, set: { model?.openedClue = $0 })) { clue in
            TreasureClueSheet(clue: clue)
        }
    }

    @ViewBuilder
    private func content(_ model: GearModel) -> some View {
        if model.missing {
            EmptyState(icon: .tinBell, title: "Gear isn't here yet", message: "Come back another day.")
        }
        if let error = model.error { ErrorLine(text: error) }
        if let notice = model.notice {
            NoticeLine(text: notice).accessibilityIdentifier("gear.notice")
        }
        if let inventory = model.inventory {
            slots(inventory, model: model)
            bag(inventory)
            // Your route ink, marker frame and crest frame (0.9.0), on a server that has them.
            if inventory.look != nil || inventory.cosmetics != nil {
                VStack(spacing: 0) {
                    if Skin.current != .tabletop { RowRule() }
                    NavigationLink { LookScreen() } label: { InfoRow(icon: .palette, title: "Look", detail: "Your ink, your marker and your crest", chevron: true) }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("gear.look")
                }
                .rowGroup()
            }
        } else if model.loaded, !model.missing, model.error == nil {
            EmptyState(icon: .tinBell, title: "No gear yet", message: "Defeat creatures and open chests to find gear.")
        }
    }

    private func slots(_ inventory: InventoryState, model: GearModel) -> some View {
        let open = inventory.slots.filter(\.open)
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Worn", subtitle: "\(open.filter { $0.item != nil }.count) of \(open.count) slots")
            RowList(inventory.slots) { slot in
                let waiting = inventory.bagItems(for: slot.slot).count
                NavigationLink { GearSlotScreen(slot: slot.slot, model: model) } label: {
                    InfoRow(icon: slot.item?.gameIcon ?? .forSlot(slot.slot), title: slot.item?.name ?? slot.name,
                            detail: slot.item != nil ? slot.name : slot.open ? (waiting > 0 ? "\(waiting) in your bag to wear" : "Nothing worn yet") : "Opens at level \(slot.opensAtLevel)",
                            value: slot.item.flatMap { $0.isPlain ? nil : ItemRarity.name($0.rarity) },
                            chevron: slot.open, dim: slot.item == nil)
                }
                .buttonStyle(.pressable)
                .disabled(!slot.open)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("gear.slot.\(slot.slot)")
            }
        }
    }

    @ViewBuilder
    private func bag(_ inventory: InventoryState) -> some View {
        SectionHeader(title: "Your bag", subtitle: "\(inventory.bag.count) of \(inventory.bagSize)")
        if inventory.bagIsFull {
            Text("Your bag is full. Your next find will be sold on the spot. Sell something to make room.")
                .font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.terracottaDeep)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("gear.bagFull")
        }
        let carried = inventory.consumables.filter { $0.count >= 1 }
        if inventory.bag.isEmpty, carried.isEmpty {
            EmptyState(icon: .tinkersSatchel, title: "Your bag is empty", message: "Defeat creatures and open chests to find gear.")
                .accessibilityIdentifier("gear.bagEmpty")
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 18) {
                ForEach(Array(Self.ordered(inventory.bag).enumerated()), id: \.element.id) { index, item in
                    Button { selected = item } label: {
                        GridCell(face: .icon(item.gameIcon), title: item.name,
                                 detail: item.isPlain ? GearSlotId.name(item.slot) : "\(ItemRarity.name(item.rarity) ?? "") \(GearSlotId.name(item.slot).lowercased())",
                                 tint: .at(index)).contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("gear.bagItem")
                }
                ForEach(Array(carried.enumerated()), id: \.element.id) { index, stack in
                    Button { using = stack } label: {
                        GridCell(face: .icon(stack.gameIcon), title: stack.name, detail: "\(stack.count)", tint: .at(inventory.bag.count + index)).contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("gear.consumable.\(stack.id)")
                }
            }
        }
    }

    /// The bag in slot order, rarest first within a slot.
    static func ordered(_ bag: [GearItem]) -> [GearItem] {
        func slot(_ item: GearItem) -> Int { GearSlotId.all.firstIndex(of: item.slot) ?? GearSlotId.all.count }
        func rank(_ item: GearItem) -> Int { [ItemRarity.legendary, ItemRarity.rare].firstIndex(of: item.rarity.uppercased()) ?? 2 }
        return bag.sorted { (slot($0), rank($0), $0.name) < (slot($1), rank($1), $1.name) }
    }
}

extension GearItem {
    var gameIcon: GameIcon { .named(icon, or: .forItem(itemId)) }
    var isPlain: Bool { rarity.uppercased() == ItemRarity.common }
}

extension ConsumableStack {
    var gameIcon: GameIcon { .named(icon, or: .forConsumable(id)) }
}

/// "Rare", in the colour of its ring.
struct RarityTag: View {
    let rarity: String?

    var body: some View {
        if let name = ItemRarity.name(rarity) {
            Text(name)
                .font(Theme.Typography.text(11, .bold, relativeTo: .caption2))
                .foregroundStyle(Self.color(rarity))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .overlay(PillShape().stroke(Self.color(rarity).opacity(0.6), lineWidth: 1))
        }
    }

    static func color(_ rarity: String?) -> Color {
        switch rarity?.uppercased() {
        case ItemRarity.legendary: return Theme.Colors.terracottaDeep
        case ItemRarity.rare: return Theme.Colors.scribe
        default: return Theme.Colors.muted
        }
    }
}

/// A line of good news in sage, for what was just done.
struct NoticeLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.sageText)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Colors.sageTint, in: RoundedRectangle(cornerRadius: Theme.Radius.fitted(14), style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One slot: what is worn there, and the items in the bag that go in it.
struct GearSlotScreen: View {
    let slot: String
    let model: GearModel
    @State private var selected: GearItem?

    private var current: GearSlot? { model.inventory?.slots.first { $0.slot == slot } }

    var body: some View {
        InnerPage(title: current?.name ?? GearSlotId.name(slot), hint: .gearSlot, corner: .forSlot(slot)) {
            if let error = model.error { ErrorLine(text: error) }
            if let notice = model.notice { NoticeLine(text: notice) }
            if let worn = current?.item {
                SectionHeader(title: "Worn")
                RowList([worn]) { row($0, id: "slot.worn") }
            }
            let items = model.inventory?.bagItems(for: slot) ?? []
            if items.isEmpty {
                EmptyState(icon: .forSlot(slot), title: current?.item == nil ? "Nothing for this slot yet" : "Nothing else for this slot",
                           message: "Defeat creatures, open chests or visit the stall to find some.")
            } else {
                SectionHeader(title: "In your bag", subtitle: "\(items.count)")
                RowList(items) { row($0, id: "slot.bagItem") }
            }
        }
        .navigationDestination(item: $selected) { item in ItemPage(itemId: item.id, model: model) }
    }

    private func row(_ item: GearItem, id: String) -> some View {
        Button { selected = item } label: {
            InfoRow(icon: item.gameIcon, title: item.name, detail: item.text, value: item.isPlain ? nil : ItemRarity.name(item.rarity), chevron: true)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// One item: its picture, what it does, its slot, rarity and price, and wearing or selling it.
struct ItemPage: View {
    @Environment(\.dismiss) private var dismiss
    let itemId: UUID
    let model: GearModel
    /// As it was when the page opened, while it is being sold.
    @State private var last: GearItem?
    @State private var confirmingSale = false

    /// The item as the bag has it now: it may have been worn or taken off since.
    private var item: GearItem? {
        guard let inventory = model.inventory else { return nil }
        return (inventory.worn + inventory.bag).first { $0.id == itemId }
    }

    private var slot: GearSlot? { model.inventory?.slots.first { $0.slot == (item ?? last)?.slot } }

    var body: some View {
        let shown = item ?? last
        HeroPage(face: .icon(shown?.gameIcon ?? .tinBell), hint: .gearItem, field: Theme.Colors.terracottaDeep) {
            if let shown {
                VStack(alignment: .leading, spacing: 8) {
                    Text(shown.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(shown.text).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
                }
                StatStrip([.init(GearSlotId.name(shown.slot), "Slot"), .init(ItemRarity.name(shown.rarity) ?? "Common", "Rarity")]
                          + (shown.sellPrice.map { [.init($0.formatted(), "Sells for")] } ?? []))
                Text(slot?.open == false ? "The \(slot?.name.lowercased() ?? "") slot opens at level \(slot?.opensAtLevel ?? 1)."
                                         : "Only worn gear works. Change it any time you're not on a journey.")
                    .font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.error { ErrorLine(text: error) }
        } actions: {
            if let item {
                Button(item.equipped ? "Take it off" : "Wear it") { Task { if item.equipped { await model.takeOff(item) } else { await model.wear(item) } } }
                    .buttonStyle(.primary)
                    .disabled(model.busy != nil || slot?.open == false)
                    .accessibilityIdentifier(item.equipped ? "item.takeOff" : "item.wear")
                if let price = item.sellPrice {
                    Button("Sell item") { confirmingSale = true }
                        .buttonStyle(.quiet)
                        .disabled(model.busy != nil)
                        .accessibilityIdentifier("item.sell")
                        .confirmationDialog("Sell \(item.name) for \(LoreCopy.purse(price))?", isPresented: $confirmingSale, titleVisibility: .visible) {
                            Button("Sell item") { Task { await sell(item) } }.accessibilityIdentifier("item.sellConfirm")
                            Button("Keep item", role: .cancel) {}
                        }
                }
            }
        }
        .onAppear { last = item }
    }

    /// Something worn comes off first: the server sells only what is in the bag.
    private func sell(_ item: GearItem) async {
        if item.equipped {
            await model.takeOff(item)
            guard model.error == nil else { return }
        }
        await model.sell(item)
        if model.error == nil { dismiss() }
    }
}

/// A lamp, a map piece, a rest token or a sealed chest: what it does, and using it
/// when it is used by hand.
struct ConsumablePage: View {
    @Environment(\.dismiss) private var dismiss
    let id: String
    let first: ConsumableStack
    let model: GearModel

    private var stack: ConsumableStack? { model.inventory?.consumables.first { $0.id == id } }

    var body: some View {
        let shown = stack ?? first
        HeroPage(face: .icon(shown.gameIcon), hint: .consumable, field: Theme.Colors.terracottaDeep) {
            VStack(alignment: .leading, spacing: 8) {
                Text(shown.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(shown.text).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            }
            StatStrip([.init("\(stack?.count ?? 0)", "In your bag")])
            if let notice = model.notice { NoticeLine(text: notice) }
            if let error = model.error { ErrorLine(text: error) }
        } actions: {
            if ConsumableId.usableFromTheBag(id) {
                Button {
                    Task {
                        await model.use(shown)
                        // The last one: back to the bag, where the news is.
                        if model.error == nil, (stack?.count ?? 0) < 1 { dismiss() }
                    }
                } label: {
                    ZStack {
                        Text(Self.verb(shown)).opacity(model.busy == id ? 0 : 1)
                        if model.busy == id { ProgressView().tint(Theme.Colors.onPrimary) }
                    }
                }
                .buttonStyle(.primary)
                .disabled(model.busy != nil || (stack?.count ?? 0) < 1)
                .accessibilityIdentifier("gear.use.\(id)")
            }
        }
    }

    /// A verb and a noun: "Use map piece", "Open sealed chest".
    static func verb(_ stack: ConsumableStack) -> String {
        switch stack.id {
        case ConsumableId.mapPiece: return "Use map piece"
        case ConsumableId.treasureMap: return TreasureCopy.useButton
        case ConsumableId.sealedChestCommon, ConsumableId.sealedChestRare: return "Open sealed chest"
        default: return "Use \(stack.name.lowercased())"
        }
    }
}
