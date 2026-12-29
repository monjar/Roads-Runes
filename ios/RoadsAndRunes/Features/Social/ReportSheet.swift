import RoadsAndRunesCore
import SwiftUI

/// Telling us about a player: why, and anything worth adding.
struct ReportSheet: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let userId: UUID
    let name: String
    @State private var reason: ReportReason?
    @State private var note = ""
    @State private var sending = false
    @State private var sent = false
    @State private var error: String?

    var body: some View {
        if sent {
            InnerPage(title: "Report sent", hint: nil, detail: "Thank you. We'll look at it. \(name) isn't told.", closes: true) {
                Text("You can block them too, so they can't find you or see your journeys.")
                    .font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } actions: {
                Button("Done") { dismiss() }.buttonStyle(.primary).accessibilityIdentifier("report.done")
            }
        } else {
            InnerPage(title: "Report \(name)", hint: .report, detail: "What's wrong?", closes: true) {
                RowList(ReportReason.allCases.map(Choice.init)) { choice in
                    Button { reason = choice.reason } label: {
                        HStack {
                            InfoRow(title: choice.reason.label)
                            Image(systemName: reason == choice.reason ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(reason == choice.reason ? Theme.Colors.sageDeep : Theme.Colors.muted)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(reason == choice.reason ? .isSelected : [])
                    .accessibilityIdentifier("report.\(choice.reason.rawValue.lowercased())")
                }
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Anything else? (optional)", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                        .font(Theme.Typography.text(16))
                        .foregroundStyle(Theme.Colors.ink)
                        .padding(14)
                        .panel(radius: Theme.Radius.tile)
                        .onChange(of: note) { _, text in
                            if text.count > PlayerReport.noteLimit { note = String(text.prefix(PlayerReport.noteLimit)) }
                        }
                        .accessibilityIdentifier("report.note")
                    if note.count > PlayerReport.noteLimit - 100 {
                        Text("\(PlayerReport.noteLimit - note.count) letters left").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                }
            } actions: {
                if let error { ErrorLine(text: error) }
                Button(sending ? "Sending…" : "Send report") { send() }
                    .buttonStyle(.primary)
                    .disabled(reason == nil || sending)
                    .accessibilityIdentifier("report.send")
            }
        }
    }

    private struct Choice: Identifiable {
        let reason: ReportReason
        var id: String { reason.rawValue }
    }

    private func send() {
        guard let reason else { return }
        sending = true
        error = nil
        Task {
            do {
                try await container.api.report(userId: userId, PlayerReport(reason: reason, note: note))
                sent = true
            } catch {
                // The server's own words when it answered: a day has room for so many reports.
                self.error = (error as? APIError)?.errorCode == nil ? "The report wasn't sent. Check your signal, then try again." : error.localizedDescription
            }
            sending = false
        }
    }
}

/// People this player has blocked, and the way back.
struct BlockedPeopleView: View {
    @Environment(AppContainer.self) private var container
    @State private var people: [FriendSummary]?
    @State private var failed = false
    @State private var busy: UUID?
    @State private var error: String?

    var body: some View {
        InnerPage(title: "Blocked people", hint: .blocked, detail: "They can't find you, ask to be friends or see your journeys.") {
            if let people, !people.isEmpty {
                RowList(people) { person in
                    HStack(spacing: 8) {
                        InfoRow(icon: .forClass(person.characterClass?.rawValue ?? ""), title: person.displayName)
                        Button("Unblock") { unblock(person) }
                            .buttonStyle(.surfacePill).disabled(busy != nil)
                            .accessibilityLabel("Unblock \(person.displayName)")
                            .accessibilityIdentifier("blocked.unblock")
                    }
                }
            } else if people != nil {
                Text("Nobody is blocked.").font(Theme.Typography.body).foregroundStyle(Theme.Colors.muted)
            } else if failed {
                LoadFailed(what: "The list didn't load.") { await load() }
            } else {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity)
            }
            if let error { ErrorLine(text: error) }
        }
        .task { await load() }
    }

    private func load() async {
        failed = false
        do { people = try await container.api.blockedUsers() } catch { failed = people == nil }
    }

    private func unblock(_ person: FriendSummary) {
        busy = person.id
        error = nil
        Task {
            do {
                try await container.api.unblockUser(userId: person.id)
                people?.removeAll { $0.id == person.id }
            } catch {
                self.error = "That didn't work. Check your signal, then try again."
            }
            busy = nil
        }
    }
}
