import UIKit
import UserNotifications

/// Keeps the app running for a short while after the person leaves it. iOS allows about 30 seconds.
@MainActor
final class BackgroundTime {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(_ name: String = "Pairing", onExpiration: @escaping @MainActor () -> Void) {
        end()
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // iOS calls this on the main thread, and ends the app if the task outlives it.
            MainActor.assumeIsolated {
                onExpiration()
                self?.end()
            }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

/// Tells the person something while they're in another app, such as the pairing code.
@MainActor
enum Notice {
    enum Subject: String { case pairing, sdk, build }

    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// Does nothing while the app is on screen: it shows the same itself.
    static func show(_ subject: Subject = .pairing, title: String, body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: subject.rawValue, content: content, trigger: nil)
        )
    }

    /// Says how long work ended. In the app that's only felt: the page shows it.
    static func ended(_ subject: Subject, succeeded: Bool, title: String, body: String) {
        UINotificationFeedbackGenerator().notificationOccurred(succeeded ? .success : .error)
        show(subject, title: title, body: body)
    }

    static func clear(_ subject: Subject = .pairing) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [subject.rawValue])
    }
}
