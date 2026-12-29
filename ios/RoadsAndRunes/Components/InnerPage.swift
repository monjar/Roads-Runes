import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// A page behind a row or a tile: a back button, its name, a line about it, what is on
/// it, and what can be done pinned at the foot. Skills, gear, letters and the rest.
struct InnerPage<Content: View, Actions: View>: View {
    let title: String
    /// What the page is for, behind the "?" in its corner. nil only where the page is an explanation already.
    let hint: PageHint?
    var detail: String?
    /// The page's own picture, across from the back button.
    var corner: GameIcon?
    /// Opened over the screen (a cross) rather than pushed (an arrow).
    var closes = false
    var backId = "page.back"
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageTitle(title: title, detail: detail, close: closes, backId: backId, hint: hint)
                    .overlay(alignment: .topTrailing) { if let corner { CornerMark(icon: corner).padding(.trailing, hint == nil ? 0 : 58) } }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .pageGround()
        .statusBarBacking()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if Actions.self != EmptyView.self {
                VStack(spacing: 6, content: actions)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
                    .pageActionBacking()
            }
        }
        .pushedPage()
    }
}

extension InnerPage where Actions == EmptyView {
    init(title: String, hint: PageHint?, detail: String? = nil, corner: GameIcon? = nil, closes: Bool = false, backId: String = "page.back", @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, hint: hint, detail: detail, corner: corner, closes: closes, backId: backId, content: content, actions: { EmptyView() })
    }
}

/// A page's own picture: bare ink, a lit drawing, or a yellow hex set down askew.
struct CornerMark: View {
    let icon: GameIcon

    var body: some View {
        Group {
            switch Skin.current {
            case .today, .clear: IconShape(icon).fill(Theme.Colors.ink).frame(width: 50, height: 50)
            case .lanternlight: IconShape(icon).fill(Theme.Colors.lamp).frame(width: 56, height: 56).lampGlow(14, 0.35)
            case .tabletop:
                IconShape(icon).fill(Color(hex: 0x4A2C05)).frame(width: 36, height: 36)
                    .frame(width: 74, height: 66)
                    .background {
                        HexShape().fill(Color(hex: 0xA5621F)).offset(y: 4)
                        HexShape().fill(Color(hex: 0xFFC83D))
                    }
                    .rotationEffect(.degrees(8))
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// A pushed page draws its own back button: no system bar, no tab bar, and a swipe
    /// from the edge still goes back.
    func pushedPage() -> some View {
        toolbar(.hidden, for: .navigationBar)
            .hidesTabBar()
            .background(SwipeBack().frame(width: 0, height: 0).accessibilityHidden(true))
    }

    /// Behind buttons pinned to a page rather than to a sheet.
    @ViewBuilder
    func pageActionBacking() -> some View {
        if Skin.current == .tabletop {
            // The board shows through: the buttons are pieces on it.
            background(alignment: .bottom) {
                LinearGradient(colors: [Theme.Colors.cream.opacity(0), Theme.Colors.cream], startPoint: .top, endPoint: .center)
                    .ignoresSafeArea().padding(.top, -20).allowsHitTesting(false)
            }
        } else {
            background(Theme.Colors.cream.ignoresSafeArea())
                .background(alignment: .top) {
                    LinearGradient(colors: [Theme.Colors.cream.opacity(0), Theme.Colors.cream], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20).offset(y: -20).allowsHitTesting(false)
                }
        }
    }
}

/// Hiding the system bar turns the swipe back off with it; this turns it on again
/// wherever there is a page to go back to.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ controller: Finder, context: Context) {}

    final class Finder: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if navigationController?.interactivePopGestureRecognizer?.delegate === self {
                navigationController?.interactivePopGestureRecognizer?.delegate = nil
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
