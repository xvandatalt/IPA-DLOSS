import Foundation

/// Generates Apple `itms-services://` OTA manifests and profile setup HTML.
public enum OTAManifestBuilder {
    public static func buildManifestPlist(
        ipaURL: URL,
        bundleIdentifier: String,
        bundleVersion: String,
        title: String,
        artworkURL: String? = nil
    ) throws -> Data {
        var assets: [[String: Any]] = [
            [
                "kind": "software-package",
                "url": ipaURL.absoluteString
            ]
        ]

        if let artwork = artworkURL, !artwork.isEmpty {
            assets.append([
                "kind": "display-image",
                "needs-shine": false,
                "url": artwork
            ])
        }

        let item: [String: Any] = [
            "assets": assets,
            "metadata": [
                "bundle-identifier": bundleIdentifier,
                "bundle-version": bundleVersion,
                "kind": "software",
                "title": title
            ]
        ]

        let root: [String: Any] = ["items": [item]]
        return try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
    }

    public static func itmsServicesURL(manifestURL: URL) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?:/")
        guard let encoded = manifestURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: "itms-services://?action=download-manifest&url=\(encoded)")
    }

    public static func buildProfileSetupHTML(commonName: String) -> Data {
        let escapedName = commonName
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>IPA-DLOSS Local CA Setup</title>
          <style>
            body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; margin: 0; padding: 24px; background: #f2f4f8; color: #1c1e21; }
            .card { max-width: 600px; margin: 0 auto; background: #fff; border-radius: 16px; padding: 24px; box-shadow: 0 4px 18px rgba(0,0,0,0.08); }
            h1 { margin-top: 0; font-size: 22px; }
            .btn { display: inline-block; padding: 12px 24px; background: #257ef5; color: #fff; border-radius: 10px; text-decoration: none; font-weight: 600; margin: 12px 0; }
            ol { padding-left: 20px; line-height: 1.7; }
            .note { background: #fff8e1; border-left: 4px solid #f5a623; padding: 12px; border-radius: 6px; font-size: 14px; margin-top: 16px; }
          </style>
        </head>
        <body>
          <div class="card">
            <h1>IPA-DLOSS Local CA Setup</h1>
            <p>Install the unique per-device certificate <strong>\(escapedName)</strong> generated inside your device's Keychain to enable direct on-device OTA installs.</p>
            <a class="btn" href="/ca.mobileconfig">Download CA Profile</a>
            <ol>
              <li>Tap <strong>Download CA Profile</strong> above and select <strong>Allow</strong>.</li>
              <li>Open iOS <strong>Settings &rarr; General &rarr; VPN &amp; Device Management</strong> and install <strong>\(escapedName)</strong>.</li>
              <li>Go to <strong>Settings &rarr; General &rarr; About &rarr; Certificate Trust Settings</strong> and enable full trust for <strong>\(escapedName)</strong>.</li>
              <li>Return to <strong>IPA-DLOSS</strong> and tap <strong>Install Directly (Local OTA)</strong> on any downloaded IPA.</li>
            </ol>
            <div class="note">
              This CA certificate was generated locally on your device. No private key is bundled with IPA-DLOSS or shared with other users.
            </div>
          </div>
        </body>
        </html>
        """
        return Data(html.utf8)
    }
}
