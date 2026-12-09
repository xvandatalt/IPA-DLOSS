import SwiftUI

struct AccountsView: View {
    @EnvironmentObject private var appState: AppState

    @State private var showingSignIn: Bool = false
    @State private var accountPendingDeletion: StoreAccount?

    var body: some View {
        NavigationView {
            List {
                if appState.accounts.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 48))
                            .foregroundColor(.secondary)
                        Text(L10n.tr("accounts.empty"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button(L10n.tr("accounts.add")) {
                            showingSignIn = true
                        }
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(appState.accounts) { account in
                            Button {
                                appState.switchAccount(account)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(account.fullName)
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                        Text(account.email)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Text("Storefront: \(account.countryCode) (\(account.storefrontID))")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }

                                    Spacer()

                                    if appState.activeAccount?.id == account.id {
                                        Text(L10n.tr("accounts.active"))
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.accentColor)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.accentColor.opacity(0.14))
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    accountPendingDeletion = account
                                } label: {
                                    Label(L10n.tr("common.delete"), systemImage: "trash")
                                }
                            }
                        }
                    } footer: {
                        Text("Accounts and tokens are stored securely in the iOS Keychain on this device only. Each account keeps separate downloads.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(L10n.tr("tab.accounts"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingSignIn = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingSignIn) {
                SignInSheet()
            }
            .confirmationDialog(
                L10n.tr("accounts.delete_title"),
                isPresented: Binding(
                    get: { accountPendingDeletion != nil },
                    set: { if !$0 { accountPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let account = accountPendingDeletion {
                    Button(L10n.tr("accounts.delete_only"), role: .destructive) {
                        appState.deleteAccount(account, deleteFiles: false)
                    }
                    Button(L10n.tr("accounts.delete_with_files"), role: .destructive) {
                        appState.deleteAccount(account, deleteFiles: true)
                    }
                    Button(L10n.tr("common.cancel"), role: .cancel) {}
                }
            } message: {
                Text(L10n.tr("accounts.delete_message"))
            }
        }
        .navigationViewStyle(.stack)
    }
}
