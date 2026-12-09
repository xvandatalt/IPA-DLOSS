import SwiftUI

struct OTAInstallSetupView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var installService: IPAShareAndInstallService

    @State private var hostname: String = ""
    @State private var hasCertificate: Bool = false
    @State private var caCommonName: String = ""
    @State private var isWorking: Bool = false

    var body: some View {
        Form {
            Section("Status") {
                HStack {
                    Image(systemName: hasCertificate ? "checkmark.seal.fill" : "exclamationmark.shield")
                        .foregroundColor(hasCertificate ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hasCertificate ? L10n.tr("ota.status.ready") : L10n.tr("ota.status.missing"))
                            .font(.subheadline.weight(.semibold))
                        if hasCertificate {
                            Text(caCommonName)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }

            Section {
                TextField(LocalCertificateAuthority.defaultHostname, text: $hostname)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
            } header: {
                Text(L10n.tr("ota.host_label"))
            } footer: {
                Text("Default hostname `localhost.direct` resolves to 127.0.0.1 for local HTTPS OTA installation.")
            }

            Section("Actions") {
                Button {
                    generateCertificate()
                } label: {
                    HStack {
                        if isWorking {
                            ProgressView()
                        } else {
                            Label(
                                hasCertificate ? L10n.tr("ota.regenerate") : L10n.tr("ota.generate"),
                                systemImage: "key.fill"
                            )
                        }
                    }
                }
                .disabled(isWorking)

                Button {
                    installProfile()
                } label: {
                    Label(L10n.tr("ota.install_profile"), systemImage: "safari")
                }
                .disabled(isWorking)

                if hasCertificate {
                    Button(role: .destructive) {
                        installService.stopServer()
                        installService.certificateAuthority.deleteStoredIdentity()
                        refreshState()
                        appState.showToast("Local certificate removed.")
                    } label: {
                        Label(L10n.tr("ota.delete_cert"), systemImage: "trash")
                    }
                }
            }

            Section("Security Architecture") {
                Text(L10n.tr("ota.security_note"))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle(L10n.tr("ota.title"))
        .onAppear {
            hostname = installService.certificateAuthority.configuredHostname
            refreshState()
        }
    }

    private func refreshState() {
        hasCertificate = installService.certificateAuthority.hasStoredIdentity
        caCommonName = installService.certificateAuthority.storedCACommonName()
    }

    private func generateCertificate() {
        isWorking = true
        let targetHost = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        let ca = installService.certificateAuthority
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try ca.generateAndStorePerDeviceIdentity(hostname: targetHost.isEmpty ? nil : targetHost)
                }.value
                refreshState()
                appState.showToast("Generated unique device certificate.")
            } catch {
                appState.errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func installProfile() {
        isWorking = true
        Task {
            do {
                try await installService.openCAProfileSetupInSafari()
                refreshState()
            } catch {
                appState.errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
