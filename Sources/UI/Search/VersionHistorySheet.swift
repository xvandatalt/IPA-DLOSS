import SwiftUI

struct VersionHistorySheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let app: StoreAppItem

    @State private var versions: [String] = []
    @State private var isLoading: Bool = true
    @State private var loadError: String?

    var body: some View {
        NavigationView {
            Group {
                if isLoading {
                    ProgressView(L10n.tr("common.loading"))
                } else if let loadError {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundColor(.orange)
                        Text(loadError)
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                            .padding(.horizontal)
                    }
                } else if versions.isEmpty {
                    Text(L10n.tr("versions.empty"))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                } else {
                    List {
                        Section {
                            ForEach(Array(versions.enumerated()), id: \.element) { index, versionID in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(versionID)
                                            .font(.body.monospaced())
                                        if index == 0 {
                                            Text("Latest (\(app.version))")
                                                .font(.caption)
                                                .foregroundColor(.accentColor)
                                        }
                                    }

                                    Spacer()

                                    Button {
                                        appState.copyToClipboard(versionID, label: "Version ID")
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                    }
                                    .buttonStyle(.borderless)

                                    Button(L10n.tr("common.download")) {
                                        dismiss()
                                        Task {
                                            await appState.downloadApp(app, externalVersionID: versionID)
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                        } header: {
                            Text(L10n.tr("versions.hint"))
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(L10n.tr("versions.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.tr("common.done")) { dismiss() }
                }
            }
            .task {
                await loadVersions()
            }
        }
    }

    private func loadVersions() async {
        isLoading = true
        loadError = nil
        do {
            versions = try await appState.fetchVersionHistory(for: app)
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }
}
