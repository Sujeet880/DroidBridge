import Foundation
import NIOHTTP1
import Testing
@testable import DroidBridgeWiFi

@Suite("DroidBridgeWiFi Phase 4 Background v1.0 Tests")
struct BackgroundV1Phase4Tests {
    @Test("AuthenticatedInfoDTO advertises background_v1 alongside existing capabilities")
    func infoAdvertisesBackgroundV1() {
        let info = AuthenticatedInfoDTO(
            macId: UUID().uuidString.lowercased(),
            name: "MacBook",
            pairId: UUID().uuidString.lowercased()
        )
        #expect(info.capabilities.contains("transfer_v1"))
        #expect(info.capabilities.contains("remote_fs_v1"))
        #expect(info.capabilities.contains("text_bridge_v1"))
        #expect(info.capabilities.contains("background_v1"))
    }

    private final class MonotonicClockBox: @unchecked Sendable {
        var now = ContinuousClock.now
    }

    @Test("BackgroundSessionCoordinator enforces lease thresholds, sequence monotonicity, idempotency, unavailable stop, and pair revocation")
    func heartbeatLifecycleAndFixtures() throws {
        let clock = MonotonicClockBox()
        let coordinator = BackgroundSessionCoordinator(nowProvider: { clock.now })
        let pairA = UUID()
        let pairB = UUID()
        let sessionA = "11111111-1111-4111-8111-111111111111"

        // Legacy peer before any heartbeat
        #expect(coordinator.state(for: pairA) == .legacy)

        // 1. foreground_initial -> 200, connected
        let req1 = BackgroundHeartbeatRequestDTO(
            sessionId: sessionA,
            sequence: 1,
            mode: "foreground",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        let (st1, dt1) = coordinator.handleHeartbeat(pairId: pairA, request: req1, pendingFileOffers: 0, pendingTextMessages: 0)
        #expect(st1 == .ok)
        let resp1 = try JSONDecoder().decode(BackgroundHeartbeatResponseDTO.self, from: dt1)
        #expect(resp1.acceptedSequence == 1)
        #expect(resp1.leaseSeconds == 45)
        #expect(resp1.heartbeatIntervalSeconds == 15)
        #expect(coordinator.state(for: pairA) == .connected)

        // 2. Lease thresholds: 0s -> connected, 45s -> connected, 46s -> reconnecting, 90s -> reconnecting, 91s -> offline
        clock.now = clock.now.advanced(by: .seconds(45))
        #expect(coordinator.state(for: pairA) == .connected)

        clock.now = clock.now.advanced(by: .seconds(1)) // 46s
        #expect(coordinator.state(for: pairA) == .reconnecting)

        // Identical retry at 46s returns 200 idempotently WITHOUT extending stale lease!
        let (stRetry, _) = coordinator.handleHeartbeat(pairId: pairA, request: req1, pendingFileOffers: 0, pendingTextMessages: 0)
        #expect(stRetry == .ok)
        #expect(coordinator.state(for: pairA) == .reconnecting)

        clock.now = clock.now.advanced(by: .seconds(44)) // 90s
        #expect(coordinator.state(for: pairA) == .reconnecting)

        clock.now = clock.now.advanced(by: .seconds(1)) // 91s
        #expect(coordinator.state(for: pairA) == .offline)

        // 3. Conflicting payload on same sequence -> 409 Conflict
        let conflictingReq1 = BackgroundHeartbeatRequestDTO(
            sessionId: sessionA,
            sequence: 1,
            mode: "background",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        let (stConflict, _) = coordinator.handleHeartbeat(pairId: pairA, request: conflictingReq1, pendingFileOffers: 0, pendingTextMessages: 0)
        #expect(stConflict == .conflict)

        // 4. Higher sequence -> extends lease and reports pending counts
        let req2 = BackgroundHeartbeatRequestDTO(
            sessionId: sessionA,
            sequence: 2,
            mode: "background",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        let (st2, dt2) = coordinator.handleHeartbeat(pairId: pairA, request: req2, pendingFileOffers: 1, pendingTextMessages: 2)
        #expect(st2 == .ok)
        let resp2 = try JSONDecoder().decode(BackgroundHeartbeatResponseDTO.self, from: dt2)
        #expect(resp2.acceptedSequence == 2)
        #expect(resp2.pendingFileOffers == 1)
        #expect(resp2.pendingTextMessages == 2)
        #expect(coordinator.state(for: pairA) == .connected)
        #expect(coordinator.state(for: pairB) == .legacy) // pair isolation

        // 5. Lower sequence -> 409 Conflict
        let (stStale, _) = coordinator.handleHeartbeat(pairId: pairA, request: req1, pendingFileOffers: 0, pendingTextMessages: 0)
        #expect(stStale == .conflict)

        // 6. Invalid requests -> 400 Bad Request
        let zeroSeq = BackgroundHeartbeatRequestDTO(
            sessionId: "22222222-2222-4222-8222-222222222222",
            sequence: 0,
            mode: "background",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        #expect(coordinator.handleHeartbeat(pairId: pairA, request: zeroSeq, pendingFileOffers: 0, pendingTextMessages: 0).0 == .badRequest)

        let badMode = BackgroundHeartbeatRequestDTO(
            sessionId: "22222222-2222-4222-8222-222222222222",
            sequence: 1,
            mode: "always_on",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        #expect(coordinator.handleHeartbeat(pairId: pairA, request: badMode, pendingFileOffers: 0, pendingTextMessages: 0).0 == .badRequest)

        // 7. explicit_stop_unavailable -> 200, pending counts zeroed, retires session (subsequent heartbeat on same session -> 409)
        let stopReq = BackgroundHeartbeatRequestDTO(
            sessionId: sessionA,
            sequence: 3,
            mode: "unavailable",
            receivingEnabled: false,
            notificationsEnabled: true
        )
        let (stStop, dtStop) = coordinator.handleHeartbeat(pairId: pairA, request: stopReq, pendingFileOffers: 3, pendingTextMessages: 4)
        #expect(stStop == .ok)
        let respStop = try JSONDecoder().decode(BackgroundHeartbeatResponseDTO.self, from: dtStop)
        #expect(respStop.pendingFileOffers == 0)
        #expect(respStop.pendingTextMessages == 0)
        #expect(coordinator.state(for: pairA) == .unavailable)

        let afterStop = BackgroundHeartbeatRequestDTO(
            sessionId: sessionA,
            sequence: 4,
            mode: "background",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        #expect(coordinator.handleHeartbeat(pairId: pairA, request: afterStop, pendingFileOffers: 0, pendingTextMessages: 0).0 == .conflict)

        // 8. Fresh UUIDv4 sessionId reactivates and clearPair cleans state on revocation
        let sessionA2 = "33333333-3333-4333-8333-333333333333"
        let reqFresh = BackgroundHeartbeatRequestDTO(
            sessionId: sessionA2,
            sequence: 1,
            mode: "foreground",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        #expect(coordinator.handleHeartbeat(pairId: pairA, request: reqFresh, pendingFileOffers: 0, pendingTextMessages: 0).0 == .ok)
        #expect(coordinator.state(for: pairA) == .connected)

        coordinator.clearPair(pairId: pairA)
        #expect(coordinator.state(for: pairA) == .legacy)
    }

    @Test("TextBridgeCoordinator bounds inbox responses to 256 KiB oldest-first with hasMore")
    func textBridgeBoundedInboxBatching() throws {
        let store = TextBridgeCoordinator()
        let pairId = UUID()
        let largeChunk = String(repeating: "A", count: 60_000)

        // Queue 6 messages (~360 KB total > 256 KiB limit)
        var messageIds: [String] = []
        for idx in 0..<6 {
            let result = store.enqueueOutgoing(pairId: pairId, text: "msg-\(idx)-\(largeChunk)")
            let dto = try result.get()
            messageIds.append(dto.messageId)
        }
        #expect(store.pendingCount(for: pairId) == 6)

        // First poll must be <= 256 KiB and set hasMore = true with oldest-first messages
        let (st1, dt1) = store.handlePollInbox(pairId: pairId)
        #expect(st1 == .ok)
        #expect(dt1.count <= WiFiProtocol.maxJSONBodyBytes)
        let inbox1 = try JSONDecoder().decode(TextInboxResponseDTO.self, from: dt1)
        #expect(inbox1.hasMore == true)
        #expect(inbox1.messages.count >= 3 && inbox1.messages.count < 6)
        #expect(inbox1.messages.first?.messageId == messageIds.first)

        // Ack first batch and verify remaining fit without hasMore
        for msg in inbox1.messages {
            let (ackSt, _) = store.handleAckMessage(pairId: pairId, messageIdRaw: msg.messageId)
            #expect(ackSt == .ok)
        }
        let (st2, dt2) = store.handlePollInbox(pairId: pairId)
        #expect(st2 == .ok)
        let inbox2 = try JSONDecoder().decode(TextInboxResponseDTO.self, from: dt2)
        #expect(inbox2.hasMore == nil)
        #expect(inbox2.messages.count == 6 - inbox1.messages.count)
    }

    @Test("RemoteGrantDTO and RemoteFsCoordinator support additive scope selected_folder and shared_storage")
    func additiveGrantScope() throws {
        let coordinator = RemoteFsCoordinator()
        let pairId = UUID()

        let defaultScopeGrant = RemoteGrantDTO(
            grantId: UUID().uuidString.lowercased(),
            name: "DCIM",
            access: "read_only",
            createdAtEpochMs: 1765800000000
        )
        #expect(defaultScopeGrant.resolvedScope == "selected_folder")

        let sharedGrant = RemoteGrantDTO(
            grantId: UUID().uuidString.lowercased(),
            name: "Internal Storage",
            access: "read_only",
            createdAtEpochMs: 1765800000000,
            scope: "shared_storage"
        )
        #expect(sharedGrant.resolvedScope == "shared_storage")

        let (okStatus, _) = coordinator.syncAndroidGrants(
            pairId: pairId,
            request: AndroidGrantsSyncRequestDTO(grants: [defaultScopeGrant, sharedGrant])
        )
        #expect(okStatus == 200)

        let badGrant = RemoteGrantDTO(
            grantId: UUID().uuidString.lowercased(),
            name: "Bad",
            access: "read_only",
            createdAtEpochMs: 1765800000000,
            scope: "root_unrestricted"
        )
        let (badStatus, _) = coordinator.syncAndroidGrants(
            pairId: pairId,
            request: AndroidGrantsSyncRequestDTO(grants: [badGrant])
        )
        #expect(badStatus == 400)
    }

    @Test("Live HTTPS POST /v1/background/heartbeat enforces auth, reports pending text/offers, retires on unavailable, and cleans up on DELETE /v1/pairing")
    func liveHTTPSHeartbeatAndRevocation() async throws {
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: "com.droidbridge.test.phase4.\(UUID().uuidString)")
        defer { identityStore.deleteScopedItems() }
        let identity = try identityStore.loadOrCreateIdentity(displayName: "Phase4 Test Mac")
        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let server = WiFiServerService(
            identity: identity,
            displayName: "Phase4 Test Mac",
            trustStore: trustStore,
            allowLoopbackClients: true
        )
        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in true })
        defer { server.stop() }

        let qr = try server.createPairingQRPayload(preferredHost: "127.0.0.1")
        let pairBody = try JSONEncoder().encode(
            PairRequestDTO(v: 1, invite: qr.invite, phoneId: UUID().uuidString.lowercased(), name: "Infinix X6871")
        )
        let (pairStatus, pairData) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/pair",
            bodyData: pairBody,
            expectedSPKI: qr.spki
        )
        #expect(pairStatus == 201)
        let pairResp = try StrictJSONCodec.decodeValidated(PairResponseDTO.self, from: pairData)
        let pairUUID = try #require(UUID(uuidString: pairResp.pairId))

        // Enqueue one Mac-to-Android text message and verify pendingTextMessages == 1 in heartbeat
        _ = try server.textBridgeCoordinator.enqueueOutgoing(pairId: pairUUID, text: "नमस्ते Phase 4 🚀").get()

        let sessionId = UUID().uuidString.lowercased()
        let hb1 = BackgroundHeartbeatRequestDTO(
            sessionId: sessionId,
            sequence: 1,
            mode: "background",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        let hb1Data = try JSONEncoder().encode(hb1)

        // Unauthenticated -> 401
        let (unauthStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/background/heartbeat",
            bodyData: hb1Data,
            expectedSPKI: qr.spki
        )
        #expect(unauthStatus == 401)

        // Authenticated -> 200 with pendingTextMessages == 1
        let (hbStatus, hbRespData) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/background/heartbeat",
            bearerToken: pairResp.token,
            bodyData: hb1Data,
            expectedSPKI: qr.spki
        )
        #expect(hbStatus == 200)
        let hbResp = try JSONDecoder().decode(BackgroundHeartbeatResponseDTO.self, from: hbRespData)
        #expect(hbResp.acceptedSequence == 1)
        #expect(hbResp.pendingTextMessages == 1)
        #expect(server.backgroundSessionCoordinator.state(for: pairUUID) == .connected)

        // Revocation via DELETE /v1/pairing cleans up session and rejects subsequent heartbeat with 401
        let (revStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .DELETE,
            path: "/v1/pairing",
            bearerToken: pairResp.token,
            expectedSPKI: qr.spki
        )
        #expect(revStatus == 200)
        #expect(server.backgroundSessionCoordinator.state(for: pairUUID) == .legacy)

        let hb2 = BackgroundHeartbeatRequestDTO(
            sessionId: sessionId,
            sequence: 2,
            mode: "background",
            receivingEnabled: true,
            notificationsEnabled: true
        )
        let (afterRevStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/background/heartbeat",
            bearerToken: pairResp.token,
            bodyData: try JSONEncoder().encode(hb2),
            expectedSPKI: qr.spki
        )
        #expect(afterRevStatus == 401)
    }

    @Test("DB-QA-009 & DB-QA-008: TrustedDeviceStore refuses to overwrite trust when Keychain load is blocked, and TextBridge ACK requires matching pairId")
    func trustLoadBlockProtectionAndPairScopedAck() throws {
        final class FlakyTrustBackend: TrustPersistenceBackend, @unchecked Sendable {
            var blockReads = true
            var storedData: Data?
            func loadRawData() throws -> Data? {
                if blockReads {
                    throw WiFiCryptoError.keychainFailure(errSecAuthFailed, "test auth blocked")
                }
                return storedData
            }
            func saveRawData(_ data: Data) throws { storedData = data }
            func deleteAllRawData() throws { storedData = nil }
        }

        // Seed initial trust
        let seedBackend = FlakyTrustBackend()
        seedBackend.blockReads = false
        let initialStore = TrustedDeviceStore(backend: seedBackend)
        let original = try initialStore.registerPairedDevice(phoneId: UUID(), name: "Infinix X6871", rawBearerToken: String(repeating: "a", count: 64))

        // Simulate rebuild where Keychain read is temporarily blocked
        seedBackend.blockReads = true
        let blockedStore = TrustedDeviceStore(backend: seedBackend)
        #expect(blockedStore.isTrustLoadBlockedByAuthorization == true)
        #expect(blockedStore.listTrustedDevices().isEmpty)
        #expect(throws: WiFiCryptoError.self) {
            _ = try blockedStore.registerPairedDevice(phoneId: UUID(), name: "Overwrite Attempt", rawBearerToken: String(repeating: "b", count: 64))
        }

        // Unblock and reload -> original trust record is preserved intact
        seedBackend.blockReads = false
        blockedStore.reloadFromBackendIfNeeded()
        #expect(blockedStore.isTrustLoadBlockedByAuthorization == false)
        #expect(blockedStore.listTrustedDevices().map(\.pairId) == [original.pairId])

        // Pair-scoped ACK check
        let textStore = TextBridgeCoordinator()
        final class DeliveredBox: @unchecked Sendable { var ids: [(UUID, UUID)] = [] }
        let delivered = DeliveredBox()
        textStore.onOutgoingDelivered = { pid, mid in delivered.ids.append((pid, mid)) }

        let pairA = UUID()
        let pairB = UUID()
        let dto = try textStore.enqueueOutgoing(pairId: pairA, text: "Ping").get()
        let (wrongStatus, _) = textStore.handleAckMessage(pairId: pairB, messageIdRaw: dto.messageId)
        #expect(wrongStatus == .notFound)
        #expect(delivered.ids.isEmpty)

        let (okStatus, _) = textStore.handleAckMessage(pairId: pairA, messageIdRaw: dto.messageId)
        #expect(okStatus == .ok)
        #expect(delivered.ids.count == 1)
        #expect(delivered.ids.first?.0 == pairA)
    }
}
