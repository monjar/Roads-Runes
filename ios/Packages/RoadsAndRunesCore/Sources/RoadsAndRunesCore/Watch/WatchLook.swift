import Foundation

/// The look the phone wears, for the Watch to wear too (docs/SKINS.md). The names are the
/// phone's own (`Skin`), sent as a word: one this Watch does not know is worn as `house`.
public enum WatchLook: String, CaseIterable, Hashable, Sendable {
    case today, lanternlight, tabletop, clear

    /// Worn until the phone says another: the look the App Store's app has (`Skin.house`).
    public static let house: WatchLook = .tabletop

    public init(named name: String) { self = WatchLook(rawValue: name) ?? .house }
}

extension WatchMessages {
    /// Goes in the application context beside the ride and Next up, and by itself the moment
    /// it changes. Never with a queued message: one heard late would put an old look back.
    private static let lookKey = "look"

    public static func look(_ name: String, in message: [String: Any] = [:]) -> [String: Any] {
        var message = message
        message[lookKey] = name
        return message
    }

    /// Nil when nothing is said of it (an older phone): what is worn stays.
    public static func look(from message: [String: Any]) -> WatchLook? {
        (message[lookKey] as? String).map(WatchLook.init(named:))
    }
}
