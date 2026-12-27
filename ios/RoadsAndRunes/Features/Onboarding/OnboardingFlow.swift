import AuthenticationServices
import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// Welcome → Sign in → Character → How you move → Bike (riders only) → Location
/// permission (spec §96 steps 1–5, with a step for feet).
struct OnboardingFlow: View {
    @Environment(AppContainer.self) private var container
    @State private var step: Step = .welcome
    @State private var prologueDone = AppContainer.isUITesting && !AppContainer.showsPrologueInUITest

    enum Step { case welcome, character, activity, bike, location }

    var body: some View {
        NavigationStack {
            Group {
                switch container.session.state {
                case .signedOut:
                    WelcomeView()
                case .needsCharacter:
                    if prologueDone {
                        CharacterCreationView(onDone: { step = .activity })
                    } else {
                        PrologueView(finish: "Choose your class") {
                            Prologue.seen = true
                            prologueDone = true
                        }
                    }
                default:
                    // A new character: how you move, a bike if you ride, then location, then the world.
                    switch step {
                    case .location:
                        LocationPermissionView(onDone: { container.session.finishOnboarding() })
                    case .bike:
                        BikeSetupView(onDone: { step = .location })
                    default:
                        ActivitySetupView(onDone: { chosen in step = chosen == .ride ? .bike : .location })
                    }
                }
            }
            .pageGround()
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// One question of the way in: what is asked, the answers, and Continue at the foot.
struct OnboardingPage<Content: View, Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                PageTitle(title: title, detail: detail, back: false).padding(.bottom, 6)
                content()
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .statusBarBacking()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6, content: actions)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .pageActionBacking()
        }
    }
}

/// The one drawing on a page that only says something: a coin, a lamp-lit icon, a playing piece.
struct PlatePicture: View {
    let icon: GameIcon
    var size: CGFloat = 176

