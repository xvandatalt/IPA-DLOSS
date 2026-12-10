import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showingResetConfirm: Bool = false
    @State private var attestationDiagnostics: String?
    @State private var isCheckingAttestation: Bool = false

    private var appVersionString: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationView {
            Form {
                Section("App Store") {
                    NavigationLink(destination: StorefrontPickerView()) {
                        HStack {
                            Text(L10n.tr("settings.storefront"))
                            Spacer()
                            Text(appState.selectedStorefront.displayTitle)
                                .foregroundColor(.secondary)
                        }
                    }

                    Stepper(
                        value: Binding(
                            get: { appState.searchLimit },
                            set: { appState.setSearchLimit($0) }
                        ),
                        in: 5...100,
                        step: 5
                    ) {
                        HStack {
                            Text(L10n.tr("settings.search_limit"))
                            Spacer()
                            Text("\(appState.searchLimit)")
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section("Installation") {
                    NavigationLink(destination: OTAInstallSetupView()) {
                        Label(L10n.tr("settings.ota_setup"), systemImage: "server.rack")
                    }

                    Button {
                        runAttestationDiagnostics()
                    } label: {
                        HStack {
                            Label("Device Attestation (TrollStore)", systemImage: "checkmark.shield")
                            Spacer()
                            if isCheckingAttestation {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isCheckingAttestation)
                }

                Section(L10n.tr("settings.device_guid")) {
                    HStack {
                        Text(appState.currentGUID)
                            .font(.body.monospaced())
                        Spacer()
                        Button {
                            appState.copyToClipboard(appState.currentGUID, label: "GUID")
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                    }

                    Button(L10n.tr("settings.regenerate_guid")) {
                        appState.regenerateGUID()
                    }
                }

                Section(L10n.tr("settings.appearance")) {
                    Picker(
                        L10n.tr("settings.appearance"),
                        selection: Binding(
                            get: { appState.appearance },
                            set: { appState.setAppearance($0) }
                        )
                    ) {
                        ForEach(AppAppearance.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Button(L10n.tr("settings.reset_all"), role: .destructive) {
                        showingResetConfirm = true
                    }
                }

                Section(L10n.tr("settings.about")) {
                    HStack {
                        Text(L10n.tr("settings.version"))
                        Spacer()
                        Text(appVersionString).foregroundColor(.secondary)
                    }
                    HStack {
                        Text(L10n.tr("settings.license"))
                        Spacer()
                        Text("MIT Open Source").foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle(L10n.tr("tab.settings"))
            .confirmationDialog(
                L10n.tr("settings.reset_all"),
                isPresented: $showingResetConfirm,
                titleVisibility: .visible
            ) {
                Button(L10n.tr("settings.reset_all"), role: .destructive) {
                    appState.resetAllData()
                }
                Button(L10n.tr("common.cancel"), role: .cancel) {}
            } message: {
                Text(L10n.tr("settings.reset_confirm"))
            }
            .alert(
                "Device Attestation (TrollStore)",
                isPresented: Binding(
                    get: { attestationDiagnostics != nil },
                    set: { if !$0 { attestationDiagnostics = nil } }
                )
            ) {
                Button(L10n.tr("common.ok"), role: .cancel) {
                    attestationDiagnostics = nil
                }
            } message: {
                Text(attestationDiagnostics ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func runAttestationDiagnostics() {
        isCheckingAttestation = true
        Task {
            let summary = await Task.detached(priority: .userInitiated) {
                IPADLOSSNativeAttestation.diagnosticSummary()
            }.value
            attestationDiagnostics = summary
            isCheckingAttestation = false
        }
    }
}
