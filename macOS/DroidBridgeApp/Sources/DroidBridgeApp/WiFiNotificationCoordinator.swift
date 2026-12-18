import AppKit
import Foundation
import OSLog
@preconcurrency import UserNotifications

@MainActor
public protocol WiFiNotificationBackend: AnyObject {
    func installDelegate(_ delegate: UNUserNotificationCenterDelegate)
    func currentAuthorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func removeTextNotifications(withPrefix prefix: String)
}

@MainActor
private final class SystemWiFiNotificationBackend: WiFiNotificationBackend {
    private let center = UNUserNotificationCenter.current()

    func installDelegate(_ delegate: UNUserNotificationCenterDelegate) {
        center.delegate = delegate
    }

    func currentAuthorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func removeTextNotifications(withPrefix prefix: String) {
        let center = self.center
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
}

/// Local macOS notification coordinator for incoming Wi-Fi file offers and Text Bridge messages.
/// Safely no-ops inside headless test binaries (`swift test`) unless an explicit backend is injected.
@MainActor
public final class WiFiNotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    private var hasCompletedAuthorizationPrompt = false
    private var inFlightAuthorizationTask: Task<Bool, Never>?
    private var delegateInstalled = false
    private var notifiedTextIDs: [String] = []
    private var inFlightTextIDs: Set<String> = []
    private let backend: WiFiNotificationBackend?
    private let logger = Logger(subsystem: "com.droidbridge.macos", category: "Notifications")

    public var onOpenTextBridge: ((_ pairId: UUID, _ messageId: UUID) -> Void)?

    public init(backend: WiFiNotificationBackend? = nil) {
        if let backend {
            self.backend = backend
        } else if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
            self.backend = SystemWiFiNotificationBackend()
        } else {
            self.backend = nil
        }
        super.init()
    }

    public func prepareOnLaunch() {
        guard let backend else { return }
        if !delegateInstalled {
            delegateInstalled = true
            backend.installDelegate(self)
        }
        Task { @MainActor [weak self] in
            guard let self, let backend = self.backend else { return }
            let status = await backend.currentAuthorizationStatus()
            self.logger.notice("Notification authorization status on launch: \(status.rawValue, privacy: .public)")
            if status == .notDetermined {
                let granted = await self.requestAuthorizationCoalesced(backend)
                self.logger.notice("Launch notification authorization prompt result: \(granted, privacy: .public)")
            }
        }
    }

    public func notifyIncomingOfferIfInactive(phoneName: String, fileCount: Int, transferId: UUID) {
        guard backend != nil, NSApp != nil, !NSApp.isActive else { return }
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
        Task { @MainActor [weak self] in
            guard let self, let backend = self.backend else { return }
            guard await self.ensureAuthorizedForDelivery(backend) else { return }
            try? await backend.add(req)
        }
    }

    public func notifyIncomingTextIfAppropriate(
        senderName: String,
        pairId: UUID,
        messageId: UUID,
        isTextBridgeVisible: Bool,
        notifyPreference: Bool = true
    ) {
        let isAppActive = NSApp?.isActive ?? false
        Task { @MainActor [weak self] in
            _ = await self?.scheduleIncomingTextNotification(
                senderName: senderName,
                pairId: pairId,
                messageId: messageId,
                isAppActive: isAppActive,
                isTextBridgeVisible: isTextBridgeVisible,
                notifyPreference: notifyPreference
            )
        }
    }

    @discardableResult
    public func scheduleIncomingTextNotification(
        senderName: String,
        pairId: UUID,
        messageId: UUID,
        isAppActive: Bool,
        isTextBridgeVisible: Bool,
        notifyPreference: Bool = true
    ) async -> Bool {
        guard let backend else { return false }
        guard notifyPreference else { return false }
        guard !isAppActive || !isTextBridgeVisible else { return false }

        if !delegateInstalled {
            delegateInstalled = true
            backend.installDelegate(self)
        }

        let dedupeKey = "\(pairId.uuidString.lowercased()):\(messageId.uuidString.lowercased())"
        guard !notifiedTextIDs.contains(dedupeKey), !inFlightTextIDs.contains(dedupeKey) else { return false }
        inFlightTextIDs.insert(dedupeKey)
        defer { inFlightTextIDs.remove(dedupeKey) }

        guard await ensureAuthorizedForDelivery(backend) else {
            logger.notice("Suppressed incoming text notification (pairId=\(pairId.uuidString.lowercased(), privacy: .public)): OS permission not granted.")
            return false
        }

        guard !notifiedTextIDs.contains(dedupeKey) else { return false }

        let content = UNMutableNotificationContent()
        content.title = "Text from \(senderName)"
        // Privacy: never expose private message contents in system notifications.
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
        do {
            try await backend.add(req)
            // Commit deduplication only after backend scheduling succeeds so transient failures can retry safely.
            notifiedTextIDs.append(dedupeKey)
            if notifiedTextIDs.count > 100 {
                notifiedTextIDs.removeFirst(notifiedTextIDs.count - 100)
            }
            logger.notice("Scheduled incoming text notification (pairId=\(pairId.uuidString.lowercased(), privacy: .public), active=\(isAppActive, privacy: .public))")
            return true
        } catch {
            logger.notice("Failed to schedule incoming text notification: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func ensureAuthorizedForDelivery(_ backend: WiFiNotificationBackend) async -> Bool {
        if let inFlight = inFlightAuthorizationTask {
            return await inFlight.value
        }
        let status = await backend.currentAuthorizationStatus()
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            guard !hasCompletedAuthorizationPrompt else { return false }
            return await requestAuthorizationCoalesced(backend)
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    private func requestAuthorizationCoalesced(_ backend: WiFiNotificationBackend) async -> Bool {
        if let existing = inFlightAuthorizationTask {
            return await existing.value
        }
        let task = Task<Bool, Never> { @MainActor in
            let granted = await backend.requestAuthorization()
            self.hasCompletedAuthorizationPrompt = true
            self.inFlightAuthorizationTask = nil
            return granted
        }
        inFlightAuthorizationTask = task
        return await task.value
    }

    public func clearTextNotifications(for pairId: UUID? = nil) {
        if let pairId {
            let prefix = "\(pairId.uuidString.lowercased()):"
            notifiedTextIDs.removeAll { $0.hasPrefix(prefix) }
            inFlightTextIDs = inFlightTextIDs.filter { !$0.hasPrefix(prefix) }
        } else {
            notifiedTextIDs.removeAll()
            inFlightTextIDs.removeAll()
        }
        guard let backend else { return }
        let notifPrefix = pairId.map { "text-bridge-\($0.uuidString.lowercased()):" } ?? "text-bridge-"
        backend.removeTextNotifications(withPrefix: notifPrefix)
    }

    public func currentAuthorizationSummary() async -> String {
        guard let backend else { return "Requires App Bundle" }
        let status = await backend.currentAuthorizationStatus()
        switch status {
        case .authorized, .ephemeral: return "Allowed"
        case .provisional: return "Quiet / Provisional"
        case .denied: return "Denied in System Settings"
        case .notDetermined: return "Not Requested"
        @unknown default: return "Unknown"
        }
    }

    public func requestAuthorization() {
        guard let backend else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.requestAuthorizationCoalesced(backend)
        }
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