    var body: some View {
        Group {
            switch Skin.current {
            case .today:
                IconShape(icon).fill(Theme.Colors.ink).padding(size * 0.22)
                    .background(Circle().fill(Theme.Colors.surface))
                    .overlay(Circle().strokeBorder(Theme.Colors.ink, lineWidth: 1.5))
            case .lanternlight:
                IconShape(icon).fill(Theme.Colors.lamp).padding(size * 0.06).lampGlow(18, 0.4)
            case .tabletop:
                PieceMark(face: .icon(icon)).padding(size * 0.12)
            case .clear:
                IconShape(icon).fill(Theme.Colors.ink).padding(size * 0.1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A page with one drawing, a line and a few words, all in the middle.
struct PlateWords: View {
    let icon: GameIcon
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 14) {
            PlatePicture(icon: icon).padding(.bottom, 14)
            Text(title).font(Theme.Typography.display).foregroundStyle(Theme.Colors.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(Theme.Typography.text(15)).foregroundStyle(Theme.Colors.muted).lineSpacing(3)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }
}

/// A page with one drawing in the middle and its buttons at the foot. It scrolls when the
/// words are set large.
struct PlatePage<Actions: View>: View {
    let icon: GameIcon
    let title: String
    let detail: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        GeometryReader { page in
            ScrollView(showsIndicators: false) {
                PlateWords(icon: icon, title: title, detail: detail)
                    .padding(.vertical, 24)
                    .frame(minHeight: page.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .statusBarBacking()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8, content: actions)
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .pageActionBacking()
        }
    }
}

struct WelcomeView: View {
    @Environment(AppContainer.self) private var container
    @State private var devSubject = "rider-1"

    var body: some View {
        let session = container.session
        PlatePage(icon: .runeStone, title: "Roads & Runes",
                  detail: "A game you play by riding, running or walking real streets. Lift the fog, meet its creatures, gather the runes.") {
            if let error = session.lastError { ErrorLine(text: error) }
            if session.isSigningIn {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.Colors.terracotta)
                    Text("Signing in…").font(Theme.Typography.text(15, .semibold)).foregroundStyle(Theme.Colors.ink)
                }
                .frame(minHeight: 56)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("welcome.signingIn")
            } else {
                if Config.allowsAppleSignIn {
                    // Apple's own button: its words and logo may not be redrawn, only its corners.
                    SignInWithAppleButton(.signIn) { request in
                        request.requestedScopes = [.fullName]
                    } onCompletion: { result in
                        Task { await session.signInWithApple(result: result) }
                    }
                    .signInWithAppleButtonStyle(SkinStore.shared.skin == .tabletop || SkinStore.shared.colorScheme == .dark ? .white : .black)
                    .id(Skin.current)
                    .frame(height: 56)
                    .clipShape(PillShape())
                }
                if Config.allowsDevSignIn {
                    TextField("Developer subject", text: $devSubject).textFieldStyle(CreamFieldStyle())
                    Button("Developer sign in") {
                        Task { await session.devSignIn(subject: devSubject, displayName: "Dev Rider") }
                    }
                    .buttonStyle(.quiet)
                }
            }
        }
    }
}

/// Surface-coloured pill text field.
struct CreamFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(Theme.Typography.text(16))
            .foregroundStyle(Theme.Colors.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .pillPanel()
    }
}

/// "Choose your class": four cards, each with its fantasy in one line. Any class can take any quest.
struct CharacterCreationView: View {
    @Environment(AppContainer.self) private var container
    let onDone: () -> Void
    @State private var name = ""
    @State private var selected: CharacterClass = .explorer
    @State private var classes: [ClassInfo] = []
    @State private var loadingFailed = false
    @State private var saving = false

    var body: some View {
        OnboardingPage(title: "Choose your class", detail: "It decides which quests you get and what earns the most. Nothing is ever locked.") {
            TextField("Your name", text: $name).textFieldStyle(CreamFieldStyle()).padding(.bottom, 4)
            ForEach(classes) { info in
                let value = info.characterClass
                Button {
                    withAnimation(.snappy) { selected = value }
                } label: {
                    ClassOption(characterClass: value, name: info.name, line: info.enabled ? info.tagline : "Coming soon.",
                                selected: selected == value && info.enabled)
                }
                .buttonStyle(.pressable)
                .disabled(!info.enabled)
                .opacity(info.enabled ? 1 : 0.55)
                .accessibilityAddTraits(selected == value ? .isSelected : [])
            }
            if classes.isEmpty, !loadingFailed {
                ProgressView().tint(Theme.Colors.terracotta).frame(maxWidth: .infinity, minHeight: 120)
            }
            if loadingFailed {
                ErrorLine(text: "The other classes didn't load. Check your signal, then try again.")
                Button("Try again") { Task { await loadClasses() } }.buttonStyle(.surfacePill)
            }
        } actions: {
            if let error = container.session.lastError { ErrorLine(text: error) }
            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Write your name above first.").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                    .padding(.top, 8)
                    .accessibilityIdentifier("onboarding.needsName")
            }
            Button(saving ? "Creating…" : LoreCopy.become(ClassStyle.name(selected))) {
                saving = true
                Task {
                    if await container.session.createCharacter(name: name.trimmingCharacters(in: .whitespaces), characterClass: selected) {
                        onDone()
                    }
                    saving = false
                }
            }
            .buttonStyle(.primary)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            .accessibilityIdentifier("onboarding.createCharacter")
        }
        .task {
            container.session.lastError = nil
            await loadClasses()
        }
    }

    /// Without an answer an Explorer can still be made: any class can be changed later.
    private func loadClasses() async {
        loadingFailed = false
        if let all = try? await container.api.classes() {
            classes = all
        } else {
            loadingFailed = true
            classes = [
                ClassInfo(id: "EXPLORER", name: "Explorer", tagline: "Lift the fog wherever you go.", description: "Exploring new roads and tiles earns the most.", enabled: true),
            ]
        }
    }
}

/// How far a usual ride goes. The first quests are kept inside it.
enum UsualDistance: CaseIterable, Identifiable {
    case short, medium, long

    var id: Self { self }

    /// What the riding profile keeps: a comfortable ride of this size.
    var comfortableKm: Double {
        switch self {
        case .short: return 8
        case .medium: return 18
        case .long: return 35
        }
    }

    var title: String {
        switch self {
        case .short: return "Short"
        case .medium: return "Medium"
        case .long: return "Long"
        }
    }

