import Foundation
import Testing
@preconcurrency import UserNotifications
@testable import DroidBridgeApp

@MainActor
private final class MockWiFiNotificationBackend: WiFiNotificationBackend {
    var status: UNAuthorizationStatus = .authorized
    var requestGrantResult = true
    var requestAuthDelayNanoseconds: UInt64 = 0
    var requestAuthCallCount = 0
    var shouldFailNextAdd = false
    var delegateInstalled = false
    var scheduledRequests: [UNNotificationRequest] = []
    var clearedPrefixes: [String] = []

    func installDelegate(_ delegate: UNUserNotificationCenterDelegate) {
        delegateInstalled = true
    }

    func currentAuthorizationStatus() async -> UNAuthorizationStatus {
        status
    }

    func requestAuthorization() async -> Bool {
        requestAuthCallCount += 1
        if requestAuthDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: requestAuthDelayNanoseconds)
        }
        if requestGrantResult {
            status = .authorized
        } else {
            status = .denied
        }
        return requestGrantResult
    }

    func add(_ request: UNNotificationRequest) async throws {
        if shouldFailNextAdd {
            throw NSError(domain: "TestNotificationError", code: 1)
        }
        scheduledRequests.append(request)
    }

    func removeTextNotifications(withPrefix prefix: String) {
        clearedPrefixes.append(prefix)
        scheduledRequests.removeAll { $0.identifier.hasPrefix(prefix) }
    }
}

@Suite("DB-QA-006 & DB-QA-007 Text Bridge Notifications & Pair Isolation Tests")
struct TextBridgeNotificationQATests {
    @Test("DB-QA-006: notifies when inactive or on other tabs, deduplicates, clears on revocation, and respects denied permissions")
    @MainActor
    func notificationStatesAndPermissions() async {
        let backend = MockWiFiNotificationBackend()
        let coordinator = WiFiNotificationCoordinator(backend: backend)
        let pairA = UUID()
        let pairB = UUID()
        let msg1 = UUID()
        let msg2 = UUID()
        let msg3 = UUID()

        // 1. Inactive app -> schedules notification with privacy-preserving body
        let inactiveScheduled = await coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairA,
            messageId: msg1,
            isAppActive: false,
            isTextBridgeVisible: true
        )
        #expect(inactiveScheduled == true)
        #expect(backend.delegateInstalled == true)
        #expect(backend.scheduledRequests.count == 1)
        #expect(backend.scheduledRequests.first?.content.body == "New text message received")

