import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

@MainActor
@Observable
final class SocialViewModel {
    private(set) var friends: [FriendSummary] = []
    private(set) var requests = FriendRequests()
    private(set) var feed: [FeedEvent] = []
    private(set) var parties: [Party] = []
    private(set) var loaded = false
    var error: String?
    private let container: AppContainer

    init(container: AppContainer) { self.container = container }

    func load() async {
        do {
            friends = try await container.api.friends()
            requests = try await container.api.friendRequests()
            feed = (try? await container.api.feed().items) ?? []
            if container.session.isEnabled("party_quests") { parties = (try? await container.api.parties()) ?? [] }
            error = nil
        } catch { self.error = error.localizedDescription }
        loaded = true
    }

    func sendRequest(userId: UUID) async {
        do { _ = try await container.api.sendFriendRequest(userId: userId); await load() } catch { self.error = error.localizedDescription }
    }

    func respond(_ request: FriendRequest, accept: Bool) async {
        do {
            if accept {
                requests = try await container.api.acceptFriendRequest(id: request.id)
            } else {
                requests = try await container.api.declineFriendRequest(id: request.id)
            }
            if accept { container.analytics.track(.friendAdded, properties: ["userId": request.user.id.uuidString]) }
            friends = (try? await container.api.friends()) ?? friends
        } catch { self.error = error.localizedDescription }
    }

    func remove(_ friend: FriendSummary) async {
        try? await container.api.removeFriend(userId: friend.id)
        await load()
    }

    // MARK: Finding people

    private(set) var found: [FriendSummary] = []
    private(set) var searching = false

    /// People by name. Two letters is the least the server will look for.
    func search(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { found = []; return }
        searching = true
        found = (try? await container.api.searchUsers(query: trimmed)) ?? []
        searching = false
    }

    /// Where this person stands with me, so the search row shows the right button.
    func standing(of person: FriendSummary) -> FriendshipState {
        if friends.contains(where: { $0.id == person.id }) { return .friends }
        if requests.outgoing.contains(where: { $0.user.id == person.id }) { return .requestSent }
        if requests.incoming.contains(where: { $0.user.id == person.id }) { return .requestReceived }
        return .none
    }

    // MARK: Parties

    /// Parties I have been asked into and not yet answered.
    var invitations: [Party] {
        guard let me = container.session.user?.id else { return [] }
        return parties.filter { party in
            party.status == .forming && party.members.contains { $0.user.id == me && $0.status == "INVITED" }
        }
    }

    func acceptInvite(_ party: Party) async {
        do { _ = try await container.api.acceptPartyInvite(id: party.id); await load() } catch { self.error = error.localizedDescription }
    }
}

/// Friends: what they did lately, who you ride with, and finding more. Exact places
/// are never shared.
struct FriendsView: View {
    @Environment(AppContainer.self) private var container
    @State private var model: SocialViewModel?
    @State private var finding = false

