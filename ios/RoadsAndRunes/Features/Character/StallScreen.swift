import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The stall (0.7.2): four things a week, two of gear and two to use, bought with
/// coins. It opens at level 3; before that it says when.
struct StallScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var stall: Stall?
    @State private var error: String?
    @State private var buying: String?
    @State private var opened: StallOffer?
    @State private var notice: String?
    /// The server has no stall (one from before 0.7.2).
    @State private var missing = false

    private var purse: Int { container.session.character?.activeCoins ?? 0 }

    var body: some View {
        InnerPage(title: "The stall", hint: .stall, detail: line, corner: .shop) {
            if missing {
                EmptyState(icon: .shop, title: "The stall isn't here yet", message: "Come back another day.")
            }
            if let error { ErrorLine(text: error) }
            if let notice { NoticeLine(text: notice).accessibilityIdentifier("stall.notice") }
            if let stall {
                if stall.open {
                    RowList(stall.offers) { offer in
                        Button { opened = offer } label: {
                            InfoRow(icon: offer.gameIcon, title: offer.name, detail: offer.text,
                                    value: offer.bought ? "Bought" : offer.price.formatted(), dim: offer.bought)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(offer.bought ? "" : LoreCopy.purse(offer.price))
                        .accessibilityIdentifier("stall.offer.\(offer.id)")
                    }
                } else {
                    EmptyState(icon: .shop, title: "The stall opens at level \(stall.opensAtLevel)",
                               message: "Reach level \(stall.opensAtLevel) to buy gear, lamps and map pieces here. New things every week.")
                        .accessibilityIdentifier("stall.closed")
                }
            } else if !missing, error == nil {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
            VStack(spacing: 0) {
                if Skin.current != .tabletop { RowRule() }
                NavigationLink { CoinHistoryScreen() } label: { InfoRow(icon: .coins, title: "Coin history", chevron: true) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("stall.coins")
            }
            .rowGroup()
        }
        .task { await load() }
        .refreshable { await load() }
        .navigationDestination(item: $opened) { offer in
            OfferPage(offer: offer, purse: purse, buying: buying == offer.id, error: error) { await buy(offer) }
        }
    }

    /// "You have 340 coins. New things in 3 days."
    private var line: String {
        let have = "You have \(LoreCopy.purse(purse))."
        guard let stall, stall.open, let resets = stall.resetsAt else { return have }
        let days = max(0, Int(ceil(resets.timeIntervalSinceNow / 86_400)))
        return days <= 1 ? "\(have) New things tomorrow." : "\(have) New things in \(days) days."
    }

    private func load() async {
        do {
            stall = try await container.api.stall()
            error = nil
        } catch let failure as APIError where failure.isNotFound {
            missing = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Buys it; true when it is theirs.
    private func buy(_ offer: StallOffer) async -> Bool {
        buying = offer.id
        defer { buying = nil }
        do {
            container.session.take(inventory: try await container.api.buyOffer(id: offer.id))
            if offer.isCosmetic {
                notice = "Bought \(offer.name). Wear it from Look on your character."
            } else {
                notice = offer.isGear ? "Bought \(offer.name). It's in your bag." : "Bought \(offer.name.lowercased())."
            }
            error = nil
            await container.session.refreshCharacter()
            await load()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}

extension StallOffer {
    var gameIcon: GameIcon {
        if isCosmetic { return GameIcon.named(icon, or: lookKind == .ink ? .inkSwirl : .laurels) }
        return GameIcon.named(icon, or: isGear ? .forItem(itemId ?? "") : .forConsumable(consumable ?? ""))
    }
}

/// One thing at the stall: what it is, what it does, and the button to buy it.
private struct OfferPage: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let offer: StallOffer
    let purse: Int
    let buying: Bool
    let error: String?
    let buy: () async -> Bool

    private var short: Int { offer.price - purse }

    var body: some View {
        HeroPage(face: .icon(offer.gameIcon), hint: .offer, field: Theme.Colors.terracottaDeep) {
            VStack(alignment: .leading, spacing: 8) {
                Text(offer.name).font(Theme.Typography.voice(32, relativeTo: .largeTitle)).foregroundStyle(Theme.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(offer.text).font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            }
            StatStrip(stats)
            if let kind = offer.lookKind { sample(kind) }
            if !offer.bought, short > 0 {
                Text("You need \(LoreCopy.purse(short)) more. Open chests and defeat creatures to earn them.")
                    .font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let error { ErrorLine(text: error) }
        } actions: {
            Button {
                Task { if await buy() { dismiss() } }
            } label: {
                ZStack {
                    Text(offer.bought ? "Bought" : "Buy for \(LoreCopy.purse(offer.price))").opacity(buying ? 0 : 1)
                    if buying { ProgressView().tint(Theme.Colors.onPrimary) }
                }
            }
            .buttonStyle(.primary)
            .disabled(offer.bought || buying || short > 0)
            .accessibilityIdentifier("stall.buy.\(offer.id)")
        }
    }

    private var stats: [StatStrip.Item] {
        var out: [StatStrip.Item] = []
        if let slot = offer.slot { out.append(.init(GearSlotId.name(slot), "Slot")) } else if let kind = offer.lookKind { out.append(.init(kind.name, "Look")) }
        if let rarity = ItemRarity.name(offer.rarity) { out.append(.init(rarity, "Rarity")) }
        return out + [.init(offer.price.formatted(), offer.price == 1 ? "Coin" : "Coins")]
    }

    /// A look is shown as it will look.
    @ViewBuilder
    private func sample(_ kind: CosmeticKind) -> some View {
        switch kind {
        case .ink:
            if let hex = CosmeticCatalog.inkHex(offer.itemId, color: offer.color) { RouteSample(color: Color(hex: hex)).frame(height: 40) }
        case .markerFrame: MarkerFrameSample(frame: LookStyle.MarkerFrame(offer.itemId), size: 52)
        case .crestFrame: FramedCrest(characterClass: container.session.character?.characterClass ?? .explorer, size: 60, frameId: offer.itemId)
        }
    }
}

/// Coin history (0.7.2): every coin in and out of the purse, newest first, in plain words.
struct CoinHistoryScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var lines: [WalletTransaction] = []
    @State private var wallet: Wallet?
    @State private var cursor: String?
    @State private var loaded = false
    @State private var loadingMore = false
    @State private var error: String?

    private var purse: Int { wallet?.balance ?? container.session.character?.activeCoins ?? 0 }

    var body: some View {
        InnerPage(title: "Coin history", hint: .coins, detail: line) {
            if let error { ErrorLine(text: error) }
            // Real rewards set against the purse (0.7.3), kept on this phone.
            VStack(spacing: 0) {
                if Skin.current != .tabletop { RowRule() }
                NavigationLink {
                    InnerPage(title: "Savings goals", hint: .savings, detail: "Set a real reward against your coins, like new bar tape at 5,000. Only this phone knows.") {
                        SavingsGoalsSection(purse: purse)
                    }
                } label: { InfoRow(icon: .purse, title: "Savings goals", chevron: true) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("coins.goals")
            }
            .rowGroup()
            if loaded, lines.isEmpty, error == nil {
                EmptyState(icon: .purse, title: "No coins yet", message: "Open chests and defeat creatures to fill your purse.")
                    .accessibilityIdentifier("coins.empty")
            }
            ForEach(groups, id: \.name) { group in
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: group.name)
                    RowList(group.lines) { row($0, today: group.name == "Today") }
                }
            }
            if cursor != nil {
                Button(loadingMore ? "Loading…" : "Show more") { Task { await more() } }
                    .buttonStyle(.quiet)
                    .disabled(loadingMore)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("coins.more")
            }
            if !loaded, error == nil { ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity) }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private var line: String {
        guard let earned = wallet?.lifetimeEarned, earned > 0 else { return "\(purse.formatted()) in your purse." }
        return "\(purse.formatted()) in your purse, \(earned.formatted()) earned in all."
    }

    private var groups: [(name: String, lines: [WalletTransaction])] {
        let calendar = Calendar.current
        func name(_ date: Date) -> String {
            if calendar.isDateInToday(date) { return "Today" }
            return calendar.isDate(date, equalTo: .now, toGranularity: .weekOfYear) ? "This week" : "Earlier"
        }
        return ["Today", "This week", "Earlier"].compactMap { group in
            let inside = lines.filter { name($0.createdAt) == group }
            return inside.isEmpty ? nil : (group, inside)
        }
    }

    private func row(_ line: WalletTransaction, today: Bool) -> some View {
        InfoRow(icon: Self.icon(line.kind), title: line.kind.label,
                detail: today ? line.createdAt.formatted(date: .omitted, time: .shortened) : line.createdAt.formatted(date: .abbreviated, time: .omitted),
                value: line.amount >= 0 ? "+\(line.amount.formatted())" : "−\((-line.amount).formatted())",
                valueColor: line.amount >= 0 ? nil : Theme.Colors.ink)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(line.kind.label), \(line.amount >= 0 ? "plus" : "minus") \(LoreCopy.purse(abs(line.amount)))")
            .accessibilityIdentifier("coins.row")
    }

    static func icon(_ kind: WalletTransactionKind) -> GameIcon {
        switch kind {
        case .rideDistance: return .road
        case .newCells: return .foldedMap
        case .questCompleted: return .scroll
        case .chestOpened: return .chest
        case .collectable, .setCompleted: return .sparkles
        case .monsterSlain: return .sword
        case .bounty: return .wanted
        case .streak: return .campfire
        case .classChange: return .compass
        case .lure: return .lantern
        case .storyArc, .weekNotice: return .openBook
        case .runeRank: return .runeStone
        case .stall, .itemSold: return .shop
        case .levelReward: return .levelUp
        case .district, .districtPay: return .village
        case .adjustment, .unknown: return .coins
        }
    }

    private func load() async {
        do {
            let first = try await container.api.walletTransactions(limit: 50, cursor: nil)
            wallet = try? await container.api.wallet()
            lines = first.items
            cursor = first.nextCursor
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func more() async {
        guard let cursor else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await container.api.walletTransactions(limit: 50, cursor: cursor)
            let known = Set(lines.map(\.id))
            lines += next.items.filter { !known.contains($0.id) }
            self.cursor = next.nextCursor
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What each level gives (0.7.2): fifty levels, each with something, the ones reached ticked.
struct LevelsScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var levels: [LevelStep] = []
    @State private var error: String?
    @State private var missing = false
    @State private var showPast = false

    private var current: Int { container.session.character?.overallLevel ?? 1 }

    var body: some View {
        InnerPage(title: "What each level gives", hint: .levels) {
            if missing {
                EmptyState(icon: .levelUp, title: "Level rewards aren't here yet", message: "Come back another day.")
            }
            if let error { ErrorLine(text: error) }
            if !levels.isEmpty {
                RowList(levels.filter { showPast || $0.level >= current }) { step in
                    LevelRow(step: step, current: step.level == current)
                }
                if current > 1, !showPast {
                    Button("Show the levels behind you") { withAnimation(.snappy) { showPast = true } }
                        .buttonStyle(.quiet).frame(maxWidth: .infinity)
                        .accessibilityIdentifier("levels.past")
                }
            } else if !missing, error == nil {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            levels = try await container.api.levelRewards()
            error = nil
        } catch let failure as APIError where failure.isNotFound {
            missing = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct LevelRow: View {
    let step: LevelStep
    var current = false

    var body: some View {
        InfoRow(icon: current ? .levelUp : step.rewards.first?.gameIcon ?? .levelUp, title: "Level \(step.level)",
                detail: current ? "You are here" : step.rewards.map(\.text).joined(separator: ", "),
                value: current ? "Now" : nil)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Level \(step.level)\(step.reached ? ", reached" : ""): \(step.rewards.map(\.text).joined(separator: ", "))")
            .accessibilityIdentifier("levels.row.\(step.level)")
    }
}

extension LevelReward {
    var gameIcon: GameIcon {
        let fallback: GameIcon
        switch kind {
        case "SLOT": fallback = .sparkles
        case "RUNE_SLOT": fallback = .runeStone
        case "STALL": fallback = .shop
        case "TITLE": fallback = .laurels
        default: fallback = .forConsumable(consumable ?? "")
        }
        return .named(icon, or: fallback)
    }
}

/// One thing a level gives, with its mark: "Lantern slot opens", "2 lamps".
struct LevelRewardLine: View {
    let reward: LevelReward
    var dimmed = false
    var textColor: Color = Theme.Colors.ink

    var body: some View {
        HStack(spacing: 8) {
            MarkView(.of(reward)).frame(width: 22, height: 22)
            Text(reward.text).font(Theme.Typography.text(14, .semibold))
                .foregroundStyle(dimmed ? Theme.Colors.muted : textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .opacity(dimmed ? 0.75 : 1)
    }
}

/// Shown once after 0.7.2 arrives: what the levels already reached gave.
struct LevelRewardsSheet: View {
    let rewards: [LevelReward]
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHandle().frame(maxWidth: .infinity)
            Eyebrow(text: "Every level pays", color: Theme.Colors.sageDeep)
            Text("Rewards for the levels you've reached")
                .font(Theme.Typography.voice(26, relativeTo: .title)).foregroundStyle(Theme.Colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("They're yours now: look for them in Gear and on your character.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(rewards.enumerated()), id: \.offset) { _, reward in LevelRewardLine(reward: reward) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(LoreCopy.done, action: onDone)
                .buttonStyle(.primary)
                .accessibilityIdentifier("levelRewards.done")
        }
        .padding(22)
        .pageGround()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("levelRewards")
        .presentationDetents([.medium, .large])
    }
}
