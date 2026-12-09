import XCTest
import SAPCore

final class SAPCoreTests: XCTestCase {
    func testBundledSAPStaticTablesPassSHA256Verification() throws {
        XCTAssertNoThrow(try SAPSigner.verifyBundledTables())
    }
}
