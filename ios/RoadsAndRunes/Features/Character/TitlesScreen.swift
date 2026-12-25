import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Every title there is (docs/ROADMAP.md, 0.6.2): the earned ones to choose from,
/// the rest with how they are earned. A title is worn as soon as it is earned until
/// one is chosen here; "Wear newest title" lets go of the choice.
struct TitlesScreen: View {
    @Environment(AppContainer.self) private var container
    @State private var titles: [TitleInfo] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var saving: String?
    /// The server has no titles to list (one from before 0.6.2).
    @State private var missing = false

    private var pinned: Bool { container.session.character?.titlePinned == true }

    var body: some View {
        InnerPage(title: "Titles and deeds", detail: "You wear your newest title until you choose one here.") {
            if missing {
                EmptyState(icon: .laurels, title: "Titles aren't here yet", message: "They arrive with the next server update.")
            } else if let error {
                ErrorLine(text: error)
            }
            if !titles.isEmpty {
                RowList(titles.filter(\.worn) + titles.filter { $0.earned && !$0.worn } + titles.filter { !$0.earned }) { row($0) }
            }
            if pinned {
                Button("Wear my newest title") { Task { await wear(nil) } }
                    .buttonStyle(.quiet)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("titles.newest")
            }
            if loaded, titles.isEmpty, !missing, error == nil {
                EmptyState(icon: .laurels, title: "No titles yet", message: "Finish your first journey to earn Passer-by.")
            }
            if container.session.character?.sheet?.inscribed != nil {
                SectionHeader(title: "Deeds")
                DeedsCard()
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func row(_ title: TitleInfo) -> some View {
        if title.earned {
            Button { Task { await wear(title.worn && pinned ? nil : title.slug) } } label: {
                InfoRow(icon: .laurels, title: title.name, detail: title.worn ? "You wear this one" : "Earned",
                        value: saving == title.slug ? "…" : title.worn ? "Worn" : "Wear")
            }
            .buttonStyle(.pressable)
            .disabled(saving != nil)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("title.\(title.slug)")
        } else {
            InfoRow(icon: .hourglass, title: title.name, detail: title.how, dim: true).accessibilityElement(children: .combine)
        }
    }

    private func load() async {
        do {
            titles = try await container.api.titles()
            error = nil
        } catch let failure as APIError where failure.isNotFound {
            missing = true
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func wear(_ slug: String?) async {
        saving = slug ?? "newest"
        defer { saving = nil }
        do {
            _ = try await container.api.wearTitle(slug: slug)
            await container.session.refreshCharacter()
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
