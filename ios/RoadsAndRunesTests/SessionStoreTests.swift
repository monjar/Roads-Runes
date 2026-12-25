import RoadsAndRunesCore
import XCTest
@testable import RoadsAndRunes

/// The app opened where there is no signal: still the rider's own, not a sign-in screen.
@MainActor
final class SessionStoreTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        super.setUp()
        url = FileManager.default.temporaryDirectory.appendingPathComponent("rr-session-\(UUID().uuidString)/session.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        super.tearDown()
    }

    private func open(_ api: any RoadsAndRunesAPI) async -> SessionStore {
        let session = SessionStore(api: api, memory: SessionMemory(url: url))
        session.openRemembered()
        await session.bootstrap()
        return session
    }

    func testOpensWithNoSignalAsWhoeverWasSignedIn() async {
        let first = await open(MockAPI())
        XCTAssertEqual(first.state, .ready)
        XCTAssertTrue(first.isEnabled(FeatureFlag.rideAnywhere))

        let api = FlakyAPI()
        api.offline = true
        let session = await open(api)
        XCTAssertEqual(session.state, .ready)
        XCTAssertEqual(session.character?.id, first.character?.id)
        XCTAssertTrue(session.isEnabled(FeatureFlag.rideAnywhere), "a ride can be started")
        XCTAssertTrue(session.isRemembered)

        api.offline = false
        await session.refreshIfRemembered()
        XCTAssertFalse(session.isRemembered)
    }

    func testNoAnswerIsNotNoCharacter() async {
        let api = FlakyAPI()
        api.offline = true
        let session = await open(api)
        XCTAssertEqual(session.state, .signedOut, "nobody is remembered here")
        await session.refreshCharacter()
        XCTAssertNotEqual(session.state, .needsCharacter)
    }

    func testSigningOutForgets() async {
        let session = await open(MockAPI())
        await session.signOut()
        XCTAssertNil(SessionMemory(url: url).load())
        XCTAssertNil(session.user)
    }

    func testADeletedAccountLeavesNothingToSendOrOpen() async {
        let api = FlakyAPI()
        let container = AppContainer(api: api, inMemory: true)
        await container.session.bootstrap()
        XCTAssertEqual(container.session.state, .ready)
        _ = container.persistence.enqueue(kind: "points", rideClientId: UUID(), payload: Data())
        PlanMemory.remember(UUID(), for: "open")
        let photo = AppContainer.ridePhotosDirectory().appendingPathComponent("a-ride/a-photo.jpg")
        try? FileManager.default.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: photo.path, contents: Data([1])))

        api.offline = true
        let failed = await container.deleteAccount()
        XCTAssertFalse(failed)
        XCTAssertEqual(container.session.state, .ready, "it did not go, so nor does the rider")
        XCTAssertEqual(container.persistence.pendingUploads().count, 1)
        XCTAssertNotNil(container.session.lastError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))

        api.offline = false
        let gone = await container.deleteAccount()
        XCTAssertTrue(gone)
        XCTAssertEqual(container.session.state, .signedOut)
        XCTAssertNil(container.session.character)
        XCTAssertTrue(container.persistence.pendingUploads().isEmpty)
        XCTAssertNil(PlanMemory.plan(for: "open"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path), "photographs of the old rider's stay on the phone")
    }
}
