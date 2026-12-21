import Dependencies
import SwiftUI

/// Settings › Signing and profiles: what the team has in Apple's developer portal.
struct SigningView: View {
    @Environment(AccountController.self) private var controller
    @Dependency(\.appleAccounts) private var client
    @State private var overview: SigningOverview?
    @State private var error: String?
    @State private var isLoading = false

    var body: some View {
        List {
            if let error {
                ErrorRow(message: error) { await load() }
            }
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
        .task(id: controller.account) { await load() }
        .refreshable { await load() }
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
