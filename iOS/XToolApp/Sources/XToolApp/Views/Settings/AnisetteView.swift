import Dependencies
import SwiftUI

/// Settings › Apple ID › Device token: made on this iPhone, by your own server, or by public ones.
struct AnisetteView: View {
    private enum Kind: Hashable { case onDevice, server, publicServers }

    @Environment(AccountController.self) private var controller
    @Dependency(\.anisette) private var client
    @State private var kind = Kind.onDevice
    @State private var address = ""
    @State private var found: [URL] = []
    @State private var status: Status?
    @State private var pending: AnisetteChoice?

    private enum Status: Equatable {
        case checking, searching, connected, nothingFound
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                Picker("Source", selection: $kind) {
                    Text("This iPhone").tag(Kind.onDevice)
                    Text("My server").tag(Kind.server)
                    Text("Public servers").tag(Kind.publicServers)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                footer
            }
            if kind == .server { server }
        }
        .navigationTitle("Device token")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onChange(of: kind) { _, kind in
            switch kind {
            case .onDevice: request(.onDevice)
            case .publicServers: request(.publicServers)
            case .server: break // once an address is checked
            }
        }
        .alert("Sign out to change this?", isPresented: isAsking, presenting: pending) { choice in
            Button("Sign out", role: .destructive) { apply(choice) }
            Button("Cancel", role: .cancel) { load() }
        } message: { _ in
            Text("Apple will see a new device, so you'll have to sign in again with every Apple ID.")
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch kind {
        case .onDevice:
            Text("Apple only signs in devices it knows. xtool makes the token that says so here, without a server.")
        case .server:
            Text("On your Android phone or computer, run: xtool-adi serve --host 0.0.0.0")
        case .publicServers:
            Text("Servers run by volunteers. They never see your Apple ID, but are often down.")
        }
    }

    private var server: some View {
        Section {
            TextField("192.168.0.12:6969", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await connect() } }
            Button("Connect") { Task { await connect() } }
                .disabled(AnisetteChoice.serverURL(address) == nil || isBusy)
            Button("Find on this Wi-Fi") { Task { await search() } }
                .disabled(isBusy)
            ForEach(found, id: \.self) { url in
                Button(url.host() ?? url.absoluteString) {
                    address = url.absoluteString
                    Task { await connect() }
                }
            }
        } footer: {
            switch status {
            case nil: EmptyView()
            case .checking: Text("Connecting…")
            case .searching: Text("Looking for xtool-adi on this Wi-Fi…")
            case .connected: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .nothingFound: Text("No server found. Check that it runs with --host 0.0.0.0 on the same Wi-Fi.")
            case .failed(let message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }

    private var isBusy: Bool { status == .checking || status == .searching }

    private var isAsking: Binding<Bool> {
        Binding { pending != nil } set: { if !$0 { pending = nil } }
    }

    /// Shows what's in use.
    private func load() {
        switch controller.anisetteSource {
        case .onDevice: kind = .onDevice
        case .publicServers: kind = .publicServers
        case .server(let url):
            kind = .server
            address = url.absoluteString
        }
    }

    private func connect() async {
        guard let url = AnisetteChoice.serverURL(address) else { return }
        status = .checking
        do {
            try await client.check(url)
            status = .connected
            request(.server(url))
        } catch {
            status = .failed(error.userMessage)
        }
    }

    private func search() async {
        status = .searching
        found = await client.find()
        status = found.isEmpty ? .nothingFound : nil
    }

    /// Asks first when the change ends the sign-in.
    private func request(_ choice: AnisetteChoice) {
        guard choice != controller.anisetteSource else { return }
        if !controller.accounts.isEmpty, !client.sharesLogin(controller.anisetteSource, choice) {
            pending = choice
        } else {
            apply(choice)
        }
    }

    private func apply(_ choice: AnisetteChoice) {
        controller.use(choice)
    }
}
