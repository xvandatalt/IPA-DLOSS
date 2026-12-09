import ApplePackage
import Foundation

public actor AppleStoreClient {
    public static let defaultUserAgent = "Configurator/2.20 (Macintosh; OS X 15.0; 24A335) AppleWebKit/1624.2.5.11.4"

    private let session: URLSession
    private var pendingAuthenticator: ApplePackage.Authenticator?
    private var pendingAuthEmail: String?

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        let stdConfig = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        stdConfig.httpCookieAcceptPolicy = .always
        stdConfig.httpShouldSetCookies = true
        stdConfig.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: stdConfig)
    }

    public func resetAuthenticationSession() {
        pendingAuthenticator = nil
        pendingAuthEmail = nil
    }

    // MARK: - Search & Lookup

    public func search(
        query: String,
        countryCode: String,
        limit: Int = 25
    ) async throws -> [StoreAppItem] {
        let parsed = SearchInputParser.parse(query)
        let clampedLimit = max(1, min(limit, 200))

        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"

        switch parsed {
        case .appID(let appID, let urlCountry):
            components.path = "/lookup"
            components.queryItems = [
                URLQueryItem(name: "id", value: String(appID)),
                URLQueryItem(name: "country", value: (urlCountry ?? countryCode).lowercased()),
                URLQueryItem(name: "entity", value: "software,iPadSoftware")
            ]
        case .bundleID(let bundleID):
            components.path = "/lookup"
            components.queryItems = [
                URLQueryItem(name: "bundleId", value: bundleID),
                URLQueryItem(name: "country", value: countryCode.lowercased()),
                URLQueryItem(name: "entity", value: "software,iPadSoftware")
            ]
        case .keyword(let term):
            guard !term.isEmpty else { return [] }
            components.path = "/search"
            components.queryItems = [
                URLQueryItem(name: "term", value: term),
                URLQueryItem(name: "country", value: countryCode.lowercased()),
                URLQueryItem(name: "media", value: "software"),
                URLQueryItem(name: "entity", value: "software,iPadSoftware"),
                URLQueryItem(name: "limit", value: String(clampedLimit))
            ]
        }

        guard let url = components.url else { throw StoreError.invalidURL }
        var request = URLRequest(url: url)
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await perform(request, using: session)
        guard (200..<300).contains(response.statusCode) else {
            throw StoreError.networkFailure("HTTP \(response.statusCode)")
        }

        let items = try AppleStoreResponseParser.parseSearchResults(data: data)
        if items.isEmpty, case .bundleID(let raw) = parsed {
            return try await searchKeywordFallback(raw, countryCode: countryCode, limit: clampedLimit)
        }
        return items
    }

    private func searchKeywordFallback(_ term: String, countryCode: String, limit: Int) async throws -> [StoreAppItem] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "country", value: countryCode.lowercased()),
            URLQueryItem(name: "media", value: "software"),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await perform(request, using: session)
        guard (200..<300).contains(response.statusCode) else {
            throw StoreError.networkFailure("HTTP \(response.statusCode)")
        }
        return try AppleStoreResponseParser.parseSearchResults(data: data)
    }

    // MARK: - Authentication (SAP v200 Signed via ApplePackage)

    public func authenticate(
        email: String,
        password: String,
        authCode: String?,
        guid: String,
        storefrontID: String = StorefrontCatalog.defaultStorefront.id
    ) async throws -> StoreAccount {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCode = (authCode ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")

        ApplePackage.Configuration.deviceIdentifier = guid

        let authenticator: ApplePackage.Authenticator
        if !normalizedCode.isEmpty,
           let existing = pendingAuthenticator,
           pendingAuthEmail?.caseInsensitiveCompare(normalizedEmail) == .orderedSame {
            // Reuse the exact SAP handshake session for the 2FA follow-up request
            authenticator = existing
        } else {
            let fresh = try await ApplePackage.Authenticator()
            pendingAuthenticator = fresh
            pendingAuthEmail = normalizedEmail
            authenticator = fresh
        }

        do {
            let apAccount = try await authenticator.authenticate(
                email: normalizedEmail,
                password: password,
                code: normalizedCode
            )
            pendingAuthenticator = nil
            pendingAuthEmail = nil
            return makeStoreAccount(from: apAccount, fallbackStorefrontID: storefrontID)
        } catch ApplePackage.AuthenticationError.verificationCodeRequired {
            throw StoreError.twoFactorRequired(
                message: "Enter the 6-digit verification code sent to your trusted Apple device."
            )
        } catch {
            // Reset stale session if non-2FA error occurred so next attempt performs a fresh SAP handshake
            pendingAuthenticator = nil
            pendingAuthEmail = nil
            throw StoreError.invalidCredentials(error.localizedDescription)
        }
    }

    // MARK: - Purchase Free App License

    public func purchaseFreeApp(
        account: StoreAccount,
        app: StoreAppItem,
        guid: String
    ) async throws -> StoreAccount {
        ApplePackage.Configuration.deviceIdentifier = guid
        var apAccount = makeApplePackageAccount(from: account)
        let software = makeSoftware(from: app)

        do {
            try await ApplePackage.Purchase.purchase(account: &apAccount, app: software)
            return makeStoreAccount(from: apAccount, fallbackStorefrontID: account.storefrontID)
        } catch {
            let msg = error.localizedDescription
            if msg.localizedCaseInsensitiveContains("already") || msg.contains("5002") {
                throw StoreError.alreadyOwned
            }
            if msg.localizedCaseInsensitiveContains("password token") || msg.contains("2034") || msg.contains("2042") {
                throw StoreError.passwordTokenExpired
            }
            throw StoreError.invalidResponse(msg)
        }
    }

    // MARK: - Version History

    public func fetchVersionIdentifiers(
        account: StoreAccount,
        bundleID: String,
        guid: String
    ) async throws -> ([String], StoreAccount) {
        ApplePackage.Configuration.deviceIdentifier = guid
        var apAccount = makeApplePackageAccount(from: account)

        do {
            let ids = try await ApplePackage.VersionFinder.list(
                account: &apAccount,
                bundleIdentifier: bundleID
            )
            let updatedAccount = makeStoreAccount(from: apAccount, fallbackStorefrontID: account.storefrontID)
            return (ids.reversed(), updatedAccount)
        } catch ApplePackage.ApplePackageError.licenseRequired {
            throw StoreError.licenseRequired
        } catch {
            let msg = error.localizedDescription
            if msg.localizedCaseInsensitiveContains("password token") || msg.contains("2034") || msg.contains("2042") {
                throw StoreError.passwordTokenExpired
            }
            throw StoreError.invalidResponse(msg)
        }
    }

    // MARK: - Download Metadata & Signed CDN URL

    public func fetchDownloadPayload(
        account: StoreAccount,
        app: StoreAppItem,
        externalVersionID: String? = nil,
        guid: String
    ) async throws -> (StoreDownloadPayload, StoreAccount) {
        ApplePackage.Configuration.deviceIdentifier = guid
        var apAccount = makeApplePackageAccount(from: account)
        let software = makeSoftware(from: app)

        do {
            let output = try await ApplePackage.Download.download(
                account: &apAccount,
                app: software,
                externalVersionID: externalVersionID
            )
            guard let downloadURL = URL(string: output.downloadURL) else {
                throw StoreError.noDownloadDataFound
            }

            let sinfs = output.sinfs.map { StoreSinf(id: Int($0.id), data: $0.sinf) }
            var versionIdentifiers: [String] = []
            var extVerId: String? = externalVersionID
            var minOS: String? = app.minimumOSVersion

            if let metaDict = (try? PropertyListSerialization.propertyList(from: output.iTunesMetadata, options: [], format: nil)) as? [String: Any] {
                if let rawVersions = metaDict["softwareVersionExternalIdentifiers"] as? [Any] {
                    versionIdentifiers = rawVersions.map { "\($0)" }.reversed()
                }
                if extVerId == nil, let rawExt = metaDict["softwareVersionExternalIdentifier"] {
                    extVerId = "\(rawExt)"
                }
                if let m = metaDict["minimumOSVersion"] as? String {
                    minOS = m
                }
            }

            let payload = StoreDownloadPayload(
                downloadURL: downloadURL,
                sinfs: sinfs,
                metadataPlistData: output.iTunesMetadata,
                bundleId: app.bundleId,
                bundleShortVersionString: output.bundleShortVersionString,
                bundleVersion: output.bundleVersion,
                externalVersionId: extVerId,
                versionIdentifiers: versionIdentifiers,
                minimumOSVersion: minOS
            )
            let updatedAccount = makeStoreAccount(from: apAccount, fallbackStorefrontID: account.storefrontID)
            return (payload, updatedAccount)
        } catch ApplePackage.ApplePackageError.licenseRequired {
            throw StoreError.licenseRequired
        } catch let error as StoreError {
            throw error
        } catch {
            let msg = error.localizedDescription
            if msg.localizedCaseInsensitiveContains("password token") || msg.contains("2034") || msg.contains("2042") {
                throw StoreError.passwordTokenExpired
            }
            throw StoreError.invalidResponse(msg)
        }
    }

    // MARK: - Model Converters

    private func makeStoreAccount(from ap: ApplePackage.Account, fallbackStorefrontID: String) -> StoreAccount {
        let normalizedStore = StorefrontCatalog.normalizeStorefrontID(ap.store)
        let encodedCookies = try? JSONEncoder().encode(ap.cookie)
        return StoreAccount(
            email: ap.email,
            firstName: ap.firstName,
            lastName: ap.lastName,
            dsid: ap.directoryServicesIdentifier,
            passwordToken: ap.passwordToken,
            storefrontID: normalizedStore.isEmpty ? fallbackStorefrontID : normalizedStore,
            pod: ap.pod,
            password: ap.password,
            cookiesData: encodedCookies,
            lastAuthenticatedAt: Date()
        )
    }

    private func makeApplePackageAccount(from account: StoreAccount) -> ApplePackage.Account {
        let cookies: [ApplePackage.Cookie]
        if let data = account.cookiesData,
           let decoded = try? JSONDecoder().decode([ApplePackage.Cookie].self, from: data) {
            cookies = decoded
        } else {
            cookies = []
        }

        return ApplePackage.Account(
            email: account.email,
            password: account.password ?? "",
            appleId: account.email,
            store: account.storefrontID,
            firstName: account.firstName,
            lastName: account.lastName,
            passwordToken: account.passwordToken,
            directoryServicesIdentifier: account.dsid,
            cookie: cookies,
            pod: account.pod
        )
    }

    private func makeSoftware(from app: StoreAppItem) -> ApplePackage.Software {
        ApplePackage.Software(
            id: app.trackId,
            bundleID: app.bundleId,
            name: app.name,
            version: app.version,
            price: app.price,
            artistName: app.sellerName,
            sellerName: app.sellerName,
            description: app.description ?? "",
            averageUserRating: 0,
            userRatingCount: 0,
            artworkUrl: app.artworkURL,
            screenshotUrls: [],
            minimumOsVersion: app.minimumOSVersion ?? "15.0",
            fileSizeBytes: app.fileSizeBytes.map(String.init),
            releaseDate: "",
            formattedPrice: app.formattedPrice,
            primaryGenreName: "App"
        )
    }

    // MARK: - Networking Helper

    private func perform(_ request: URLRequest, using session: URLSession) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw StoreError.invalidResponse("Non-HTTP response received.")
            }
            return (data, http)
        } catch let error as StoreError {
            throw error
        } catch {
            throw StoreError.networkFailure(error.localizedDescription)
        }
    }
}
