import AuthenticationServices
import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

struct SettingsView: View {
    /// Everyone whose icons the game draws, for the credits.
    static let iconAuthors: String = {
        let names = Array(Set(GameIcon.allCases.map(\.author))).sorted()
        return names.dropLast().joined(separator: ", ") + (names.count > 1 ? " and " : "") + (names.last ?? "")
    }()

    @Environment(AppContainer.self) private var container
    @State private var settings = UserSettings()
    @State private var showingHowToPlay = false
    @State private var changingClass = false
    @State private var confirmingReset = false
    @State private var resetting = false
    @State private var confirmingDeletion = false
    @State private var deleting = false
    @State private var deletionError: String?
    @State private var confirmingSignOut = false
    @State private var signingOut = false
    @State private var settingsError: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                PageTitle(title: "Settings", hint: .settings)
                choices
                if let settingsError { ErrorLine(text: settingsError) }
                reminders
                if SkinStore.isOffered { SkinSection() }
                more
                Button { confirmingSignOut = true } label: { Text(signingOut ? "Signing out…" : "Sign out").frame(maxWidth: .infinity) }
                    .buttonStyle(.secondaryWide)
                    .disabled(signingOut || container.rideRecorder.isActive)
                    .accessibilityIdentifier("settings.signOut")
                Button { confirmingDeletion = true } label: { Text(deleting ? "Deleting…" : "Delete my account").frame(maxWidth: .infinity) }
                    .buttonStyle(.quiet)
                    .disabled(deleting || container.rideRecorder.isActive)
                    .accessibilityIdentifier("settings.deleteAccount")
                if let deletionError { ErrorLine(text: deletionError) }
                credits
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .pageGround()
        .statusBarBacking()
        .pushedPage()
        .onAppear { settings = container.session.settings }
        // Kept as it is chosen: there is no Save to forget.
        .onChange(of: settings) { old, new in
            guard new != container.session.settings else { return }
            container.mapPreferences.apply(settings: new)
            Task {
                settingsError = nil
                guard await !container.session.update(settings: new), settings == new else { return }
                // Not kept: the page goes back to what is, and says so.
                settingsError = "That wasn't saved. Check your signal, then try again."
                settings = container.session.settings
                container.mapPreferences.apply(settings: settings)
            }
        }
        .sheet(isPresented: $changingClass) { ClassChangeSheet() }
        .fullScreenCover(isPresented: $showingHowToPlay) { PrologueView(finish: "Close") { showingHowToPlay = false } }
        .confirmationDialog("Start over?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Delete my character and start over", role: .destructive) {
                resetting = true
                Task {
                    _ = await container.session.resetCharacter()
                    resetting = false
                }
            }
            Button("Keep character", role: .cancel) {}
        } message: {
            Text("Your character, quests, XP and coins will be deleted. Your journeys stay in the Journal.")
        }
        .confirmationDialog("Sign out?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                signingOut = true
                Task {
                    await container.signOut()
                    signingOut = false
                }
            }
            Button("Stay signed in", role: .cancel) {}
        } message: {
            Text(Self.signOutMessage(unsent: container.sync.unsentRides))
        }
        .confirmationDialog("Delete your account?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
            Button("Delete my account", role: .destructive) {
                deleting = true
                deletionError = nil
                Task {
                    if await !container.deleteAccount() { deletionError = container.session.lastError }
                    deleting = false
                }
            }
            Button("Keep account", role: .cancel) {}
        } message: {
            Text("Your character, journeys, quests and friends will be deleted for good. Workouts saved to Health stay there\(container.session.isEnabled(FeatureFlag.strava) ? ", and so do journeys sent to Strava" : "").")
        }
    }

    /// What signing out does to rides the server does not have yet.
    static func signOutMessage(unsent: Int) -> String {
        guard unsent > 0 else { return "Your character and journeys are kept for when you sign in again." }
        let journeys = unsent == 1 ? "One journey hasn't" : "\(RewardCopy.spelled(unsent).capitalized) journeys haven't"
        let them = unsent == 1 ? "It stays" : "They stay"
        return "\(journeys) been sent yet. \(them) on this phone until you sign in here again."
    }

    private var choices: some View {
        VStack(spacing: 0) {
            Group {
                if Skin.current != .tabletop { RowRule() }
                ChoiceRow(title: "Units", options: [(.metric, "Kilometres"), (.imperial, "Miles")], selection: $settings.units)
                RowRule()
                ChoiceRow(title: "Sound on a ride", options: RideSound.allCases.map { ($0, $0.title) }, selection: Binding(
                    get: { container.mapPreferences.rideSound },
                    set: { sound in
                        container.mapPreferences.rideSound = sound
                        container.rideAudio.preview(sound)
                    }
                ))
                .accessibilityIdentifier("settings.rideSound")
                RowRule()
                ChoiceRow(title: "New journeys are", options: [(RoadsAndRunesCore.Visibility.privateOnly, "Private"), (.friends, "For friends"), (.publicAll, "Public")],
                          selection: $settings.defaultRideVisibility)
                RowRule()
                ChoiceRow(title: "Map", options: [MapStyle.minimal, .cycling, .adventure, .detailed].map { ($0, MapStyleMenu.name(for: $0)) }, selection: $settings.mapStyle)
                RowRule()
                ChoiceRow(title: "Battery", options: [BatteryMode.full, .balanced, .endurance].map { ($0, $0.rawValue.capitalized) }, selection: $settings.batteryMode)
            }
            Group {
                RowRule()
                Button { changingClass = true } label: {
                    InfoRow(title: "Class", value: container.session.character.map { ClassStyle.name($0.characterClass) }, chevron: true)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("settings.changeClass")
                RowRule()
                NavigationLink { IntegrationsView() } label: { InfoRow(title: IntegrationsView.title(strava: container.session.isEnabled(FeatureFlag.strava)), chevron: true) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("settings.integrations")
                RowRule()
                Button { showingHowToPlay = true } label: { InfoRow(title: "How to play", chevron: true) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("settings.howToPlay")
            }
        }
        .rowGroup()
    }

    private var reminders: some View {
        Toggle(isOn: Binding(
            get: { container.nudges.isEnabled },
            set: { enabled in
                container.nudges.isEnabled = enabled
                if enabled { Task { await container.nudges.requestAuthorizationIfNeeded() } }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Reminders").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                Text("When your streak is about to end, and when the day's bounty is out.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
        }
        .tint(Theme.Colors.sage)
        .card()
        .accessibilityIdentifier("settings.reminders")
    }

    /// The things asked for once in a while.
    private var more: some View {
        VStack(spacing: 0) {
            if Skin.current != .tabletop { RowRule() }
            // For the road test: hear a fight, and feel it on the Watch, before meeting one.
            Button {
                container.rideAudio.playScriptedFight { beat in
                    container.watch.send(encounterBeat: WatchEncounterBeat(beat: beat, name: "Grey Stag"))
                }
            } label: { InfoRow(title: "Hear a fight", detail: "What a ride sounds like when a creature is near.") }
                .buttonStyle(.pressable)
                .disabled(container.mapPreferences.rideSound == .off)
                .accessibilityIdentifier("settings.hearAFight")
            RowRule()
            Link(destination: Config.privacyPolicyURL) { InfoRow(title: "Privacy policy", detail: "Your live location, and where your journeys start and end, are never shown to anyone.", chevron: true) }
                .accessibilityIdentifier("settings.privacyPolicy")
            RowRule()
            Link(destination: Config.supportURL) { InfoRow(title: "Help and contact", chevron: true) }
                .accessibilityIdentifier("settings.support")
            RowRule()
            Button { confirmingReset = true } label: { InfoRow(title: "Start over", detail: "Choose a class again. Your journeys stay in the Journal.", chevron: true) }
                .buttonStyle(.pressable)
                .disabled(resetting)
                .accessibilityIdentifier("settings.startOver")
        }
        .rowGroup()
    }

    /// CC BY 3.0 asks for this: who drew the pictures, and where they are from.
    private var credits: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Icons by \(Self.iconAuthors), under CC BY 3.0.")
            Link("game-icons.net", destination: URL(string: "https://game-icons.net")!).underline()
        }
        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
        .padding(.top, 8)
    }
}

/// Which design the app wears (0.14.0): for testers, in development and TestFlight builds only.
/// It changes at once and is remembered; nothing about the character changes with it.
struct SkinSection: View {
    @State private var store = SkinStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "App look", subtitle: "For testers")
            VStack(spacing: 0) {
                ForEach(Skin.allCases) { skin in
                    if skin != .today || Skin.current != .tabletop { RowRule() }
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { store.skin = skin }
                    } label: { row(skin) }
                        .buttonStyle(.pressable)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(store.skin == skin ? .isSelected : [])
                        .accessibilityIdentifier("settings.skin.\(skin.rawValue)")
                }
                if store.skin == .lanternlight {
                    RowRule()
                    ChoiceRow(title: "Time of day", options: LanternHours.allCases.map { ($0, $0.title) }, selection: $store.lanternHours)
                        .accessibilityIdentifier("settings.lanternHours")
                }
            }
            .rowGroup()
            Text("Four looks for the same app, and your Watch wears the one you pick. Try each on a ride and say which you like.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
        }
    }

    private func row(_ skin: Skin) -> some View {
        HStack(spacing: 14) {
            SkinSwatch(skin: skin)
            VStack(alignment: .leading, spacing: 2) {
                Text(skin.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                Text(skin.line).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            Spacer(minLength: 0)
            if store.skin == skin {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.Colors.value)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// A skin in little: its page, its card and its main button.
struct SkinSwatch: View {
    let skin: Skin

    var body: some View {
        let (page, card, button): (UInt32, UInt32, UInt32) = switch skin {
        case .today: (0xF5EAD8, 0xEBDDC5, 0xA8521F)
        case .lanternlight: (0x17112E, 0x2A2145, 0xFFB454)
        case .tabletop: (0x2B63B8, 0xFFFFFF, 0xFFC93C)
        case .clear: (0xFFFFFF, 0x15181A, 0xD81E5B)
        }
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: page))
            .overlay {
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: card)).frame(height: 14)
                    RoundedRectangle(cornerRadius: skin == .today ? 4 : 2).fill(Color(hex: button)).frame(height: 8)
                }
                .padding(7)
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.Colors.line, lineWidth: 1))
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
    }
}

