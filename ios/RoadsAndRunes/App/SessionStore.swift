import AuthenticationServices
import Foundation
import Observation
import RoadsAndRunesCore

/// Authentication + current user/character state.
@MainActor
@Observable
final class SessionStore {
    enum State: Equatable {
        case loading
        case signedOut
        case needsCharacter
        case ready
    }

    private(set) var state: State = .loading
    private(set) var user: User?
    private(set) var character: Character?
    /// The riding profile, kept for its default activity: the World and the planner
    /// need to know how this player moves before they have asked for anything.
    private(set) var riderProfile: RiderProfile?
    private(set) var config: AppConfig?
    /// What you carry (0.7.2): nil until asked, and on a server without it.
    private(set) var inventory: InventoryState?
    /// What the levels already reached gave, paid on the first look after 0.7.2:
    /// shown once ("Rewards for the levels you've reached"), then cleared.
    var levelRewardsToShow: [LevelReward] = []
    var lastError: String?
    /// From creating a character until the rider has set up a bike and answered
    /// the location prompt (spec §96 steps 4–5); the tabs wait until then.
    private(set) var isOnboarding = false
    /// The server is being asked who this is: the buttons wait, and say so.
    private(set) var isSigningIn = false
    /// Called each time somebody signs in, after their character is known.
    @ObservationIgnored var onSignedIn: (() async -> Void)?
    /// This character replaces one: its rider's settings are their own already.
    private var startedOver = false

    private let api: any RoadsAndRunesAPI
    private let memory: SessionMemory
    /// What is shown is what was remembered: the server has not answered since the app opened.
    private(set) var isRemembered = false
    private var isAsking = false

    init(api: any RoadsAndRunesAPI, memory: SessionMemory = SessionMemory(url: nil)) {
        self.api = api
        self.memory = memory
    }

    /// Opens as whoever was signed in last, before the server is asked. A ride can be
    /// started where there is no signal.
    func openRemembered() {
        guard state == .loading, let saved = memory.load() else { return }
        user = saved.user
        character = saved.character
        riderProfile = saved.riderProfile
        config = saved.config
        isRemembered = true
        state = .ready
    }

    /// The server can be reached again.
    func refreshIfRemembered() async {
        if isRemembered { await bootstrap() }
    }

    private func remember() {
        guard state == .ready, let user, let character else { return }
        memory.save(SavedSession(user: user, character: character, riderProfile: riderProfile, config: config))
    }

    var settings: UserSettings { user?.settings ?? UserSettings() }
    var units: Units { settings.units == .unknown ? .metric : settings.units }
    var featureFlags: [String: Bool] { config?.featureFlags ?? [:] }

    func isEnabled(_ flag: String) -> Bool { featureFlags[flag] ?? false }

    /// How this player usually moves; a ride until they say otherwise.
    var defaultActivity: Activity {
        let activity = riderProfile?.defaultActivity ?? .ride
        return activity == .unknown ? .ride : activity
    }