    var body: some View {
        InnerPage(title: "Friends", hint: .friends) {
            if let model {
                if let error = model.error { ErrorLine(text: error) }
                asked(model)
                if !model.friends.isEmpty {
                    SectionHeader(title: "Lately")
                    RowList(model.friends) { friend in
                        NavigationLink { ProfileView(userId: friend.id) } label: {
                            InfoRow(icon: .forClass(friend.characterClass?.rawValue ?? ""), title: friend.displayName, detail: lately(friend, model), chevron: true)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("friends.friend")
                    }
                } else if model.loaded {
                    EmptyState(icon: .campfire, title: "No friends here yet", message: "Find friends by name to share quests and see where they went.")
                }
                let parties = model.parties.filter { party in party.isOn && !model.invitations.contains { $0.id == party.id } }
                if container.session.isEnabled("party_quests"), !parties.isEmpty {
                    SectionHeader(title: "Riding together")
                    RowList(parties) { party in partyRow(party) }
                }
                Toggle(isOn: visibleToFriends) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Show friends my journeys").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                        Text("Friends see finished journeys, never where you are.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.Colors.sageDeep)
                .card()
                NavigationLink { BlockedPeopleView() } label: { InfoRow(title: "Blocked people", chevron: true) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("friends.blocked")
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        } actions: {
            Button("Find a friend") { finding = true }.buttonStyle(.secondaryWide).accessibilityIdentifier("friends.find")
        }
        .task {
            if model == nil { model = SocialViewModel(container: container) }
            await model?.load()
        }
        .refreshable { await model?.load() }
        .sheet(isPresented: $finding) {
            if let model { FindFriendSheet(model: model) }
        }
    }

    /// Requests and invitations: what waits for an answer.
    @ViewBuilder
    private func asked(_ model: SocialViewModel) -> some View {
        if container.session.isEnabled("party_quests"), !model.invitations.isEmpty {
            SectionHeader(title: "You're invited")
            RowList(model.invitations) { party in partyRow(party) }
        }
        ForEach(model.requests.incoming) { request in
            VStack(alignment: .leading, spacing: 12) {
                InfoRow(icon: .forClass(request.user.characterClass?.rawValue ?? ""), title: request.user.displayName, detail: "Wants to be friends")
                HStack(spacing: 10) {
                    Button("Accept") { Task { await model.respond(request, accept: true) } }.buttonStyle(.inkPill)
                    Button("Decline") { Task { await model.respond(request, accept: false) } }.buttonStyle(.quiet)
                }
            }
            .card()
        }
    }

    private func partyRow(_ party: Party) -> some View {
        NavigationLink { PartyDetailView(partyId: party.id) } label: {
            InfoRow(icon: .cycling, title: party.othersLine(me: container.session.user?.id), detail: party.readyLine, chevron: true)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
    }

    /// "Found Stave Hill, yesterday", or who they are when nothing has happened.
    private func lately(_ friend: FriendSummary, _ model: SocialViewModel) -> String {
        if let event = model.feed.filter({ $0.user.id == friend.id }).max(by: { $0.createdAt < $1.createdAt }) {
            return "\(event.line), \(event.createdAt.formatted(.relative(presentation: .named)))"
        }
        var parts: [String] = []
        if let characterClass = friend.characterClass { parts.append(ClassStyle.name(characterClass)) }
        if let level = friend.overallLevel { parts.append("level \(level)") }
        return parts.isEmpty ? "Adventurer" : parts.joined(separator: ", ")
    }

    private var visibleToFriends: Binding<Bool> {
        Binding(
            get: { container.session.settings.defaultRideVisibility != .privateOnly },
            set: { visible in
                var settings = container.session.settings
                settings.defaultRideVisibility = visible ? .friends : .privateOnly
                Task { await container.session.update(settings: settings) }
            }
        )
    }
}

/// Finding people by name.
private struct FindFriendSheet: View {
    let model: SocialViewModel
    @State private var query = ""
    @FocusState private var typing: Bool

    var body: some View {
        InnerPage(title: "Find a friend", hint: .findFriend, detail: "Search by the name they go by here.", closes: true) {
            TextField("Their name", text: $query)
                .textFieldStyle(CreamFieldStyle())
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused($typing)
                .onChange(of: query) { _, text in Task { await model.search(text) } }
                .accessibilityIdentifier("friends.search")
            if model.found.isEmpty, query.trimmingCharacters(in: .whitespaces).count >= 2, !model.searching {
                Text("Nobody by that name yet.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
            }
            if !model.found.isEmpty {
                RowList(model.found) { person in
                    HStack(spacing: 8) {
                        InfoRow(icon: .forClass(person.characterClass?.rawValue ?? ""), title: person.displayName, detail: person.overallLevel.map { "Level \($0)" })
                        action(person)
                    }
                }
            }
            if !model.requests.outgoing.isEmpty {
                Text("\(model.requests.outgoing.count) \(model.requests.outgoing.count == 1 ? "request" : "requests") waiting for an answer.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            if let error = model.error { ErrorLine(text: error) }
        }
        .onAppear { typing = true }
    }

    @ViewBuilder
    private func action(_ person: FriendSummary) -> some View {
        switch model.standing(of: person) {
        case .friends:
            Text("Friends").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
        case .requestSent:
            Text("Asked").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
        case .requestReceived:
            Button("Accept") {
                Task {
                    if let request = model.requests.incoming.first(where: { $0.user.id == person.id }) { await model.respond(request, accept: true) }
                }
            }
            .buttonStyle(.inkPill)
        default:
            Button("Add") { Task { await model.sendRequest(userId: person.id) } }.buttonStyle(.inkPill)
        }
    }
}

extension FeedEvent {
    /// "Found Stave Hill", "Defeated a Bridge Ogre", "Finished First Light".
    var line: String {
        func word(_ key: String) -> String? { if case .string(let value)? = payload[key] { return value } else { return nil } }
        switch eventType {
        case .friendQuestCompleted: return "Finished \(word("questTitle") ?? "a quest")"
        case .friendDiscovery: return "Found \(word("name") ?? "a new place")"
        case .friendLevelUp:
            if case .number(let level)? = payload["to"] { return "Reached level \(Int(level))" }
            return "Reached a new level"
        case .friendNewRegion: return "Explored \(word("region") ?? "a new region")"
        default: return "Went out"
        }
    }
}

extension Party {
    var isOn: Bool { status == .forming || status == .ready || status == .active }

    /// Who you ride with: "Moss and Tarn".
    func othersLine(me: UUID?) -> String {
        let names = members.filter { $0.user.id != me && $0.status != "LEFT" }.map(\.user.displayName)
        return names.isEmpty ? "Your party" : names.formatted(.list(type: .and))
    }

    var readyLine: String {
        if status == .active { return "Under way" }
        let inIt = members.filter { $0.status != "LEFT" }
        return "\(inIt.filter { $0.status == "READY" || $0.role == "OWNER" }.count) of \(inIt.count) ready"
    }
}

/// A friend's page: exploration, no pace anywhere. One action, invite to a quest.
/// Where they are is never shown.
struct ProfileView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let userId: UUID
    @State private var profile: PublicProfile?
    @State private var loadingFailed = false
    /// They are gone, or have blocked this player: the server says the same for both.
    @State private var isGone = false
    @State private var reporting = false
    @State private var busy = false
    @State private var error: String?
    @State private var confirmingBlock = false
    @State private var confirmingRemoval = false
    @State private var showInvite = false

    var body: some View {
        InnerPage(title: profile?.displayName ?? "", hint: .player, detail: profile.map(line), corner: profile?.characterClass.map { .forClass($0.rawValue) }) {
            if let profile {
                StatStrip([.init(profile.overallLevel.map { "\($0)" } ?? "?", "Level"), .init("\(profile.discoveriesFound)", "Places"), .init("\(profile.questsCompleted)", "Quests")])
                if !profile.recentAdventures.isEmpty {
                    SectionHeader(title: "Recent journeys")
                    VStack(spacing: 0) {
                        ForEach(Array(profile.recentAdventures.enumerated()), id: \.element.rideId) { index, adventure in
                            if index > 0 || Skin.current != .tabletop { RowRule() }
                            journey(adventure)
                        }
                    }
                    .rowGroup()
                }
                if let error { ErrorLine(text: error) }
                HStack(spacing: 28) {
                    if profile.friendship != .blocked {
                        Button { confirmingBlock = true } label: { Text("Block").frame(minWidth: 44, minHeight: 44) }
                            .accessibilityIdentifier("profile.block")
                    }
                    Button { reporting = true } label: { Text("Report").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityIdentifier("profile.report")
                }
                .font(Theme.Typography.text(14, .semibold))
                .foregroundStyle(Theme.Colors.muted)
                .frame(maxWidth: .infinity)
            } else if isGone {
                Text("This player can't be found.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
            } else if loadingFailed {
                LoadFailed(what: "This page didn't load.") { await load() }
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        } actions: {
            if let profile { actionButton(profile) }
        }
        .task { await load() }
        .sheet(isPresented: $reporting) { ReportSheet(userId: userId, name: profile?.displayName ?? "this player") }
        .sheet(isPresented: $showInvite) { PartyInviteSheet(userId: userId) }
        .confirmationDialog("Block \(profile?.displayName ?? "this player")?", isPresented: $confirmingBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task {
                    do {
                        try await container.api.blockUser(userId: userId)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They can't find you, ask to be friends or see your journeys. They aren't told.")
        }
        .confirmationDialog("Remove \(profile?.displayName ?? "this friend")?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Remove friend", role: .destructive) {
                Task {
                    do {
                        try await container.api.removeFriend(userId: userId)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You stop seeing each other's journeys. They aren't told.")
        }
    }

    private func load() async {
        loadingFailed = false
        do { profile = try await container.api.profile(userId: userId) } catch {
            isGone = (error as? APIError)?.isNotFound == true
            if isGone { profile = nil }
            loadingFailed = profile == nil
        }
    }

    /// Wizard. “Stone Reader”
    private func line(_ profile: PublicProfile) -> String {
        let name = profile.characterClass.map(ClassStyle.name) ?? "Adventurer"
        return profile.title.map { "\(name). “\($0)”" } ?? "\(name)."
    }

    private func journey(_ adventure: AdventureSummaryPublic) -> some View {
        let f = UnitFormatter(units: container.session.units)
        return InfoRow(icon: adventure.questTitle == nil ? .road : .scroll, title: adventure.questTitle ?? LoreCopy.free(nil),
                       detail: "\(adventure.completedAt.formatted(.relative(presentation: .named)).capitalizedFirst), \(f.distance(meters: adventure.distanceMeters))")
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func actionButton(_ profile: PublicProfile) -> some View {
        switch profile.friendship {
        case .friends:
            if container.session.isEnabled("party_quests") {
                Button("Invite to a quest") { showInvite = true }.buttonStyle(.primary)
            }
            Button("Remove friend") { confirmingRemoval = true }.buttonStyle(.quiet).accessibilityIdentifier("profile.remove")
        case .none, .unknown:
            Button(busy ? "Sending…" : "Send a friend request") {
                busy = true
                Task {
                    do { _ = try await container.api.sendFriendRequest(userId: userId); await load() } catch { self.error = error.localizedDescription }
                    busy = false
                }
            }
            .buttonStyle(.primary)
            .disabled(busy)
        case .requestReceived:
            Button("Accept friend request") {
                Task {
                    error = nil
                    do {
                        if let request = try await container.api.friendRequests().incoming.first(where: { $0.user.id == userId }) {
                            _ = try await container.api.acceptFriendRequest(id: request.id)
                        }
                    } catch { self.error = error.localizedDescription }
                    await load()
                }
            }
            .buttonStyle(.primary)
        case .blocked:
            Button(busy ? "Unblocking…" : "Unblock") {
                busy = true
                error = nil
                Task {
                    do {
                        try await container.api.unblockUser(userId: userId)
                        await load()
                    } catch { self.error = error.localizedDescription }
                    busy = false
                }
            }
            .buttonStyle(.secondaryWide)
            .disabled(busy)
            .accessibilityIdentifier("profile.unblock")
        default:
            EmptyView()
        }
    }
}

/// Pick one of your accepted quests and form a party with this friend.
struct PartyInviteSheet: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let userId: UUID
    @State private var quests: [Quest] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHandle().frame(maxWidth: .infinity)
            Text("Invite to a quest").font(Theme.Typography.title).foregroundStyle(Theme.Colors.ink)
            if quests.isEmpty {
                Text("No quests to share yet. Find one on the Quests tab, then invite a friend.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(quests) { quest in
                        Button {
                            Task {
                                do {
                                    // A new quest is taken up first: a party rides one in hand.
                                    if quest.status == .available { _ = try await container.api.acceptQuest(id: quest.id) }
                                    _ = try await container.api.createParty(PartyCreate(questId: quest.id, memberIds: [userId]))
                                    dismiss()
                                } catch { self.error = error.localizedDescription }
                            }
                        } label: {
                            QuestCard(quest: quest, compact: true, units: container.session.units)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            if let error { ErrorLine(text: error) }
        }
        .padding(22)
        .presentationDetents([.medium, .large])
        .presentationBackground { PageGround() }
        .task {
            let origin = container.location.lastFix?.coordinate ?? SampleData.origin
            let accepted = (try? await container.api.quests(near: origin, status: .accepted, limit: 10, cursor: nil))?.items ?? []
            let active = (try? await container.api.quests(near: origin, status: .active, limit: 5, cursor: nil))?.items ?? []
            let new = (try? await container.api.quests(near: origin, status: .available, limit: 10, cursor: nil))?.items ?? []
            quests = (accepted + active + new).filter { $0.partyId == nil }
        }
    }
}

/// One party: who is in, where each of them stands, the quest, and what I can
/// do about it — which depends on whether I lead it and where it has got to.
///
/// FORMING: invitees answer, joined members mark ready, the leader can start
/// once someone is in or cancel. READY: everyone joined is ready; the leader
/// starts. ACTIVE: the ride is on; leaving is the only exit. The server owns
/// the transitions (`social/service.py`); this screen only offers the ones it
/// will accept.
struct PartyDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let partyId: UUID
    @State private var party: Party?
    @State private var quest: Quest?
    @State private var busy = false
    @State private var error: String?
    @State private var confirmingLeave = false

    private var me: UUID? { container.session.user?.id }
    private var mine: PartyMember? { party?.members.first { $0.user.id == me } }
    private var leading: Bool { party?.ownerId == me }

    var body: some View {
        InnerPage(title: party?.othersLine(me: me) ?? "Your party", hint: .party, detail: party.map { statusWord($0.status) }) {
            if let error { ErrorLine(text: error) }
            if let party {
                if let quest {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Quest").font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.value)
                        Text(quest.title).font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink).fixedSize(horizontal: false, vertical: true)
                        Text(quest.facts(units: container.session.units)).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                    .card()
                    .accessibilityElement(children: .combine)
                }
                RowList(party.members) { member in
                    let waiting = member.status == "INVITED" || member.status == "LEFT"
                    InfoRow(icon: .forClass(member.user.characterClass?.rawValue ?? ""), title: member.user.displayName,
                            detail: member.user.id == me ? "You" : member.role == "OWNER" ? "Leads the party" : waiting ? memberWord(member.status) : nil,
                            value: waiting ? nil : member.status == "READY" || member.role == "OWNER" ? "Ready" : "Not ready yet", dim: waiting)
                        .accessibilityElement(children: .combine)
                }
                Text(party.completionRule == .group ? "Everyone finishes together: the quest completes when the last of you does." : "Each of you finishes on your own journey.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
            } else if error == nil {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
        } actions: {
            if let party { actions(party) }
        }
        .confirmationDialog("Leave this party?", isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button(leading ? "Cancel the party" : "Leave", role: .destructive) { Task { await act { try await container.api.leaveParty(id: partyId) } } }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(leading ? "You lead it, so leaving ends it for everyone." : "The others carry on without you.")
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func actions(_ party: Party) -> some View {
        VStack(spacing: 6) {
            if mine?.status == "INVITED", party.status == .forming {
                Button("Join the party") { Task { await act { try await container.api.acceptPartyInvite(id: partyId) } } }.buttonStyle(.primary)
            } else if mine?.status == "JOINED", party.status == .forming {
                Button("I'm ready") { Task { await act { try await container.api.readyParty(id: partyId) } } }.buttonStyle(.primary)
            }
            if leading, party.status == .forming || party.status == .ready {
                let joined = party.members.filter { $0.status == "JOINED" || $0.status == "READY" }.count
                Button(party.status == .ready ? "Start journey" : "Start with \(joined) ready") {
                    Task { await act { try await container.api.startParty(id: partyId) } }
                }
                .buttonStyle(.primary)
                .disabled(joined < 1)
            }
            if party.status == .forming || party.status == .ready || party.status == .active {
                Button(leading ? "Cancel the party" : "Leave the party", role: .destructive) { confirmingLeave = true }.buttonStyle(.quiet)
            }
        }
        .disabled(busy)
    }

    private func act(_ call: () async throws -> Party) async {
        busy = true
        do { party = try await call(); error = nil } catch { self.error = error.localizedDescription }
        busy = false
    }

    private func load() async {
        do {
            party = try await container.api.party(id: partyId)
            if let questId = party?.questId { quest = try? await container.api.quest(id: questId) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func statusWord(_ status: PartyStatus) -> String {
        switch status {
        case .forming: return "Forming"
        case .ready: return "Ready"
        case .active: return "Under way"
        case .completed: return "Completed"
        case .cancelled: return "Cancelled"
        case .unknown: return "Party"
        }
    }

    private func memberWord(_ status: String) -> String {
        switch status {
        case "INVITED": return "Invited, not yet answered"
        case "JOINED": return "In, not yet ready"
        case "READY": return "Ready to go"
        case "LEFT": return "Left"
        default: return status.capitalized
        }
    }
}
