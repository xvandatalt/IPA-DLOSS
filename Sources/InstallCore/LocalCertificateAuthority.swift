import Foundation
import Security

public struct GeneratedCertificateBundle {
    public let caCertificateDER: Data
    public let leafCertificateDER: Data
    public let leafPrivateKey: SecKey
    public let caCommonName: String
    public let hostname: String
}

/// Generates and stores a unique per-device RSA 2048-bit Local CA & TLS server identity inside the iOS Keychain.
/// Private keys are never committed to source control or shared across devices.
public final class LocalCertificateAuthority {
    public static let defaultHostname = "localhost.direct"

    private let leafKeyTag = "com.ipadloss.ota.leaf.privatekey"
    private let leafCertLabel = "IPA-DLOSS Local TLS Leaf"
    private let caCertLabel = "IPA-DLOSS Local Root CA"
    private let caDERDefaultsKey = "com.ipadloss.ota.ca_der"
    private let caNameDefaultsKey = "com.ipadloss.ota.ca_name"
    private let hostnameDefaultsKey = "com.ipadloss.ota.hostname"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var configuredHostname: String {
        get {
            let stored = defaults.string(forKey: hostnameDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (stored?.isEmpty == false) ? stored! : Self.defaultHostname
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(trimmed.isEmpty ? Self.defaultHostname : trimmed, forKey: hostnameDefaultsKey)
        }
    }

    public var hasStoredIdentity: Bool {
        loadServerIdentity() != nil && storedCACertificateDER() != nil
    }

    public func storedCACertificateDER() -> Data? {
        defaults.data(forKey: caDERDefaultsKey)
    }

    public func storedCACommonName() -> String {
        defaults.string(forKey: caNameDefaultsKey) ?? "IPA-DLOSS Local CA"
    }

    // MARK: - Pure Cryptographic Generation (Testable without Keychain Entitlements)

    public static func generateSelfSignedBundle(hostname: String = defaultHostname) throws -> GeneratedCertificateBundle {
        let caKey = try generateRSA2048Key()
        let leafKey = try generateRSA2048Key()

        let shortID = String(UUID().uuidString.prefix(6)).uppercased()
        let caCN = "IPA-DLOSS Local CA \(shortID)"
        let now = Date()

        // Root CA valid for 10 years
        let caNotBefore = now.addingTimeInterval(-3600)
        let caNotAfter = now.addingTimeInterval(3650 * 86400)
        let caCertDER = try buildCertificate(
            subjectCN: caCN,
            issuerCN: caCN,
            subjectPublicKey: try extractPublicKey(from: caKey),
            signingPrivateKey: caKey,
            notBefore: caNotBefore,
            notAfter: caNotAfter,
            isCA: true,
            sanHostnames: []
        )

        // Leaf server certificate valid for 365 days (strictly within Apple's <=398-day TLS trust policy)
        let leafNotBefore = now.addingTimeInterval(-3600)
        let leafNotAfter = now.addingTimeInterval(365 * 86400)
        var hosts = [hostname, "localhost"]
        if !hosts.contains(defaultHostname) {
            hosts.append(defaultHostname)
        }
        let leafCertDER = try buildCertificate(
            subjectCN: hostname,
            issuerCN: caCN,
            subjectPublicKey: try extractPublicKey(from: leafKey),
            signingPrivateKey: caKey,
            notBefore: leafNotBefore,
            notAfter: leafNotAfter,
            isCA: false,
            sanHostnames: hosts
        )

        return GeneratedCertificateBundle(
            caCertificateDER: caCertDER,
            leafCertificateDER: leafCertDER,
            leafPrivateKey: leafKey,
            caCommonName: caCN,
            hostname: hostname
        )
    }

    // MARK: - Keychain Persistence

    public func generateAndStorePerDeviceIdentity(hostname: String? = nil) throws {
        let targetHost = hostname ?? configuredHostname
        configuredHostname = targetHost
        deleteStoredIdentity()

        let bundle = try Self.generateSelfSignedBundle(hostname: targetHost)

        guard let leafCert = SecCertificateCreateWithData(nil, bundle.leafCertificateDER as CFData) else {
            throw StoreError.otaError("Generated leaf certificate could not be parsed by Security.framework.")
        }

        // Add leaf private key to Keychain
        let keyQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecValueRef as String: bundle.leafPrivateKey,
            kSecAttrApplicationTag as String: Data(leafKeyTag.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let keyStatus = SecItemAdd(keyQuery as CFDictionary, nil)
        guard keyStatus == errSecSuccess || keyStatus == errSecDuplicateItem else {
            throw StoreError.keychainFailure(keyStatus)
        }

        // Add leaf certificate to Keychain (paired with the leaf private key to form a SecIdentity)
        let certQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: leafCert,
            kSecAttrLabel as String: leafCertLabel,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let certStatus = SecItemAdd(certQuery as CFDictionary, nil)
        guard certStatus == errSecSuccess || certStatus == errSecDuplicateItem else {
            throw StoreError.keychainFailure(certStatus)
        }

        // Store public CA DER (non-secret public certificate) for .mobileconfig download
        defaults.set(bundle.caCertificateDER, forKey: caDERDefaultsKey)
        defaults.set(bundle.caCommonName, forKey: caNameDefaultsKey)
    }

    public func loadServerIdentity() -> SecIdentity? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecAttrLabel as String: leafCertLabel,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let ref = result,
              CFGetTypeID(ref) == SecIdentityGetTypeID() else {
            return nil
        }
        return (ref as! SecIdentity)
    }

    public func deleteStoredIdentity() {
        let keyQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(leafKeyTag.utf8)
        ]
        SecItemDelete(keyQuery as CFDictionary)

        let certQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: leafCertLabel
        ]
        SecItemDelete(certQuery as CFDictionary)