    @discardableResult
    func setDefaultActivity(_ activity: Activity) async -> Bool {
        var profile = (try? await api.riderProfile()) ?? riderProfile ?? RiderProfile()
        profile.defaultActivity = activity
        do {
            riderProfile = try await api.updateRiderProfile(profile)
            lastError = nil
            remember()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// How far a usual ride goes, in kilometres: what the first quests are measured against (0.16.0).
    func setUsualDistance(km: Double) async -> Bool {
        var profile = (try? await api.riderProfile()) ?? riderProfile ?? RiderProfile()
        profile.comfortableDistanceKm = km
        do {
            riderProfile = try await api.updateRiderProfile(profile)
            lastError = nil
            remember()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func update(riderProfile: RiderProfile) {
        self.riderProfile = riderProfile
        remember()
    }

    func bootstrap() async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        do {
            let me = try await api.me()
            user = me
            config = (try? await api.config()) ?? config
            await refreshCharacter()
        } catch let error as APIError {
            if case .unauthenticated = error {
                forget()
            } else {
                lastError = error.localizedDescription
                state = user == nil ? .signedOut : state
            }
        } catch {
            state = user == nil ? .signedOut : state
        }
    }

    func refreshCharacter() async {
        do {
            character = try await api.character()
            riderProfile = (try? await api.riderProfile()) ?? riderProfile
            state = .ready
            isRemembered = false
            remember()
        } catch let error as APIError {
            if case .server(let code, _, _) = error, code == "NO_CHARACTER" || code == "NOT_FOUND" {
                character = nil
                memory.clear()
                state = .needsCharacter
            } else if case .unauthenticated = error {
                forget()
            } else {
                // Not "make a character": they may well have one, and it could not be asked.
                lastError = error.localizedDescription
                state = character == nil ? .signedOut : .ready
            }
        } catch {
            state = character == nil ? .signedOut : .ready
        }
    }

    func signInWithApple(result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            // Closing Apple's sheet is an answer, not a fault.
            lastError = Self.appleSignInMessage(for: error)
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                lastError = "Sign in with Apple didn't finish. Try again."
                return
            }
            let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            let name = AppleFullName(givenName: credential.fullName?.givenName, familyName: credential.fullName?.familyName)
            await complete(sign: { try await self.api.signInWithApple(AppleSignInRequest(identityToken: token, authorizationCode: code, fullName: name)) })
        }
    }

    /// ASAuthorizationError reads as "The operation couldn't be completed. (…error 1000.)";
    /// say what actually happened instead.
    static func appleSignInMessage(for error: Error) -> String? {
        switch (error as? ASAuthorizationError)?.code {
        case .canceled: return nil
        default:
            return "Sign in with Apple didn't work. Check you're signed in to your Apple Account in Settings, then try again."
        }
    }

    func devSignIn(subject: String, displayName: String) async {
        await complete(sign: { try await self.api.devSignIn(DevSignInRequest(subject: subject, displayName: displayName)) })
    }

    private func complete(sign: () async throws -> TokenResponse) async {
        guard !isSigningIn else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        lastError = nil
        do {
            let response = try await sign()
            user = response.user
            config = (try? await api.config()) ?? config
            await refreshCharacter()
            await onSignedIn?()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func createCharacter(name: String, characterClass: CharacterClass) async -> Bool {
        do {
            character = try await api.createCharacter(CharacterCreate(name: name, characterClass: characterClass))
            lastError = nil
            user = (try? await api.me()) ?? user
            isOnboarding = true
            state = .ready
            remember()
            await followRegion()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Miles where the phone's region measures roads in miles, for a rider who has never chosen.
    static func units(for system: Locale.MeasurementSystem) -> Units {
        system == .metric ? .metric : .imperial
    }

    /// A new rider: an account made in the last day, whose first character this is.
    static func isNewRider(_ user: User, startedOver: Bool, now: Date = Date()) -> Bool {
        !startedOver && now.timeIntervalSince(user.createdAt) < 86_400
    }

    private func followRegion(system: Locale.MeasurementSystem = Locale.current.measurementSystem) async {
        guard let user, Self.isNewRider(user, startedOver: startedOver) else { return }
        let regional = Self.units(for: system)
        guard regional != units else { return }
        var settings = settings
        settings.units = regional
        // Not worth stopping anybody for: Settings has it.
        guard let changed = try? await api.updateMe(UserUpdate(settings: settings)) else { return }
        self.user = changed
        remember()
    }

    func finishOnboarding() {
        isOnboarding = false
    }

    /// False, and `lastError` says why, when the server did not take them.
    @discardableResult
    func update(settings: UserSettings) async -> Bool {
        do {
            user = try await api.updateMe(UserUpdate(settings: settings))
            lastError = nil
            remember()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func updateCharacter(_ character: Character) {
        self.character = character
        remember()
    }

    /// Asks for the bag again. The first answer after 0.7.2 says what the levels
    /// already reached gave; a brand-new character's first level is not worth a sheet.
    func refreshInventory() async {
        guard let fresh = try? await api.inventory() else { return }
        take(inventory: fresh)
    }

    /// The bag as the server now has it, from any answer that carries it.
    func take(inventory fresh: InventoryState) {
        var kept = fresh
        if let paid = fresh.levelRewardsPaid, !paid.isEmpty, (character?.overallLevel ?? 1) > 1 {
            levelRewardsToShow = paid
        }
        kept.levelRewardsPaid = nil
        inventory = kept
    }

    /// Switches class, keeping level, XP, coins and discoveries. Returns the server's
    /// reason when it refuses (a cooldown, an empty purse), nil on success.
    func changeClass(to characterClass: CharacterClass) async -> String? {
        do {
            character = try await api.changeClass(CharacterClassChange(characterClass: characterClass))
            remember()
            return nil
        } catch let error as APIError {
            if case .server(_, let message, _) = error { return message }
            return error.localizedDescription
        } catch {
            return error.localizedDescription
        }
    }

    /// Starts the character over. The rides stay; the character, quests, XP and
    /// coins go, and onboarding asks for a class again.
    func resetCharacter() async -> Bool {
        do {
            try await api.resetCharacter()
            character = nil
            inventory = nil
            user = (try? await api.me()) ?? user
            isOnboarding = false
            startedOver = true
            state = .needsCharacter
            memory.clear()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func signOut() async {
        try? await api.logout()
        forget()
    }

    /// The account and everything in it, for good. False, and still signed in, when it did not go.
    func deleteAccount() async -> Bool {
        do {
            try await api.deleteAccount()
            forget()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func forget() {
        memory.clear()
        user = nil
        character = nil
        riderProfile = nil
        inventory = nil
        levelRewardsToShow = []
        isOnboarding = false
        isRemembered = false
        startedOver = false
        state = .signedOut
    }
}
