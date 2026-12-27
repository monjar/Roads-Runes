import XCTest
@testable import RoadsAndRunesCore

/// Telling us about somebody, and taking a block back (0.16.0).
final class ReportTests: XCTestCase {
    func testReportsAndUnblocking() async throws {
        let api = MockAPI()
        let rude = SampleData.sampleFriend.id
        try await api.report(userId: rude, PlayerReport(reason: .name, note: "  \n"))
        try await api.report(userId: rude, PlayerReport(reason: .other, note: String(repeating: "a", count: 900)))
        XCTAssertNil(api.reports[0].report.note)
        XCTAssertEqual(api.reports[1].report.note?.count, 500)
        let body = String(data: try JSONCoding.encode(PlayerReport(reason: .harassment, note: "Hm")), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("\"HARASSMENT\""), body)
        XCTAssertEqual(Endpoints.unblockUser(userId: rude).path, "/friends/\(rude.uuidString)/block")
        XCTAssertEqual(try Endpoints.report(userId: rude, PlayerReport(reason: .name)).path, "/users/\(rude.uuidString)/report")
        try await api.blockUser(userId: rude)
        let blocked = try await api.blockedUsers()
        XCTAssertEqual(blocked.map(\.id), [rude])
        try await api.unblockUser(userId: rude)
        let left = try await api.blockedUsers()
        XCTAssertTrue(left.isEmpty)
    }
}
