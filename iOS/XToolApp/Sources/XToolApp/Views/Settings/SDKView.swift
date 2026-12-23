import SwiftUI
import UniformTypeIdentifiers

/// Settings › SDK: get Xcode's iPhone SDK, which apps are built with.
struct SDKView: View {
    @Environment(SDKController.self) private var controller
    @Environment(AccountController.self) private var account
    @State private var isPickingFile = false
    @State private var isConfirmingRemoval = false

    var body: some View {
        Form {
            if !controller.isAvailable {
                Section {
                    Label(SigningUnavailable.message, systemImage: "info.circle").font(.footnote)
                }
            } else {
                installed
                if let activity = controller.activity {
                    progress(activity)
                } else {
                    actions
                }
            }
            if let error = controller.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("SDK")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [UTType(filenameExtension: "xip") ?? .data]) {
            if case .success(let file) = $0 { controller.unpack(file) }
        }
    }

    @ViewBuilder
    private var installed: some View {
        if let sdk = controller.installed {
            Section {
                LabeledContent("From", value: sdk.xcodeVersion.map { "Xcode \($0)" } ?? "Xcode")
                LabeledContent("Size", value: sdk.size.byteCount)
                Button("Remove", role: .destructive) { isConfirmingRemoval = true }
                    .disabled(controller.activity != nil)
                    .confirmationDialog(
                        "Apps can't be built on this iPhone without it.",
                        isPresented: $isConfirmingRemoval, titleVisibility: .visible
                    ) {
                        Button("Remove SDK", role: .destructive) { Task { await controller.removeSDK() } }
                    }
            } header: {
                Text("On this iPhone")
            }
        }
    }

    private func progress(_ activity: SDKController.Activity) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                switch activity {
                case .preparing:
                    ProgressView()
                    Text("Asking Apple for Xcode…")
                case .downloading(let received, let total):
                    if let total {
                        ProgressView(value: Double(received), total: Double(total))
                        Text("Downloading: \(Int(received).byteCount) of \(Int(total).byteCount)")
                    } else {
                        ProgressView()
                        Text("Downloading…")
                    }
                case .unpacking(let done):
                    ProgressView(value: done)
                    Text("Unpacking: \(done.formatted(.percent.precision(.fractionLength(0))))")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .padding(.vertical, 4)
            Button("Cancel", role: .destructive) { controller.cancel() }
        } footer: {
            if case .unpacking = activity {
                Text("Keep the app open.")
            } else {
                Text("The download goes on when you leave the app.")
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if controller.hasDownload {
            Section {
                Button("Unpack downloaded Xcode") { controller.unpack() }
                Button("Delete download", role: .destructive) { controller.removeDownload() }
            }
        } else {
            download
        }
        Section {
            Button("Choose a file…") { isPickingFile = true }
        } footer: {
            Text("An Xcode .xip that you have already.")
        }
    }

    private var download: some View {
        Section {
            @Bindable var controller = controller
            Picker("Xcode", selection: $controller.version) {
                ForEach(SDKClient.versions, id: \.self) { Text($0).tag($0) }
            }
            if let account = account.account {
                Button("Download from Apple") { controller.download(with: account) }
                    .fontWeight(.semibold)
            } else {
                NavigationLink("Sign in with your Apple ID") { AppleAccountView() }
            }
        } footer: {
            Text("""
            About 3 GB. Only the iPhone SDK in it is kept, so the rest is deleted afterwards. \
            To match a build made with Xcode, use the same version.
            """)
        }
    }
}
