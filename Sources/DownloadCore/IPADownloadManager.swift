import Foundation
import UserNotifications

public struct ActiveDownloadItem: Identifiable, Sendable {
    public enum Phase: String, Sendable {
        case preparing
        case downloading
        case patching
    }

    public let id: UUID
    public let appName: String
    public let bundleId: String
    public let version: String
    public let artworkURL: String
    public var phase: Phase
    public var progress: Double
    public var bytesWritten: Int64
    public var totalBytes: Int64
}

private final class StreamingDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: @Sendable (Double, Int64, Int64) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private let lock = NSLock()

    init(onProgress: @escaping @Sendable (Double, Int64, Int64) -> Void) {
        self.onProgress = onProgress
    }

    func setContinuation(_ continuation: CheckedContinuation<URL, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    private func resume(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let ratio: Double = totalBytesExpectedToWrite > 0
            ? min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            : 0.0
        onProgress(ratio, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipadloss_\(UUID().uuidString).ipa")
        do {
            if FileManager.default.fileExists(atPath: tempCopy.path) {
                try FileManager.default.removeItem(at: tempCopy)
            }
            try FileManager.default.moveItem(at: location, to: tempCopy)
            session.finishTasksAndInvalidate()
            resume(with: .success(tempCopy))
        } catch {
            session.finishTasksAndInvalidate()
            resume(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            session.finishTasksAndInvalidate()
            resume(with: .failure(error))
        }
    }
}

@MainActor
public final class IPADownloadManager: ObservableObject {
    @Published public private(set) var activeDownloads: [ActiveDownloadItem] = []
    @Published public private(set) var records: [DownloadedIPARecord] = []

    private var activeTasks: [UUID: URLSessionDownloadTask] = [:]
    private let fileManager = FileManager.default

    public init() {
        loadRecords()
    }

    // MARK: - Paths

    public var rootDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("IPA-DLOSS", isDirectory: true)
    }

    private var indexFileURL: URL {
        rootDirectory.appendingPathComponent("Downloads.json")
    }

    public func accountDirectory(forEmail email: String) -> URL {
        let allowed = CharacterSet.alphanumerics
        let key = String(email.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return rootDirectory
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
    }

    public func fileURL(for record: DownloadedIPARecord) -> URL {
        accountDirectory(forEmail: record.accountEmail)
            .appendingPathComponent(record.fileName)
    }

    public func records(forAccountEmail email: String?) -> [DownloadedIPARecord] {
        guard let email else { return [] }
        return records
            .filter { $0.accountEmail.caseInsensitiveCompare(email) == .orderedSame }
            .sorted { $0.downloadedAt > $1.downloadedAt }
    }

    // MARK: - Download Execution

    public func startDownload(
        app: StoreAppItem,
        payload: StoreDownloadPayload,
        account: StoreAccount,
        requestedVersionID: String?
    ) async throws -> DownloadedIPARecord {
        let taskID = UUID()
        let displayVersion = payload.bundleShortVersionString ?? app.version

        let active = ActiveDownloadItem(
            id: taskID,
            appName: app.name,
            bundleId: payload.bundleId ?? app.bundleId,
            version: displayVersion,
            artworkURL: app.artworkURL,
            phase: .preparing,
            progress: 0,
            bytesWritten: 0,
            totalBytes: app.fileSizeBytes ?? 0
        )
        activeDownloads.append(active)

        defer {
            activeTasks.removeValue(forKey: taskID)
            activeDownloads.removeAll { $0.id == taskID }
        }

        // Stream IPA from Apple CDN directly to temporary disk file
        updatePhase(id: taskID, phase: .downloading)
        let downloadedTempURL = try await streamDownload(from: payload.downloadURL, taskID: taskID)

        // Move into account-isolated folder & patch SINF/metadata off main thread
        updatePhase(id: taskID, phase: .patching)

        let dir = accountDirectory(forEmail: account.email)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let safeBundle = (payload.bundleId ?? app.bundleId).replacingOccurrences(of: "/", with: "_")
        let safeVersion = displayVersion.replacingOccurrences(of: "/", with: "_")
        let suffix = requestedVersionID.map { "_\($0)" } ?? ""
        let fileName = "\(safeBundle)_\(safeVersion)\(suffix).ipa"
        let destinationURL = dir.appendingPathComponent(fileName)

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: downloadedTempURL, to: destinationURL)

        let patchedMeta: PatchedIPAMetadata
        do {
            patchedMeta = try await Task.detached(priority: .userInitiated) {
                try SinfPatcher.patchIPA(
                    at: destinationURL,
                    sinfs: payload.sinfs,
                    metadataPlistData: payload.metadataPlistData,
                    accountEmail: account.email
                )
            }.value
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            throw error
        }

        let attrs = try? fileManager.attributesOfItem(atPath: destinationURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let record = DownloadedIPARecord(
            accountEmail: account.email,
            appId: app.trackId,
            bundleId: patchedMeta.bundleId ?? payload.bundleId ?? app.bundleId,
            name: app.name,
            version: patchedMeta.shortVersion ?? displayVersion,
            externalVersionId: requestedVersionID ?? payload.externalVersionId,
            minimumOSVersion: patchedMeta.minimumOSVersion ?? payload.minimumOSVersion ?? app.minimumOSVersion,
            artworkURL: app.artworkURL,
            fileName: fileName,
            fileSize: size
        )

        records.removeAll {
            $0.accountEmail.caseInsensitiveCompare(account.email) == .orderedSame
                && $0.fileName == fileName
        }
        records.insert(record, at: 0)
        persistRecords()
        notifyCompletion(appName: app.name, version: record.version)

        return record
    }

    public func cancelDownload(id: UUID) {
        activeTasks[id]?.cancel()
        activeTasks.removeValue(forKey: id)
        activeDownloads.removeAll { $0.id == id }
    }

    // MARK: - Management

    public func deleteRecord(_ record: DownloadedIPARecord) {
        let url = fileURL(for: record)
        try? fileManager.removeItem(at: url)
        records.removeAll { $0.id == record.id }
        persistRecords()
    }

    public func deleteAllFiles(forAccountEmail email: String) {
        let dir = accountDirectory(forEmail: email)
        try? fileManager.removeItem(at: dir)
        records.removeAll { $0.accountEmail.caseInsensitiveCompare(email) == .orderedSame }
        persistRecords()
    }

    public func deleteAllData() {
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        activeDownloads.removeAll()
        records.removeAll()
        try? fileManager.removeItem(at: rootDirectory)
    }

    // MARK: - Private Helpers

    private func streamDownload(from url: URL, taskID: UUID) async throws -> URL {
        let delegate = StreamingDownloadDelegate { [weak self] progress, written, total in
            Task { @MainActor [weak self] in
                guard let self, let idx = self.activeDownloads.firstIndex(where: { $0.id == taskID }) else { return }
                self.activeDownloads[idx].progress = progress
                self.activeDownloads[idx].bytesWritten = written
                if total > 0 {
                    self.activeDownloads[idx].totalBytes = total
                }
            }
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)

        var request = URLRequest(url: url)
        request.setValue(AppleStoreClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")

        return try await withCheckedThrowingContinuation { continuation in
            delegate.setContinuation(continuation)
            let task = session.downloadTask(with: request)
            Task { @MainActor [weak self] in
                self?.activeTasks[taskID] = task
            }
            task.resume()
        }
    }

    private func updatePhase(id: UUID, phase: ActiveDownloadItem.Phase) {
        if let idx = activeDownloads.firstIndex(where: { $0.id == id }) {
            activeDownloads[idx].phase = phase
        }
    }

    private func loadRecords() {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? JSONDecoder().decode([DownloadedIPARecord].self, from: data) else {
            records = []
            return
        }
        // Keep only records whose .ipa still exists on disk
        records = decoded.filter { fileManager.fileExists(atPath: fileURL(for: $0).path) }
    }

    private func persistRecords() {
        try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: indexFileURL, options: .atomic)
        }
    }

    private func notifyCompletion(appName: String, version: String) {
        let content = UNMutableNotificationContent()
        content.title = "IPA-DLOSS"
        content.body = "\(appName) (\(version)) downloaded and packaged."
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}
