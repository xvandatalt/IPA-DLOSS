import Foundation
import ZIPFoundation

public struct PatchedIPAMetadata: Equatable, Sendable {
    public let bundleId: String?
    public let shortVersion: String?
    public let bundleVersion: String?
    public let minimumOSVersion: String?

    public init(
        bundleId: String?,
        shortVersion: String?,
        bundleVersion: String?,
        minimumOSVersion: String?
    ) {
        self.bundleId = bundleId
        self.shortVersion = shortVersion
        self.bundleVersion = bundleVersion
        self.minimumOSVersion = minimumOSVersion
    }
}

/// Injects Apple Store SINF signatures and `iTunesMetadata.plist` into a downloaded `.ipa` archive.
public enum SinfPatcher {
    public static func patchIPA(
        at ipaURL: URL,
        sinfs: [StoreSinf],
        metadataPlistData: Data?,
        accountEmail: String
    ) throws -> PatchedIPAMetadata {
        let archive: Archive
        do {
            archive = try Archive(url: ipaURL, accessMode: .update)
        } catch {
            throw StoreError.sinfPatchFailure("Unable to open IPA archive: \(error.localizedDescription)")
        }

        guard let appBundlePrefix = findAppBundlePrefix(in: archive) else {
            throw StoreError.sinfPatchFailure("Payload/*.app bundle not found inside IPA.")
        }

        // Read Info.plist from the .app bundle
        let infoPlistPath = appBundlePrefix + "Info.plist"
        var infoDict: [String: Any] = [:]
        if let infoEntry = archive[infoPlistPath] {
            let infoData = try readEntryData(infoEntry, from: archive)
            if let parsed = try PropertyListSerialization.propertyList(from: infoData, options: [], format: nil) as? [String: Any] {
                infoDict = parsed
            }
        }

        // Inject SINF files
        if !sinfs.isEmpty {
            let manifestPath = appBundlePrefix + "SC_Info/Manifest.plist"
            if let manifestEntry = archive[manifestPath] {
                let manifestData = try readEntryData(manifestEntry, from: archive)
                guard let manifest = try PropertyListSerialization.propertyList(from: manifestData, options: [], format: nil) as? [String: Any],
                      let sinfPaths = manifest["SinfPaths"] as? [String],
                      !sinfPaths.isEmpty else {
                    throw StoreError.sinfPatchFailure("SC_Info/Manifest.plist is missing SinfPaths.")
                }

                for (index, relativePath) in sinfPaths.enumerated() {
                    let sinf = sinfs.first(where: { $0.id == index }) ?? (index < sinfs.count ? sinfs[index] : nil)
                    guard let matchedSinf = sinf else {
                        throw StoreError.sinfPatchFailure("Missing SINF payload for index \(index) (\(relativePath)).")
                    }
                    let targetPath = appBundlePrefix + relativePath
                    try replaceOrAddEntry(path: targetPath, data: matchedSinf.data, in: archive)
                }
            } else if let executableName = infoDict["CFBundleExecutable"] as? String,
                      let firstSinf = sinfs.first {
                // Legacy fallback for bundles without SC_Info/Manifest.plist
                let targetPath = appBundlePrefix + "SC_Info/\(executableName).sinf"
                try replaceOrAddEntry(path: targetPath, data: firstSinf.data, in: archive)
            }
        }

        // Inject iTunesMetadata.plist at IPA root
        if let rawMetaData = metadataPlistData {
            let enrichedMetaData = enrichMetadataPlist(rawMetaData, accountEmail: accountEmail)
            try replaceOrAddEntry(path: "iTunesMetadata.plist", data: enrichedMetaData, in: archive)
        }

        return PatchedIPAMetadata(
            bundleId: infoDict["CFBundleIdentifier"] as? String,
            shortVersion: infoDict["CFBundleShortVersionString"] as? String,
            bundleVersion: infoDict["CFBundleVersion"] as? String,
            minimumOSVersion: infoDict["MinimumOSVersion"] as? String
        )
    }

    private static func findAppBundlePrefix(in archive: Archive) -> String? {
        for entry in archive {
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: true)
            if parts.count >= 2,
               parts[0] == "Payload",
               parts[1].hasSuffix(".app") {
                return "Payload/\(parts[1])/"
            }
        }
        return nil
    }

    private static func readEntryData(_ entry: Entry, from archive: Archive) throws -> Data {
        var collected = Data()
        _ = try archive.extract(entry) { chunk in
            collected.append(chunk)
        }
        return collected
    }

    private static func replaceOrAddEntry(path: String, data: Data, in archive: Archive) throws {
        if let existing = archive[path] {
            try archive.remove(existing)
        }
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: .deflate,
            provider: { position, size in
                let start = Int(position)
                let end = min(start + size, data.count)
                return data.subdata(in: start..<end)
            }
        )
    }

    private static func enrichMetadataPlist(_ data: Data, accountEmail: String) -> Data {
        guard var plist = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else {
            return data
        }
        if plist["apple-id"] == nil {
            plist["apple-id"] = accountEmail
        }
        if plist["userName"] == nil {
            plist["userName"] = accountEmail
        }
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)) ?? data
    }
}
