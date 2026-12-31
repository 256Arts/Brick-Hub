import BrickWorkspace
import SwiftUI

/// Signing in to BrickLink with what the account service asks for (`AccountService.signInForm`): an access
/// token in BrickStock, the member's own API keys in Brick Hub.
struct SignInView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var error: String?

    private var account: BrickLinkAccount { workspace.account }
    private var form: BrickLink.SignInForm { account.service.signInForm }
    private var trimmed: [String: String] { values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
    private var isWellFormed: Bool { (try? account.service.credential(from: trimmed)) != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(form.instructions)
                    Link(destination: form.helpURL) {
                        Label(form.helpTitle, systemImage: "safari")
                    }
                }
                Section {
                    ForEach(form.fields) { field in
                        TextField(field.title, text: binding(field.id), axis: .vertical)
                            .font(.body.monospaced())
                            .lineLimit(form.fields.count == 1 ? 3 ... 6 : 1 ... 3)
                            .autocorrectionDisabled()
                            #if !os(macOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .onSubmit(signIn)
                    }
                    if form.fields.count == 1, let field = form.fields.first {
                        PasteButton(payloadType: String.self) { strings in
                            if let string = strings.first { values[field.id] = string }
                        }
                    }
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Sign In to BrickLink")
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if account.isSigningIn {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Sign In", action: signIn)
                            .disabled(!isWellFormed)
                    }
                }
            }
        }
        .frame(minWidth: 360, idealWidth: 460, minHeight: 320)
    }

    private func binding(_ id: String) -> Binding<String> {
        Binding { values[id, default: ""] } set: { values[id] = $0 }
    }

    private func signIn() {
        guard isWellFormed, !account.isSigningIn else { return }
        Task {
            do {
                try await account.signIn(trimmed)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The BrickLink account: sign-in state and Sign Out (the Mac's Settings window; a sheet elsewhere).
struct AccountSettingsView: View {
    @Environment(Workspace.self) private var workspace
    @State private var isSigningIn = false
    @State private var confirmsSignOut = false
    @State private var error: String?

    private var account: BrickLinkAccount { workspace.account }

    var body: some View {
        Form {
            Section {
                if account.isSignedIn {
                    LabeledContent("Status") {
                        if account.isDemo {
                            Label("Demo Account", systemImage: "person.crop.circle.badge.questionmark")
                        } else if account.isAuthenticated {
                            Label("Signed In", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if let error = account.authenticationError {
                            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        } else {
                            Text("Signed In")
                        }
                    }
                    if account.authenticationError != nil {
                        Button("Sign In Again…") { isSigningIn = true }
                    }
                    Button("Sign Out…", role: .destructive) { confirmsSignOut = true }
                } else {
                    Text(account.features.contains(.carts)
                         ? "Sign in to work with your store inventory, orders, wanted lists and shopping carts."
                         : "Sign in to work with your store inventory and orders.")
                        .foregroundStyle(.secondary)
                    Button("Sign In…") { isSigningIn = true }
                }
            } header: {
                Text("BrickLink")
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Account")
        .sheet(isPresented: $isSigningIn) { SignInView() }
        .confirmationDialog("Sign Out of BrickLink?", isPresented: $confirmsSignOut) {
            Button("Sign Out", role: .destructive) {
                Task {
                    do { try await workspace.signOut() } catch { self.error = error.localizedDescription }
                }
            }
        } message: {
            Text("Your downloaded store inventory, orders, wanted lists and carts are removed from this device, including changes you haven’t uploaded. Inventories saved to Parts Lists stay.")
        }
    }
}

/// Shown in place of BrickLink content while signed out.
struct SignInPrompt: View {
    @Environment(Workspace.self) private var workspace
    let section: BrickLinkSection
    let window: WindowModel

    var body: some View {
        ContentUnavailableView {
            Label { Text(section.title) } icon: { Image(systemName: section.systemImage) }
        } description: {
            Text(workspace.account.features.contains(.carts)
                 ? "Sign in to BrickLink to download your store inventory, orders, wanted lists and carts."
                 : "Sign in to BrickLink to download your store inventory and orders.")
        } actions: {
            Button("Sign In…") { window.isSigningIn = true }
                .buttonStyle(.borderedProminent)
        }
        .navigationTitle(Text(section.title))
    }
}
