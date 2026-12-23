import Dependencies
import SwiftUI
import UIKit

struct GitHubSettingsView: View {
    @Environment(AppModel.self) private var model
    @Dependency(\.gitHubAuth) private var auth
    @State private var clientID = ""
    @State private var isSigningIn = false

    var body: some View {
        Form {
            Section {
                if model.isSignedIn {
                    HStack(spacing: 12) {
                        AsyncImage(url: model.user?.avatarURL) { image in
                            image.resizable()
                        } placeholder: {
                            Circle().fill(.quaternary)
                        }
                        .frame(width: 52, height: 52)
                        .clipShape(.circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.user?.login ?? "…").font(.headline)
                            Text(accountLine).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button("Sign out", role: .destructive) {
                        Task { await model.signOut() }
                    }
                } else {
                    Button("Sign in to GitHub") { isSigningIn = true }
                        .fontWeight(.semibold)
                }
            }

            Section {
                Link("Choose which repos the app can see", destination: URL(string: "https://github.com/settings/installations")!)
                Link("Make a fine-grained token", destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
            } header: {
                Text("Repository access")
            } footer: {
                Text("""
                Signed in with the GitHub app, you pick the repos on GitHub. \
                A token works too, for example for one private repo added by link.
                """)
            }

            Section {
                TextField("Iv23li…", text: $clientID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .onChange(of: clientID) { auth.savedClientID = clientID }
                Link("Create a GitHub app", destination: URL(string: "https://github.com/settings/apps/new")!)
            } header: {
                Text("GitHub app client ID")
            } footer: {
                Text("""
                Sign-in uses GitHub's device flow, so the app holds no secret. Create a GitHub app, \
                tick "Enable Device Flow", give it Contents, Pull requests, Issues and Actions \
                (read and write) and Metadata (read), then paste its client ID here.
                """)
            }
        }
        .navigationTitle("GitHub")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { clientID = auth.savedClientID }
        .sheet(isPresented: $isSigningIn) {
            SignInView()
        }
    }

    private var accountLine: String {
        switch model.tokenKind {
        case .personalAccessToken: String(localized: "Signed in with an access token")
        case .deviceFlow:
            if model.tokenExpiresAt != nil {
                String(localized: "Signed in with the GitHub app · renews by itself")
            } else {
                String(localized: "Signed in with the GitHub app")
            }
        case nil: ""
        }
    }
}

/// GitHub sign-in: type a code on github.com (device flow), or paste a token.
struct SignInView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model
    @Dependency(\.gitHubAuth) private var auth

    @State private var code: DeviceCode?
    @State private var error: String?
    @State private var token = ""
    @State private var copied = false
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let code {
                        VStack(spacing: 12) {
                            Text("Type this code on GitHub")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(code.userCode)
                                .font(.system(size: 40, weight: .bold, design: .monospaced))
                                .textSelection(.enabled)
                            HStack {
                                Button(copied ? "Copied" : "Copy code", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = code.userCode
                                    copied = true
                                }
                                .buttonStyle(.bordered)
                                Button("Open GitHub", systemImage: "safari") {
                                    UIPasteboard.general.string = code.userCode
                                    openURL(code.verificationURI)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Waiting for GitHub…").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    } else if let error {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Button("Try again") { attempt += 1 }
                    } else {
                        HStack { ProgressView(); Text("Asking GitHub for a code…") }
                    }
                } footer: {
                    Text("The app never sees your GitHub password.")
                }

                Section {
                    SecureField("github_pat_…", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Use this token") {
                        Task {
                            await auth.usePersonalAccessToken(token)
                            await model.refreshAccount()
                            dismiss()
                        }
                    }
                    .disabled(token.isEmpty)
                } header: {
                    Text("Or use an access token")
                }
            }
            .navigationTitle("Sign in to GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task(id: attempt) { await signIn() }
        }
    }

    private func signIn() async {
        code = nil
        error = nil
        do {
            let code = try await auth.startDeviceFlow()
            self.code = code
            try await auth.finishDeviceFlow(code)
            await model.refreshAccount()
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            code = nil
            self.error = error.localizedDescription
        }
    }
}
