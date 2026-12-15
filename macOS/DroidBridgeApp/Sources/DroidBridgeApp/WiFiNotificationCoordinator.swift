import AppKit
import Foundation
import UserNotifications

/// Local macOS notification preparation for incoming Wi-Fi transfer offers when the app is backgrounded.
/// Safely no-ops inside headless test binaries (`swift test`) where `Bundle.main` is not an `.app` bundle.
@MainActor
public final class WiFiNotificationCoordinator {
    private var authorizationRequested = false

    public init() {}

    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    public func notifyIncomingOfferIfInactive(phoneName: String, fileCount: Int, transferId: UUID) {
        guard isAppBundle, NSApp != nil, !NSApp.isActive else { return }
        let center = UNUserNotificationCenter.current()
        if !authorizationRequested {
            authorizationRequested = true
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        let content = UNMutableNotificationContent()
        content.title = "Incoming Files from \(phoneName)"
        content.body = fileCount == 1
            ? "Open DroidBridge to accept and save 1 file."
            : "Open DroidBridge to accept and save \(fileCount) files."
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: "wifi-offer-\(transferId.uuidString.lowercased())",
            content: content,
            trigger: nil
        )
        center.add(req, withCompletionHandler: nil)
    }
}
