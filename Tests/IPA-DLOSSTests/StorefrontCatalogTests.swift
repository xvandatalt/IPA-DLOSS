import XCTest
@testable import IPA_DLOSS

final class StorefrontCatalogTests: XCTestCase {
    func testNormalizeStorefrontHeader() {
        XCTAssertEqual(StorefrontCatalog.normalizeStorefrontID("143441-1,29"), "143441")
        XCTAssertEqual(StorefrontCatalog.normalizeStorefrontID("143471"), "143471")
    }

    func testLookupByIDAndCountryCode() {
        let vn = StorefrontCatalog.storefront(forID: "143471-19,29")
        XCTAssertEqual(vn?.countryCode, "VN")
        XCTAssertEqual(StorefrontCatalog.storefront(forCountryCode: "jp")?.id, "143462")
    }

    func testFilterByQuery() {
        let matches = StorefrontCatalog.filter(query: "vietnam")
        XCTAssertTrue(matches.contains(where: { $0.countryCode == "VN" }))
    }
}
