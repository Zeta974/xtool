import BackgroundTasks
import Dependencies
import Foundation
import Observation

/// Keeps installed apps, xtool itself included, from expiring: gives them new provisioning profiles
/// without installing them again.
@MainActor
@Observable
final class RefreshController {
    /// By device, as they were when xtool last looked
    private var known: [String: [InstalledApp]] = [:]
    private(set) var isLoading = false
    /// The app that gets a new profile right now
    private(set) var current: InstalledApp.ID?
    /// What went wrong, by app
    private(set) var failures: [InstalledApp.ID: String] = [:]
    private(set) var error: String?
    /// Whether xtool refreshes apps by itself
    var isAutomatic = UserDefaults.standard.object(forKey: RefreshController.automaticKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isAutomatic, forKey: Self.automaticKey)
            schedule()
        }
    }
    /// The apps that the person lets expire
    private var ignored = Set(UserDefaults.standard.stringArray(forKey: RefreshController.ignoredKey) ?? [])

    @ObservationIgnored @Dependency(\.devices) private var client
    @ObservationIgnored private var task: Task<Void, Never>?

    private static let key = "refresh.apps"
    private static let automaticKey = "refresh.automatic"
    private static let ignoredKey = "refresh.ignored"
    /// xtool refreshes apps by itself when they have less than this left.
    private static let margin: TimeInterval = 3 * 24 * 60 * 60

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            known = (try? JSONDecoder().decode([String: [InstalledApp]].self, from: data)) ?? [:]
        }
    }

    var isWorking: Bool { task != nil }

    func apps(on udid: String?) -> [InstalledApp] {
        udid.flatMap { known[$0] } ?? []
    }

    func isKept(_ app: InstalledApp) -> Bool { !ignored.contains(app.id) }

    func setKept(_ isKept: Bool, _ app: InstalledApp) {
        if isKept { ignored.remove(app.id) } else { ignored.insert(app.id) }
        UserDefaults.standard.set(ignored.sorted(), forKey: Self.ignoredKey)
        schedule()
    }

    /// Asks the selected device for its apps, and helps to reach it.
    func load(devices: DeviceController) {
        run {
            let udid = try await devices.prepareSelected()
            try await self.load(udid)
        }
    }

    /// The same if the device can be reached without the person
    func loadQuietly(devices: DeviceController) {
        run(showsError: false) {
            if let udid = await devices.reachSelectedQuietly() { try await self.load(udid) }
        }
    }

    func refresh(_ apps: [InstalledApp], devices: DeviceController, account: AccountController) {
        run {
            await Notice.requestPermission()
            let udid = try await devices.prepareSelected()
            try await self.refresh(apps, on: udid, account: account)
        }
    }

    /// Refreshes the apps that expire soon, if the device can be reached without asking the person for
    /// anything. False if some still expire soon.
    @discardableResult
    func refreshDue(devices: DeviceController, account: AccountController) async -> Bool {
        guard isAutomatic, task == nil, devices.selected != nil, account.account != nil else { return true }
        run(showsError: false) {
            guard let udid = await devices.reachSelectedQuietly() else { return }
            try await self.load(udid)
            var due: [InstalledApp] = []
            for app in self.apps(on: udid) where self.isDue(app) {
                // Those of other people can't be refreshed.
                if await account.account(forTeam: app.teamID) != nil { due.append(app) }
            }
            try await self.refresh(due, on: udid, account: account)
        }
        let started = task
        await withTaskCancellationHandler { await started?.value } onCancel: { started?.cancel() }
        return !apps(on: devices.selectedUDID).contains(where: isDue)
    }

    private func isDue(_ app: InstalledApp) -> Bool {
        isKept(app) && app.expiresAt.timeIntervalSinceNow < Self.margin
    }

    private func run(showsError: Bool = true, _ work: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        isLoading = true
        error = nil
        task = Task {
            do {
                try await work()
            } catch {
                if showsError, !Task.isCancelled { self.error = error.userMessage }
            }
            isLoading = false
            current = nil
            task = nil
        }
    }

    private func load(_ udid: String) async throws {
        known[udid] = try await client.installedApps(udid)
        failures = [:]
        save()
    }

    private func refresh(_ apps: [InstalledApp], on udid: String, account: AccountController) async throws {
        defer { current = nil }
        for app in apps {
            try Task.checkCancellation()
            current = app.id
            failures[app.id] = nil
            do {
                guard let account = await account.account(forTeam: app.teamID) else { throw NoAccount(team: app.teamID) }
                let date = try await client.refresh(app, account, udid)
                if let index = known[udid]?.firstIndex(where: { $0.id == app.id }) { known[udid]?[index].expiresAt = date }
                save()
            } catch {
                if !Task.isCancelled { failures[app.id] = error.userMessage }
            }
        }
    }

    private struct NoAccount: LocalizedError {
        var team: String
        var errorDescription: String? {
            String(localized: """
            It was signed by team \(team). Sign in with an Apple ID of that team in Settings › Signing accounts.
            """)
        }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(known), forKey: Self.key)
        schedule()
    }

    /// Lets iOS start the next refresh, and warns the person in case none of them works.
    func schedule() {
        let next = known.values.joined().filter { $0.expiresAt > .now && isKept($0) }.min { $0.expiresAt < $1.expiresAt }
        BackgroundRefresh.schedule(isAutomatic ? next.map { $0.expiresAt.addingTimeInterval(-Self.margin) } : nil)
        Notice.schedule(
            .refresh, at: next.map { $0.expiresAt.addingTimeInterval(-24 * 60 * 60) },
            title: next.map { String(localized: "\($0.name) expires tomorrow") } ?? "",
            body: String(localized: "Open xtool to refresh it. Otherwise it stops opening.")
        )
    }
}

/// Wakes xtool up while the iPhone isn't used, usually when it charges at night. iOS decides when, and
/// doesn't always do it.
@MainActor
enum BackgroundRefresh {
    /// Like the one in Info.plist, also after signing
    private static let identifier = "sh.xtool.ios.refresh"

    /// Must be called while the app starts.
    static func register(_ work: @escaping @MainActor () async -> Bool) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { @Sendable started in
            nonisolated(unsafe) let task = started
            MainActor.assumeIsolated {
                let refresh = Task {
                    let succeeded = await work()
                    task.setTaskCompleted(success: succeeded)
                }
                task.expirationHandler = { @Sendable in refresh.cancel() }
            }
        }
    }

    /// Takes the place of the last one.
    static func schedule(_ date: Date?) {
        guard let date else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = true
        // Not over and over while a refresh keeps failing
        request.earliestBeginDate = max(date, .now.addingTimeInterval(4 * 60 * 60))
        try? BGTaskScheduler.shared.submit(request)
    }
}
