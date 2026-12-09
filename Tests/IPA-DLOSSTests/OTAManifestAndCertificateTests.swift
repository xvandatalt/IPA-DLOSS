import XCTest
import Security
@testable import IPA_DLOSS

final class OTAManifestAndCertificateTests: XCTestCase {
    func testBuildsValidOTAManifestAndITMSURL() throws {
        let ipaURL = URL(string: "https://localhost.direct:8443/app.ipa")!
        let plistData = try OTAManifestBuilder.buildManifestPlist(
            ipaURL: ipaURL,
            bundleIdentifier: "com.example.demo",
            bundleVersion: "1.0.0",
            title: "Demo App",
            artworkURL: "https://example.com/icon.png"
        )

        let decoded = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
        )
        let items = try XCTUnwrap(decoded["items"] as? [[String: Any]])
        XCTAssertEqual(items.count, 1)

        let manifestURL = URL(string: "https://localhost.direct:8443/manifest.plist")!
        let itmsURL = try XCTUnwrap(OTAManifestBuilder.itmsServicesURL(manifestURL: manifestURL))
        XCTAssertTrue(itmsURL.absoluteString.hasPrefix("itms-services://?action=download-manifest&url=https%3A%2F%2F"))
    }

    func testGeneratesValidX509CertificatesAndMobileConfig() throws {
        let bundle = try LocalCertificateAuthority.generateSelfSignedBundle(hostname: "localhost.direct")

        // Security.framework must parse both DER certificates cleanly
        let caCert = SecCertificateCreateWithData(nil, bundle.caCertificateDER as CFData)
        let leafCert = SecCertificateCreateWithData(nil, bundle.leafCertificateDER as CFData)
        XCTAssertNotNil(caCert, "CA certificate DER must be valid X.509")
        XCTAssertNotNil(leafCert, "Leaf certificate DER must be valid X.509")

        if let caCert {
            let summary = SecCertificateCopySubjectSummary(caCert) as String?
            XCTAssertTrue(summary?.contains("IPA-DLOSS Local CA") == true)
        }
        if let leafCert {
            let summary = SecCertificateCopySubjectSummary(leafCert) as String?
            XCTAssertEqual(summary, "localhost.direct")
        }

        // Verify .mobileconfig profile contains PEM certificate and valid plist XML
        let profileData = try LocalCertificateAuthority.buildCAMobileConfig(
            caCertificateDER: bundle.caCertificateDER,
            commonName: bundle.caCommonName
        )
        let profilePlist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: profileData, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(profilePlist["PayloadType"] as? String, "Configuration")
        let content = try XCTUnwrap(profilePlist["PayloadContent"] as? [[String: Any]])
        XCTAssertEqual(content.first?["PayloadType"] as? String, "com.apple.security.root")
    }
}
