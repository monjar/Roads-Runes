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

    var body: some View {
        Form {
            FormSection("General") {
                Picker("Battery mode", selection: $settings.batteryMode) {
                    ForEach([BatteryMode.full, .balanced, .endurance], id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Picker("Map style", selection: $settings.mapStyle) {
                    ForEach([MapStyle.minimal, .cycling, .adventure, .detailed], id: \.self) { Text(MapStyleMenu.name(for: $0)).tag($0) }
                }
                Picker("Units", selection: $settings.units) {
                    Text("Metric").tag(Units.metric); Text("Imperial").tag(Units.imperial)
                }
            }
            FormSection("Sound on a journey") {
                Picker("Sound", selection: Binding(
                    get: { container.mapPreferences.rideSound },
                    set: { sound in
                        container.mapPreferences.rideSound = sound
                        container.rideAudio.preview(sound)
                    }
                )) {
                    ForEach(RideSound.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("settings.rideSound")
                Text("Chimes for chests, defeated creatures, new places and halfway; exploring new tiles plays a rising scale. The voice says the same in a few words and lowers your music while it speaks. Both play with the phone on silent.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
                // For the road test: hear a fight, and feel it on the Watch, before meeting one.
                Button("Hear a fight") {
                    container.rideAudio.playScriptedFight { beat in
                        container.watch.send(encounterBeat: WatchEncounterBeat(beat: beat, name: "Grey Stag"))
                    }
                }
                .disabled(container.mapPreferences.rideSound == .off)
                .accessibilityIdentifier("settings.hearAFight")
            }
            FormSection("Privacy") {
                Picker("New journeys are", selection: $settings.defaultRideVisibility) {
                    Text("Private").tag(RoadsAndRunesCore.Visibility.privateOnly)
                    Text("Friends").tag(RoadsAndRunesCore.Visibility.friends)
                    Text("Public").tag(RoadsAndRunesCore.Visibility.publicAll)
                }
                Text("Your live location, and where your journeys start and end, are never shown to anyone.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
            }
            FormSection("Strava") {
                Picker("Send to Strava", selection: $settings.stravaUploadMode) {
                    Text("Never").tag(StravaUploadMode.never); Text("Ask every time").tag(StravaUploadMode.ask); Text("Automatically").tag(StravaUploadMode.auto)
                }
            }
            FormSection("Reminders") {
                Toggle("Streak and bounty reminders", isOn: Binding(
                    get: { container.nudges.isEnabled },
                    set: { enabled in
                        container.nudges.isEnabled = enabled
                        if enabled { Task { await container.nudges.requestAuthorizationIfNeeded() } }
                    }
                ))
                Text("One in the evening if your streak is about to end, and one in the morning when the day's bounty is out. Nothing else, and nothing leaves your phone.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
            }
            FormSection("Character") {
                Button {
                    changingClass = true
                } label: {
                    HStack {
                        Text(LoreCopy.changeClass)
                        Spacer()
                        if let character = container.session.character {
                            Text(ClassStyle.name(character.characterClass)).foregroundStyle(Theme.Colors.textSecondary)
                        }
                    }
                }
                .accessibilityIdentifier("settings.changeClass")
                Text("Your level, XP, coins and places found stay. Your first change is free; after that it costs coins and you wait a day between changes.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
                Button("Start over", role: .destructive) { confirmingReset = true }
                    .themedDestructive()
                    .disabled(resetting)
                    .accessibilityIdentifier("settings.startOver")
                Text("Deletes your character, quests, XP and coins so you can choose a class again. Your journeys stay in the Journal.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
            }
            FormSection {
                Button("Save") { Task { await container.session.update(settings: settings); container.mapPreferences.apply(settings: settings) } }
                Button("Sign out", role: .destructive) { Task { await container.session.signOut() } }
                    .themedDestructive()
            }
            FormSection {
                Button("How to play") { showingHowToPlay = true }
                    .accessibilityIdentifier("settings.howToPlay")
            }
            FormSection("Account") {
                Link("Privacy policy", destination: Config.privacyPolicyURL)
                    .accessibilityIdentifier("settings.privacyPolicy")
                Link("Help and contact", destination: Config.supportURL)
                    .accessibilityIdentifier("settings.support")
                Button(deleting ? "Deleting…" : "Delete account", role: .destructive) { confirmingDeletion = true }
                    .themedDestructive()
                    .disabled(deleting || container.rideRecorder.isActive)
                    .accessibilityIdentifier("settings.deleteAccount")
                Text("Deletes your account and everything in it, journeys included. It can't be undone.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
                if let deletionError { ErrorLine(text: deletionError) }
            }
            FormSection("Credits") {
                // CC BY 3.0 asks for this: who drew the pictures, and where they are from.
                Text("Icons by \(Self.iconAuthors) from game-icons.net, under CC BY 3.0.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
                Link("game-icons.net", destination: URL(string: "https://game-icons.net")!)
                    .font(Theme.Typography.caption)
            }
        }
        .themedForm()
        .navigationTitle("Settings")
        .onAppear { settings = container.session.settings }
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
            Text("Your character, journeys, quests and friends will be deleted for good. Workouts saved to Health stay there, and so do journeys sent to Strava.")
        }
    }
}

struct IntegrationsView: View {
    @Environment(AppContainer.self) private var container
    @State private var strava: StravaStatus?
    @State private var error: String?
    @State private var authSession: ASWebAuthenticationSession?
    @State private var presenter = WebAuthPresenter()

    var body: some View {
        Form {
            FormSection("Health") {
                HStack {
                    Text("HealthKit")
                    Spacer()
                    Text(container.health.isAuthorized ? "Connected" : (container.health.isAvailable ? "Not connected" : "Unavailable")).foregroundStyle(Theme.Colors.textSecondary)
                }
                if !container.health.isAuthorized && container.health.isAvailable {
                    Button("Connect Health") { Task { await container.health.requestAuthorization() } }
                }
                Text("Journeys are saved as cycling, running or walking workouts with route and heart rate. The app works fully without Health.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
            }
            FormSection("Strava") {
                if let strava {
                    HStack { Text("Status"); Spacer(); Text(strava.connected ? (strava.athleteName ?? "Connected") : "Not connected").foregroundStyle(Theme.Colors.textSecondary) }
                    if strava.enabled == false {
                        Text("Strava isn't turned on for this server yet.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.textSecondary)
                    } else if strava.connected {
                        Button("Disconnect", role: .destructive) { Task { try? await container.api.disconnectStrava(); await load() } }
                            .themedDestructive()
                    } else {
                        Button("Connect Strava") { Task { await connect() } }
                    }
                } else { ProgressView() }
                if let error { Text(error).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.ember) }
            }
        }
        .themedForm()
        .navigationTitle("Integrations")
        .task { await load() }
        .onChange(of: container.pendingStravaCode) { _, code in
            guard let code else { return }
            container.pendingStravaCode = nil
            Task { strava = try? await container.api.stravaCallback(code: code) }
        }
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
