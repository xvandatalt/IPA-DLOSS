import Foundation
import Security

/// Stores Apple ID accounts securely in the iOS Keychain (`ThisDeviceOnly`).
public final class KeychainAccountStore {
    private let service: String
    private let accountsKey = "accounts_v1"
    private let activeEmailKey = "com.ipadloss.active_account_email"
    private let defaults: UserDefaults

    public init(
        service: String = "com.ipadloss.keychain.accounts",
        defaults: UserDefaults = .standard
    ) {
        self.service = service
        self.defaults = defaults
    }

    public func loadAccounts() -> [StoreAccount] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountsKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return []
        }
        return (try? JSONDecoder().decode([StoreAccount].self, from: data)) ?? []
    }

    public func saveAccount(_ account: StoreAccount) throws {
        var accounts = loadAccounts()
        if let idx = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[idx] = account
        } else {
            accounts.append(account)
        }
        try persist(accounts)
        setActiveAccountEmail(account.email)
    }

    public func deleteAccount(email: String) throws {
        var accounts = loadAccounts()
        accounts.removeAll { $0.email.caseInsensitiveCompare(email) == .orderedSame }
        try persist(accounts)

        if activeAccountEmail()?.caseInsensitiveCompare(email) == .orderedSame {
            setActiveAccountEmail(accounts.first?.email)
        }
    }

    public func deleteAllAccounts() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountsKey
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw StoreError.keychainFailure(status)
        }
        setActiveAccountEmail(nil)
    }

    public func activeAccountEmail() -> String? {
        defaults.string(forKey: activeEmailKey)
    }

    public func setActiveAccountEmail(_ email: String?) {
        if let email {
            defaults.set(email, forKey: activeEmailKey)
        } else {
            defaults.removeObject(forKey: activeEmailKey)
        }
    }

    private func persist(_ accounts: [StoreAccount]) throws {
        let data = try JSONEncoder().encode(accounts)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountsKey
        ]

        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw StoreError.keychainFailure(status)
        }
    }
}
