import SwiftUI
import UniformTypeIdentifiers

/// Certificates with their own provisioning profiles, which sign without an Apple ID.
struct CertificatesSection: View {
    /// What was picked, until the certificate's password is known
    private struct Files {
        var certificate: Data
        var profiles: [Data]
    }

    @Environment(AccountController.self) private var controller
    @State private var isPicking = false
    @State private var locked: Files?
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        Section {
            ForEach(controller.certificates) { certificate in
                Button {
                    controller.select(certificate.id)
                } label: {
                    row(certificate)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(certificate.id == controller.selectedID ? .isSelected : [])
                .swipeActions {
                    Button("Remove", role: .destructive) { controller.remove(certificate) }
                }
            }
            Button("Add a certificate and profile", systemImage: "plus") { isPicking = true }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        } header: {
            Text("Without an Apple ID")
        } footer: {
            Text("""
            Pick a .p12 certificate together with the .mobileprovision files made for it. The device you install \
            on must be in the profile.
            """)
        }
        .fileImporter(
            isPresented: $isPicking, allowedContentTypes: Self.types, allowsMultipleSelection: true, onCompletion: open
        )
        .alert("Password", isPresented: isAskingPassword) {
            SecureField("Password", text: $password)
            Button("Continue") {
                if let locked { add(locked, password: password) }
                password = ""
            }
            Button("Cancel", role: .cancel) { password = "" }
        } message: {
            Text("This .p12 file has a password.")
        }
    }

    private static let types = [UTType.pkcs12] + ["mobileprovision", "pem"].compactMap {
        UTType(filenameExtension: $0)
    }

    private func row(_ certificate: ProfileCertificate) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(certificate.name)
                Text(certificate.bundleIDs.joined(separator: ", "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                let isExpired = certificate.expiresAt < .now
                Text(isExpired
                    ? "Expired \(certificate.expiresAt.relative)" : "Expires \(certificate.expiresAt.relative)")
                    .font(.caption)
                    .foregroundStyle(isExpired ? Color.orange : .secondary)
            }
            Spacer()
            if certificate.id == controller.selectedID {
                Image(systemName: "checkmark").fontWeight(.semibold)
            }
        }
        .contentShape(.rect)
    }

    private var isAskingPassword: Binding<Bool> {
        Binding { locked != nil } set: { if !$0 { locked = nil } }
    }

    private func open(_ result: Result<[URL], any Error>) {
        error = nil
        do {
            var certificates: [Data] = []
            var profiles: [Data] = []
            for url in try result.get() {
                let file = try url.readingSecurityScoped { try Data(contentsOf: $0) }
                if url.pathExtension.lowercased() == "mobileprovision" {
                    profiles.append(file)
                } else {
                    certificates.append(file)
                }
            }
            guard certificates.count == 1, let certificate = certificates.first, !profiles.isEmpty else {
                error = String(localized: "Pick one .p12 and at least one .mobileprovision, both at once.")
                return
            }
            add(Files(certificate: certificate, profiles: profiles), password: nil)
        } catch {
            self.error = error.userMessage
        }
    }

    private func add(_ files: Files, password: String?) {
        do {
            try controller.addCertificate(files.certificate, password: password, profiles: files.profiles)
        } catch is CertificateNeedsPassword {
            locked = files
        } catch {
            self.error = error.userMessage
        }
    }
}