struct IntegrationsView: View {
    @Environment(AppContainer.self) private var container
    @State private var strava: StravaStatus?
    @State private var error: String?
    @State private var authSession: ASWebAuthenticationSession?
    @State private var presenter = WebAuthPresenter()

    var body: some View {
        InnerPage(title: Self.title(strava: hasStrava), hint: .integrations) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Apple Health").font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
                Text("Journeys are saved as workouts with their route. Your heart rate is read during a journey and sent to our server with it, for your Journal and for fights won by effort. The app works without it too.")
                    .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted).fixedSize(horizontal: false, vertical: true)
                if container.health.isAuthorized {
                    InfoRow(title: "Save to Health", value: "On")
                } else if container.health.isAvailable {
                    Button("Connect Health") { Task { await container.health.requestAuthorization() } }.buttonStyle(.secondaryWide)
                } else {
                    InfoRow(title: "Save to Health", value: "Not on this device")
                }
            }
            .card()
            if hasStrava { stravaCard }
        }
        .task { if hasStrava { await load() } }
        .onChange(of: container.pendingStravaCode) { _, code in
            guard let code else { return }
            container.pendingStravaCode = nil
            Task { strava = try? await container.api.stravaCallback(code: code) }
        }
    }

    static func title(strava: Bool) -> String { strava ? "Health & Strava" : "Apple Health" }

    /// Nothing about Strava is shown until the server has it.
    private var hasStrava: Bool { container.session.isEnabled(FeatureFlag.strava) }

    private var stravaCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Strava").font(Theme.Typography.heading).foregroundStyle(Theme.Colors.ink)
            Text("Send finished journeys, if you want to.")
                .font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
            if let strava {
                if strava.connected {
                    InfoRow(title: "Connected", value: strava.athleteName)
                    RowRule()
                    ChoiceRow(title: "Send journeys", options: [(.never, "Never"), (.ask, "Ask every time"), (.auto, "Automatically")], selection: Binding(
                        get: { container.session.settings.stravaUploadMode },
                        set: { mode in
                            var settings = container.session.settings
                            settings.stravaUploadMode = mode
                            Task { await container.session.update(settings: settings) }
                        }
                    ))
                    Button("Disconnect", role: .destructive) { Task { try? await container.api.disconnectStrava(); await load() } }
                        .buttonStyle(.quiet).frame(maxWidth: .infinity)
                } else {
                    Button("Connect Strava") { Task { await connect() } }.buttonStyle(.secondaryWide)
                }
            } else if error == nil { ProgressView().tint(Theme.Colors.terracotta) }
            if let error { ErrorLine(text: error) }
        }
        .card()
    }

    private func load() async {
        do { strava = try await container.api.stravaStatus() } catch { self.error = error.localizedDescription }
    }

    private func connect() async {
        do {
            let response = try await container.api.stravaAuthorize()
            guard let url = URL(string: response.url) else { return }
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "roadsandrunes") { callback, _ in
                guard let callback else { return }
                Task { @MainActor in container.handle(url: callback) }
            }
            session.presentationContextProvider = presenter
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            session.start()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

final class WebAuthPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
