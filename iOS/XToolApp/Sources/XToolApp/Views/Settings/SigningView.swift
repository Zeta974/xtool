import Dependencies
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Signing and profiles: what the team has in Apple's developer portal.
struct SigningView: View {
    @Environment(AccountController.self) private var controller
    @Dependency(\.appleAccounts) private var client
    @State private var overview: SigningOverview?
    @State private var error: String?
    @State private var isLoading = false
    @State private var isPickingCertificate = false
    @State private var isImporting = false
    @State private var importError: String?
    @State private var didImport = false
    /// A .p12 file that needs a password
    @State private var lockedFile: Data?
    @State private var password = ""

    var body: some View {
        List {
            if let error {
                ErrorRow(message: error) { await load() }
            }
            if controller.accounts.count > 1 {
                Section { AccountPicker(title: "Apple ID", withCertificates: false) }
            }
            if controller.account != nil { sharingSection }
            if let overview {
                section("Certificates", overview.certificates)
                section("App IDs", overview.appIDs)
                section("Devices", overview.devices)
                section("Profiles", overview.profiles)
            }
        }
        .overlay {
            if controller.account == nil {
                ContentUnavailableView {
                    Label("Not signed in", systemImage: "person.badge.key")
                } description: {
                    Text("Sign in with your Apple ID to see its certificates, app IDs, devices and profiles.")
                } actions: {
                    NavigationLink("Sign in") { AppleAccountView() }.buttonStyle(.borderedProminent)
                }
            } else if isLoading, overview == nil {
                ProgressView()
            }
        }
        .navigationTitle("Signing")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: controller.account) {
            overview = nil
            importError = nil
            didImport = false
            await load()
        }
        .refreshable { await load() }
        .fileImporter(isPresented: $isPickingCertificate, allowedContentTypes: Self.certificateTypes) { result in
            switch result {
            case .success(let url): openCertificate(url)
            case .failure(let error): importError = error.userMessage
            }
        }
        .alert("Password", isPresented: isAskingPassword, presenting: lockedFile) { file in
            SecureField("Password", text: $password)
            Button("Continue") {
                let password = password
                self.password = ""
                Task { await importCertificate(file, password: password) }
            }
            Button("Cancel", role: .cancel) { password = "" }
        } message: { _ in
            Text("This .p12 file has a password.")
        }
    }

    private static let certificateTypes: [UTType] = [
        .pkcs12, UTType(filenameExtension: "pem"), .x509Certificate, .text, .data,
    ].compactMap { $0 }

    private var sharingSection: some View {
        Section {
            Button("Import a certificate (.p12)", systemImage: "square.and.arrow.down") {
                isPickingCertificate = true
            }
            .disabled(isImporting)
            if isImporting {
                ProgressView()
            } else if let importError {
                Label(importError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if didImport {
                Label("This app now signs with that certificate.", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            }
        } footer: {
            Text("""
            A free team can only have one tool's certificate. If this app and xtool on another device each make \
            their own, they revoke each other's and apps stop opening. To share one, run \
            “xtool ds certificates export xtool-certificate.pem” there and pick that file here. A .p12 with \
            an active development certificate of this team works too. Both include the private key, so delete \
            the file afterwards.
            """)
        }
    }

    private var isAskingPassword: Binding<Bool> {
        Binding { lockedFile != nil } set: { if !$0 { lockedFile = nil } }
    }

    private func openCertificate(_ url: URL) {
        do {
            let file = try url.readingSecurityScoped { try Data(contentsOf: $0) }
            Task { await importCertificate(file) }
        } catch {
            didImport = false
            importError = error.userMessage
        }
    }

    private func importCertificate(_ file: Data, password: String? = nil) async {
        guard let account = controller.account else { return }
        isImporting = true
        importError = nil
        didImport = false
        defer { isImporting = false }
        do {
            try await client.importCertificate(file, password, account)
            didImport = true
        } catch is CertificateNeedsPassword {
            lockedFile = file
        } catch {
            importError = error.userMessage
        }
    }

    private func section(_ title: LocalizedStringKey, _ assets: [SigningAsset]) -> some View {
        Section(title) {
            if assets.isEmpty {
                Text("None").foregroundStyle(.secondary)
            }
            ForEach(assets) { asset in
                VStack(alignment: .leading, spacing: 2) {
                    Text(asset.name)
                    if let detail = asset.detail, !detail.isEmpty {
                        Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let date = asset.expiresAt {
                        Text(date < .now ? "Expired \(date.relative)" : "Expires \(date.relative)")
                            .font(.caption)
                            .foregroundStyle(date < .now ? Color.orange : .secondary)
                    }
                }
            }
        }
    }

    private func load() async {
        guard let account = controller.account else {
            overview = nil
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            overview = try await client.overview(account)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }
}
