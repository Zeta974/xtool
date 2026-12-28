import SwiftUI
import UniformTypeIdentifiers

/// Settings › SDK: the Xcodes whose iPhone SDK is here, and what else there is to get.
///
/// Only has the choices. Once an SDK is on its way it closes, and ``SDKProgress`` takes the place of its link.
struct SDKView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SDKController.self) private var controller
    @Environment(AccountController.self) private var account
    @Environment(MetalController.self) private var metal
    @State private var isPickingFile = false
    @State private var isAdding = false
    /// What was chosen in the download page. Starts once that has closed, because this page closes too then.
    @State private var wanted: SDKDownload?
    @State private var opened: Set<InstalledSDK.ID> = []
    @State private var removing: InstalledSDK?

    var body: some View {
        Form {
            if !controller.isAvailable {
                Section {
                    Label(verbatim: SigningUnavailable.message, octicon: .info).font(.footnote)
                }
            } else {
                installed
                if !metal.unused.isEmpty { unused }
                add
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
        .confirmationDialog(
            "Remove \(removing?.name ?? "Xcode") from this iPhone?",
            isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
            titleVisibility: .visible, presenting: removing
        ) { sdk in
            Button("Remove", role: .destructive) { Task { await remove(sdk) } }
        }
        .navigationTitle("SDK")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isAdding, onDismiss: startDownload) {
            SDKDownloadView(version: controller.version) { wanted = $0 }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [UTType(filenameExtension: "xip") ?? .data]) {
            if case .success(let file) = $0 { controller.unpack(file) }
        }
    }

    // MARK: - On this iPhone

    /// A section for each major version, so that 27.x and 26.x don't run into each other.
    @ViewBuilder
    private var installed: some View {
        let majors = XcodeVersion.majors(of: controller.installed.map(\.id))
        ForEach(majors, id: \.self) { major in
            Section {
                ForEach(controller.installed.filter { XcodeVersion.major(of: $0.id) == major }) { sdk in
                    DisclosureGroup(isExpanded: isOpened(sdk)) {
                        parts(of: sdk)
                    } label: {
                        header(of: sdk)
                            .swipeActions { removeButton(sdk) }
                            .contextMenu { removeButton(sdk) }
                    }
                }
            } header: {
                Text("Xcode \(major)")
            } footer: {
                if major == majors.last { Text("Swipe an Xcode to the left to remove it.") }
            }
        }
    }

    /// Asks first, so it isn't a destructive button: those make the row disappear right away.
    private func removeButton(_ sdk: InstalledSDK) -> some View {
        Button("Remove", octicon: .trash) { removing = sdk }
            .tint(Primer.dangerEmphasis)
            .disabled(metal.current == sdk.id)
    }

    private func isOpened(_ sdk: InstalledSDK) -> Binding<Bool> {
        Binding { opened.contains(sdk.id) } set: { isOpen in
            if isOpen { opened.insert(sdk.id) } else { opened.remove(sdk.id) }
        }
    }

    private func header(of sdk: InstalledSDK) -> some View {
        HStack(spacing: 12) {
            XcodeIcon()
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: sdk.name).fontWeight(.semibold)
                Group {
                    if metal.current == sdk.id {
                        Text("Getting Metal")
                    } else if metal.compilers[sdk.id] != nil {
                        Text("iPhone SDK, Metal")
                    } else {
                        Text("iPhone SDK")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(verbatim: (sdk.size + (metal.compilers[sdk.id]?.size ?? 0)).byteCount)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(Color.primary)
    }

    @ViewBuilder
    private func parts(of sdk: InstalledSDK) -> some View {
        LabeledContent("iPhone SDK", value: sdk.size.byteCount)
        if MetalCompiler.isAvailable {
            if let progress = metal.progress, metal.current == sdk.id {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Metal shaders")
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
            } else if let compiler = metal.compilers[sdk.id] {
                LabeledContent("Metal shaders", value: compiler.size.byteCount)
                    .swipeActions {
                        if metal.isOnly(for: sdk) {
                            Button("Remove", octicon: .trash, role: .destructive) { remove(compiler) }
                        }
                    }
            } else {
                LabeledContent("Metal shaders") {
                    Button("Get · 700 MB") { metal.download(for: sdk, of: controller.installed) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .disabled(metal.progress != nil)
                }
            }
            if let error = metal.error, metal.compilers[sdk.id] == nil, metal.failed == sdk.id {
                Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
            }
        }
    }

    private func remove(_ sdk: InstalledSDK) async {
        await metal.removeCompiler(of: sdk, of: controller.installed)
        await controller.remove(sdk)
    }

    private var unused: some View {
        Section {
            ForEach(metal.unused) { compiler in
                LabeledContent("Metal \(compiler.build)", value: compiler.size.byteCount)
                    .swipeActions { Button("Remove", role: .destructive) { remove(compiler) } }
                    .contextMenu { Button("Remove", role: .destructive) { remove(compiler) } }
            }
        } header: {
            Text("Not used by an Xcode here")
        } footer: {
            Text("Swipe to remove it.")
        }
    }

    private func remove(_ compiler: MetalCompiler) {
        Task { await metal.remove(compiler, of: controller.installed) }
    }

    // MARK: - Add

    @ViewBuilder
    private var add: some View {
        if controller.hasDownload {
            Section {
                Button("Unpack downloaded Xcode", octicon: .package) { controller.unpack() }
                Button("Delete download", role: .destructive) { controller.removeDownload() }
            }
        }
        Section("Add") {
            if !controller.hasDownload {
                Button("Download from Apple", octicon: .download) { isAdding = true }
            }
            Button("Choose a .xip from Files", octicon: .fileDirectory) { isPickingFile = true }
        }
    }

    private func startDownload() {
        guard let wanted else { return }
        self.wanted = nil
        controller.version = wanted.version
        if let sdk = controller.installed.first(where: { $0.xcodeVersion == wanted.version }) {
            opened.insert(sdk.id)
            metal.download(for: sdk, of: controller.installed)
        } else if let account = account.account {
            controller.download(with: account, metal: wanted.metal)
        }
    }
}

enum XcodeVersion {
    /// `26` for 26.3
    static func major(of version: String) -> String { String(version.prefix { $0 != "." }) }

    /// Each one once, in the order of the versions
    static func majors(of versions: [String]) -> [String] {
        versions.map(major).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// What to get from Apple
struct SDKDownload: Hashable {
    var version: String
    /// The Metal compiler too
    var metal: Bool
}

/// Picks an Xcode version, and what to get of it.
struct SDKDownloadView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SDKController.self) private var controller
    @Environment(AccountController.self) private var account
    @Environment(MetalController.self) private var metal
    var choose: (SDKDownload) -> Void

    @State private var version: String
    @State private var wantsMetal = false
    /// The major version whose others are shown
    @State private var opened: String?

    init(version: String, choose: @escaping (SDKDownload) -> Void) {
        self.choose = choose
        _version = State(initialValue: version)
        _opened = State(initialValue: XcodeVersion.major(of: version))
    }

    private func installed(_ version: String) -> InstalledSDK? {
        controller.installed.first { $0.xcodeVersion == version }
    }

    private func isComplete(_ version: String) -> Bool {
        installed(version).map { !MetalCompiler.isAvailable || metal.compilers[$0.id] != nil } ?? false
    }

    private var hasSDK: Bool { installed(version) != nil }

    private var canStart: Bool {
        if hasSDK { !isComplete(version) && metal.progress == nil } else { true }
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(XcodeVersion.majors(of: SDKClient.versions), id: \.self) { major in
                    Section {
                        DisclosureGroup(isExpanded: isOpened(major)) {
                            ForEach(SDKClient.versions.filter { XcodeVersion.major(of: $0) == major }, id: \.self) {
                                row($0)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                XcodeIcon()
                                Text("Xcode \(major)").fontWeight(.semibold).foregroundStyle(Color.primary)
                            }
                        }
                    }
                }

                Section {
                    LabeledContent("iPhone SDK") {
                        if hasSDK { Text("On this iPhone") } else { Text("about 3 GB") }
                    }
                    if MetalCompiler.isAvailable {
                        if hasSDK {
                            LabeledContent("Metal shaders") {
                                if isComplete(version) { Text("On this iPhone") } else { Text("700 MB") }
                            }
                        } else {
                            Toggle(isOn: $wantsMetal) {
                                Text("Metal shaders")
                                Text("700 MB")
                            }
                        }
                    }
                } header: {
                    Text("Xcode \(version)")
                } footer: {
                    if !hasSDK {
                        Text("Only the SDK is kept. Builds get Metal by themselves when a project has shaders.")
                    }
                }

                Section {
                    if hasSDK || account.account != nil {
                        Button {
                            choose(SDKDownload(version: version, metal: wantsMetal))
                            dismiss()
                        } label: {
                            Group {
                                if hasSDK { Text("Download Metal for \(version)") } else { Text("Download Xcode \(version)") }
                            }
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                        }
                        .primaryButton()
                        .controlSize(.large)
                        .disabled(!canStart)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } else {
                        NavigationLink("Sign in with your Apple ID") { AppleAccountView() }
                    }
                }
            }
            .navigationTitle("Download from Apple")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func isOpened(_ major: String) -> Binding<Bool> {
        Binding { opened == major } set: { opened = $0 ? major : nil }
    }

    private func row(_ version: String) -> some View {
        Button {
            self.version = version
        } label: {
            HStack {
                Text(verbatim: version)
                Spacer()
                if self.version == version {
                    Image(octicon: .check).foregroundStyle(.tint)
                } else if isComplete(version) {
                    Text("On this iPhone").foregroundStyle(.secondary)
                } else if installed(version) != nil {
                    Text("Metal missing").foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(self.version == version ? .isSelected : [])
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
