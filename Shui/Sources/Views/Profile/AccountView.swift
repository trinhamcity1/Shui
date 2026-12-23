import AuthenticationServices
import SwiftUI

/// Sign out, delete account, and linked sign-in providers — required by App
/// Review since account deletion is offered.
struct AccountView: View {
    let environment: AppEnvironment
    @Binding var isPresented: Bool
    @Environment(\.theme) private var theme

    @State private var showSignOutConfirm = false
    @State private var showDeleteConfirm = false
    @State private var showAppleDeleteConfirm = false
    @State private var showSignInSheet = false
    @State private var isBusy = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section("Linked sign-in methods") {
                if environment.isGuest {
                    Text("Signed in as guest — sign in to keep your progress if you switch devices.")
                        .foregroundStyle(theme.textSecondary)
                    Button("Sign in") { showSignInSheet = true }
                        .foregroundStyle(theme.accent)
                } else if environment.auth.linkedProviderIDs.isEmpty {
                    Text("No linked providers.")
                        .foregroundStyle(theme.textSecondary)
                } else {
                    ForEach(environment.auth.linkedProviderIDs, id: \.self) { providerID in
                        Label(providerLabel(providerID), systemImage: providerIcon(providerID))
                            .foregroundStyle(theme.textPrimary)
                    }
                }
            }

            if !environment.isGuest {
                Section {
                    Button("Sign out") { showSignOutConfirm = true }
                        .foregroundStyle(theme.error)
                }
            }

            Section {
                Button("Delete account", role: .destructive) { showDeleteConfirm = true }
            } footer: {
                Text("Permanently deletes your account, progress, and likes. Your comments stay in place but show as posted by a deleted user.")
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(theme.error)
                }
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isBusy)
        .overlay {
            if isBusy { ProgressView() }
        }
        .confirmationDialog("Sign out?", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await signOut() } }
        }
        .alert("Delete your account?", isPresented: $showDeleteConfirm) {
            Button(Strings.cancel, role: .cancel) {}
            Button("Delete", role: .destructive) {
                if usesAppleSignIn {
                    showAppleDeleteConfirm = true
                } else {
                    Task { await deleteAccount(appleAuthorizationCode: nil) }
                }
            }
        } message: {
            Text("This can't be undone.")
        }
        // Apple requires revoking the Sign in with Apple grant on deletion,
        // and revoking takes a fresh authorization code — so an Apple
        // account confirms with Apple once more before it's deleted.
        .sheet(isPresented: $showAppleDeleteConfirm) {
            VStack(spacing: 16) {
                Text("Confirm with Apple")
                    .font(.headline)
                    .foregroundStyle(theme.textPrimary)
                Text("To finish deleting your account, confirm with Apple. This also removes Shui's access to your Apple ID.")
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                SignInWithAppleButton(.continue, onRequest: { $0.requestedScopes = [] }, onCompletion: handleAppleDeleteConfirmation)
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button(Strings.cancel, role: .cancel) { showAppleDeleteConfirm = false }
            }
            .padding(24)
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showSignInSheet) { SignInSheet() }
    }

    private func providerLabel(_ providerID: String) -> String {
        switch providerID {
        case "apple.com": return "Apple"
        case "password": return "Email"
        case "anonymous": return "Guest"
        default: return providerID
        }
    }

    private func providerIcon(_ providerID: String) -> String {
        switch providerID {
        case "apple.com": return "apple.logo"
        case "password": return "envelope"
        default: return "person"
        }
    }

    private func signOut() async {
        isBusy = true
        defer { isBusy = false }
        do {
            try environment.auth.signOut()
            await environment.bootstrapSession()
            isPresented = false
        } catch {
            errorMessage = UserFacingError.describe(error)
        }
    }

    private var usesAppleSignIn: Bool {
        environment.auth.linkedProviderIDs.contains("apple.com")
    }

    private func handleAppleDeleteConfirmation(_ result: Result<ASAuthorization, Error>) {
        showAppleDeleteConfirm = false
        // Cancelling the Apple prompt cancels the deletion — nothing is deleted.
        guard case .success(let authorization) = result else { return }
        let code = (authorization.credential as? ASAuthorizationAppleIDCredential)?
            .authorizationCode
            .flatMap { String(data: $0, encoding: .utf8) }
        Task { await deleteAccount(appleAuthorizationCode: code) }
    }

    private func deleteAccount(appleAuthorizationCode: String?) async {
        isBusy = true
        defer { isBusy = false }
        do {
            if let appleAuthorizationCode {
                // Best effort: a failed revocation (most likely Firebase's
                // Apple provider missing its key) must never stop someone
                // from deleting their account.
                try? await environment.auth.revokeAppleSignIn(authorizationCode: appleAuthorizationCode)
            }
            try await environment.auth.deleteAccount()
            await environment.bootstrapSession()
            isPresented = false
        } catch {
            errorMessage = UserFacingError.describe(error)
        }
    }
}
