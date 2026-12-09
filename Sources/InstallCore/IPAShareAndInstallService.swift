import Foundation
import UIKit

@MainActor
public final class IPAShareAndInstallService: ObservableObject {
    @Published public private(set) var isServerRunning: Bool = false
    @Published public private(set) var activeStatusMessage: String?

    public let certificateAuthority: LocalCertificateAuthority
    private let server = LocalOTAServer()

    public init(certificateAuthority: LocalCertificateAuthority = LocalCertificateAuthority()) {
        self.certificateAuthority = certificateAuthority
    }

    public func openCAProfileSetupInSafari() async throws {
        if !certificateAuthority.hasStoredIdentity {
            try certificateAuthority.generateAndStorePerDeviceIdentity()
        }
        guard let caDER = certificateAuthority.storedCACertificateDER() else {
            throw StoreError.otaError("CA certificate is missing.")
        }

        let commonName = certificateAuthority.storedCACommonName()
        let profileData = try LocalCertificateAuthority.buildCAMobileConfig(caCertificateDER: caDER, commonName: commonName)
        let htmlData = OTAManifestBuilder.buildProfileSetupHTML(commonName: commonName)

        let port = try await server.start(mode: .profileHTTP(caProfileData: profileData, setupHTMLData: htmlData))
        isServerRunning = true
        activeStatusMessage = "Serving CA profile on http://127.0.0.1:\(port)/setup"

        guard let setupURL = URL(string: "http://127.0.0.1:\(port)/setup") else {
            throw StoreError.invalidURL
        }
        await UIApplication.shared.open(setupURL)
    }

    public func installDirectlyViaLocalOTA(record: DownloadedIPARecord, ipaFileURL: URL) async throws {
        guard FileManager.default.fileExists(atPath: ipaFileURL.path) else {
            throw StoreError.otaError("IPA file no longer exists on disk.")
        }
        guard let identity = certificateAuthority.loadServerIdentity() else {
            throw StoreError.otaError("Please generate and trust the per-device Local CA certificate in Settings → Local OTA Install Setup first.")
        }

        let hostname = certificateAuthority.configuredHostname
        let boundPort = try await server.start(mode: .otaHTTPS(identity: identity, manifestData: Data(), ipaFileURL: ipaFileURL))

        guard let ipaURL = URL(string: "https://\(hostname):\(boundPort)/app.ipa"),
              let manifestURL = URL(string: "https://\(hostname):\(boundPort)/manifest.plist") else {
            server.stop()
            throw StoreError.invalidURL
        }

        let manifestData = try OTAManifestBuilder.buildManifestPlist(
            ipaURL: ipaURL,
            bundleIdentifier: record.bundleId,
            bundleVersion: record.version,
            title: record.name,
            artworkURL: record.artworkURL
        )
        server.updateOTAManifest(manifestData)

        isServerRunning = true
        activeStatusMessage = "Local OTA server active on https://\(hostname):\(boundPort)"

        guard let itmsURL = OTAManifestBuilder.itmsServicesURL(manifestURL: manifestURL) else {
            throw StoreError.invalidURL
        }
        await UIApplication.shared.open(itmsURL)
    }

    public func stopServer() {
        server.stop()
        isServerRunning = false
        activeStatusMessage = nil
    }
}
