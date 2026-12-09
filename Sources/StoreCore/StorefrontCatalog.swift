import Foundation

public enum StorefrontCatalog {
    public static let all: [Storefront] = [
        Storefront(id: "143441", countryCode: "US", name: "United States"),
        Storefront(id: "143471", countryCode: "VN", name: "Vietnam"),
        Storefront(id: "143462", countryCode: "JP", name: "Japan"),
        Storefront(id: "143465", countryCode: "CN", name: "China Mainland"),
        Storefront(id: "143466", countryCode: "KR", name: "South Korea"),
        Storefront(id: "143463", countryCode: "HK", name: "Hong Kong"),
        Storefront(id: "143470", countryCode: "TW", name: "Taiwan"),
        Storefront(id: "143464", countryCode: "SG", name: "Singapore"),
        Storefront(id: "143475", countryCode: "TH", name: "Thailand"),
        Storefront(id: "143473", countryCode: "MY", name: "Malaysia"),
        Storefront(id: "143476", countryCode: "ID", name: "Indonesia"),
        Storefront(id: "143474", countryCode: "PH", name: "Philippines"),
        Storefront(id: "143467", countryCode: "IN", name: "India"),
        Storefront(id: "143460", countryCode: "AU", name: "Australia"),
        Storefront(id: "143461", countryCode: "NZ", name: "New Zealand"),
        Storefront(id: "143455", countryCode: "CA", name: "Canada"),
        Storefront(id: "143444", countryCode: "GB", name: "United Kingdom"),
        Storefront(id: "143443", countryCode: "DE", name: "Germany"),
        Storefront(id: "143442", countryCode: "FR", name: "France"),
        Storefront(id: "143450", countryCode: "IT", name: "Italy"),
        Storefront(id: "143454", countryCode: "ES", name: "Spain"),
        Storefront(id: "143452", countryCode: "NL", name: "Netherlands"),
        Storefront(id: "143446", countryCode: "BE", name: "Belgium"),
        Storefront(id: "143459", countryCode: "CH", name: "Switzerland"),
        Storefront(id: "143445", countryCode: "AT", name: "Austria"),
        Storefront(id: "143456", countryCode: "SE", name: "Sweden"),
        Storefront(id: "143457", countryCode: "NO", name: "Norway"),
        Storefront(id: "143458", countryCode: "DK", name: "Denmark"),
        Storefront(id: "143447", countryCode: "FI", name: "Finland"),
        Storefront(id: "143449", countryCode: "IE", name: "Ireland"),
        Storefront(id: "143453", countryCode: "PT", name: "Portugal"),
        Storefront(id: "143478", countryCode: "PL", name: "Poland"),
        Storefront(id: "143489", countryCode: "CZ", name: "Czechia"),
        Storefront(id: "143482", countryCode: "HU", name: "Hungary"),
        Storefront(id: "143487", countryCode: "RO", name: "Romania"),
        Storefront(id: "143448", countryCode: "GR", name: "Greece"),
        Storefront(id: "143469", countryCode: "RU", name: "Russia"),
        Storefront(id: "143492", countryCode: "UA", name: "Ukraine"),
        Storefront(id: "143480", countryCode: "TR", name: "Turkey"),
        Storefront(id: "143479", countryCode: "SA", name: "Saudi Arabia"),
        Storefront(id: "143481", countryCode: "AE", name: "United Arab Emirates"),
        Storefront(id: "143491", countryCode: "IL", name: "Israel"),
        Storefront(id: "143516", countryCode: "EG", name: "Egypt"),
        Storefront(id: "143472", countryCode: "ZA", name: "South Africa"),
        Storefront(id: "143503", countryCode: "BR", name: "Brazil"),
        Storefront(id: "143468", countryCode: "MX", name: "Mexico"),
        Storefront(id: "143505", countryCode: "AR", name: "Argentina"),
        Storefront(id: "143483", countryCode: "CL", name: "Chile"),
        Storefront(id: "143501", countryCode: "CO", name: "Colombia"),
        Storefront(id: "143507", countryCode: "PE", name: "Peru"),
        Storefront(id: "143490", countryCode: "KW", name: "Kuwait"),
        Storefront(id: "143498", countryCode: "QA", name: "Qatar"),
        Storefront(id: "143477", countryCode: "PK", name: "Pakistan"),
        Storefront(id: "143497", countryCode: "SK", name: "Slovakia"),
        Storefront(id: "143499", countryCode: "SI", name: "Slovenia"),
        Storefront(id: "143494", countryCode: "HR", name: "Croatia"),
        Storefront(id: "143526", countryCode: "BG", name: "Bulgaria"),
        Storefront(id: "143451", countryCode: "LU", name: "Luxembourg"),
        Storefront(id: "143558", countryCode: "IS", name: "Iceland"),
        Storefront(id: "143518", countryCode: "EE", name: "Estonia"),
        Storefront(id: "143519", countryCode: "LV", name: "Latvia"),
        Storefront(id: "143520", countryCode: "LT", name: "Lithuania"),
        Storefront(id: "143515", countryCode: "MO", name: "Macau"),
        Storefront(id: "143561", countryCode: "NG", name: "Nigeria"),
        Storefront(id: "143529", countryCode: "KE", name: "Kenya")
    ].sorted { $0.name < $1.name }

    public static let defaultStorefront = Storefront(id: "143441", countryCode: "US", name: "United States")

    /// Extracts the 6-digit numeric storefront ID from headers like `"143441-1,29"`.
    public static func normalizeStorefrontID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dash = trimmed.firstIndex(of: "-") {
            return String(trimmed[..<dash])
        }
        if let comma = trimmed.firstIndex(of: ",") {
            return String(trimmed[..<comma])
        }
        return trimmed
    }

    public static func storefront(forID rawID: String) -> Storefront? {
        let normalized = normalizeStorefrontID(rawID)
        return all.first { $0.id == normalized }
    }

    public static func storefront(forCountryCode code: String) -> Storefront? {
        let upper = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return all.first { $0.countryCode == upper }
    }

    public static func countryCode(forStorefrontID rawID: String) -> String? {
        storefront(forID: rawID)?.countryCode
    }

    public static func filter(query: String) -> [Storefront] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.countryCode.localizedCaseInsensitiveContains(trimmed)
                || $0.id.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
