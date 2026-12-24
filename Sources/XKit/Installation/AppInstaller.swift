//
//  AppInstaller.swift
//  XKit
//
//  Created by Kabir Oberai on 13/11/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation
import SwiftyMobileDevice

public actor AppInstaller {

    public enum Error: LocalizedError {
        case userCancelled
        case invalidURL

        public var errorDescription: String? {
            switch self {
            case .userCancelled:
                return NSLocalizedString(
                    "app_installer.error.user_cancelled",
                    value: "The user cancelled the operation",
                    comment: ""
                )
            case .invalidURL:
                return NSLocalizedString(
                    "app_installer.error.invalid_url",
                    value: "Invalid URL",
                    comment: ""
                )
            }
        }
    }

    public enum Stage: Sendable {
        case connecting(Double)
        case uploading(Double)
        case installing(String, Double?)

        public var displayName: String {
            switch self {
            case .connecting:
                return NSLocalizedString(
                    "app_installer.stage.connecting",
                    value: "Connecting",
                    comment: ""
                )
            case .uploading:
                // installing is a better name although this is
                // technically uploading
                return NSLocalizedString(
                    "app_installer.stage.installing",
                    value: "Installing",
                    comment: ""
                )
            case .installing:
                return NSLocalizedString(
                    "app_installer.stage.verifying",
                    value: "Verifying",
                    comment: ""
                )
            }
        }

        public var displayProgress: Double {
            switch self {
            case .connecting(let progress):
                return progress
            case .uploading(let progress):
                return progress
            case .installing(_, let progress):
                return progress ?? 0
            }
        }
    }

    /// Makes the .ipa. Only called if the app can't be streamed, as packaging a big app takes a while.
    public let ipa: @Sendable () async throws -> URL
    /// The unpacked .app inside `ipa`. When given, the app is streamed to the device like
    /// Xcode does (with progress on the home screen), falling back to uploading `ipa`.
    public let appDirectory: URL?
    public let udid: String
    public let connectionPreferences: Connection.Preferences
    public init(
        ipa: @escaping @Sendable () async throws -> URL,
        appDirectory: URL? = nil,
        udid: String,
        connectionPreferences: Connection.Preferences
    ) {
        self.ipa = ipa
        self.appDirectory = appDirectory
        self.udid = udid
        self.connectionPreferences = connectionPreferences
    }

    // how long to wait for a Wi-Fi device that refuses services, e.g. because it's locked
    private static let networkRetryWindow: TimeInterval = 90

    // synchronous
    public func install(progress: @escaping @Sendable (Stage) -> Void) async throws {
        if let appDirectory, try await installStreaming(appDirectory, progress: progress) {
            return
        }

        let ipa = try await ipa()

        let (connection, uploader, installer) = try await connect(progress: progress)

        let uploaded = try await uploader.upload(app: ipa) { currentProgress in
            progress(.uploading(currentProgress))
        }
        defer { uploaded.delete() }

        try Task.checkCancellation()

        try await installer.install(uploaded: uploaded) { currentProgress in
            progress(.installing(currentProgress.details, currentProgress.progress))
        }

        _ = connection
    }

    /// Returns false if streaming isn't available, so the caller falls back to uploading the .ipa.
    private func installStreaming(
        _ app: URL,
        progress: @escaping @Sendable (Stage) -> Void
    ) async throws -> Bool {
        guard ProcessInfo.processInfo.environment["XTL_STREAMING_INSTALL"] != "0" else { return false }
        let connection = try await Connection.connection(
            forUDID: udid,
            preferences: connectionPreferences
        ) {
            progress(.connecting($0))
        }
        do {
            let installer = try StreamingInstaller(device: connection.device, lockdown: connection.client)
            try await installer.install(
                app: app,
                uploadProgress: { progress(.uploading($0)) },
                installProgress: { progress(.installing($0, $1)) }
            )
            return true
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let message = "Streaming install failed (\(error)); uploading the app instead.\n"
            FileHandle.standardError.write(Data(message.utf8))
            return false
        }
    }

    private func connect(
        progress: @escaping @Sendable (Stage) -> Void
    ) async throws -> (Connection, IPAUploader, IPAInstaller) {
        let start = Date()
        var warned = false
        while true {
            let connection = try await Connection.connection(
                forUDID: udid,
                preferences: connectionPreferences
            ) {
                progress(.connecting($0 * 4/6))
            }

            try Task.checkCancellation()

            do {
                let uploader = try await IPAUploader(connection: connection)
                progress(.connecting(5/6))

                try Task.checkCancellation()

                // we need to start the installer quickly because sometimes it fails if we do it after
                // uploading the ipa to the device
                let installer = try await IPAInstaller(connection: connection)
                progress(.connecting(6/6))

                return (connection, uploader, installer)
            } catch {
                // Over Wi-Fi a locked device keeps lockdown open but refuses to start services.
                // Xcode waits for it to be unlocked; do the same, with a fresh connection each time.
                guard connection.isNetworkDevice, !(error is CancellationError),
                      Date().timeIntervalSince(start) < Self.networkRetryWindow
                else { throw error }
                if !warned {
                    warned = true
                    let message = "The device didn't accept the connection (\(error)). Unlock it to continue...\n"
                    FileHandle.standardError.write(Data(message.utf8))
                }
            }
            // drop this connection (and its lockdown session) before trying again
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

}
