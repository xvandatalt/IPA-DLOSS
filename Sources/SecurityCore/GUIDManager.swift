import Foundation
import Security

/// Generates and persists a random 12-hex-character MAC-style GUID used in Apple Store API calls.
public final class GUIDManager {
    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = "com.ipadloss.device_guid") {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    public func currentGUID() -> String {
        if let existing = defaults.string(forKey: storageKey), existing.count == 12 {
            return existing
        }
        return regenerateGUID()
    }

    @discardableResult
    public func regenerateGUID() -> String {
        var bytes = [UInt8](repeating: 0, count: 6)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        // Locally administered unicast MAC bit pattern
        bytes[0] = (bytes[0] & 0xFE) | 0x02
        let guid = bytes.map { String(format: "%02X", $0) }.joined()
        defaults.set(guid, forKey: storageKey)
        return guid
    }

    public func deleteGUID() {
        defaults.removeObject(forKey: storageKey)
    }
}
