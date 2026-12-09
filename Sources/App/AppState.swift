import Foundation
import SwiftUI
import UIKit
import UserNotifications

public enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var title: String {
        switch self {
        case .system: return L10n.tr("settings.appearance.system")
        case .light: return L10n.tr("settings.appearance.light")
        case .dark: return L10n.tr("settings.appearance.dark")
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    public let storeClient = AppleStoreClient()
    public let accountStore = KeychainAccountStore()
    public let guidManager = GUIDManager()
    public let downloadManager = IPADownloadManager()
    public let installService = IPAShareAndInstallService()

    @Published public var accounts: [StoreAccount] = []
    @Published public var activeAccount: StoreAccount?
    @Published public var selectedStorefront: Storefront = StorefrontCatalog.defaultStorefront
    @Published public var searchLimit: Int = 25
    @Published public var searchHistory: [String] = []
    @Published public var appearance: AppAppearance = .system
    @Published public var currentGUID: String = ""
    @Published public var toastMessage: String?
    @Published public var errorMessage: String?

    private let defaults = UserDefaults.standard
    private let storefrontKey = "com.ipadloss.selected_storefront_id"
    private let searchLimitKey = "com.ipadloss.search_limit"
    private let searchHistoryKey = "com.ipadloss.search_history"
    private let appearanceKey = "com.ipadloss.appearance"

    public init() {
        currentGUID = guidManager.currentGUID()
        loadPreferences()
        reloadAccounts()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: - Accounts

    public func reloadAccounts() {
        accounts = accountStore.loadAccounts()
        if let activeEmail = accountStore.activeAccountEmail(),
           let match = accounts.first(where: { $0.email.caseInsensitiveCompare(activeEmail) == .orderedSame }) {
            activeAccount = match
        } else {
            activeAccount = accounts.first
            accountStore.setActiveAccountEmail(activeAccount?.email)
        }
    }

    public func signIn(email: String, password: String, authCode: String?) async throws {
        let account = try await storeClient.authenticate(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            authCode: authCode,
            guid: currentGUID,
            storefrontID: selectedStorefront.id
        )
        try accountStore.saveAccount(account)
        reloadAccounts()
        if let sf = StorefrontCatalog.storefront(forID: account.storefrontID) {
            setStorefront(sf)
        }
        showToast("Signed in as \(account.email)")
    }

    public func switchAccount(_ account: StoreAccount) {
        accountStore.setActiveAccountEmail(account.email)
        activeAccount = account
        if let sf = StorefrontCatalog.storefront(forID: account.storefrontID) {
            setStorefront(sf)
        }
        showToast("Switched to \(account.email)")
    }

    public func deleteAccount(_ account: StoreAccount, deleteFiles: Bool) {
        do {
            try accountStore.deleteAccount(email: account.email)
            if deleteFiles {
                downloadManager.deleteAllFiles(forAccountEmail: account.email)
            }
            reloadAccounts()
            showToast("Removed \(account.email)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func resetAuthSession() {
        Task {
            await storeClient.resetAuthenticationSession()
        }
    }

    // MARK: - Downloads & Versions

    public func fetchVersionHistory(for app: StoreAppItem) async throws -> [String] {
        guard var account = activeAccount else { throw StoreError.signInRequired }
        do {
            let (versions, updatedAccount) = try await storeClient.fetchVersionIdentifiers(
                account: account,
                bundleID: app.bundleId,
                guid: currentGUID
            )
            persistUpdatedAccount(updatedAccount)
            return versions
        } catch StoreError.licenseRequired where app.isFree {
            account = try await acquireFreeLicenseIfNeeded(app: app, account: account)
            let (versions, updatedAccount) = try await storeClient.fetchVersionIdentifiers(
                account: account,
                bundleID: app.bundleId,
                guid: currentGUID
            )
            persistUpdatedAccount(updatedAccount)
            return versions
        }
    }

    public func downloadApp(_ app: StoreAppItem, externalVersionID: String? = nil) async {
        guard var account = activeAccount else {
            errorMessage = StoreError.signInRequired.localizedDescription
            return
        }

        do {
            let payload: StoreDownloadPayload
            let updatedAccount: StoreAccount
            do {
                (payload, updatedAccount) = try await storeClient.fetchDownloadPayload(
                    account: account,
                    app: app,
                    externalVersionID: externalVersionID,
                    guid: currentGUID
                )
            } catch StoreError.licenseRequired where app.isFree {
                account = try await acquireFreeLicenseIfNeeded(app: app, account: account)
                (payload, updatedAccount) = try await storeClient.fetchDownloadPayload(
                    account: account,
                    app: app,
                    externalVersionID: externalVersionID,
                    guid: currentGUID
                )
            }

            persistUpdatedAccount(updatedAccount)

            let record = try await downloadManager.startDownload(
                app: app,
                payload: payload,
                account: updatedAccount,
                requestedVersionID: externalVersionID
            )
            showToast("Downloaded \(record.name) (\(record.version))")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func acquireFreeLicenseIfNeeded(app: StoreAppItem, account: StoreAccount) async throws -> StoreAccount {
        do {
            let updated = try await storeClient.purchaseFreeApp(account: account, app: app, guid: currentGUID)
            persistUpdatedAccount(updated)
            return updated
        } catch StoreError.alreadyOwned {
            return account
        }
    }

    private func persistUpdatedAccount(_ account: StoreAccount) {
        try? accountStore.saveAccount(account)
        reloadAccounts()
    }

    // MARK: - Search History & Preferences

    public func recordSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchHistory.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > 15 {
            searchHistory = Array(searchHistory.prefix(15))
        }
        defaults.set(searchHistory, forKey: searchHistoryKey)
    }

    public func clearSearchHistory() {
        searchHistory = []
        defaults.removeObject(forKey: searchHistoryKey)
    }

    public func setStorefront(_ storefront: Storefront) {
        selectedStorefront = storefront
        defaults.set(storefront.id, forKey: storefrontKey)
    }

    public func setSearchLimit(_ limit: Int) {
        let clamped = max(5, min(limit, 100))
        searchLimit = clamped
        defaults.set(clamped, forKey: searchLimitKey)
    }

    public func setAppearance(_ newAppearance: AppAppearance) {
        appearance = newAppearance
        defaults.set(newAppearance.rawValue, forKey: appearanceKey)
    }

    public func regenerateGUID() {
        currentGUID = guidManager.regenerateGUID()
        showToast("GUID updated: \(currentGUID)")
    }

    public func copyToClipboard(_ text: String, label: String? = nil) {
        UIPasteboard.general.string = text
        showToast(label.map { "\($0) copied" } ?? L10n.tr("common.copied"))
    }

    public func resetAllData() {
        installService.stopServer()
        installService.certificateAuthority.deleteStoredIdentity()
        downloadManager.deleteAllData()
        try? accountStore.deleteAllAccounts()
        guidManager.deleteGUID()
        clearSearchHistory()
        currentGUID = guidManager.currentGUID()
        reloadAccounts()
        showToast("All app data has been reset.")
    }

    public func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }

    private func loadPreferences() {
        if let sfID = defaults.string(forKey: storefrontKey),
           let sf = StorefrontCatalog.storefront(forID: sfID) {
            selectedStorefront = sf
        }
        let savedLimit = defaults.integer(forKey: searchLimitKey)
        if savedLimit >= 5 {
            searchLimit = min(savedLimit, 100)
        }
        if let history = defaults.stringArray(forKey: searchHistoryKey) {
            searchHistory = Array(history.prefix(15))
        }
        if let rawAppearance = defaults.string(forKey: appearanceKey),
           let parsed = AppAppearance(rawValue: rawAppearance) {
            appearance = parsed
        }
    }
}
