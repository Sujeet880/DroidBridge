import AppKit
import Foundation
@preconcurrency import UserNotifications

/// Local macOS notification coordinator for incoming Wi-Fi file offers and Text Bridge messages.
/// Safely no-ops inside headless test binaries (`swift test`) where `Bundle.main` is not an `.app` bundle.
@MainActor
public final class WiFiNotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    private var authorizationRequested = false
    private var delegateInstalled = false
    private var notifiedTextIDs: [String] = []

    public var onOpenTextBridge: ((_ pairId: UUID, _ messageId: UUID) -> Void)?

    public override init() {
        super.init()
    }

    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    private func ensureDelegateAndAuth(_ center: UNUserNotificationCenter) {
        if !delegateInstalled {
            delegateInstalled = true
            center.delegate = self
        }
        if !authorizationRequested {
            authorizationRequested = true
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    public func notifyIncomingOfferIfInactive(phoneName: String, fileCount: Int, transferId: UUID) {
        guard isAppBundle, NSApp != nil, !NSApp.isActive else { return }
        let center = UNUserNotificationCenter.current()
        ensureDelegateAndAuth(center)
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

    public func notifyIncomingTextIfAppropriate(
        senderName: String,
        pairId: UUID,
        messageId: UUID,
        isTextBridgeVisible: Bool
    ) {
        guard isAppBundle, NSApp != nil else { return }
        guard !NSApp.isActive || !isTextBridgeVisible else { return }

        let dedupeKey = "\(pairId.uuidString.lowercased()):\(messageId.uuidString.lowercased())"
        guard !notifiedTextIDs.contains(dedupeKey) else { return }
        notifiedTextIDs.append(dedupeKey)
        if notifiedTextIDs.count > 100 {
            notifiedTextIDs.removeFirst(notifiedTextIDs.count - 100)
        }

        let center = UNUserNotificationCenter.current()
        ensureDelegateAndAuth(center)
        let content = UNMutableNotificationContent()
        content.title = "Text from \(senderName)"
        // Privacy: never expose private message contents in system notifications by default.
        content.body = "New text message received"
        content.sound = .default
        content.userInfo = [
            "kind": "text_bridge",
            "pairId": pairId.uuidString.lowercased(),
            "messageId": messageId.uuidString.lowercased()
        ]
        let req = UNNotificationRequest(
            identifier: "text-bridge-\(dedupeKey)",
            content: content,
            trigger: nil
        )
        center.add(req, withCompletionHandler: nil)
    }

    public func clearTextNotifications(for pairId: UUID? = nil) {
        guard isAppBundle else { return }
        let prefix = pairId.map { "text-bridge-\($0.uuidString.lowercased()):" } ?? "text-bridge-"
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { notifications in
            let ids = notifications.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: ids)
            }
        }
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }

    public func currentAuthorizationSummary() async -> String {
        guard isAppBundle else { return "Requires App Bundle" }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .ephemeral: return "Allowed"
        case .provisional: return "Quiet / Provisional"
        case .denied: return "Denied in System Settings"
        case .notDetermined: return "Not Requested"
        @unknown default: return "Unknown"
        }
    }

    public func requestAuthorization() {
        guard isAppBundle else { return }
        authorizationRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard (userInfo["kind"] as? String) == "text_bridge",
              let pairStr = userInfo["pairId"] as? String,
              let msgStr = userInfo["messageId"] as? String,
              let pairId = UUID(uuidString: pairStr),
              let messageId = UUID(uuidString: msgStr) else {
            return
        }
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            self.onOpenTextBridge?(pairId, messageId)
        }
    }
}