    /// "5 to 10 km"; in miles, the same distances to the nearest whole mile.
    func range(_ units: Units) -> String {
        let miles = units == .imperial
        switch self {
        case .short: return miles ? "3 to 6 miles" : "5 to 10 km"
        case .medium: return miles ? "6 to 15 miles" : "10 to 25 km"
        case .long: return miles ? "15 miles or more" : "25 km or more"
        }
    }
}

struct BikeSetupView: View {
    @Environment(AppContainer.self) private var container
    let onDone: () -> Void
    @State private var name = "My bike"
    @State private var type: BikeType = .gravel
    @State private var gravel = true
    @State private var trails = false
    @State private var distance: UsualDistance = .short
    @State private var saving = false
    @State private var error: String?
    /// Kept already, when only the second half failed: Continue must not make another.
    @State private var bikeKept = false

    var body: some View {
        OnboardingPage(title: "Your bike", detail: "Routes stick to what your bike can ride.") {
            BikeFields(name: $name, type: $type, gravel: $gravel, trails: $trails)
            VStack(alignment: .leading, spacing: 4) {
                Text("How far is a usual ride?").font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Your first quests keep to it. You can change it later.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
            RowList(UsualDistance.allCases) { choice in
                Button { distance = choice } label: {
                    HStack {
                        InfoRow(title: choice.title, detail: choice.range(container.session.units))
                        Image(systemName: distance == choice ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(distance == choice ? Theme.Colors.sageDeep : Theme.Colors.muted)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.pressable)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(distance == choice ? .isSelected : [])
                .accessibilityIdentifier("onboarding.distance.\(choice.title.lowercased())")
            }
        } actions: {
            if let error { ErrorLine(text: error) }
            Button(saving ? "Saving…" : "Continue") { save(withBike: true) }
                .buttonStyle(.primary)
                .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("onboarding.bike.continue")
            Button(error == nil ? "Skip bike" : "Do this later") { if error == nil { save(withBike: false) } else { onDone() } }
                .buttonStyle(.quiet).disabled(saving).accessibilityIdentifier("onboarding.bike.skip")
        }
    }

    /// The distance is kept with or without a bike: the first quests are found with it.
    private func save(withBike: Bool) {
        saving = true
        error = nil
        Task {
            do {
                if withBike, !bikeKept {
                    _ = try await container.api.createBike(BikeIn(name: name, bikeType: type, allowGravel: gravel, allowTrails: trails, isDefault: true))
                    bikeKept = true
                }
                if await container.session.setUsualDistance(km: distance.comfortableKm) { onDone() } else { error = Self.notSaved }
            } catch {
                self.error = Self.notSaved
            }
            saving = false
        }
    }

    private static let notSaved = "That wasn't saved. Check your signal, then try again."
}

/// A bike's name, its kind and where it may go: asked on the way in and in the riding profile.
struct BikeFields: View {
    @Binding var name: String
    @Binding var type: BikeType
    @Binding var gravel: Bool
    @Binding var trails: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bike name").font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted).accessibilityHidden(true)
                TextField("Bike name", text: $name).textFieldStyle(CreamFieldStyle())
            }
            FlowLayout(spacing: 8) {
                ForEach([BikeType.road, .gravel, .mountain, .hybrid, .folding, .other], id: \.self) { value in
                    Button(value.rawValue.capitalized) {
                        type = value
                        // What such a bike can usually do; the two switches below still say otherwise.
                        gravel = value != .road && value != .folding
                        trails = value == .mountain
                    }
                    .buttonStyle(InkPillButtonStyle(selected: type == value))
                    .accessibilityAddTraits(type == value ? .isSelected : [])
                }
            }
            VStack(spacing: 12) {
                ground("Gravel", "Compacted paths and towpaths", $gravel)
                RowRule()
                ground("Trails", "Rough or muddy ground", $trails)
            }
            .card()
        }
    }

    private func ground(_ title: String, _ detail: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Colors.ink)
                Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
        }
        .tint(Theme.Colors.sageDeep)
    }
}

/// Why the game asks where you are, before the system does. One button, and it always asks
/// (App Review 5.1.1): saying no is the system's own question to put.
struct LocationPermissionView: View {
    @Environment(AppContainer.self) private var container
    let onDone: () -> Void

    var body: some View {
        PlatePage(icon: .treasureMap, title: "Your journeys draw the map",
                  detail: "Your location draws the map, the fog and the quests nearby. During a journey it records your route, even when your phone is locked. Your live location is never shared.") {
            Button("Continue") {
                container.location.requestWhenInUse()
                onDone()
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("onboarding.location.continue")
        }
    }
}
