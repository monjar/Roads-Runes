import Foundation
import RoadsAndRunesCore

/// Who is signed in and what the server last said about them, kept so that the app
/// opens as theirs with no signal. The sign-in itself is in the keychain.
struct SavedSession: Codable, Equatable {
    var user: User
    var character: Character
    var riderProfile: RiderProfile?
    var config: AppConfig?
}

/// One JSON file. With no URL (tests, previews) nothing is kept.
struct SessionMemory {
    let url: URL?

    func load() -> SavedSession? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONCoding.decode(SavedSession.self, from: data)
    }

    func save(_ session: SavedSession) {
        guard let url, let data = try? JSONCoding.encode(session) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    func clear() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
