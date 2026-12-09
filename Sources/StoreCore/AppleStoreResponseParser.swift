import Foundation

public enum AppleStoreResponseParser {
    public static let defaultAuthEndpoint = URL(string: "https://auth.tv.apple.com/WebObjects/MZAuth.woa/wa/authenticateAccount")!

    /// Parses `init.itunes.apple.com/bag.xml` plist response to locate the active `authenticateAccount` endpoint.
    public static func parseBagAuthEndpoint(from data: Data) -> URL {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return defaultAuthEndpoint
        }
        if let urlBag = plist["urlBag"] as? [String: Any],
           let authString = urlBag["authenticateAccount"] as? String,
           let url = URL(string: authString) {
            return url
        }
        if let authString = plist["authenticateAccount"] as? String,
           let url = URL(string: authString) {
            return url
        }
        return defaultAuthEndpoint
    }

    /// Parses an Apple `authenticateAccount` XML plist response and HTTP headers into a `StoreAccount`.
    public static func parseAuthenticationResponse(
        data: Data,
        headers: [String: String],
        email: String,
        fallbackStorefrontID: String
    ) throws -> StoreAccount {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw StoreError.invalidResponse("Unable to decode authentication plist.")
        }

        let failureType = stringValue(plist["failureType"])
        let customerMessage = stringValue(plist["customerMessage"])

        // Apple signals 2FA either with specific customerMessage or empty failureType + MZFinance.BadLogin.Configurator_message
        if let msg = customerMessage,
           (msg == "MZFinance.BadLogin.Configurator_message"
            || msg.localizedCaseInsensitiveContains("verification code")
            || msg.localizedCaseInsensitiveContains("two-factor")) {
            throw StoreError.twoFactorRequired(message: "Enter the 6-digit 2FA verification code sent to your Apple device.")
        }

        if let failure = failureType, !failure.isEmpty {
            if failure == "-5000" || failure == "5000" || failure == "-128" {
                throw StoreError.twoFactorRequired(message: customerMessage)
            }
            if let msg = customerMessage, msg.localizedCaseInsensitiveContains("disabled") {
                throw StoreError.accountDisabled(msg)
            }
            throw StoreError.invalidCredentials(customerMessage ?? "Authentication failed (code \(failure)).")
        }

        guard let passwordToken = stringValue(plist["passwordToken"]), !passwordToken.isEmpty else {
            if let msg = customerMessage, !msg.isEmpty {
                throw StoreError.invalidCredentials(msg)
            }
            throw StoreError.twoFactorRequired(message: "Verification code required to complete sign-in.")
        }

        let dsid = stringValue(plist["dsPersonId"]) ?? stringValue(plist["dsid"]) ?? ""
        guard !dsid.isEmpty else {
            throw StoreError.invalidResponse("Missing Apple DSID in authentication response.")
        }

        let accountInfo = plist["accountInfo"] as? [String: Any]
        let address = accountInfo?["address"] as? [String: Any]
        let firstName = stringValue(address?["firstName"]) ?? ""
        let lastName = stringValue(address?["lastName"]) ?? ""

        let normalizedHeaders = Dictionary(
            headers.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )

        let rawStorefront = normalizedHeaders["x-set-apple-store-front"]
            ?? normalizedHeaders["set-apple-store-front"]
            ?? stringValue(plist["storeFront"])
            ?? fallbackStorefrontID
        let storefrontID = StorefrontCatalog.normalizeStorefrontID(rawStorefront)
        let pod = normalizedHeaders["pod"]

        return StoreAccount(
            email: email,
            firstName: firstName,
            lastName: lastName,
            dsid: dsid,
            passwordToken: passwordToken,
            storefrontID: storefrontID.isEmpty ? fallbackStorefrontID : storefrontID,
            pod: pod
        )
    }

    /// Parses Apple `buyProduct` XML plist response.
    public static func parsePurchaseResponse(data: Data) throws {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw StoreError.invalidResponse("Unable to decode purchase plist.")
        }

        let failureType = stringValue(plist["failureType"]) ?? ""
        let customerMessage = stringValue(plist["customerMessage"]) ?? ""

        if failureType == "2034" || failureType == "2042" || customerMessage.localizedCaseInsensitiveContains("password token") {
            throw StoreError.passwordTokenExpired
        }
        if failureType == "2059" {
            throw StoreError.itemTemporarilyUnavailable
        }
        if customerMessage.localizedCaseInsensitiveContains("subscription") {
            throw StoreError.subscriptionRequired
        }
        if failureType == "5002" || customerMessage.localizedCaseInsensitiveContains("already") {
            throw StoreError.alreadyOwned
        }

        if let jingleDocType = stringValue(plist["jingleDocType"]), jingleDocType == "purchaseSuccess" {
            return
        }
        if let status = intValue(plist["status"]), status == 0, failureType.isEmpty {
            return
        }

        if !failureType.isEmpty || !customerMessage.isEmpty {
            throw StoreError.invalidResponse(customerMessage.isEmpty ? "Purchase failed (code \(failureType))." : customerMessage)
        }
    }

    /// Parses Apple `volumeStoreDownloadProduct` XML plist response into `StoreDownloadPayload`.
    public static func parseDownloadResponse(data: Data) throws -> StoreDownloadPayload {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw StoreError.invalidResponse("Unable to decode download plist.")
        }

        let failureType = stringValue(plist["failureType"]) ?? ""
        let customerMessage = stringValue(plist["customerMessage"]) ?? ""

        if failureType == "2034" || failureType == "2042" {
            throw StoreError.passwordTokenExpired
        }
        if failureType == "9610" || customerMessage.localizedCaseInsensitiveContains("license") {
            throw StoreError.licenseRequired
        }
        if failureType == "2059" {
            throw StoreError.itemTemporarilyUnavailable
        }
        if !failureType.isEmpty {
            throw StoreError.invalidResponse(customerMessage.isEmpty ? "Download request failed (code \(failureType))." : customerMessage)
        }

        guard let songList = plist["songList"] as? [[String: Any]], let firstSong = songList.first else {
            throw StoreError.noDownloadDataFound
        }

        guard let urlString = stringValue(firstSong["URL"]), let downloadURL = URL(string: urlString) else {
            throw StoreError.noDownloadDataFound
        }

        var sinfs: [StoreSinf] = []
        if let rawSinfs = firstSong["sinfs"] as? [[String: Any]] {
            for (index, item) in rawSinfs.enumerated() {
                if let sinfData = item["sinf"] as? Data {
                    let sinfID = intValue(item["id"]) ?? index
                    sinfs.append(StoreSinf(id: sinfID, data: sinfData))
                }
            }
        }

        let metadata = firstSong["metadata"] as? [String: Any]
        let metadataPlistData: Data?
        if let metadata {
            metadataPlistData = try? PropertyListSerialization.data(fromPropertyList: metadata, format: .binary, options: 0)
        } else {
            metadataPlistData = nil
        }

        var versionIdentifiers: [String] = []
        if let rawVersions = metadata?["softwareVersionExternalIdentifiers"] as? [Any] {
            versionIdentifiers = rawVersions.compactMap { stringValue($0) }.reversed()
        }

        let bundleId = stringValue(metadata?["softwareVersionBundleId"])
        let shortVersion = stringValue(metadata?["bundleShortVersionString"])
        let bundleVersion = stringValue(metadata?["bundleVersion"])
        let externalVersionId = stringValue(metadata?["softwareVersionExternalIdentifier"])
        let minOS = stringValue(metadata?["minimumOSVersion"])

        return StoreDownloadPayload(
            downloadURL: downloadURL,
            sinfs: sinfs,
            metadataPlistData: metadataPlistData,
            bundleId: bundleId,
            bundleShortVersionString: shortVersion,
            bundleVersion: bundleVersion,
            externalVersionId: externalVersionId,
            versionIdentifiers: versionIdentifiers,
            minimumOSVersion: minOS
        )
    }

    /// Parses iTunes Search / Lookup JSON responses into `[StoreAppItem]`.
    public static func parseSearchResults(data: Data) throws -> [StoreAppItem] {
        struct ITunesSearchEnvelope: Decodable {
            let results: [ITunesRawItem]
        }

        struct ITunesRawItem: Decodable {
            let trackId: Int64?
            let bundleId: String?
            let trackName: String?
            let version: String?
            let sellerName: String?
            let price: Double?
            let formattedPrice: String?
            let artworkUrl512: String?
            let artworkUrl100: String?
            let artworkUrl60: String?
            let trackViewUrl: String?
            let fileSizeBytes: String?
            let minimumOsVersion: String?
            let description: String?
            let releaseNotes: String?
        }

        let envelope: ITunesSearchEnvelope
        do {
            envelope = try JSONDecoder().decode(ITunesSearchEnvelope.self, from: data)
        } catch {
            throw StoreError.invalidResponse("Failed to decode iTunes search JSON.")
        }

        return envelope.results.compactMap { item in
            guard let trackId = item.trackId,
                  let bundleId = item.bundleId,
                  let name = item.trackName else {
                return nil
            }
            let artwork = item.artworkUrl512 ?? item.artworkUrl100 ?? item.artworkUrl60 ?? ""
            let fileSize = item.fileSizeBytes.flatMap { Int64($0) }
            return StoreAppItem(
                trackId: trackId,
                bundleId: bundleId,
                name: name,
                version: item.version ?? "1.0",
                sellerName: item.sellerName ?? "",
                price: item.price ?? 0.0,
                formattedPrice: item.formattedPrice ?? ((item.price ?? 0) <= 0 ? "Free" : ""),
                artworkURL: artwork,
                storeURL: item.trackViewUrl ?? "https://apps.apple.com/app/id\(trackId)",
                fileSizeBytes: fileSize,
                minimumOSVersion: item.minimumOsVersion,
                description: item.description,
                releaseNotes: item.releaseNotes
            )
        }
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let str = value as? String { return str }
        if let num = value as? NSNumber { return num.stringValue }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let intVal = value as? Int { return intVal }
        if let num = value as? NSNumber { return num.intValue }
        if let str = value as? String { return Int(str) }
        return nil
    }
}
