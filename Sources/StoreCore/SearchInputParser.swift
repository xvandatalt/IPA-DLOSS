import Foundation

public enum SearchInputParser {
    /// Classifies user input into an App Store numeric ID (from URL or digits), a reverse-DNS Bundle ID, or a keyword.
    public static func parse(_ rawInput: String) -> SearchInputType {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .keyword("") }

        // 1. Direct numeric App ID (e.g. "686449807")
        if trimmed.allSatisfy(\.isNumber), let appID = Int64(trimmed), appID > 0 {
            return .appID(appID, countryCode: nil)
        }

        // 2. App Store / iTunes URL containing `/id<digits>` or `?id=<digits>`
        if let url = URL(string: trimmed), let host = url.host?.lowercased(),
           host.contains("apple.com") {
            let country = extractCountryCode(from: url)
            if let appID = extractAppID(from: url) {
                return .appID(appID, countryCode: country)
            }
        }

        // 3. Bundle ID heuristic: no whitespace, contains at least one dot, valid reverse-DNS charset
        if !trimmed.contains(where: \.isWhitespace),
           trimmed.contains("."),
           !trimmed.hasPrefix("."),
           !trimmed.hasSuffix("."),
           !trimmed.contains("://") {
            let validChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
            if trimmed.unicodeScalars.allSatisfy({ validChars.contains($0) }) {
                let parts = trimmed.split(separator: ".")
                if parts.count >= 2 && parts.allSatisfy({ !$0.isEmpty }) {
                    return .bundleID(trimmed)
                }
            }
        }

        return .keyword(trimmed)
    }

    private static func extractCountryCode(from url: URL) -> String? {
        let components = url.pathComponents.filter { $0 != "/" }
        if let first = components.first, first.count == 2, first.allSatisfy(\.isLetter) {
            return first.uppercased()
        }
        return nil
    }

    private static func extractAppID(from url: URL) -> Int64? {
        // Path component like `id686449807`
        for component in url.pathComponents {
            if component.lowercased().hasPrefix("id") {
                let suffix = component.dropFirst(2)
                if !suffix.isEmpty, suffix.allSatisfy(\.isNumber), let value = Int64(suffix) {
                    return value
                }
            }
        }
        // Query item `?id=686449807`
        if let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for item in queryItems where item.name.lowercased() == "id" {
                if let valueStr = item.value, let value = Int64(valueStr) {
                    return value
                }
            }
        }
        return nil
    }
}
