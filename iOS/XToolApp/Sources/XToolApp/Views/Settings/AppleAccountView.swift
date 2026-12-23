import SwiftUI

/// Settings › Apple ID: sign in, pick the team, sign out.
struct AppleAccountView: View {
    @Environment(AccountController.self) private var controller
    @State private var appleID = ""
    @State private var password = ""
    @State private var code = ""
    @State private var isConfirmingReset = false

    var body: some View {
        @Bindable var controller = controller
        Form {
            if let account = controller.account {
                signedIn(account)
            } else {
                signInForm
            }
            Section {
                NavigationLink {
                    AnisetteView()
                } label: {
                    LabeledContent("Device token (anisette)", value: controller.anisetteSource.title)
                }
            }
            if let error = controller.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("Apple ID")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Two-factor code", isPresented: codeBinding) {
            TextField("123456", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            Button("Continue") {
                controller.answer(code: code.trimmingCharacters(in: .whitespaces))
                code = ""
            }
            Button("Cancel", role: .cancel) {
                controller.answer(code: nil)
                code = ""
            }
        } message: {
            Text("Apple sent a code to your devices or by text message.")
        }
        .task {
            if controller.account != nil, controller.teams.isEmpty { await controller.loadTeams() }
        }
    }

    /// The alert closes itself before its buttons run, so it only shows here; the buttons answer.
    private var codeBinding: Binding<Bool> {
        Binding { controller.needsCode } set: { _ in }
    }

    private var signInForm: some View {
        Group {
            Section {
                TextField("Apple ID", text: $appleID)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.password)
            } footer: {
                Text("""
                The password goes only to Apple and isn't kept. \
                This is a private Apple API, so consider using a second Apple ID.
                """)
            }
            Section {
                if controller.isSigningIn {
                    HStack {
                        ProgressView()
                        Text("Signing in…").foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { controller.cancelSignIn() }
                    }
                } else {
                    Button("Sign in") {
                        controller.signIn(
                            appleID: appleID.trimmingCharacters(in: .whitespaces), password: password
                        )
                        password = ""
                    }
                    .fontWeight(.semibold)
                    .disabled(appleID.isEmpty || password.isEmpty)
                }
            }
            Section {
                forgetButton("Forget this device").disabled(controller.isSigningIn)
            } footer: {
                Text("If Apple refuses the sign-in, this makes it see a new device next time.")
            }
        }
    }

    @ViewBuilder
    private func signedIn(_ account: AppleAccount) -> some View {
        Section {
            LabeledContent("Apple ID", value: account.appleID)
            LabeledContent(
                controller.isExpired ? "Sign-in expired" : "Signed in until",
                value: account.expiresAt.formatted(date: .abbreviated, time: .omitted)
            )
        } footer: {
            if controller.isExpired { Text("Sign out, then sign in again.") }
        }

        Section {
            ForEach(controller.teams.isEmpty ? [account.team].compactMap { $0 } : controller.teams) { team in
                Button {
                    controller.select(team)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(team.name).foregroundStyle(.primary)
                            Text("\(team.id) · \(team.kind)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if team.id == account.team?.id {
                            Image(systemName: "checkmark").fontWeight(.semibold)
                        }
                    }
                    .contentShape(.rect)
                }
                .tint(.primary)
            }
        } header: {
            Text("Team")
        } footer: {
            Text("Apps signed with a free team stop working after 7 days and can't use paid capabilities.")
        }

        Section {
            Button("Sign out", role: .destructive) {
                Task { await controller.signOut() }
            }
            forgetButton("Sign out and forget this device")
        }
    }

    private func forgetButton(_ title: LocalizedStringKey) -> some View {
        Button(title, role: .destructive) { isConfirmingReset = true }
            .confirmationDialog(
                "Apple will see a new device and ask for a code next time.",
                isPresented: $isConfirmingReset, titleVisibility: .visible
            ) {
                Button("Forget this device", role: .destructive) {
                    Task { await controller.signOut(resetDevice: true) }
                }
            }
    }
}
