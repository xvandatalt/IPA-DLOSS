import Foundation
import SAPCore
import XCTest

private final class ProbeNoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class SAPLiveDiagnosticTests: XCTestCase {
    func testTablesIntegrity() throws {
        XCTAssertNoThrow(try SAPSigner.verifyBundledTables())
    }

    func testLiveAppleAuthProbe() async throws {
        guard ProcessInfo.processInfo.environment["IPA_DLOSS_LIVE_PROBE"] == "1" else {
            throw XCTSkip("Set IPA_DLOSS_LIVE_PROBE=1 to run live transport diagnostic.")
        }

        let guid = "02AABBCC1122"
        let ua217 = "Configurator/2.17 (Macintosh; OS X 15.2; 24C5089c) AppleWebKit/0620.1.16.11.6"
        let ua221 = "Configurator/2.21 (Macintosh; OS X 27.0.1; 26A434) AppleWebKit/0625.2.5.11.6"

        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        let session = URLSession(configuration: cfg, delegate: ProbeNoRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let signer = try await SAPSigner.connect(userAgent: ua217, session: session)
        print("PROBE: SAPSigner.connect SUCCEEDED")

        let endpoints: [(String, String, String)] = [
            ("buy-trailing-a4-ua217", "https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate/?guid=\(guid)", "4|\(ua217)"),
            ("buy-trailing-a1-ua221", "https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate/?guid=\(guid)", "1|\(ua221)"),
            ("auth-itunes-fast-a4", "https://auth.itunes.apple.com/auth/v1/native/fast/?guid=\(guid)", "4|\(ua217)"),
            ("auth-tv-fast-a4", "https://auth.tv.apple.com/auth/v1/native/fast/?guid=\(guid)", "4|\(ua217)"),
            ("auth-tv-fast-a1", "https://auth.tv.apple.com/auth/v1/native/fast/?guid=\(guid)", "1|\(ua221)"),
        ]

        for (label, urlStr, spec) in endpoints {
            let parts = spec.split(separator: "|", maxSplits: 1).map(String.init)
            let attempt = parts[0]
            let ua = parts[1]
            let email = "\(UUID().uuidString.prefix(12))@example.invalid"
            let password = UUID().uuidString

            let params: [String: String] = [
                "appleId": email,
                "attempt": attempt,
                "guid": guid,
                "password": password,
                "rmp": "0",
                "why": "signIn"
            ]
            let body = try PropertyListSerialization.data(fromPropertyList: params, format: .xml, options: 0)
            let sig = try await signer.sign(body)

            var currentURL = URL(string: urlStr)!
            var hops = 0
            while hops < 4 {
                var req = URLRequest(url: currentURL)
                req.httpMethod = "POST"
                req.httpBody = body
                req.setValue(ua, forHTTPHeaderField: "User-Agent")
                req.setValue("application/x-apple-plist", forHTTPHeaderField: "Content-Type")
                req.setValue(sig.base64EncodedString(), forHTTPHeaderField: "X-Apple-ActionSignature")

                let (data, resp) = try await session.data(for: req)
                let http = resp as! HTTPURLResponse
                let loc = http.value(forHTTPHeaderField: "Location") ?? ""
                let ct = http.value(forHTTPHeaderField: "Content-Type") ?? ""
                let plist = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
                let ft = plist?["failureType"].map { "\($0)" } ?? "nil"
                let cm = plist?["customerMessage"].map { "\($0)" } ?? "nil"
                print("PROBE [\(label)] hop=\(hops) url=\(currentURL.host ?? "")\(currentURL.path) status=\(http.statusCode) ct=\(ct) bytes=\(data.count) loc=\(loc) ft=\(ft) cm=\(cm)")
                if [301, 302, 303, 307, 308].contains(http.statusCode), !loc.isEmpty,
                   let next = URL(string: loc, relativeTo: currentURL)?.absoluteURL {
                    currentURL = next
                    hops += 1
                    continue
                }
                break
            }
        }
    }
}