        let caQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: caCertLabel
        ]
        SecItemDelete(caQuery as CFDictionary)

        defaults.removeObject(forKey: caDERDefaultsKey)
        defaults.removeObject(forKey: caNameDefaultsKey)
    }

    // MARK: - Apple .mobileconfig Profile Builder (Public Root CA Only)

    public static func buildCAMobileConfig(caCertificateDER: Data, commonName: String) throws -> Data {
        let pemBody = caCertificateDER.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        let pemString = "-----BEGIN CERTIFICATE-----\n\(pemBody)\n-----END CERTIFICATE-----\n"
        let pemData = Data(pemString.utf8)

        let certPayload: [String: Any] = [
            "PayloadCertificateFileName": "ipadloss-local-ca.crt",
            "PayloadContent": pemData,
            "PayloadDescription": "Per-device local Root CA generated on this device for IPA-DLOSS OTA installations.",
            "PayloadDisplayName": commonName,
            "PayloadIdentifier": "com.ipadloss.localca.cert",
            "PayloadType": "com.apple.security.root",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1
        ]

        let rootProfile: [String: Any] = [
            "PayloadContent": [certPayload],
            "PayloadDescription": "Installs your device's unique IPA-DLOSS Local Root CA for local HTTPS OTA installation.",
            "PayloadDisplayName": commonName,
            "PayloadIdentifier": "com.ipadloss.localca.profile",
            "PayloadOrganization": "IPA-DLOSS (On-Device)",
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1
        ]

        return try PropertyListSerialization.data(fromPropertyList: rootProfile, format: .xml, options: 0)
    }

    // MARK: - Internal X.509 DER Construction

    private static func generateRSA2048Key() throws -> SecKey {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &error) else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "Key generation failed."
            throw StoreError.otaError(msg)
        }
        return key
    }

    private static func extractPublicKey(from privateKey: SecKey) throws -> SecKey {
        guard let pub = SecKeyCopyPublicKey(privateKey) else {
            throw StoreError.otaError("Unable to derive RSA public key.")
        }
        return pub
    }

    private static func buildCertificate(
        subjectCN: String,
        issuerCN: String,
        subjectPublicKey: SecKey,
        signingPrivateKey: SecKey,
        notBefore: Date,
        notAfter: Date,
        isCA: Bool,
        sanHostnames: [String]
    ) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let pkcs1PubKey = SecKeyCopyExternalRepresentation(subjectPublicKey, &error) as Data? else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "Unable to export public key."
            throw StoreError.otaError(msg)
        }

        // OIDs
        let oidRSAEncryption: [UInt32] = [1, 2, 840, 113549, 1, 1, 1]
        let oidSHA256WithRSA: [UInt32] = [1, 2, 840, 113549, 1, 1, 11]
        let oidCommonName: [UInt32] = [2, 5, 4, 3]
        let oidOrgName: [UInt32] = [2, 5, 4, 10]
        let oidBasicConstraints: [UInt32] = [2, 5, 29, 19]
        let oidKeyUsage: [UInt32] = [2, 5, 29, 15]
        let oidSAN: [UInt32] = [2, 5, 29, 17]
        let oidExtKeyUsage: [UInt32] = [2, 5, 29, 37]
        let oidServerAuth: [UInt32] = [1, 3, 6, 1, 5, 5, 7, 3, 1]

        let sha256RSAAlgID = ASN1DERBuilder.sequence([
            ASN1DERBuilder.oid(oidSHA256WithRSA),
            ASN1DERBuilder.null()
        ])

        let spki = ASN1DERBuilder.sequence([
            ASN1DERBuilder.sequence([
                ASN1DERBuilder.oid(oidRSAEncryption),
                ASN1DERBuilder.null()
            ]),
            ASN1DERBuilder.bitString(pkcs1PubKey)
        ])

        func buildName(cn: String) -> Data {
            let orgRDN = ASN1DERBuilder.set([
                ASN1DERBuilder.sequence([
                    ASN1DERBuilder.oid(oidOrgName),
                    ASN1DERBuilder.utf8String("IPA-DLOSS")
                ])
            ])
            let cnRDN = ASN1DERBuilder.set([
                ASN1DERBuilder.sequence([
                    ASN1DERBuilder.oid(oidCommonName),
                    ASN1DERBuilder.utf8String(cn)
                ])
            ])
            return ASN1DERBuilder.sequence([orgRDN, cnRDN])
        }

        var serialBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, serialBytes.count, &serialBytes)
        serialBytes[0] &= 0x7F
        serialBytes[0] |= 0x01
        let serialNumber = ASN1DERBuilder.positiveInteger(Data(serialBytes))

        let validity = ASN1DERBuilder.sequence([
            ASN1DERBuilder.utcTime(notBefore),
            ASN1DERBuilder.utcTime(notAfter)
        ])

        var extensions: [Data] = []

        // BasicConstraints (critical = true)
        let bcValue = isCA
            ? ASN1DERBuilder.sequence([ASN1DERBuilder.boolean(true)])
            : ASN1DERBuilder.sequence([])
        extensions.append(ASN1DERBuilder.sequence([
            ASN1DERBuilder.oid(oidBasicConstraints),
            ASN1DERBuilder.boolean(true),
            ASN1DERBuilder.octetString(bcValue)
        ]))

        // KeyUsage (critical = true)
        let kuBitString: Data
        if isCA {
            // keyCertSign (bit 5) + cRLSign (bit 6) => 0x06 with 1 unused bit
            kuBitString = ASN1DERBuilder.tlv(tag: 0x03, content: Data([0x01, 0x06]))
        } else {
            // digitalSignature (bit 0) + keyEncipherment (bit 2) => 0xA0 with 5 unused bits
            kuBitString = ASN1DERBuilder.tlv(tag: 0x03, content: Data([0x05, 0xA0]))
        }
        extensions.append(ASN1DERBuilder.sequence([
            ASN1DERBuilder.oid(oidKeyUsage),
            ASN1DERBuilder.boolean(true),
            ASN1DERBuilder.octetString(kuBitString)
        ]))

        if !isCA {
            // ExtendedKeyUsage: id-kp-serverAuth
            let ekuSeq = ASN1DERBuilder.sequence([ASN1DERBuilder.oid(oidServerAuth)])
            extensions.append(ASN1DERBuilder.sequence([
                ASN1DERBuilder.oid(oidExtKeyUsage),
                ASN1DERBuilder.octetString(ekuSeq)
            ]))

            // SubjectAlternativeName: DNS names + IPv4 127.0.0.1
            var sanEntries: [Data] = sanHostnames.map {
                ASN1DERBuilder.contextPrimitive(2, content: Data($0.utf8))
            }
            sanEntries.append(ASN1DERBuilder.contextPrimitive(7, content: Data([127, 0, 0, 1])))
            let sanSeq = ASN1DERBuilder.sequence(sanEntries)
            extensions.append(ASN1DERBuilder.sequence([
                ASN1DERBuilder.oid(oidSAN),
                ASN1DERBuilder.octetString(sanSeq)
            ]))
        }

        let tbsCertificate = ASN1DERBuilder.sequence([
            ASN1DERBuilder.explicitTag(0, content: ASN1DERBuilder.integer(2)), // v3
            serialNumber,
            sha256RSAAlgID,
            buildName(cn: issuerCN),
            validity,
            buildName(cn: subjectCN),
            spki,
            ASN1DERBuilder.explicitTag(3, content: ASN1DERBuilder.sequence(extensions))
        ])

        guard let signature = SecKeyCreateSignature(
            signingPrivateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            tbsCertificate as CFData,
            &error
        ) as Data? else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "Certificate signing failed."
            throw StoreError.otaError(msg)
        }

        return ASN1DERBuilder.sequence([
            tbsCertificate,
            sha256RSAAlgID,
            ASN1DERBuilder.bitString(signature)
        ])
    }
}
