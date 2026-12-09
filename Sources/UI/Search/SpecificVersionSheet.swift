import SwiftUI

struct SpecificVersionSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let app: StoreAppItem

    @State private var versionID: String = ""

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 12) {
                        AsyncAppIcon(urlString: app.artworkURL, size: 44)
                        VStack(alignment: .leading) {
                            Text(app.name).font(.headline)
                            Text(app.bundleId).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }

                Section {
                    TextField(L10n.tr("search.version_id_placeholder"), text: $versionID)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                } footer: {
                    Text(L10n.tr("search.version_id_prompt"))
                }

                Section {
                    Button {
                        let trimmed = versionID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        dismiss()
                        Task {
                            await appState.downloadApp(app, externalVersionID: trimmed)
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(L10n.tr("common.download"))
                                .font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(versionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle(L10n.tr("search.specific_version"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L10n.tr("common.cancel")) { dismiss() }
                }
            }
        }
    }
}
