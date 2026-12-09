import SwiftUI

struct SignInSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var authCode: String = ""
    @State private var requiresTwoFactor: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var inlineError: String?

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField(L10n.tr("accounts.email"), text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                    SecureField(L10n.tr("accounts.password"), text: $password)
                }

                if requiresTwoFactor {
                    Section {
                        TextField(L10n.tr("accounts.2fa_code"), text: $authCode)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    } footer: {
                        Text(L10n.tr("accounts.2fa_hint"))
                    }
                }

                if let inlineError {
                    Section {
                        Text(inlineError)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting {
                                ProgressView()
                            } else {
                                Text(L10n.tr("accounts.sign_in"))
                                    .font(.headline)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSubmitting || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                } footer: {
                    Text("Credentials are sent directly to Apple's authentication servers over HTTPS and are never transmitted to any third party.")
                }
            }
            .navigationTitle(L10n.tr("accounts.add"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L10n.tr("common.cancel")) {
                        appState.resetAuthSession()
                        dismiss()
                    }
                }
            }
            .onChange(of: email) { _ in
                if requiresTwoFactor {
                    requiresTwoFactor = false
                    authCode = ""
                    appState.resetAuthSession()
                }
            }
        }
    }

    private func submit() {
        isSubmitting = true
        inlineError = nil

        Task {
            do {
                try await appState.signIn(
                    email: email,
                    password: password,
                    authCode: requiresTwoFactor ? authCode : nil
                )
                dismiss()
            } catch StoreError.twoFactorRequired(let msg) {
                requiresTwoFactor = true
                inlineError = msg
            } catch {
                inlineError = error.localizedDescription
            }
            isSubmitting = false
        }
    }
}
