import XCTest
@testable import RoadsAndRunes

/// The "?" on every page (docs/VOICE.md): short, plain and one of its own.
final class PageHintTests: XCTestCase {
    func testEveryHintIsShortAndPlain() {
        for hint in PageHint.allCases {
            let words = hint.text.split(separator: " ").count
            XCTAssertLessThanOrEqual(words, 30, "\(hint.rawValue) is too long")
            XCTAssertTrue(hint.text.hasSuffix("."), hint.rawValue)
            XCTAssertFalse(hint.text.contains("!") || hint.text.contains("\u{2014}"), hint.rawValue)
            for old in ["ground", "knack", "sealed", "notice", "unread", "waywright", "seen off"] {
                XCTAssertFalse(hint.text.lowercased().contains(old), "\(hint.rawValue) says \(old)")
            }
        }
    }

    func testNoTwoPagesSayTheSame() {
        XCTAssertEqual(Set(PageHint.allCases.map(\.text)).count, PageHint.allCases.count)
    }
}
