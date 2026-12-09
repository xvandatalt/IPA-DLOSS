import Foundation

public struct Storefront: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let countryCode: String
    public let name: String

    public init(id: String, countryCode: String, name: String) {
        self.id = id
        self.countryCode = countryCode
        self.name = name
    }

    public var displayTitle: String {
        "\(name) (\(countryCode))"
    }
}

public struct StoreAccount: Identifiable, Hashable, Codable, Sendable {
    public var id: String { email.lowercased() }
    public let email: String
    public var firstName: String
    public var lastName: String
    public var dsid: String
    public var passwordToken: String
    public var storefrontID: String
    public var pod: String?
    public var password: String?
    public var cookiesData: Data?
    public var lastAuthenticatedAt: Date

    public init(
        email: String,
        firstName: String = "",
        lastName: String = "",
        dsid: String,
        passwordToken: String,
        storefrontID: String,
        pod: String? = nil,
        password: String? = nil,
        cookiesData: Data? = nil,
        lastAuthenticatedAt: Date = Date()
    ) {
        self.email = email
        self.firstName = firstName
        self.lastName = lastName
        self.dsid = dsid
        self.passwordToken = passwordToken
        self.storefrontID = storefrontID
        self.pod = pod
        self.password = password
        self.cookiesData = cookiesData
        self.lastAuthenticatedAt = lastAuthenticatedAt
    }

    public var fullName: String {
        let joined = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
        return joined.isEmpty ? email : joined
    }

    public var countryCode: String {
        StorefrontCatalog.countryCode(forStorefrontID: storefrontID) ?? "US"
    }

    public var storageKey: String {
        let allowed = CharacterSet.alphanumerics
        let cleaned = email.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(cleaned)
    }
}

public struct StoreAppItem: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64 { trackId }
    public let trackId: Int64
    public let bundleId: String
    public let name: String
    public let version: String
    public let sellerName: String
    public let price: Double
    public let formattedPrice: String
    public let artworkURL: String
    public let storeURL: String
    public let fileSizeBytes: Int64?
    public let minimumOSVersion: String?
    public let description: String?
    public let releaseNotes: String?

    public init(
        trackId: Int64,
        bundleId: String,
        name: String,
        version: String,
        sellerName: String,
        price: Double,
        formattedPrice: String,
        artworkURL: String,
        storeURL: String,
        fileSizeBytes: Int64? = nil,
        minimumOSVersion: String? = nil,
        description: String? = nil,
        releaseNotes: String? = nil
    ) {
        self.trackId = trackId
        self.bundleId = bundleId
        self.name = name
        self.version = version
        self.sellerName = sellerName
        self.price = price
        self.formattedPrice = formattedPrice
        self.artworkURL = artworkURL
        self.storeURL = storeURL
        self.fileSizeBytes = fileSizeBytes
        self.minimumOSVersion = minimumOSVersion
        self.description = description
        self.releaseNotes = releaseNotes
    }

    public var isFree: Bool {
        price <= 0.0
    }
}

public struct StoreSinf: Equatable, Sendable {
    public let id: Int
    public let data: Data

    public init(id: Int, data: Data) {
        self.id = id
        self.data = data
    }
}

public struct StoreDownloadPayload: Sendable {
    public let downloadURL: URL
    public let sinfs: [StoreSinf]
    public let metadataPlistData: Data?
    public let bundleId: String?
    public let bundleShortVersionString: String?
    public let bundleVersion: String?
    public let externalVersionId: String?
    public let versionIdentifiers: [String]
    public let minimumOSVersion: String?

    public init(
        downloadURL: URL,
        sinfs: [StoreSinf],
        metadataPlistData: Data?,
        bundleId: String?,
        bundleShortVersionString: String?,
        bundleVersion: String?,
        externalVersionId: String?,
        versionIdentifiers: [String],
        minimumOSVersion: String?
    ) {
        self.downloadURL = downloadURL
        self.sinfs = sinfs
        self.metadataPlistData = metadataPlistData
        self.bundleId = bundleId
        self.bundleShortVersionString = bundleShortVersionString
        self.bundleVersion = bundleVersion
        self.externalVersionId = externalVersionId
        self.versionIdentifiers = versionIdentifiers
        self.minimumOSVersion = minimumOSVersion
    }
}

public enum SearchInputType: Equatable, Sendable {
    case appID(Int64, countryCode: String?)
    case bundleID(String)
    case keyword(String)
}

public struct DownloadedIPARecord: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let accountEmail: String
    public let appId: Int64
    public let bundleId: String
    public let name: String
    public let version: String
    public let externalVersionId: String?
    public let minimumOSVersion: String?
    public let artworkURL: String
    public let fileName: String
    public let fileSize: Int64
    public let downloadedAt: Date

    public init(
        id: UUID = UUID(),
        accountEmail: String,
        appId: Int64,
        bundleId: String,
        name: String,
        version: String,
        externalVersionId: String?,
        minimumOSVersion: String?,
        artworkURL: String,
        fileName: String,
        fileSize: Int64,
        downloadedAt: Date = Date()
    ) {
        self.id = id
        self.accountEmail = accountEmail
        self.appId = appId
        self.bundleId = bundleId
        self.name = name
        self.version = version
        self.externalVersionId = externalVersionId
        self.minimumOSVersion = minimumOSVersion
        self.artworkURL = artworkURL
        self.fileName = fileName
        self.fileSize = fileSize
        self.downloadedAt = downloadedAt
    }
}
