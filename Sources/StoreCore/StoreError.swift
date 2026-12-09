import Foundation

public enum StoreError: LocalizedError, Equatable {
    case invalidURL
    case networkFailure(String)
    case invalidResponse(String)
    case twoFactorRequired(message: String?)
    case invalidCredentials(String)
    case passwordTokenExpired
    case licenseRequired
    case accountDisabled(String)
    case subscriptionRequired
    case itemTemporarilyUnavailable
    case alreadyOwned
    case noDownloadDataFound
    case noVersionsFound
    case appNotFound
    case signInRequired
    case keychainFailure(OSStatus)
    case sinfPatchFailure(String)
    case otaError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL."
        case .networkFailure(let detail):
            return "Network error: \(detail)"
        case .invalidResponse(let detail):
            return "Invalid response from Apple Store: \(detail)"
        case .twoFactorRequired(let message):
            return message ?? "Two-factor authentication code is required."
        case .invalidCredentials(let message):
            return message
        case .passwordTokenExpired:
            return "Your Apple ID session token has expired. Please sign in again."
        case .licenseRequired:
            return "A license is required before downloading this app."
        case .accountDisabled(let message):
            return message
        case .subscriptionRequired:
            return "This application requires an active subscription."
        case .itemTemporarilyUnavailable:
            return "This item is temporarily unavailable on the App Store."
        case .alreadyOwned:
            return "This Apple ID already owns a license for this application."
        case .noDownloadDataFound:
            return "Apple Store did not return download data for this application."
        case .noVersionsFound:
            return "No version identifiers were found for this application."
        case .appNotFound:
            return "No matching application was found in the selected storefront."
        case .signInRequired:
            return "Please sign in with an Apple ID first."
        case .keychainFailure(let status):
            return "Keychain operation failed (OSStatus \(status))."
        case .sinfPatchFailure(let detail):
            return "IPA packaging failed: \(detail)"
        case .otaError(let detail):
            return "Local OTA error: \(detail)"
        }
    }
}
