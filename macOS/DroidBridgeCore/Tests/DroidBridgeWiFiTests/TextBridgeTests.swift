@testable import DroidBridgeWiFi
import Foundation
import NIOHTTP1
import Testing

@Suite("DroidBridgeWiFi Text Bridge v1.0 Tests")
struct TextBridgeTests {
    @Test("GET /v1/info advertises text_bridge_v1 and /v1/text/* enforces auth, pair isolation, deduplication, limits, expiry, and revocation")
    func textBridgeEndToEndAndSecurity() async throws {
        let ns = "com.droidbridge.test.textbridge.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }

        let identity = try identityStore.loadOrCreateIdentity(displayName: "Test MacBook Air")
        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let tokenA = try SecureTokenGenerator.randomToken()
        let tokenB = try SecureTokenGenerator.randomToken()
        let peerA = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Phone A", rawBearerToken: tokenA)
        let peerB = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Phone B", rawBearerToken: tokenB)

        let server = WiFiServerService(
            identity: identity,
            displayName: "Test MacBook Air",
            trustStore: trustStore,
            allowLoopbackClients: true
        )
        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in false })
        defer { server.stop() }

        // 1. Capabilities include text_bridge_v1
        let (infoStatus, infoBody) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .GET,
            path: "/v1/info",
            bearerToken: tokenA,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(infoStatus == 200)
        let infoDTO = try StrictJSONCodec.decodeValidated(AuthenticatedInfoDTO.self, from: infoBody)
        #expect(infoDTO.capabilities.contains(TextBridgeProtocol.capability))

        // 2. Unauthenticated /v1/text/inbox -> 401
        let (unauthStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .GET,
            path: "/v1/text/inbox",
            bearerToken: nil,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(unauthStatus == 401)

        // 3. Submit Hindi/emoji/multiline/whitespace message -> 201 Created, retry -> 200 OK, conflict -> 409
        let msgId = "22222222-2222-4222-8222-222222222222"
        let exactText = "  नमस्ते दुनिया 🙏\nLine 2\tindented  \n`val x = 42`"
        let submitDTO = TextMessageSubmitRequestDTO(messageId: msgId, text: exactText, createdAtEpochMs: 1_765_800_001_000)
        let submitData = try JSONEncoder().encode(submitDTO)

        let (createStatus, createBody) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages",
            bearerToken: tokenA,
            bodyData: submitData,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(createStatus == 201)
        let createResp = try StrictJSONCodec.decodeValidated(TextMessageSubmitResponseDTO.self, from: createBody)
        #expect(createResp.state == "accepted")

        let (retryStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages",
            bearerToken: tokenA,
            bodyData: submitData,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(retryStatus == 200)

        let conflictData = try JSONEncoder().encode(
            TextMessageSubmitRequestDTO(messageId: msgId, text: "Different content", createdAtEpochMs: 1_765_800_001_000)
        )
        let (conflictStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages",
            bearerToken: tokenA,
            bodyData: conflictData,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(conflictStatus == 409)

        // 4. Reject whitespace-only (400) and > 64 KiB UTF-8 (413)
        let wsData = try JSONEncoder().encode(
            TextMessageSubmitRequestDTO(messageId: UUID().uuidString.lowercased(), text: "   \n\t ", createdAtEpochMs: 1_765_800_001_000)
        )
        let (wsStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages",
            bearerToken: tokenA,
            bodyData: wsData,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(wsStatus == 400)

        let bigText = String(repeating: "a", count: TextBridgeProtocol.maxUtf8Bytes + 1)
        let bigData = try JSONEncoder().encode(
            TextMessageSubmitRequestDTO(messageId: UUID().uuidString.lowercased(), text: bigText, createdAtEpochMs: 1_765_800_001_000)
        )
        let (bigStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages",
            bearerToken: tokenA,
            bodyData: bigData,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(bigStatus == 413)

        // 5. Mac -> Android inbox, cross-pair isolation, and ack
        let queued = try server.textBridgeCoordinator.enqueueOutgoing(pairId: peerA.pairId, text: exactText).get()
        let (inboxBStatus, inboxBBody) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .GET,
            path: "/v1/text/inbox",
            bearerToken: tokenB,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(inboxBStatus == 200)
        let inboxB = try StrictJSONCodec.decodeValidated(TextInboxResponseDTO.self, from: inboxBBody)
        #expect(inboxB.messages.isEmpty)

        let (crossAckStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages/\(queued.messageId)/ack",
            bearerToken: tokenB,
            bodyData: Data("{}".utf8),
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(crossAckStatus == 404)

        let (inboxAStatus, inboxABody) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .GET,
            path: "/v1/text/inbox",
            bearerToken: tokenA,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(inboxAStatus == 200)
        let inboxA = try StrictJSONCodec.decodeValidated(TextInboxResponseDTO.self, from: inboxABody)
        #expect(inboxA.messages.count == 1)
        #expect(inboxA.messages.first?.text == exactText)

        let (ackStatus, ackBody) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages/\(queued.messageId)/ack",
            bearerToken: tokenA,
            bodyData: Data("{}".utf8),
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(ackStatus == 200)
        let ackResp = try StrictJSONCodec.decodeValidated(TextAckResponseDTO.self, from: ackBody)
        #expect(ackResp.state == "delivered")

        // Idempotent repeat ack -> 200 OK
        let (ackRepeatStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/text/messages/\(queued.messageId)/ack",
            bearerToken: tokenA,
            bodyData: Data("{}".utf8),
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(ackRepeatStatus == 200)

        // 6. Queue limit (50) and 10-minute expiry
        let t0 = Date(timeIntervalSince1970: 1_765_800_000)
        for i in 0..<TextBridgeProtocol.maxPendingPerPair {
            let res = server.textBridgeCoordinator.enqueueOutgoing(pairId: peerB.pairId, text: "M\(i)", now: t0)
            #expect((try? res.get()) != nil)
        }
        let overflow = server.textBridgeCoordinator.enqueueOutgoing(pairId: peerB.pairId, text: "Overflow", now: t0)
        #expect(overflow == .failure(.queueFull(limit: TextBridgeProtocol.maxPendingPerPair)))

        let afterExpiry = t0.addingTimeInterval(TimeInterval(TextBridgeProtocol.pendingExpiryMs) / 1000.0 + 1.0)
        #expect(server.textBridgeCoordinator.pendingOutgoingCount(for: peerB.pairId, now: afterExpiry) == 0)

        // 7. DELETE /v1/pairing clears peer's text state
        _ = server.textBridgeCoordinator.enqueueOutgoing(pairId: peerA.pairId, text: "Before revoke")
        #expect(server.textBridgeCoordinator.pendingOutgoingCount(for: peerA.pairId) == 1)
        let (revokeStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .DELETE,
            path: "/v1/pairing",
            bearerToken: tokenA,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(revokeStatus == 200)
        #expect(server.textBridgeCoordinator.pendingOutgoingCount(for: peerA.pairId) == 0)
    }
}
