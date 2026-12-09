import XCTest
@testable import IPA_DLOSS

final class SearchInputParserTests: XCTestCase {
    func testParsesAppStoreURLWithCountry() {
        let result = SearchInputParser.parse("https://apps.apple.com/vn/app/telegram-messenger/id686449807")
        XCTAssertEqual(result, .appID(686449807, countryCode: "VN"))
    }

    func testParsesAppStoreURLWithoutCountry() {
        let result = SearchInputParser.parse("https://apps.apple.com/app/id389801252")
        XCTAssertEqual(result, .appID(389801252, countryCode: nil))
    }

    func testParsesNumericAppID() {
        let result = SearchInputParser.parse("  686449807  ")
        XCTAssertEqual(result, .appID(686449807, countryCode: nil))
    }

    func testParsesBundleID() {
        let result = SearchInputParser.parse("ph.telegra.Telegraph")
        XCTAssertEqual(result, .bundleID("ph.telegra.Telegraph"))
    }

    func testParsesKeyword() {
        let result = SearchInputParser.parse("Telegram Messenger")
        XCTAssertEqual(result, .keyword("Telegram Messenger"))
    }
}
