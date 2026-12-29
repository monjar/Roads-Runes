import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// "Leave a letter": a line to your future self, left where you are (at a
/// standstill on a ride) or at a place on the map (0.7.3). It is never sent to
/// anyone, and comes back only if you pass within 60 m a season or more later.
struct LetterSheet: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let coordinate: Coordinate
    /// The place's name, when it was left from a place card.
    var placeName: String?
    var onLeft: (Letter) -> Void = { _ in }
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var writing: Bool

    private var count: Int { text.trimmingCharacters(in: .whitespacesAndNewlines).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Eyebrow(text: placeName.map { "A letter at \($0)" } ?? "A letter here", color: Theme.Colors.terracottaDeep)
                Spacer()
                IconCircleButton(symbol: "xmark", background: Theme.Colors.surface, size: 34) { dismiss() }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("letter.close")
            }
            Text("Leave a letter").font(Theme.Typography.voice(26, relativeTo: .title)).foregroundStyle(Theme.Colors.ink)
            Text("A note to your future self. Pass here again a season or more from now and Journey's end will show it to you. No one else ever sees it.")
                .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            TextField("What's worth remembering here?", text: $text, axis: .vertical)
                .font(Theme.Typography.text(17))
                .foregroundStyle(Theme.Colors.ink)
                .lineLimit(3...6)
                .focused($writing)
                .padding(14)
                .panel(radius: Theme.Radius.tile)
                .onChange(of: text) { _, new in
                    if new.count > LetterRules.maxLength { text = String(new.prefix(LetterRules.maxLength)) }
                }
                .accessibilityIdentifier("letter.text")
            HStack {
                if let error { ErrorLine(text: error) }
                Spacer()
                Text("\(count) / \(LetterRules.maxLength)")
                    .font(Theme.Typography.caption.monospacedDigit())
                    .foregroundStyle(count > LetterRules.maxLength ? Theme.Colors.terracottaDeep : Theme.Colors.muted)
                    .accessibilityIdentifier("letter.count")
            }
            Spacer(minLength: 0)
            Button {
                Task { await send() }
            } label: {
                ZStack {
                    Text("Leave a letter").opacity(sending ? 0 : 1)
                    if sending { ProgressView().tint(Theme.Colors.onPrimary) }
                }
            }
            .buttonStyle(.primary)
            .disabled(sending || LetterRules.cleaned(text) == nil)
            .accessibilityIdentifier("letter.send")
        }
        .padding(22)
        .pageGround()
        .onAppear {
            text = LetterDraft.shared.text
            writing = true
        }
        // A swipe closes the sheet and used to take the words with it: they are here next time.
        .onChange(of: text) { _, words in LetterDraft.shared.text = words }
    }

    private func send() async {
        guard let cleaned = LetterRules.cleaned(text) else { return }
        sending = true
        defer { sending = false }
        do {
            let letter = try await container.api.writeLetter(LetterCreate(at: coordinate, text: cleaned))
            text = ""
            LetterDraft.shared.text = ""
            onLeft(letter)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What was being written when the sheet was closed: kept on this phone until it is sent,
/// the app is closed or its rider signs out.
@MainActor
final class LetterDraft {
    static let shared = LetterDraft()
    var text = ""
}

/// The letters you have left, newest first: what, where, when, and when one was
/// found again. In the Journal.
struct LettersView: View {
    @Environment(AppContainer.self) private var container
    @State private var letters: [Letter] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var writing: Spot?

    private struct Spot: Identifiable {
        let id = UUID()
        let coordinate: Coordinate
    }

    var body: some View {
        InnerPage(title: "Your letters", hint: .letters, detail: "Notes to yourself. Pass the same place a season later and one comes back.") {
            if let error { ErrorLine(text: error) }
            if loaded, letters.isEmpty, error == nil {
                EmptyState(icon: .quillInk, title: "No letters yet",
                           message: "Leave one here, at a stop on a journey, or from a place on the map.")
                    .accessibilityIdentifier("letters.empty")
            }
            ForEach(letters) { letter in
                LetterRow(letter: letter)
                    .contextMenu {
                        Button(role: .destructive) { Task { await delete(letter) } } label: { Label("Delete letter", systemImage: "trash") }
                    }
            }
            if !loaded { ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity) }
        } actions: {
            Button("Leave a letter") { writing = container.location.lastFix.map { Spot(coordinate: $0.coordinate) } }
                .buttonStyle(.primary)
                .disabled(container.location.lastFix == nil)
                .accessibilityIdentifier("letters.leave")
        }
        .sheet(item: $writing) { spot in LetterSheet(coordinate: spot.coordinate) { _ in Task { await load() } } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            letters = try await container.api.letters().sorted { $0.writtenAt > $1.writtenAt }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func delete(_ letter: Letter) async {
        do {
            try await container.api.deleteLetter(id: letter.id)
            letters.removeAll { $0.id == letter.id }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct LetterRow: View {
    let letter: Letter

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: letter.placeName.flatMap { $0.isEmpty ? nil : $0 } ?? "Where you stopped", color: Theme.Colors.value)
            Text("\u{201C}\(letter.text)\u{201D}")
                .font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Written \(letter.writtenAt.formatted(date: .long, time: .omitted)).")
                .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
            if let shown = letter.shownAt {
                Text("It came back on \(shown.formatted(date: .long, time: .omitted)).")
                    .font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.sageDeep)
                    .accessibilityIdentifier("letter.shown")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("letterRow")
    }
}

/// Journey's end: letters written here a season or more ago, found again.
struct FoundLettersSection: View {
    let letters: [FoundLetter]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(letters.enumerated()), id: \.offset) { _, letter in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        MarkView(.icon(.quillInk, spot: .terracotta)).frame(width: 18, height: 18)
                        Text(letter.shownLine()).font(Theme.Typography.captionStrong).foregroundStyle(Theme.Colors.terracottaDeep)
                    }
                    Text("\u{201C}\(letter.text)\u{201D}")
                        .font(Theme.Typography.text(15)).italic().foregroundStyle(Theme.Colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let place = letter.placeName, !place.isEmpty {
                        Text("At \(place)").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("summary.letters")
    }
}
