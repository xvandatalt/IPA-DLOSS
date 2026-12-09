import XCTest
@testable import IPA_DLOSS

final class AppleStoreResponseParserTests: XCTestCase {
    func testParseBagAuthEndpoint() throws {
        let plist: [String: Any] = [
            "urlBag": [
                "authenticateAccount": "https://auth.tv.apple.com/WebObjects/MZAuth.woa/wa/authenticateAccount"
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let url = AppleStoreResponseParser.parseBagAuthEndpoint(from: data)
        XCTAssertEqual(url.host, "auth.tv.apple.com")
    }

    func testParseSuccessfulAuthResponse() throws {
        let plist: [String: Any] = [
            "dsPersonId": "1234567890",
            "passwordToken": "tok_secret_value",
            "accountInfo": [
                "address": [
                    "firstName": "Ada",
                    "lastName": "Lovelace"
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let account = try AppleStoreResponseParser.parseAuthenticationResponse(
            data: data,
            headers: ["X-Set-Apple-Store-Front": "143471-19,29", "pod": "42"],
            email: "ada@example.com",
            fallbackStorefrontID: "143441"
        )
        XCTAssertEqual(account.dsid, "1234567890")
        XCTAssertEqual(account.passwordToken, "tok_secret_value")
        XCTAssertEqual(account.storefrontID, "143471")
        XCTAssertEqual(account.pod, "42")
        XCTAssertEqual(account.fullName, "Ada Lovelace")
    }

    func testParseTwoFactorChallenge() throws {
        let plist: [String: Any] = [
            "failureType": "",
            "customerMessage": "MZFinance.BadLogin.Configurator_message"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertThrowsError(
            try AppleStoreResponseParser.parseAuthenticationResponse(
                data: data,
                headers: [:],
                email: "ada@example.com",
                fallbackStorefrontID: "143441"
            )
        ) { error in
            if case StoreError.twoFactorRequired = error {
                // Expected
            } else {
                XCTFail("Expected StoreError.twoFactorRequired, got \(error)")
            }
        }
    }

    func testParseDownloadResponseAndReverseVersionOrder() throws {
        let plist: [String: Any] = [
            "songList": [
                [
                    "URL": "https://cdn.example.com/app.ipa",
                    "sinfs": [
                        ["id": 0, "sinf": Data([0xDE, 0xAD, 0xBE, 0xEF])]
                    ],
                    "metadata": [
                        "softwareVersionBundleId": "com.example.demo",
                        "bundleShortVersionString": "2.1.0",
                        "bundleVersion": "210",
                        "softwareVersionExternalIdentifier": 850002,
                        "softwareVersionExternalIdentifiers": [850000, 850001, 850002]
                    ]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let payload = try AppleStoreResponseParser.parseDownloadResponse(data: data)

        XCTAssertEqual(payload.downloadURL.absoluteString, "https://cdn.example.com/app.ipa")
        XCTAssertEqual(payload.bundleId, "com.example.demo")
        XCTAssertEqual(payload.sinfs.count, 1)
        XCTAssertEqual(payload.versionIdentifiers, ["850002", "850001", "850000"])
    }
}
