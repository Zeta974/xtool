import SwiftUI

/// Settings › Signing accounts: the Apple IDs and certificates, and which of them signs.
struct AppleAccountView: View {
    @Environment(AccountController.self) private var controller
    @State private var shown: AppleAccount.ID?
    @State private var isAdding = false
    @State private var isConfirmingReset = false

    var body: some View {
        Form {
            if controller.accounts.isEmpty {
                SignInSections()
            } else {
                accounts
            }
            CertificatesSection()
            Section {
                NavigationLink {
                    AnisetteView()
                } label: {
                    LabeledContent("Device token (anisette)", value: controller.anisetteSource.title)
                }
                Button("Forget this device", role: .destructive) { isConfirmingReset = true }
                    .disabled(controller.isSigningIn)
                    .confirmationDialog(
                        "Apple will see a new device and ask for a code next time. This signs out every Apple ID here.",
                        isPresented: $isConfirmingReset, titleVisibility: .visible
                    ) {
                        Button("Forget this device", role: .destructive) {
                            Task { await controller.forgetDevice() }
                        }
                    }
            } footer: {
                Text("If Apple refuses the sign-in, forgetting this device makes it see a new one next time.")
            }
        }
        .navigationTitle("Signing accounts")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $shown) { AppleAccountDetails(id: $0) }
        .sheet(isPresented: $isAdding) {
            NavigationStack {
                Form { SignInSections() }
                    .navigationTitle("Add an Apple ID")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") {
                                controller.cancelSignIn()
                                isAdding = false
                            }
                        }
                    }
            }
            .interactiveDismissDisabled(controller.isSigningIn)
        }
        // Signing in again doesn't add an account, but does change its expiry.
        .onChange(of: controller.accounts) { isAdding = false }
    }

    private var accounts: some View {
        Section {
            ForEach(controller.accounts) { account in
                HStack {
                    Button {
                        controller.select(account.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.appleID)
                                if account.isExpired {
                                    Text("Sign-in expired").font(.caption).foregroundStyle(.orange)
                                } else if let team = account.team {
                                    Text("\(team.name) · \(team.kind)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if account.id == controller.selectedID {
                                Image(systemName: "checkmark").fontWeight(.semibold)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(account.id == controller.selectedID ? .isSelected : [])
                    Button("Details", systemImage: "info.circle") {
                        controller.error = nil
                        shown = account.id
                    }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
            Button("Add an Apple ID", systemImage: "plus") {
                controller.error = nil
                isAdding = true
            }
        } header: {
            Text("Sign apps with")
        } footer: {
            Text("""
            Each Apple ID has its own certificate and app limits. The same app signed with another one \
            is installed as a second app.
            """)
        }
    }
}

/// Picks the Apple ID or certificate to sign with, where it's needed.
struct AccountPicker: View {
    @Environment(AccountController.self) private var controller
    var title: LocalizedStringKey
    var withCertificates = true

    var body: some View {
        Picker(title, selection: selection) {
            ForEach(controller.accounts) { Text($0.appleID).tag(Optional($0.id)) }
            if withCertificates {
                ForEach(controller.certificates) { Text($0.name).tag(Optional($0.id)) }
            }
        }
    }

    private var selection: Binding<String?> {
        Binding {
            withCertificates ? controller.selectedID : controller.account?.id
        } set: {
            if let id = $0 { controller.select(id) }
        }
    }
}

/// One Apple ID: its team, and signing out.
private struct AppleAccountDetails: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountController.self) private var controller
    var id: AppleAccount.ID

    var body: some View {
        Form {
            if let account = controller.accounts.first(where: { $0.id == id }) {
                sections(account)
            }
            ErrorSection(message: controller.error)
        }
        .navigationTitle("Apple ID")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let account = controller.accounts.first(where: { $0.id == id }) {
                await controller.loadTeams(of: account)
            }
        }
    }

    @ViewBuilder
    private func sections(_ account: AppleAccount) -> some View {
        Section {
            LabeledContent("Apple ID", value: account.appleID)
            LabeledContent(
                account.isExpired ? "Sign-in expired" : "Signed in until",
                value: account.expiresAt.formatted(date: .abbreviated, time: .omitted)
            )
        } footer: {
            if account.isExpired { Text("Add the same Apple ID again to renew it.") }
        }

        Section {
            ForEach(controller.teams(of: account)) { team in
                Button {
                    controller.select(team, for: account)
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
                controller.signOut(account)
                dismiss()
            }
        }
    }
}

/// The sign-in form, with the alert for Apple's code.
private struct SignInSections: View {
    @Environment(AccountController.self) private var controller
    @State private var appleID = ""
    @State private var password = ""
    @State private var code = ""

    var body: some View {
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
            // Not on the group, which would put one on each section.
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
            ErrorSection(message: controller.error)
        }
    }

    /// The alert closes itself before its buttons run, so it only shows here; the buttons answer.
    private var codeBinding: Binding<Bool> {
        Binding { controller.needsCode } set: { _ in }
    }
}

private struct ErrorSection: View {
    var message: String?

    var body: some View {
        if let message {
            Section {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }
}
