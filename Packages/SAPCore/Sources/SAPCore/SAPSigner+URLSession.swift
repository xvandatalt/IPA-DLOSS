import Foundation

public extension SAPSigner {
    /// Verifies that the bundled SAP static lookup tables are present and pass SHA-256 integrity checks.
    static func verifyBundledTables() throws {
        _ = try SAPStaticTables()
    }

    /// Establishes protocol-200 SAP signing state over native iOS `URLSession` (no `swift-nio` dependency).
    static func connect(
        userAgent: String = "Configurator/2.17 (Macintosh; OS X 15.2; 24C5089c) AppleWebKit/0620.1.16.11.6",
        session: URLSession = .shared
    ) async throws -> SAPSigner {
        func exchange(url urlString: String, payload: Data? = nil, key: String) async throws -> Data {
            guard let url = URL(string: urlString) else {
                throw SAPError.invalidInput("Invalid SAP setup URL: \(urlString)")
            }

            var request = URLRequest(url: url)
            request.httpMethod = payload == nil ? "GET" : "POST"
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/x-apple-plist", forHTTPHeaderField: "Content-Type")
            if let payload {
                request.httpBody = try PropertyListSerialization.data(
                    fromPropertyList: ["sign-sap-setup-buffer": payload],
                    format: .xml,
                    options: 0
                )
            }

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                throw SAPError.invalidInput("SAP setup service returned HTTP \(code)")
            }

            guard data.count <= 2 * 1024 * 1024,
                  let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let buffer = plist[key] as? Data,
                  !buffer.isEmpty,
                  buffer.count <= 1 << 20 else {
                throw SAPError.invalidInput("SAP setup service returned an invalid plist payload.")
            }
            return buffer
        }

        let certificate = try await exchange(
            url: "https://s.mzstatic.com/sap/setupCert.plist",
            key: "sign-sap-setup-cert"
        )
        let handshake = try SAPHandshake(certificate: certificate)
        let reply = try await exchange(
            url: "https://fpinit.itunes.apple.com/v1/signSapSetup/legacy",
            payload: handshake.request,
            key: "sign-sap-setup-buffer"
        )
        return try SAPSigner(session: handshake.complete(reply))
    }
}
