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

    func testARefusalIsReadInTheServersOwnWords() {
        func words(_ code: String, _ message: String, _ status: Int) -> String? { APIError.server(code: code, message: message, status: status).errorDescription }
        let ours = "Something went wrong on our side. Try again in a moment."
        for (code, status) in [(APIErrorCode.nameRefused, 400), (APIErrorCode.dailyLimit, 429), (APIErrorCode.tooLarge, 413), (APIErrorCode.serverFault, 500)] {
            XCTAssertEqual(words(code, "Pick another name.", status), "Pick another name.")
        }
        XCTAssertEqual(words(APIErrorCode.serverFault, "", 500), ours)
        XCTAssertEqual(words("HTTP_502", "<html>Bad gateway</html>", 502), ours)
        XCTAssertEqual(words("HTTP_413", "<html>Too big</html>", 413), ours, "a proxy's page is not for reading")
        XCTAssertTrue(APIError.server(code: "DAILY_LIMIT", message: "", status: 429).isLimit)
        XCTAssertFalse(APIError.server(code: "RATE_LIMITED", message: "", status: 429).isLimit)
    }
}
