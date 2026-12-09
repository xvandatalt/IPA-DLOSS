import Foundation

/// Preserves HTTP POST method & body on Apple Store 302 redirects (required for `authenticateAccount`).
private final class ManualRedirectDelegate: NSObject, URLSessionTaskDelegate {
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

public actor AppleStoreClient {
    public static let defaultUserAgent = "Configurator/2.20 (Macintosh; OS X 15.0; 24A335) AppleWebKit/1624.2.5.11.4"

    private let session: URLSession
    private let noRedirectSession: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        let stdConfig = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        stdConfig.httpCookieAcceptPolicy = .always
        stdConfig.httpShouldSetCookies = true
        stdConfig.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: stdConfig)

        let noRedirConfig = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        noRedirConfig.httpCookieAcceptPolicy = .always
        noRedirConfig.httpShouldSetCookies = true
        noRedirConfig.timeoutIntervalForRequest = 30
        self.noRedirectSession = URLSession(
            configuration: noRedirConfig,
            delegate: ManualRedirectDelegate(),
            delegateQueue: nil
        )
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
            // Fall back to keyword search if a dotted string wasn't actually a Bundle ID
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

    // MARK: - Bag & Authentication

    public func fetchBagAuthEndpoint(guid: String) async -> URL {
        guard let url = URL(string: "https://init.itunes.apple.com/bag.xml?guid=\(guid)") else {
            return AppleStoreResponseParser.defaultAuthEndpoint
        }
        var request = URLRequest(url: url)
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/xml", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await perform(request, using: session)
            guard (200..<300).contains(response.statusCode) else {
                return AppleStoreResponseParser.defaultAuthEndpoint
            }
            return AppleStoreResponseParser.parseBagAuthEndpoint(from: data)
        } catch {
            return AppleStoreResponseParser.defaultAuthEndpoint
        }
    }

    public func authenticate(
        email: String,
        password: String,
        authCode: String?,
        guid: String,
        storefrontID: String = StorefrontCatalog.defaultStorefront.id
    ) async throws -> StoreAccount {
        let baseEndpoint = await fetchBagAuthEndpoint(guid: guid)
        let combinedPassword = password + (authCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")

        let bodyDict: [String: Any] = [
            "appleId": email,
            "attempt": (authCode?.isEmpty == false) ? "2" : "4",
            "createSession": "true",
            "guid": guid,
            "password": combinedPassword,
            "rmp": "0",
            "why": "signIn"
        ]
        let bodyData = try PropertyListSerialization.data(fromPropertyList: bodyDict, format: .xml, options: 0)

        var currentURL = appendGUID(guid, to: baseEndpoint)
        var lastData = Data()
        var lastHeaders: [String: String] = [:]

        // Follow up to 4 redirects while preserving HTTP POST and plist body
        for _ in 0..<4 {
            var request = URLRequest(url: currentURL)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            request.setValue("application/x-apple-plist", forHTTPHeaderField: "Content-Type")
            request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("\(storefrontID)-1,29", forHTTPHeaderField: "X-Apple-Store-Front")

            let (data, response) = try await perform(request, using: noRedirectSession)
            lastData = data
            lastHeaders = stringHeaders(from: response)

            if (300..<400).contains(response.statusCode),
               let location = lastHeaders.first(where: { $0.key.lowercased() == "location" })?.value,
               let redirectURL = URL(string: location) {
                currentURL = redirectURL
                continue
            }
            break
        }

        return try AppleStoreResponseParser.parseAuthenticationResponse(
            data: lastData,
            headers: lastHeaders,
            email: email,
            fallbackStorefrontID: storefrontID
        )
    }

    // MARK: - Purchase Free App License

    public func purchaseFreeApp(
        account: StoreAccount,
        appID: Int64,
        guid: String
    ) async throws {
        let host = buyHost(for: account)
        guard let url = URL(string: "https://\(host)/WebObjects/MZFinance.woa/wa/buyProduct") else {
            throw StoreError.invalidURL
        }

        let payload: [String: Any] = [
            "appExtVrsId": "0",
            "hasAskedToFulfillPreorder": "true",
            "buyWithoutAuthorization": "true",
            "hasDoneAgeCheck": "true",
            "guid": guid,
            "needDiv": "0",
            "origPage": "Software-\(appID)",
            "origPageLocation": "Buy",
            "price": "0",
            "pricingParameters": "STDQ",
            "productType": "C",
            "salableAdamId": String(appID)
        ]

        let bodyData = try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/x-apple-plist", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(account.dsid, forHTTPHeaderField: "X-Dsid")
        request.setValue(account.dsid, forHTTPHeaderField: "iCloud-DSID")
        request.setValue(account.passwordToken, forHTTPHeaderField: "X-Token")
        request.setValue("\(account.storefrontID)-1,29", forHTTPHeaderField: "X-Apple-Store-Front")

        let (data, response) = try await perform(request, using: session)
        guard (200..<400).contains(response.statusCode) else {
            if response.statusCode == 500 {
                throw StoreError.licenseRequired
            }
            throw StoreError.networkFailure("Purchase request returned HTTP \(response.statusCode)")
        }

        try AppleStoreResponseParser.parsePurchaseResponse(data: data)
    }

    // MARK: - Download Metadata & Version History

    public func fetchDownloadPayload(
        account: StoreAccount,
        appID: Int64,
        externalVersionID: String? = nil,
        guid: String
    ) async throws -> StoreDownloadPayload {
        let host = buyHost(for: account)
        guard let url = URL(string: "https://\(host)/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=\(guid)") else {
            throw StoreError.invalidURL
        }

        var payload: [String: Any] = [
            "creditDisplay": "",
            "guid": guid,
            "salableAdamId": String(appID)
        ]
        if let verID = externalVersionID?.trimmingCharacters(in: .whitespacesAndNewlines), !verID.isEmpty {
            payload["externalVersionId"] = verID
        }

        let bodyData = try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/x-apple-plist", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(account.dsid, forHTTPHeaderField: "X-Dsid")
        request.setValue(account.dsid, forHTTPHeaderField: "iCloud-DSID")
        request.setValue(account.passwordToken, forHTTPHeaderField: "X-Token")
        request.setValue("\(account.storefrontID)-1,29", forHTTPHeaderField: "X-Apple-Store-Front")

        let (data, response) = try await perform(request, using: session)
        guard (200..<400).contains(response.statusCode) else {
            throw StoreError.networkFailure("Download request returned HTTP \(response.statusCode)")
        }

        return try AppleStoreResponseParser.parseDownloadResponse(data: data)
    }

    // MARK: - Helpers

    private func buyHost(for account: StoreAccount) -> String {
        if let pod = account.pod?.trimmingCharacters(in: .whitespacesAndNewlines), !pod.isEmpty {
            return "p\(pod)-buy.itunes.apple.com"
        }
        return "p25-buy.itunes.apple.com"
    }

    private func appendGUID(_ guid: String, to url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == "guid" }) {
            items.append(URLQueryItem(name: "guid", value: guid))
            components.queryItems = items
        }
        return components.url ?? url
    }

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

    private func stringHeaders(from response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let k = key as? String, let v = value as? String {
                result[k] = v
            }
        }
        return result
    }
}
