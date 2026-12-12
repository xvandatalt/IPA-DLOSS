import Foundation
import SAPCore

/// Prevents URLSession from converting Apple Store 302 POST redirects into GET requests.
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

/// Pure iOS `URLSession` Apple Store client combining:
/// 1. SAP v200 `X-Apple-ActionSignature` signing (`SAPCore`), and
/// 2. Native on-device AppleMediaServices / AuthKit attestation (`X-Apple-AMD` / `X-Apple-AMD-M` / `kbsync`)
///    when installed with TrollStore entitlements.
public actor AppleStoreClient {
    public static let defaultUserAgent = "Configurator/2.21 (Macintosh; OS X 27.0.1; 26A434) AppleWebKit/0625.2.5.11.6"

    private struct PendingAuthSession {
        let email: String
        let signer: SAPSigner
        var endpoint: URL
        var storefrontID: String
        var pod: String?
        let finishProvisioningURL: String
        let syncMachineURL: String
        let cookieStorage: HTTPCookieStorage
    }

    private struct StoredCookie: Codable {
        let name: String
        let value: String
        let domain: String
        let path: String
        let isSecure: Bool
        let expiresDate: Date?
    }

    private let session: URLSession
    private var pendingAuth: PendingAuthSession?

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        let stdConfig = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        stdConfig.httpCookieAcceptPolicy = .always
        stdConfig.httpShouldSetCookies = true
        stdConfig.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: stdConfig)
    }

    public func resetAuthenticationSession() {
        pendingAuth = nil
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

    // MARK: - Bag Discovery

    private func fetchBagDictionary(guid: String) async throws -> [String: Any] {
        guard let url = URL(string: "https://init.itunes.apple.com/bag.xml?ix=6&guid=\(guid)") else {
            throw StoreError.invalidURL
        }
        var request = URLRequest(url: url)
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/xml", forHTTPHeaderField: "Accept")

        let (data, response) = try await perform(request, using: session)
        guard (200..<300).contains(response.statusCode) else {
            throw StoreError.networkFailure("Bag request failed (HTTP \(response.statusCode))")
        }

        var plistData = data
        if let xml = String(data: data, encoding: .utf8),
           let start = xml.range(of: "<plist"),
           let end = xml.range(of: "</plist>"),
           start.lowerBound < end.upperBound {
            plistData = Data(xml[start.lowerBound..<end.upperBound].utf8)
        }

        guard let dict = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
            throw StoreError.invalidResponse("Unable to parse Apple URL bag.")
        }
        return dict
    }

    private func normalizeAuthEndpoint(_ rawURLString: String) throws -> URL {
        guard var comps = URLComponents(string: rawURLString),
              let host = comps.host?.lowercased() else {
            throw StoreError.invalidURL
        }

        // Match Apple Configurator / ipatool v2.8.1:
        // - Legacy buy.itunes.apple.com requires trailing slash on /authenticate/
        // - Native auth.itunes.apple.com/auth/v1/native MUST retain its exact path with NO /fast/ and NO ?guid= query!
        if host == "buy.itunes.apple.com" || host.hasSuffix("-buy.itunes.apple.com") {
            if comps.path == "/WebObjects/MZFinance.woa/wa/authenticate" {
                comps.path = "/WebObjects/MZFinance.woa/wa/authenticate/"
            }
        }

        guard let url = comps.url else { throw StoreError.invalidURL }
        return url
    }

    private func bagStringValue(_ key: String, in bag: [String: Any]) -> String? {
        if let nested = (bag["urlBag"] as? [String: Any])?[key] as? String, !nested.isEmpty {
            return nested
        }
        if let top = bag[key] as? String, !top.isEmpty {
            return top
        }
        return nil
    }

    private func resolveAuthEndpoint(from bag: [String: Any]) throws -> URL {
        let rawURLString = bagStringValue("authenticateAccount", in: bag)
            ?? "https://auth.itunes.apple.com/auth/v1/native"
        return try normalizeAuthEndpoint(rawURLString)
    }

    // MARK: - SAP v200 + Native AMSAnisette Attested Authentication

    private enum AttestationStage: String {
        case storeAMD = "store-amd"
        case machineFull = "machine-full"
        case machineStripped = "machine-stripped-rp"
    }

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

        var authState: PendingAuthSession
        if !normalizedCode.isEmpty,
           let existing = pendingAuth,
           existing.email.caseInsensitiveCompare(normalizedEmail) == .orderedSame {
            authState = existing
        } else {
            let bag = try await fetchBagDictionary(guid: guid)
            let endpoint = try resolveAuthEndpoint(from: bag)
            let finishURL = bagStringValue("amd-finish-provisioning", in: bag)
                ?? "https://auth.itunes.apple.com/auth/v1/otp/1.5/finish"
            let syncURL = bagStringValue("amd-sync-machine", in: bag)
                ?? "https://auth.itunes.apple.com/auth/v1/otp/1.5/sync"
            let sapSigner = try await SAPSigner.connect(
                userAgent: Self.defaultUserAgent,
                session: session
            )
            let cookieStorage = HTTPCookieStorage()
            authState = PendingAuthSession(
                email: normalizedEmail,
                signer: sapSigner,
                endpoint: endpoint,
                storefrontID: storefrontID,
                pod: nil,
                finishProvisioningURL: finishURL,
                syncMachineURL: syncURL,
                cookieStorage: cookieStorage
            )
            pendingAuth = authState
        }

        let noRedirectConfig = URLSessionConfiguration.ephemeral
        noRedirectConfig.httpCookieStorage = authState.cookieStorage
        noRedirectConfig.httpCookieAcceptPolicy = .always
        noRedirectConfig.httpShouldSetCookies = true
        noRedirectConfig.timeoutIntervalForRequest = 30
        let authSession = URLSession(
            configuration: noRedirectConfig,
            delegate: ManualRedirectDelegate(),
            delegateQueue: nil
        )
        defer { authSession.finishTasksAndInvalidate() }

        var attemptNumber = normalizedCode.isEmpty ? 1 : 2
        var redirects = 0
        var amdActionRetries = 0
        var transientRetries = 0
        var lastAttestationError: String?
        var attestationStage: AttestationStage = .storeAMD

        for _ in 0..<12 {
            let params: [String: String] = [
                "appleId": normalizedEmail,
                "attempt": String(attemptNumber),
                "guid": guid,
                "password": "\(password)\(normalizedCode)",
                "rmp": "0",
                "why": "signIn"
            ]
            let bodyData = try PropertyListSerialization.data(fromPropertyList: params, format: .xml, options: 0)
            let signature = try await authState.signer.sign(bodyData)

            var request = URLRequest(url: authState.endpoint)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/x-apple-plist", forHTTPHeaderField: "Content-Type")
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            request.setValue("\(authState.storefrontID)-1,29", forHTTPHeaderField: "X-Apple-Store-Front")
            request.setValue(signature.base64EncodedString(), forHTTPHeaderField: "X-Apple-ActionSignature")

            // Select attestation headers matching Apple Configurator / ipatool v2.8.1 flow:
            // 1. storeAMD: genuine AMSAnisette Type-2 (X-Apple-AMD + X-Apple-AMD-M) if already provisioned
            // 2. machineFull: AuthKit + AKDevice + X-Apple-I-MD-LU (triggers X-Apple-AMD-Action: RP)
            // 3. machineStripped: after RP, strips X-Apple-AMD / X-Apple-AMD-M / X-Apple-I-MD-RINFO (triggers SP)
            var amdHeaders: [String: String] = [:]
            switch attestationStage {
            case .storeAMD:
                let (storeHeaders, storeErr) = await fetchNativeStoreAMDHeaders(for: request)
                if !storeHeaders.isEmpty {
                    amdHeaders = storeHeaders
                } else {
                    if let storeErr { lastAttestationError = storeErr }
                    attestationStage = .machineFull
                    let (machHeaders, machErr) = await fetchNativeMachineHeaders(strippingMD: false)
                    amdHeaders = machHeaders
                    if let machErr { lastAttestationError = machErr }
                }
            case .machineFull:
                let (machHeaders, machErr) = await fetchNativeMachineHeaders(strippingMD: false)
                amdHeaders = machHeaders
                if let machErr { lastAttestationError = machErr }
            case .machineStripped:
                let (machHeaders, machErr) = await fetchNativeMachineHeaders(strippingMD: true)
                amdHeaders = machHeaders
                if let machErr { lastAttestationError = machErr }
            }

            for (headerKey, headerVal) in amdHeaders {
                request.setValue(headerVal, forHTTPHeaderField: headerKey)
            }

            if let cookies = authState.cookieStorage.cookies(for: authState.endpoint), !cookies.isEmpty {
                for (k, v) in HTTPCookie.requestHeaderFields(with: cookies) {
                    request.setValue(v, forHTTPHeaderField: k)
                }
            }

            let (data, response) = try await perform(request, using: authSession)
            let headers = stringHeaders(from: response)

            if let rawSF = headerValue("x-set-apple-store-front", in: headers), !rawSF.isEmpty {
                let normalized = StorefrontCatalog.normalizeStorefrontID(rawSF)
                if !normalized.isEmpty {
                    authState.storefrontID = normalized
                }
            }
            if let podVal = headerValue("pod", in: headers), !podVal.isEmpty {
                authState.pod = podVal
            }

            // 1. Handle Apple Store AMD provisioning actions (RP -> SP -> Type-2 proof, or SM)
            if let rawAction = headerValue("x-apple-amd-action", in: headers)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawAction.isEmpty {
                let actionUpper = rawAction.uppercased()
                let actionData = headerValue("x-apple-amd-data", in: headers)
                guard amdActionRetries < 4 else {
                    pendingAuth = nil
                    throw StoreError.invalidResponse("Apple kept requesting AMD action '\(actionUpper)' after retries.")
                }
                amdActionRetries += 1

                if actionUpper == "RP" {
                    // Erase any stale Type-2 slot and retry WITHOUT X-Apple-AMD / X-Apple-AMD-M / X-Apple-I-MD-RINFO
                    _ = await performNativeStoreProvisioning(
                        actionName: "RP",
                        actionDataBase64: actionData,
                        finishURL: authState.finishProvisioningURL,
                        syncURL: authState.syncMachineURL
                    )
                    attestationStage = .machineStripped
                    continue
                } else if actionUpper == "SP" {
                    let (ok, provErr) = await performNativeStoreProvisioning(
                        actionName: "SP",
                        actionDataBase64: actionData,
                        finishURL: authState.finishProvisioningURL,
                        syncURL: authState.syncMachineURL
                    )
                    if !ok {
                        pendingAuth = nil
                        throw StoreError.invalidResponse(
                            "Apple Store Type-2 provisioning (SP) failed: \(provErr ?? "AMSAnisetteProvisionTask returned false")."
                        )
                    }
                    attestationStage = .storeAMD
                    continue
                } else {
                    let (ok, syncErr) = await performNativeStoreProvisioning(
                        actionName: actionUpper,
                        actionDataBase64: actionData,
                        finishURL: authState.finishProvisioningURL,
                        syncURL: authState.syncMachineURL
                    )
                    if !ok, let syncErr {
                        lastAttestationError = syncErr
                    }
                    attestationStage = .storeAMD
                    continue
                }
            }

            // 2. Follow explicit Apple HTTPS redirects while preserving POST + SAP + AMD
            if [301, 302, 303, 307, 308].contains(response.statusCode),
               let location = headerValue("location", in: headers), !location.isEmpty {
                guard redirects < 4,
                      let resolved = URL(string: location, relativeTo: authState.endpoint)?.absoluteURL,
                      resolved.scheme?.lowercased() == "https",
                      let host = resolved.host?.lowercased(),
                      host == "apple.com" || host.hasSuffix(".apple.com") else {
                    pendingAuth = nil
                    throw StoreError.invalidResponse("Invalid redirect during Apple authentication (HTTP \(response.statusCode)).")
                }
                authState.endpoint = (try? normalizeAuthEndpoint(resolved.absoluteString)) ?? resolved
                pendingAuth = authState
                redirects += 1
                continue
            }

            // 3. Handle Apple edge transient/attestation rejections (204, 301/302 without Location, 403, 404, 429, 5xx)
            let isEdgeRejection = [204, 301, 302, 403, 404, 429, 500, 502, 503, 504].contains(response.statusCode)
            if isEdgeRejection {
                if transientRetries < 2 {
                    transientRetries += 1
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    continue
                }

                pendingAuth = nil
                if amdHeaders.isEmpty {
                    let reason = lastAttestationError ?? "Native AMSAnisette returned no X-Apple-AMD headers."
                    throw StoreError.invalidResponse(
                        "Apple rejected sign-in (HTTP \(response.statusCode)) because Device Attestation headers were missing. Install the TrollStore `.tipa` build for native attestation. (\(reason))"
                    )
                }
                let keysSummary = amdHeaders.keys.sorted().joined(separator: ",")
                let fullURL = authState.endpoint.absoluteString
                let amdActionHdr = headerValue("x-apple-amd-action", in: headers) ?? "none"
                throw StoreError.networkFailure(
                    "Apple authentication returned HTTP \(response.statusCode) at \(fullURL) [stage=\(attestationStage.rawValue), amdAction=\(amdActionHdr), hdrs=\(amdHeaders.count): \(keysSummary)]."
                )
            }

            guard response.statusCode == 200 else {
                pendingAuth = nil
                throw StoreError.networkFailure("Apple authentication returned HTTP \(response.statusCode).")
            }

            guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                pendingAuth = nil
                throw StoreError.invalidResponse("Unable to decode authentication plist (body \(data.count) bytes).")
            }

            let failureType = stringValue(plist["failureType"])
            let customerMessage = stringValue(plist["customerMessage"])
            let dialogExplanation = (plist["dialog"] as? [String: Any])?["explanation"] as? String

            if let ft = failureType, ft.isEmpty, normalizedCode.isEmpty,
               customerMessage == "MZFinance.BadLogin.Configurator_message" {
                pendingAuth = authState
                throw StoreError.twoFactorRequired(
                    message: "Enter the 6-digit verification code sent to your trusted Apple device."
                )
            }

            if failureType == "-5000" {
                if attemptNumber == 1 {
                    attemptNumber = 2
                    continue
                }
                pendingAuth = nil
                throw StoreError.invalidCredentials(dialogExplanation ?? customerMessage ?? "Invalid Apple ID or password.")
            }

            if failureType == "5005" {
                pendingAuth = authState
                throw StoreError.twoFactorRequired(message: "Invalid 2FA verification code. Please try again.")
            }

            guard let passwordToken = stringValue(plist["passwordToken"]), !passwordToken.isEmpty,
                  let dsid = stringValue(plist["dsPersonId"]) ?? stringValue(plist["dsid"]), !dsid.isEmpty else {
                pendingAuth = nil
                throw StoreError.invalidCredentials(dialogExplanation ?? customerMessage ?? "Authentication failed.")
            }

            let accountInfo = plist["accountInfo"] as? [String: Any]
            let address = accountInfo?["address"] as? [String: Any]
            let firstName = stringValue(address?["firstName"]) ?? ""
            let lastName = stringValue(address?["lastName"]) ?? ""
            let resolvedEmail = stringValue(accountInfo?["appleId"]) ?? normalizedEmail

            let cookiesData = encodeCookies(from: authState.cookieStorage)
            pendingAuth = nil

            return StoreAccount(
                email: resolvedEmail,
                firstName: firstName,
                lastName: lastName,
                dsid: dsid,
                passwordToken: passwordToken,
                storefrontID: authState.storefrontID,
                pod: authState.pod,
                password: password,
                cookiesData: cookiesData,
                lastAuthenticatedAt: Date()
            )
        }

        pendingAuth = nil
        throw StoreError.invalidResponse("Authentication attempt limit exceeded.")
    }

    // MARK: - Purchase Free App License

    public func purchaseFreeApp(
        account: StoreAccount,
        app: StoreAppItem,
        guid: String
    ) async throws -> StoreAccount {
        guard app.isFree else {
            throw StoreError.invalidResponse("Only free applications can be acquired inside IPA-DLOSS.")
        }

        do {
            return try await purchaseWithParams(account: account, appID: app.trackId, guid: guid, pricingParameters: "STDQ")
        } catch StoreError.itemTemporarilyUnavailable {
            return try await purchaseWithParams(account: account, appID: app.trackId, guid: guid, pricingParameters: "GAME")
        }
    }

    private func purchaseWithParams(
        account: StoreAccount,
        appID: Int64,
        guid: String,
        pricingParameters: String
    ) async throws -> StoreAccount {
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
            "pricingParameters": pricingParameters,
            "productType": "C",
            "salableAdamId": String(appID)
        ]

        let bodyData = try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
        var request = makeAuthenticatedRequest(url: url, body: bodyData, account: account)

        let (amdHeaders, _) = await fetchNativeAttestationHeaders(for: request)
        for (k, v) in amdHeaders {
            request.setValue(v, forHTTPHeaderField: k)
        }

        let cookieStorage = makeCookieStorage(from: account.cookiesData)
        attachCookies(from: cookieStorage, for: url, to: &request)

        let (data, response) = try await perform(request, using: session)
        storeResponseCookies(response, for: url, into: cookieStorage)

        guard (200..<400).contains(response.statusCode) else {
            if response.statusCode == 500 {
                throw StoreError.licenseRequired
            }
            throw StoreError.networkFailure("Purchase request returned HTTP \(response.statusCode)")
        }

        try AppleStoreResponseParser.parsePurchaseResponse(data: data)

        var updated = account
        updated.cookiesData = encodeCookies(from: cookieStorage)
        return updated
    }

    // MARK: - Version History & Download Metadata (with ent/download + kbsync)

    public func fetchVersionIdentifiers(
        account: StoreAccount,
        app: StoreAppItem,
        guid: String
    ) async throws -> ([String], StoreAccount) {
        let (payload, updatedAccount) = try await fetchDownloadPayload(
            account: account,
            app: app,
            externalVersionID: nil,
            guid: guid
        )
        return (payload.versionIdentifiers, updatedAccount)
    }

    public func fetchDownloadPayload(
        account: StoreAccount,
        app: StoreAppItem,
        externalVersionID: String? = nil,
        guid: String
    ) async throws -> (StoreDownloadPayload, StoreAccount) {
        let kbsyncData = await fetchKeybagSyncData(dsid: UInt64(account.dsid) ?? 0)
        let kbsyncBase64 = kbsyncData?.base64EncodedString()

        var candidateURLs: [URL] = []

        // Prefer bag's `ent/download` first when native FairPlay kbsync is available (returns full SINFs post-Nov 2026)
        if let bag = try? await fetchBagDictionary(guid: guid) {
            if let rawEnt = (bag["urlBag"] as? [String: Any])?["volumeStoreDownloadProduct"] as? String
                ?? bag["volumeStoreDownloadProduct"] as? String,
               let url = appendGUID(guid, to: rawEnt),
               kbsyncBase64 != nil {
                candidateURLs.append(url)
            }
            let host = buyHost(for: account)
            if let legacy = URL(string: "https://\(host)/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=\(guid)"),
               !candidateURLs.contains(legacy) {
                candidateURLs.append(legacy)
            }
            for key in ["volumeStoreDownloadProduct", "redownloadProduct"] {
                if let raw = (bag["urlBag"] as? [String: Any])?[key] as? String ?? bag[key] as? String,
                   let url = appendGUID(guid, to: raw),
                   !candidateURLs.contains(url) {
                    candidateURLs.append(url)
                }
            }
        } else {
            let host = buyHost(for: account)
            if let legacy = URL(string: "https://\(host)/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=\(guid)") {
                candidateURLs.append(legacy)
            }
        }

        let cookieStorage = makeCookieStorage(from: account.cookiesData)
        var lastError: Error = StoreError.noDownloadDataFound
        var fallbackWithoutSinf: (StoreDownloadPayload, StoreAccount)?

        for url in candidateURLs {
            var payload: [String: Any] = [
                "creditDisplay": "",
                "guid": guid,
                "salableAdamId": String(app.trackId)
            ]
            if let kbsyncBase64, url.path.localizedCaseInsensitiveContains("ent/download") {
                payload["kbsync"] = kbsyncBase64
            }
            if let verID = externalVersionID?.trimmingCharacters(in: .whitespacesAndNewlines), !verID.isEmpty {
                if url.path.localizedCaseInsensitiveContains("redownload") {
                    payload["appExtVrsId"] = verID
                } else {
                    payload["externalVersionId"] = verID
                }
            }

            let bodyData = try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
            var request = makeAuthenticatedRequest(url: url, body: bodyData, account: account)

            let (amdHeaders, _) = await fetchNativeAttestationHeaders(for: request)
            for (k, v) in amdHeaders {
                request.setValue(v, forHTTPHeaderField: k)
            }
            attachCookies(from: cookieStorage, for: url, to: &request)

            do {
                let (data, response) = try await perform(request, using: session)
                storeResponseCookies(response, for: url, into: cookieStorage)
                guard (200..<400).contains(response.statusCode) else {
                    lastError = StoreError.networkFailure("Download request returned HTTP \(response.statusCode)")
                    continue
                }
                let parsed = try AppleStoreResponseParser.parseDownloadResponse(data: data)
                var updated = account
                updated.cookiesData = encodeCookies(from: cookieStorage)

                if !parsed.sinfs.isEmpty {
                    return (parsed, updated)
                }
                // Keep as fallback if another endpoint returns full SINFs
                if fallbackWithoutSinf == nil {
                    fallbackWithoutSinf = (parsed, updated)
                }
            } catch StoreError.licenseRequired {
                throw StoreError.licenseRequired
            } catch StoreError.passwordTokenExpired {
                throw StoreError.passwordTokenExpired
            } catch {
                lastError = error
            }
        }

        if let fallbackWithoutSinf {
            return fallbackWithoutSinf
        }
        throw lastError
    }

    // MARK: - Native Attestation Bridge Wrappers (Background Thread)

    private func fetchNativeStoreAMDHeaders(for request: URLRequest) async -> ([String: String], String?) {
        await Task.detached(priority: .userInitiated) {
            var err: NSError?
            let headers = IPADLOSSNativeAttestation.storeAMDHeaders(for: request, error: &err)
            return (headers, err?.localizedDescription)
        }.value
    }

    private func fetchNativeMachineHeaders(strippingMD: Bool) async -> ([String: String], String?) {
        await Task.detached(priority: .userInitiated) {
            var err: NSError?
            let headers = IPADLOSSNativeAttestation.machineAnisetteHeaders(strippingMD: strippingMD, error: &err)
            return (headers, err?.localizedDescription)
        }.value
    }

    private func fetchNativeAttestationHeaders(for request: URLRequest) async -> ([String: String], String?) {
        await Task.detached(priority: .userInitiated) {
            var err: NSError?
            let headers = IPADLOSSNativeAttestation.attestationHeaders(for: request, error: &err)
            return (headers, err?.localizedDescription)
        }.value
    }

    private func performNativeStoreProvisioning(
        actionName: String,
        actionDataBase64: String?,
        finishURL: String,
        syncURL: String
    ) async -> (Bool, String?) {
        await Task.detached(priority: .userInitiated) {
            do {
                try IPADLOSSNativeAttestation.provisionStoreAnisette(
                    actionName: actionName,
                    actionDataBase64: actionDataBase64,
                    finishURL: finishURL,
                    syncURL: syncURL
                )
                return (true, nil)
            } catch {
                let ns = error as NSError
                let reason = ns.localizedFailureReason
                if let reason, !reason.isEmpty {
                    return (false, "\(ns.localizedDescription) (\(reason)) [\(ns.domain):\(ns.code)]")
                }
                return (false, "\(ns.localizedDescription) [\(ns.domain):\(ns.code)]")
            }
        }.value
    }

    private func handleNativeAMDAction(response: HTTPURLResponse) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            do {
                try IPADLOSSNativeAttestation.handleAMDResponse(response)
                return true
            } catch {
                return false
            }
        }.value
    }

    private func fetchKeybagSyncData(dsid: UInt64) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            try? IPADLOSSNativeAttestation.keybagSyncData(forDSID: dsid)
        }.value
    }

    // MARK: - Helpers

    private func appendGUID(_ guid: String, to rawURL: String) -> URL? {
        guard var comps = URLComponents(string: rawURL) else { return nil }
        var items = comps.queryItems ?? []
        items.removeAll { $0.name == "guid" }
        items.append(URLQueryItem(name: "guid", value: guid))
        comps.queryItems = items
        return comps.url
    }

    private func buyHost(for account: StoreAccount) -> String {
        if let pod = account.pod?.trimmingCharacters(in: .whitespacesAndNewlines), !pod.isEmpty {
            return "p\(pod)-buy.itunes.apple.com"
        }
        return "p25-buy.itunes.apple.com"
    }

    private func makeAuthenticatedRequest(url: URL, body: Data, account: StoreAccount) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/x-apple-plist", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(account.dsid, forHTTPHeaderField: "X-Dsid")
        request.setValue(account.dsid, forHTTPHeaderField: "iCloud-DSID")
        request.setValue(account.passwordToken, forHTTPHeaderField: "X-Token")
        request.setValue("\(account.storefrontID)-1,29", forHTTPHeaderField: "X-Apple-Store-Front")
        return request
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

    private func headerValue(_ name: String, in headers: [String: String]) -> String? {
        headers.first(where: { $0.key.caseInsensitiveCompare(name) == .orderedSame })?.value
    }

    private func stringValue(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private func makeCookieStorage(from data: Data?) -> HTTPCookieStorage {
        let storage = HTTPCookieStorage()
        guard let data, let stored = try? JSONDecoder().decode([StoredCookie].self, from: data) else {
            return storage
        }
        for item in stored {
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: item.name,
                .value: item.value,
                .domain: item.domain,
                .path: item.path
            ]
            if item.isSecure { props[.secure] = "TRUE" }
            if let exp = item.expiresDate { props[.expires] = exp }
            if let cookie = HTTPCookie(properties: props) {
                storage.setCookie(cookie)
            }
        }
        return storage
    }

    private func encodeCookies(from storage: HTTPCookieStorage) -> Data? {
        let items = (storage.cookies ?? []).map {
            StoredCookie(
                name: $0.name,
                value: $0.value,
                domain: $0.domain,
                path: $0.path,
                isSecure: $0.isSecure,
                expiresDate: $0.expiresDate
            )
        }
        return try? JSONEncoder().encode(items)
    }

    private func attachCookies(from storage: HTTPCookieStorage, for url: URL, to request: inout URLRequest) {
        if let cookies = storage.cookies(for: url), !cookies.isEmpty {
            for (k, v) in HTTPCookie.requestHeaderFields(with: cookies) {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }
    }

    private func storeResponseCookies(_ response: HTTPURLResponse, for url: URL, into storage: HTTPCookieStorage) {
        var headerFields: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                headerFields[ks] = vs
            }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        for cookie in cookies {
            storage.setCookie(cookie)
        }
    }
}
