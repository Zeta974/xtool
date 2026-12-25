import SwiftUI
import UniformTypeIdentifiers

/// Settings › SDK: get Xcode's iPhone SDK, which apps are built with.
///
/// Only has the choices. Once one is made it closes, and ``SDKProgress`` takes the place of its link.
struct SDKView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SDKController.self) private var controller
    @Environment(AccountController.self) private var account
    @Environment(MetalController.self) private var metal
    @State private var isPickingFile = false
    @State private var removing: InstalledSDK?

    var body: some View {
        Form {
            if !controller.isAvailable {
                Section {
                    Label(verbatim: SigningUnavailable.message, octicon: .info).font(.footnote)
                }
            } else {
                installed
                if MetalCompiler.isAvailable, !controller.installed.isEmpty { shaders }
                actions
            }
            if let error = controller.error {
                Section {
                    Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
                }
            }
        }
        .onChange(of: controller.activity != nil) { _, isWorking in
            if isWorking { dismiss() }
        }
        .task(id: controller.installed) { await metal.refresh(controller.installed) }
        .navigationTitle("SDK")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [UTType(filenameExtension: "xip") ?? .data]) {
            if case .success(let file) = $0 { controller.unpack(file) }
        }
    }

    @ViewBuilder
    private var installed: some View {
        if !controller.installed.isEmpty {
            Section {
                ForEach(controller.installed) { sdk in
                    LabeledContent(sdk.name, value: sdk.size.byteCount)
                        .swipeActions { Button("Remove", role: .destructive) { removing = sdk } }
                        .contextMenu { Button("Remove", role: .destructive) { removing = sdk } }
                }
            } header: {
                Text("On this iPhone")
            } footer: {
                Text("Swipe to remove one. With several, the Build page lets you pick one for each project.")
            }
            .confirmationDialog(
                "Remove the SDK of \(removing?.name ?? "Xcode")?",
                isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
                titleVisibility: .visible, presenting: removing
            ) { sdk in
                Button("Remove SDK", role: .destructive) { Task { await controller.remove(sdk) } }
            }
        }
    }

    private var shaders: some View {
        Section {
            ForEach(metal.installed) { compiler in
                LabeledContent("Metal \(compiler.build)", value: compiler.size.byteCount)
                    .swipeActions {
                        Button("Remove", role: .destructive) { remove(compiler) }
                    }
                    .contextMenu { Button("Remove", role: .destructive) { remove(compiler) } }
            }
            if let progress = metal.progress {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress.fraction).progressViewStyle(.linear)
                        Text(verbatim: progress.text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Button("Cancel") { metal.cancel() }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
            } else {
                ForEach(controller.installed.filter { !metal.complete.contains($0.id) }) { sdk in
                    Button("Download for \(sdk.name)") { metal.download(for: sdk, of: controller.installed) }
                }
            }
            if let error = metal.error {
                Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
            }
        } header: {
            Text("Metal compiler")
        } footer: {
            Text("""
            Apple's compiler for shaders, about 700 MB to download. Projects with .metal files get it by themselves. \
            Get it here if only a Swift package has shaders.
            """)
        }
    }

    private func remove(_ compiler: MetalCompiler) {
        Task { await metal.remove(compiler, of: controller.installed) }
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

/// How far the SDK is, with a button to stop, as rows of a list.
struct SDKProgress: View {
    @Environment(SDKController.self) private var controller
    var activity: SDKController.Activity

    var body: some View {
        HStack(spacing: 12) {
            XcodeIcon()
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: controller.name)
                ProgressView(value: activity.fraction).progressViewStyle(.linear)
                Text(verbatim: activity.text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Button("Cancel") { controller.cancel() }
                .font(.footnote)
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
