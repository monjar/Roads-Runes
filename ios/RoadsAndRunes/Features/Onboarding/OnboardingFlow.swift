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

struct WelcomeView: View {
    @Environment(AppContainer.self) private var container
    @State private var devSubject = "rider-1"

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            PlateWords(icon: .runeStone, title: "Roads & Runes",
                       detail: "Explore real roads. Lift the fog,\nmeet its creatures, gather the runes.")
            Spacer(minLength: 0)
            Group {
                if Config.allowsAppleSignIn {
                    // Apple's own button: its words and logo may not be redrawn, only its corners.
                    SignInWithAppleButton(.signIn) { request in
                        request.requestedScopes = [.fullName]
                    } onCompletion: { result in
                        Task { await container.session.signInWithApple(result: result) }
                    }
                    .signInWithAppleButtonStyle(SkinStore.shared.skin == .tabletop || SkinStore.shared.colorScheme == .dark ? .white : .black)
                    .id(Skin.current)
                    .frame(height: 56)
                    .clipShape(PillShape())
                } else {
                    Text("Sign in with Apple needs a paid Apple developer account, so this build leaves it out.")
                        .font(Theme.Typography.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.Colors.muted)
                }
                if Config.allowsDevSignIn {
                    TextField("Developer subject", text: $devSubject).textFieldStyle(CreamFieldStyle())
                    Button("Developer sign in") {
                        Task { await container.session.devSignIn(subject: devSubject, displayName: "Dev Rider") }
                    }
                    .buttonStyle(.quiet)
                }
                if let error = container.session.lastError { ErrorLine(text: error) }
            }
            .padding(.horizontal, 24)
        }
        .padding(.bottom, 12)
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
            if let error = container.session.lastError { ErrorLine(text: error) }
        } actions: {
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
            classes = (try? await container.api.classes()) ?? [
                ClassInfo(id: "EXPLORER", name: "Explorer", tagline: "Lift the fog wherever you go.", description: "Exploring new roads and tiles earns the most.", enabled: true),
            ]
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
    @State private var saving = false

    var body: some View {
        OnboardingPage(title: "Your bike", detail: "Routes stick to what your bike can ride.") {
            BikeFields(name: $name, type: $type, gravel: $gravel, trails: $trails)
        } actions: {
            Button("Continue") {
                saving = true
                Task {
                    _ = try? await container.api.createBike(BikeIn(name: name, bikeType: type, allowGravel: gravel, allowTrails: trails, isDefault: true))
                    saving = false
                    onDone()
                }
            }
            .buttonStyle(.primary)
            .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Skip for now") { onDone() }.buttonStyle(.quiet).accessibilityIdentifier("onboarding.bike.skip")
        }
    }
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

struct LocationPermissionView: View {
    @Environment(AppContainer.self) private var container
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            PlateWords(icon: .treasureMap, title: "Your steps draw the map",
                       detail: "Your location draws the map, the fog and the quests nearby. During a journey it records your route, even when your phone is locked. Your live location is never shared.")
            Spacer(minLength: 0)
            Button("Allow location") {
                container.location.requestWhenInUse()
                onDone()
            }
            .buttonStyle(.primary)
            .padding(.horizontal, 24)
            Button("Not now", action: onDone).buttonStyle(.quiet)
        }
        .padding(.bottom, 8)
    }
}
