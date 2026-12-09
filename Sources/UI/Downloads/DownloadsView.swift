import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var downloadManager: IPADownloadManager
    @EnvironmentObject private var installService: IPAShareAndInstallService

    @State private var filterText: String = ""
    @State private var selectedRecord: DownloadedIPARecord?
    @State private var shareFileURL: URL?

    private var filteredRecords: [DownloadedIPARecord] {
        let base = downloadManager.records(forAccountEmail: appState.activeAccount?.email)
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.bundleId.localizedCaseInsensitiveContains(q)
                || $0.version.localizedCaseInsensitiveContains(q)
                || String($0.appId).contains(q)
        }
    }

    var body: some View {
        NavigationView {
            List {
                if let status = installService.activeStatusMessage {
                    Section {
                        HStack {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .foregroundColor(.green)
                            Text(status)
                                .font(.caption)
                            Spacer()
                            Button("Stop") {
                                installService.stopServer()
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }

                if !downloadManager.activeDownloads.isEmpty {
                    Section(L10n.tr("downloads.active_section")) {
                        ForEach(downloadManager.activeDownloads) { item in
                            activeDownloadRow(item)
                        }
                    }
                }

                if filteredRecords.isEmpty && downloadManager.activeDownloads.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tray")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text(L10n.tr("downloads.empty"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .listRowBackground(Color.clear)
                } else if !filteredRecords.isEmpty {
                    Section(L10n.tr("downloads.completed_section")) {
                        ForEach(filteredRecords) { record in
                            Button {
                                selectedRecord = record
                            } label: {
                                downloadedRow(record)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    downloadManager.deleteRecord(record)
                                } label: {
                                    Label(L10n.tr("common.delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(L10n.tr("tab.downloads"))
            .searchable(text: $filterText, prompt: L10n.tr("downloads.search_placeholder"))
            .confirmationDialog(
                selectedRecord?.name ?? "",
                isPresented: Binding(
                    get: { selectedRecord != nil },
                    set: { if !$0 { selectedRecord = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let record = selectedRecord {
                    let url = downloadManager.fileURL(for: record)
                    Button(L10n.tr("downloads.install_ota")) {
                        Task {
                            do {
                                try await installService.installDirectlyViaLocalOTA(record: record, ipaFileURL: url)
                            } catch {
                                appState.errorMessage = error.localizedDescription
                            }
                        }
                    }
                    Button(L10n.tr("downloads.share_ipa")) {
                        shareFileURL = url
                    }
                    Button(L10n.tr("search.copy_bundle_id")) {
                        appState.copyToClipboard(record.bundleId, label: "Bundle ID")
                    }
                    if let verID = record.externalVersionId {
                        Button("Copy Version ID (\(verID))") {
                            appState.copyToClipboard(verID, label: "Version ID")
                        }
                    }
                    Button(L10n.tr("common.delete"), role: .destructive) {
                        downloadManager.deleteRecord(record)
                    }
                    Button(L10n.tr("common.cancel"), role: .cancel) {}
                }
            } message: {
                if let record = selectedRecord {
                    Text("v\(record.version) • \(ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))")
                }
            }
            .sheet(isPresented: Binding(
                get: { shareFileURL != nil },
                set: { if !$0 { shareFileURL = nil } }
            )) {
                if let url = shareFileURL {
                    ShareSheet(activityItems: [url])
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func activeDownloadRow(_ item: ActiveDownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                AsyncAppIcon(urlString: item.artworkURL, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.appName).font(.subheadline.weight(.semibold))
                    Text(statusText(for: item.phase))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    downloadManager.cancelDownload(id: item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
            }

            if item.phase == .downloading {
                ProgressView(value: item.progress)
                HStack {
                    Text(ByteCountFormatter.string(fromByteCount: item.bytesWritten, countStyle: .file))
                    Spacer()
                    if item.totalBytes > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file))
                    }
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            } else {
                ProgressView()
            }
        }
        .padding(.vertical, 4)
    }

    private func downloadedRow(_ record: DownloadedIPARecord) -> some View {
        HStack(spacing: 12) {
            AsyncAppIcon(urlString: record.artworkURL, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(record.bundleId)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text("v\(record.version)")
                    if let minOS = record.minimumOSVersion {
                        Text(L10n.tr("downloads.min_os", minOS))
                    }
                    Text(ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            }
            Spacer()
            Image(systemName: "ellipsis.circle")
                .foregroundColor(.accentColor)
        }
        .padding(.vertical, 4)
    }

    private func statusText(for phase: ActiveDownloadItem.Phase) -> String {
        switch phase {
        case .preparing: return L10n.tr("downloads.status.preparing")
        case .downloading: return L10n.tr("downloads.status.downloading")
        case .patching: return L10n.tr("downloads.status.patching")
        }
    }
}