        // 2. Duplicate (pairA, msg1) -> suppressed
        let dupScheduled = await coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairA,
            messageId: msg1,
            isAppActive: false,
            isTextBridgeVisible: false
        )
        #expect(dupScheduled == false)
        #expect(backend.scheduledRequests.count == 1)

        // 3. Active app on another tab -> schedules notification
        let otherTabScheduled = await coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairA,
            messageId: msg2,
            isAppActive: true,
            isTextBridgeVisible: false
        )
        #expect(otherTabScheduled == true)
        #expect(backend.scheduledRequests.count == 2)

        // 4. Active app on Text Bridge workspace -> suppressed
        let activeTabSuppressed = await coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairA,
            messageId: msg3,
            isAppActive: true,
            isTextBridgeVisible: true
        )
        #expect(activeTabSuppressed == false)
        #expect(backend.scheduledRequests.count == 2)

        // 5. Revoked peer -> clears only that peer's notifications and allows clean re-notify if re-paired
        let msgB = UUID()
        let pairBScheduled = await coordinator.scheduleIncomingTextNotification(
            senderName: "Pixel 9",
            pairId: pairB,
            messageId: msgB,
            isAppActive: false,
            isTextBridgeVisible: false
        )
        #expect(pairBScheduled == true)
        #expect(backend.scheduledRequests.count == 3)

        coordinator.clearTextNotifications(for: pairA)
        #expect(backend.clearedPrefixes.contains("text-bridge-\(pairA.uuidString.lowercased()):"))
        #expect(backend.scheduledRequests.count == 1)
        #expect(backend.scheduledRequests.first?.identifier == "text-bridge-\(pairB.uuidString.lowercased()):\(msgB.uuidString.lowercased())")

        // 6. Denied OS permission -> suppressed
        backend.status = .denied
        let deniedScheduled = await coordinator.scheduleIncomingTextNotification(
            senderName: "Pixel 9",
            pairId: pairB,
            messageId: UUID(),
            isAppActive: false,
            isTextBridgeVisible: false
        )
        #expect(deniedScheduled == false)
        #expect(await coordinator.currentAuthorizationSummary() == "Denied in System Settings")

        // 7. Preference disabled -> suppressed even when authorized
        backend.status = .authorized
        let prefDisabled = await coordinator.scheduleIncomingTextNotification(
            senderName: "Pixel 9",
            pairId: pairB,
            messageId: UUID(),
            isAppActive: false,
            isTextBridgeVisible: false,
            notifyPreference: false
        )
        #expect(prefDisabled == false)
    }

    @Test("DB-QA-007: TextBridgeStore strictly isolates sent, received, delivery ACK, and revocation cleanup per pairId")
    @MainActor
    func multiPairConversationIsolation() {
        let store = TextBridgeStore()
        let pairA = UUID()
        let pairB = UUID()
        let outA = UUID()
        let outB = UUID()
        let inA = UUID()
        let inB = UUID()

        _ = store.enqueueOutgoingMessage(id: outA, pairId: pairA, validText: "Hello Phone A")
        _ = store.enqueueOutgoingMessage(id: outB, pairId: pairB, validText: "Hello Phone B")
        _ = store.recordIncomingMessage(id: inA, pairId: pairA, senderName: "Phone A", text: "Reply A", timestamp: Date())
        _ = store.recordIncomingMessage(id: inB, pairId: pairB, senderName: "Phone B", text: "Reply B", timestamp: Date())

        #expect(store.messages(for: pairA).map(\.text) == ["Reply A", "Hello Phone A"])
        #expect(store.messages(for: pairB).map(\.text) == ["Reply B", "Hello Phone B"])

        // Delivery ACK for wrong pairId must not mutate pairB
        store.markOutgoingDelivered(pairId: pairA, messageId: outB)
        #expect(store.messages(for: pairB).first(where: { $0.id == outB })?.deliveryState == .sending)

        store.markOutgoingDelivered(pairId: pairA, messageId: outA)
        #expect(store.messages(for: pairA).first(where: { $0.id == outA })?.deliveryState == .delivered)

        // Revocation cleanup for pairA preserves pairB completely
        store.clearMessages(for: pairA)
        #expect(store.messages(for: pairA).isEmpty)
        #expect(store.messages(for: pairB).map(\.text) == ["Reply B", "Hello Phone B"])
    }

    @Test("DB-QA-006: transient scheduling failure allows retry, and concurrent startup authorization requests coalesce cleanly")
    @MainActor
    func retryAfterFailureAndConcurrentAuthCoalescing() async {
        let backend = MockWiFiNotificationBackend()
        backend.status = .notDetermined
        backend.requestGrantResult = true
        backend.requestAuthDelayNanoseconds = 30_000_000
        let coordinator = WiFiNotificationCoordinator(backend: backend)

        let pairId = UUID()
        let msgRetry = UUID()
        let msgConcurrent = UUID()

        // Launch preparation + two concurrent notifications while .notDetermined -> only 1 OS prompt
        coordinator.prepareOnLaunch()
        backend.shouldFailNextAdd = true
        async let first = coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairId,
            messageId: msgRetry,
            isAppActive: false,
            isTextBridgeVisible: false
        )
        async let second = coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairId,
            messageId: msgConcurrent,
            isAppActive: false,
            isTextBridgeVisible: false
        )
        let (firstResult, secondResult) = await (first, second)
        #expect(backend.requestAuthCallCount == 1)
        #expect(firstResult == false)
        #expect(secondResult == false)
        #expect(backend.scheduledRequests.isEmpty)

        // Retry after transient failure -> succeeds once, then deduplicates
        backend.shouldFailNextAdd = false
        let retryResult = await coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairId,
            messageId: msgRetry,
            isAppActive: false,
            isTextBridgeVisible: false
        )
        #expect(retryResult == true)
        #expect(backend.scheduledRequests.count == 1)

        let dupAfterRetry = await coordinator.scheduleIncomingTextNotification(
            senderName: "Infinix X6871",
            pairId: pairId,
            messageId: msgRetry,
            isAppActive: false,
            isTextBridgeVisible: false
        )
        #expect(dupAfterRetry == false)
        #expect(backend.scheduledRequests.count == 1)
    }
}
