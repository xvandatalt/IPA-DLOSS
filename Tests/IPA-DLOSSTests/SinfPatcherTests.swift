import XCTest
import ZIPFoundation
@testable import IPA_DLOSS

final class SinfPatcherTests: XCTestCase {
    func testInjectsSinfAndMetadataIntoIPA() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SinfPatcherTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let ipaURL = tempDir.appendingPathComponent("sample.ipa")
        let archive = try Archive(url: ipaURL, accessMode: .create)

        let infoPlist: [String: Any] = [
            "CFBundleIdentifier": "com.example.sample",
            "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": "45",
            "CFBundleExecutable": "SampleApp",
            "MinimumOSVersion": "15.0"
        ]
        let infoData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .binary, options: 0)
        try addData(infoData, at: "Payload/SampleApp.app/Info.plist", to: archive)

        let manifestPlist: [String: Any] = [
            "SinfPaths": ["SC_Info/SampleApp.sinf"]
        ]
        let manifestData = try PropertyListSerialization.data(fromPropertyList: manifestPlist, format: .xml, options: 0)
        try addData(manifestData, at: "Payload/SampleApp.app/SC_Info/Manifest.plist", to: archive)

        let rawMeta: [String: Any] = [
            "softwareVersionBundleId": "com.example.sample",
            "bundleShortVersionString": "1.2.3"
        ]
        let metaData = try PropertyListSerialization.data(fromPropertyList: rawMeta, format: .binary, options: 0)

        let sinfBytes = Data([0x01, 0x02, 0x03, 0x04, 0xAA, 0xBB])
        let result = try SinfPatcher.patchIPA(
            at: ipaURL,
            sinfs: [StoreSinf(id: 0, data: sinfBytes)],
            metadataPlistData: metaData,
            accountEmail: "tester@example.com"
        )

        XCTAssertEqual(result.bundleId, "com.example.sample")
        XCTAssertEqual(result.shortVersion, "1.2.3")
        XCTAssertEqual(result.minimumOSVersion, "15.0")

        // Verify entries inside updated IPA
        let verifyArchive = try Archive(url: ipaURL, accessMode: .read)
        let sinfEntry = try XCTUnwrap(verifyArchive["Payload/SampleApp.app/SC_Info/SampleApp.sinf"])
        var extractedSinf = Data()
        _ = try verifyArchive.extract(sinfEntry) { extractedSinf.append($0) }
        XCTAssertEqual(extractedSinf, sinfBytes)

        let metaEntry = try XCTUnwrap(verifyArchive["iTunesMetadata.plist"])
        var extractedMeta = Data()
        _ = try verifyArchive.extract(metaEntry) { extractedMeta.append($0) }
        let decodedMeta = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: extractedMeta, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(decodedMeta["apple-id"] as? String, "tester@example.com")
    }

    private func addData(_ data: Data, at path: String, to archive: Archive) throws {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: .deflate,
            provider: { pos, size in
                let start = Int(pos)
                return data.subdata(in: start..<min(start + size, data.count))
            }
        )
    }
}
