import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var appState: AppState

    @State private var query: String = ""
    @State private var results: [StoreAppItem] = []
    @State private var isSearching: Bool = false
    @State private var hasSearched: Bool = false

    @State private var selectedAppForActions: StoreAppItem?
    @State private var selectedAppForVersions: StoreAppItem?
    @State private var selectedAppForSpecificVersion: StoreAppItem?

    var body: some View {
        NavigationView {
            List {
                if isSearching {
                    HStack {
                        Spacer()
                        ProgressView(L10n.tr("common.loading"))
                            .padding(.vertical, 24)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if !results.isEmpty {
                    Section {
                        ForEach(results) { app in
                            Button {
                                selectedAppForActions = app
                            } label: {
                                appRow(app)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("\(results.count) results (\(appState.selectedStorefront.countryCode))")
                    }
                } else if hasSearched {
                    Text(L10n.tr("search.no_results"))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 32)
                        .listRowBackground(Color.clear)
                } else {
                    if !appState.searchHistory.isEmpty {
                        Section {
                            ForEach(appState.searchHistory, id: \.self) { item in
                                Button {
                                    query = item
                                    performSearch()
                                } label: {
                                    HStack {
                                        Image(systemName: "clock")
                                            .foregroundColor(.secondary)
                                        Text(item)
                                            .foregroundColor(.primary)
                                        Spacer()
                                    }
                                }
                            }
                        } header: {
                            HStack {
                                Text(L10n.tr("search.history"))
                                Spacer()
                                Button(L10n.tr("search.clear_history")) {
                                    appState.clearSearchHistory()
                                }
                                .font(.caption)
                            }
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "magnifyingglass.circle")
                                .font(.system(size: 48))
                                .foregroundColor(.secondary)
                            Text(L10n.tr("search.empty"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(L10n.tr("tab.search"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink(destination: StorefrontPickerView()) {
                        Text(appState.selectedStorefront.countryCode)
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .searchable(text: $query, prompt: L10n.tr("search.placeholder"))
            .onSubmit(of: .search) {
                performSearch()
            }
            .onChange(of: query) { newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    results = []
                    hasSearched = false
                }
            }
            .confirmationDialog(
                selectedAppForActions?.name ?? "",
                isPresented: Binding(
                    get: { selectedAppForActions != nil },
                    set: { if !$0 { selectedAppForActions = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let app = selectedAppForActions {
                    Button(L10n.tr("search.download_latest")) {
                        Task { await appState.downloadApp(app) }
                    }
                    Button(L10n.tr("search.version_history")) {
                        selectedAppForVersions = app
                    }
                    Button(L10n.tr("search.specific_version")) {
                        selectedAppForSpecificVersion = app
                    }
                    Button(L10n.tr("search.copy_bundle_id")) {
                        appState.copyToClipboard(app.bundleId, label: "Bundle ID")
                    }
                    Button(L10n.tr("search.copy_app_id")) {
                        appState.copyToClipboard(String(app.trackId), label: "App ID")
                    }
                    Button(L10n.tr("search.copy_link")) {
                        appState.copyToClipboard(app.storeURL, label: "Link")
                    }
                    Button(L10n.tr("common.cancel"), role: .cancel) {}
                }
            } message: {
                if let app = selectedAppForActions {
                    Text("\(app.bundleId) • v\(app.version) • \(app.formattedPrice)")
                }
            }
            .sheet(item: $selectedAppForVersions) { app in
                VersionHistorySheet(app: app)
            }
            .sheet(item: $selectedAppForSpecificVersion) { app in
                SpecificVersionSheet(app: app)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func appRow(_ app: StoreAppItem) -> some View {
        HStack(spacing: 12) {
            AsyncAppIcon(urlString: app.artworkURL, size: 54)

            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(app.bundleId)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text("v\(app.version)")
                    if let minOS = app.minimumOSVersion {
                        Text(L10n.tr("downloads.min_os", minOS))
                    }
                    if let bytes = app.fileSizeBytes {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    }
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            }

            Spacer()

            Text(app.formattedPrice)
                .font(.caption.weight(.semibold))
                .foregroundColor(.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.12))
                .clipShape(Capsule())
        }
        .padding(.vertical, 4)
    }

    private func performSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        appState.recordSearch(trimmed)
        isSearching = true
        hasSearched = true

        Task {
            do {
                let items = try await appState.storeClient.search(
                    query: trimmed,
                    countryCode: appState.selectedStorefront.countryCode,
                    limit: appState.searchLimit
                )
                results = items
            } catch {
                appState.errorMessage = error.localizedDescription
            }
            isSearching = false
        }
    }
}
