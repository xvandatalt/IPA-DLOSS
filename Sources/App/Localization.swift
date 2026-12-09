import Foundation

public enum L10n {
    public static func tr(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }

    public static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = NSLocalizedString(key, comment: "")
        return String(format: format, arguments: args)
    }
}
