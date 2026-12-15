import CryptoKit
import Foundation
import Network
import NIOCore
import NIOEmbedded
import NIOHTTP1
@preconcurrency import Security
import Testing
import X509
@testable import DroidBridgeWiFi

private struct WiFiFixturesRoot: Decodable {
    let v: Int
    let sha256Vectors: SHA256Vectors
    let boundaryValues: BoundaryValues
    let validManifests: [WiFiTransferManifestDTO]
    let errorResponses: [ErrorFixture]

    struct SHA256Vectors: Decodable {
        let emptyBytes: Vector
        let utf8Abc: Vector
        struct Vector: Decodable {
            let sizeBytes: Int64
            let sha256: String
            let inputUtf8: String?
        }
    }

    struct BoundaryValues: Decodable {
        let largeFileSizeBytes: Int64
        let invalidTraversalPathComponents: [[String]]
    }

    struct ErrorFixture: Decodable {
        let httpStatus: Int
        let body: WiFiErrorResponseDTO
    }
}

private func locateRepoFixturesURL() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // DroidBridgeWiFiTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // DroidBridgeCore
        .deletingLastPathComponent() // macOS
        .deletingLastPathComponent() // DroidBridge
        .appendingPathComponent("Shared/WIFI_V1_FIXTURES.json")
}

/// Real pinned TLS HTTP/1.1 test client validating peer leaf certificate SPKI SHA-256.
private func sendPinnedHTTPSRequest(
    port: UInt16,
    method: HTTPMethod,
    path: String,
    bearerToken: String? = nil,
    bodyData: Data = Data(),
    expectedSPKI: String,
    minTLS: tls_protocol_version_t = .TLSv12,
    maxTLS: tls_protocol_version_t = .TLSv13,
    tls12CipherSuitesOnly: [tls_ciphersuite_t]? = nil
) async throws -> (Int, Data) {
    let tls = NWProtocolTLS.Options()
    let sec = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(sec, minTLS)
    sec_protocol_options_set_max_tls_protocol_version(sec, maxTLS)
    if let suites = tls12CipherSuitesOnly {
        for s in suites {
            sec_protocol_options_append_tls_ciphersuite(sec, s)
        }
    }
    let queue = DispatchQueue(label: "com.droidbridge.wifi.testclient")
    sec_protocol_options_set_verify_block(sec, { _, secTrust, complete in
        let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            complete(false)
            return
        }
        let leafDER = SecCertificateCopyData(leaf) as Data
        do {
            let spkiHex = try KeychainWiFiIdentityStore.spkiSHA256Hex(certificateDER: leafDER)
            complete(ConstantTime.equals(spkiHex, expectedSPKI))
        } catch {
            complete(false)
        }
    }, queue)

    let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    let conn = NWConnection(host: .ipv4(IPv4Address("127.0.0.1")!), port: NWEndpoint.Port(rawValue: port)!, using: params)

    let wireRequest: Data = try {
        let encoderChannel = EmbeddedChannel()
        defer { _ = try? encoderChannel.finish(acceptAlreadyClosed: true) }
        try encoderChannel.pipeline.syncOperations.addHTTPClientHandlers()
        var headers = HTTPHeaders()
        headers.add(name: "Host", value: "127.0.0.1:\(port)")
        headers.add(name: "Content-Length", value: "\(bodyData.count)")
        headers.add(name: "Content-Type", value: "application/json; charset=utf-8")
        headers.add(name: "Connection", value: "close")
        if let bearerToken {
            headers.add(name: "Authorization", value: "Bearer \(bearerToken)")
        }
        let head = HTTPRequestHead(version: .http1_1, method: method, uri: path, headers: headers)
        try encoderChannel.writeOutbound(HTTPClientRequestPart.head(head))
        var bodyBuf = encoderChannel.allocator.buffer(capacity: bodyData.count)
        bodyBuf.writeBytes(bodyData)
        try encoderChannel.writeOutbound(HTTPClientRequestPart.body(.byteBuffer(bodyBuf)))
        try encoderChannel.writeOutbound(HTTPClientRequestPart.end(nil))

        var mutableWire = Data()
        while let io = try encoderChannel.readOutbound(as: IOData.self) {
            if case .byteBuffer(let out) = io,
               let bytes = out.getBytes(at: out.readerIndex, length: out.readableBytes) {
                mutableWire.append(contentsOf: bytes)
            }
        }
        return mutableWire
    }()

    final class ClientRunner: @unchecked Sendable {
        let conn: NWConnection
        let method: HTTPMethod
        let path: String
        let wireRequest: Data
        var continuation: CheckedContinuation<(Int, Data), Error>?
        let lock = NSLock()
        var finished = false
        var received = Data()

        init(conn: NWConnection, method: HTTPMethod, path: String, wireRequest: Data, continuation: CheckedContinuation<(Int, Data), Error>) {
            self.conn = conn
            self.method = method
            self.path = path
            self.wireRequest = wireRequest
            self.continuation = continuation
        }

        func fail(_ err: Error) {
            lock.withLock {
                guard !finished else { return }
                finished = true
                let cont = continuation
                continuation = nil
                conn.cancel()
                cont?.resume(throwing: err)
            }
        }

        func readLoop() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                if let data { self.lock.withLock { self.received.append(data) } }
                if let err {
                    self.fail(err)
                    return
                }
                if isComplete {
                    do {
                        let raw = self.lock.withLock { self.received }
                        let decChannel = EmbeddedChannel()
                        try decChannel.pipeline.syncOperations.addHTTPClientHandlers()
                        let dummyHead = HTTPRequestHead(version: .http1_1, method: self.method, uri: self.path)
                        try decChannel.writeOutbound(HTTPClientRequestPart.head(dummyHead))
                        try decChannel.writeOutbound(HTTPClientRequestPart.end(nil))
                        while (try decChannel.readOutbound(as: IOData.self)) != nil {}

                        var inBuf = decChannel.allocator.buffer(capacity: raw.count)
                        inBuf.writeBytes(raw)
                        try decChannel.writeInbound(inBuf)
                        var statusCode = 0
                        var respBody = Data()
                        while let part = try decChannel.readInbound(as: HTTPClientResponsePart.self) {
                            switch part {
                            case .head(let h):
                                statusCode = Int(h.status.code)
                            case .body(let b):
                                if let bytes = b.getBytes(at: b.readerIndex, length: b.readableBytes) {
                                    respBody.append(contentsOf: bytes)
                                }
                            case .end:
                                break
                            }
                        }
                        _ = try? decChannel.finish(acceptAlreadyClosed: true)
                        self.lock.withLock {
                            guard !self.finished else { return }
                            self.finished = true
                            let cont = self.continuation
                            self.continuation = nil
                            self.conn.cancel()
                            cont?.resume(returning: (statusCode, respBody))
                        }
                    } catch {
                        self.fail(error)
                    }
                } else {
                    self.readLoop()
                }
            }
        }
    }

    return try await withCheckedThrowingContinuation { continuation in
        let runner = ClientRunner(conn: conn, method: method, path: path, wireRequest: wireRequest, continuation: continuation)
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: runner.wireRequest, completion: .contentProcessed { err in
                    if let err {
                        runner.fail(err)
                    } else {
                        runner.readLoop()
                    }
                })
            case .waiting(let err), .failed(let err):
                runner.fail(err)
            case .cancelled:
                runner.fail(CancellationError())
            default:
                break
            }
        }
        queue.asyncAfter(deadline: .now() + 5) {
            runner.fail(URLError(.timedOut))
        }
        conn.start(queue: queue)
    }
}

@Suite("DroidBridgeWiFi W1 Protocol, Security & Pairing Tests")
struct WiFiW1Tests {
    @Test("WIFI_V1_FIXTURES.json vectors, boundary values, strict JSON & error contract")
    func sharedProtocolFixturesValidation() throws {
        let fixturesURL = locateRepoFixturesURL()
        let raw = try Data(contentsOf: fixturesURL)
        let fixtures = try JSONDecoder().decode(WiFiFixturesRoot.self, from: raw)

        // SHA-256 vectors
        #expect(Data().sha256LowercaseHex() == fixtures.sha256Vectors.emptyBytes.sha256)
        #expect(Data(try #require(fixtures.sha256Vectors.utf8Abc.inputUtf8).utf8).sha256LowercaseHex() == fixtures.sha256Vectors.utf8Abc.sha256)

        // Large file > 4 GiB valid manifest + invalid traversal path rejection
        #expect(fixtures.boundaryValues.largeFileSizeBytes == 4_294_967_297)
        for manifest in fixtures.validManifests {
            #expect(ProtocolValidation.validateManifest(manifest) == true)
        }
        for badPath in fixtures.boundaryValues.invalidTraversalPathComponents {
            #expect(ProtocolValidation.isValidRelativePath(badPath) == false)
        }

        // Reject invalid float/negative sizes in JSON (e.g. -1, -4294967297, 1.5, 0.0)
        for badSizeToken in ["-1", "-4294967297", "1.5", "0.0"] {
            let badManifest = Data("""
            {"v":1,"transferId":"11111111-1111-4111-8111-111111111111","direction":"phone_to_mac","files":[{"fileId":"22222222-2222-4222-8222-222222222222","path":["ok.txt"],"sizeBytes":\(badSizeToken),"sha256":"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"}]}
            """.utf8)
            if let decoded = try? StrictJSONCodec.decodeValidated(WiFiTransferManifestDTO.self, from: badManifest) {
                #expect(ProtocolValidation.validateManifest(decoded) == false)
            }
        }

        // Reject duplicate JSON keys & unsupported version & float version
        let dupKeyJSON = Data(#"{"v":1,"v":1,"invite":"abc","phoneId":"11111111-1111-4111-8111-111111111111","name":"Phone"}"#.utf8)
        #expect(throws: StrictJSONValidationError.self) {
            _ = try StrictJSONCodec.decodeValidated(PairRequestDTO.self, from: dupKeyJSON)
        }
        let floatVersionJSON = Data(#"{"v":1.0,"invite":"abc","phoneId":"11111111-1111-4111-8111-111111111111","name":"Phone"}"#.utf8)
        #expect(throws: StrictJSONValidationError.self) {
            _ = try StrictJSONCodec.decodeValidated(PairRequestDTO.self, from: floatVersionJSON)
        }

        // Verify error status mapping
        for errFixture in fixtures.errorResponses {
            #expect(errFixture.body.error.code.defaultHTTPStatus == errFixture.httpStatus)
        }
    }

    @Test("Keychain-backed ECDSA P-256 identity persists UUIDv4, preserves SPKI across cert renewal, and stores trust digests")
    func keychainIdentityAndTrustStorePersistence() throws {
        let ns = "com.droidbridge.test.w1.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        let trustBackend = KeychainTrustPersistenceBackend(service: "\(ns).trust", account: "devices")
        defer {
            identityStore.deleteScopedItems()
            try? trustBackend.deleteAllRawData()
        }

        let first = try identityStore.loadOrCreateIdentity(displayName: "Test MacBook")
        #expect(ProtocolValidation.isValidHexSHA256(first.spkiSHA256Hex))
        let second = try identityStore.loadOrCreateIdentity(displayName: "Test MacBook")
        #expect(first.macId == second.macId)
        #expect(first.spkiSHA256Hex == second.spkiSHA256Hex)
        #expect(first.certificateDER == second.certificateDER)

        // Renew certificate preserving the same Keychain private/public key -> same SPKI pin!
        let renewed = try identityStore.renewCertificatePreservingKey(displayName: "Test MacBook")
        #expect(renewed.macId == first.macId)
        #expect(renewed.spkiSHA256Hex == first.spkiSHA256Hex)

        // Verify advertised SPKI matches SecIdentityCopyCertificate full X.509 DER SubjectPublicKeyInfo (91 bytes, NOT raw 65-byte point)
        let resolvedDER = try KeychainWiFiIdentityStore.resolvedCertificateDER(for: renewed.secIdentity)
        let resolvedCert = try Certificate(derEncoded: Array(resolvedDER))
        let fullSPKIDER = try P256.Signing.PublicKey(x963Representation: Data(resolvedCert.publicKey.subjectPublicKeyInfoBytes)).derRepresentation
        #expect(fullSPKIDER.count == 91)
        #expect(renewed.spkiSHA256Hex == fullSPKIDER.sha256LowercaseHex())
        #expect(renewed.spkiSHA256Hex != Data(resolvedCert.publicKey.subjectPublicKeyInfoBytes).sha256LowercaseHex())

        // Keychain trust store keeps SHA-256 hash only & authenticates in constant time
        let trustStore = TrustedDeviceStore(backend: trustBackend)
        let token = try SecureTokenGenerator.randomToken()
        #expect(token.count == 43)
        let summary = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix GT 20 Pro", rawBearerToken: token)
        let rawStored = String(decoding: try #require(try trustBackend.loadRawData()), as: UTF8.self)
        #expect(!rawStored.contains(token))
        #expect(trustStore.authenticate(bearerToken: token)?.pairId == summary.pairId)

        #expect(try trustStore.revoke(pairId: summary.pairId) == true)
        #expect(trustStore.authenticate(bearerToken: token) == nil)
    }

    @Test("DNS-SD TXT parser distinguishes duplicate display names via ID and validates direct local IP scope")
    func dnsSDAndLocalNetworkScope() {
        let macA = DiscoveredWiFiDevice.parseTXTDictionary(
            ["v": "1", "id": "11111111-1111-4111-8111-111111111111", "name": "MacBook Air"],
            fallbackServiceName: "MacBook Air",
            endpointDescription: "ep1"
        )
        let macB = DiscoveredWiFiDevice.parseTXTDictionary(
            ["v": "1", "id": "22222222-2222-4222-8222-222222222222", "name": "MacBook Air"],
            fallbackServiceName: "MacBook Air (2)",
            endpointDescription: "ep2"
        )
        #expect(macA.id != macB.id)
        #expect(macA.displayName == macB.displayName)

        #expect(LocalNetworkInspector.isDirectLocalIPAddress("192.168.1.42", allowLoopback: false) == true)
        #expect(LocalNetworkInspector.isDirectLocalIPAddress("10.0.0.15", allowLoopback: false) == true)
        #expect(LocalNetworkInspector.isDirectLocalIPAddress("fe80::1234%en0", allowLoopback: false) == true)
        #expect(LocalNetworkInspector.isDirectLocalIPAddress("8.8.8.8", allowLoopback: false) == false)
        #expect(LocalNetworkInspector.isDirectLocalIPAddress("127.0.0.1", allowLoopback: false) == false)
        #expect(LocalNetworkInspector.isDirectLocalIPAddress("127.0.0.1", allowLoopback: true) == true)
    }

    @Test("Pairing coordinator enforces 120s expiry, single-use replay rejection, 60s confirmation timeout, and rate limiting")
    func pairingSecurityStateMachine() async throws {
        let clockLock = NSLock()
        nonisolated(unsafe) var currentNow = Date(timeIntervalSince1970: 1_700_000_000)
        let trust = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let macId = UUID()
        let coord = PairingCoordinator(
            macId: macId,
            trustStore: trust,
            rateLimiter: PairingRateLimiter(maxFailures: 3, windowSeconds: 60, cooldownSeconds: 60),
            nowProvider: { clockLock.withLock { currentNow } }
        )

        // 1. Expired invitation -> 410 EXPIRED
        let expiredInvite = try coord.generateInvitation(ttl: 120)
        clockLock.withLock { currentNow = currentNow.addingTimeInterval(121) }
        let phoneId = UUID().uuidString.lowercased()
        let expiredBody = try JSONEncoder().encode(PairRequestDTO(v: 1, invite: expiredInvite.token, phoneId: phoneId, name: "Phone"))
        let expRes = await coord.handlePairRequest(bodyData: expiredBody, peerAddress: "192.168.1.20") { _ in true }
        if case .rejected(let status, let code, _) = expRes {
            #expect(status == 410 && code == .expired)
        } else {
            Issue.record("Expected 410 EXPIRED")
        }

        // 2. User declined -> 403 DENIED + replay of same invite rejected -> 410 EXPIRED
        let freshInvite = try coord.generateInvitation(ttl: 120)
        let freshBody = try JSONEncoder().encode(PairRequestDTO(v: 1, invite: freshInvite.token, phoneId: phoneId, name: "Phone"))
        let declineRes = await coord.handlePairRequest(bodyData: freshBody, peerAddress: "192.168.1.21") { _ in false }
        if case .rejected(let status, let code, _) = declineRes {
            #expect(status == 403 && code == .denied)
        } else {
            Issue.record("Expected 403 DENIED")
        }
        let replayAfterDecline = await coord.handlePairRequest(bodyData: freshBody, peerAddress: "192.168.1.21") { _ in true }
        if case .rejected(let status, let code, _) = replayAfterDecline {
            #expect(status == 410 && code == .expired)
        } else {
            Issue.record("Expected 410 EXPIRED replay")
        }

        // 3. Rate limit after repeated invalid attempts -> 429 RATE_LIMITED
        let wrongToken = try SecureTokenGenerator.randomToken()
        let wrongBody = try JSONEncoder().encode(PairRequestDTO(v: 1, invite: wrongToken, phoneId: phoneId, name: "Attacker"))
        for _ in 0..<3 {
            _ = await coord.handlePairRequest(bodyData: wrongBody, peerAddress: "192.168.1.99") { _ in true }
        }
        let lockedRes = await coord.handlePairRequest(bodyData: wrongBody, peerAddress: "192.168.1.99") { _ in true }
        if case .rejected(let status, let code, _) = lockedRes {
            #expect(status == 429 && code == .rateLimited)
        } else {
            Issue.record("Expected 429 RATE_LIMITED")
        }

        // 4. Approval timeout enforces remaining invite/60s bound -> 410 EXPIRED
        let shortInvite = try coord.generateInvitation(ttl: 1)
        let shortBody = try JSONEncoder().encode(PairRequestDTO(v: 1, invite: shortInvite.token, phoneId: phoneId, name: "SlowPhone"))
        let timeoutRes = await coord.handlePairRequest(bodyData: shortBody, peerAddress: "192.168.1.22") { _ in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return true
        }
        if case .rejected(let status, let code, _) = timeoutRes {
            #expect(status == 410 && code == .expired)
        } else {
            Issue.record("Expected 410 EXPIRED timeout")
        }
    }

    @Test("Live HTTPS server supports TLS 1.3 & TLS 1.2 ECDHE-ECDSA AES-GCM, rejects TLS 1.1 & wrong SPKI, and executes pair -> info -> revoke")
    func liveTLSServerAndPairingFlow() async throws {
        let ns = "com.droidbridge.test.tls.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }
        let identity = try identityStore.loadOrCreateIdentity(displayName: "DroidBridge Test Mac")

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let server = WiFiServerService(
            identity: identity,
            displayName: "DroidBridge Test Mac",
            trustStore: trustStore,
            allowLoopbackClients: true
        )

        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in true })
        defer { server.stop() }
        #expect(port > 0)

        let qr = try server.createPairingQRPayload(preferredHost: "127.0.0.1")
        #expect(qr.spki == identity.spkiSHA256Hex)
        #expect(qr.port == Int(port))

        // 1. Wrong SPKI pin MUST be rejected before any HTTP traffic
        let wrongPin = String(repeating: "0", count: 64)
        var wrongPinRejected = false
        do {
            _ = try await sendPinnedHTTPSRequest(port: port, method: .GET, path: "/v1/info", expectedSPKI: wrongPin)
        } catch {
            wrongPinRejected = true
        }
        #expect(wrongPinRejected == true)

        // 2. TLS 1.1 (0x0302) MUST be rejected by server
        var tls11Rejected = false
        do {
            let tls11 = tls_protocol_version_t(rawValue: 0x0302)!
            _ = try await sendPinnedHTTPSRequest(
                port: port,
                method: .GET,
                path: "/v1/info",
                expectedSPKI: identity.spkiSHA256Hex,
                minTLS: tls11,
                maxTLS: tls11
            )
        } catch {
            tls11Rejected = true
        }
        #expect(tls11Rejected == true)

        // 3. Unauthenticated GET /v1/info over TLS 1.3 -> 401 UNAUTHORIZED
        let (unauthStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .GET,
            path: "/v1/info",
            expectedSPKI: identity.spkiSHA256Hex,
            minTLS: .TLSv13,
            maxTLS: .TLSv13
        )
        #expect(unauthStatus == 401)

        // 4. Pair over TLS 1.2 ECDHE-ECDSA-AES128-GCM-SHA256 -> 201 Created
        let phoneUUID = UUID().uuidString.lowercased()
        let pairPayload = try JSONEncoder().encode(PairRequestDTO(v: 1, invite: qr.invite, phoneId: phoneUUID, name: "Pixel Test"))
        let (pairStatus, pairBody) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/pair",
            bodyData: pairPayload,
            expectedSPKI: identity.spkiSHA256Hex,
            minTLS: .TLSv12,
            maxTLS: .TLSv12,
            tls12CipherSuitesOnly: [tls_ciphersuite_t(rawValue: UInt16(TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256))!]
        )
        #expect(pairStatus == 201)
        let pairResp = try StrictJSONCodec.decodeValidated(PairResponseDTO.self, from: pairBody)
        #expect(pairResp.macId == identity.macId.uuidString.lowercased())
        #expect(pairResp.phoneId == phoneUUID)
        #expect(ProtocolValidation.isValidBearerOrInviteToken(pairResp.token))

        // 5. Authenticated GET /v1/info over TLS 1.3 -> 200 OK
        let (infoStatus, infoBody) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .GET,
            path: "/v1/info",
            bearerToken: pairResp.token,
            expectedSPKI: identity.spkiSHA256Hex,
            minTLS: .TLSv13,
            maxTLS: .TLSv13
        )
        #expect(infoStatus == 200)
        let infoResp = try StrictJSONCodec.decodeValidated(AuthenticatedInfoDTO.self, from: infoBody)
        #expect(infoResp.pairId == pairResp.pairId)

        // 6. Replay consumed invite -> 410 EXPIRED
        let (replayStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .POST,
            path: "/v1/pair",
            bodyData: pairPayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(replayStatus == 410)

        // 7. DELETE /v1/pairing revokes bearer token -> 200 OK, subsequent GET /v1/info -> 401
        let (delStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .DELETE,
            path: "/v1/pairing",
            bearerToken: pairResp.token,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(delStatus == 200)

        let (revokedStatus, _) = try await sendPinnedHTTPSRequest(
            port: port,
            method: .GET,
            path: "/v1/info",
            bearerToken: pairResp.token,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(revokedStatus == 401)
    }

    @Test("Public identity metadata cache preserves macId/SPKI without rotating Keychain private key")
    func publicIdentityMetadataCachePreservesKeys() throws {
        let ns = "com.droidbridge.test.idcache.\(UUID().uuidString)"
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeIDCache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let cacheURL = tmpDir.appendingPathComponent("wifi_public_identity.json")

        let store = KeychainWiFiIdentityStore(serviceNamespace: ns, publicMetadataURL: cacheURL)
        defer { store.deleteScopedItems() }

        let first = try store.loadOrCreateIdentity(displayName: "DroidBridge Test Mac")
        #expect(FileManager.default.fileExists(atPath: cacheURL.path))

        let second = try store.loadOrCreateIdentity(displayName: "DroidBridge Test Mac")
        #expect(second.macId == first.macId)
        #expect(second.spkiSHA256Hex == first.spkiSHA256Hex)
        #expect(second.certificateDER == first.certificateDER)
    }

    @Test("TrustedDeviceStore authenticates reconnects without rewriting Keychain trust records, and reconnects across changed ephemeral ports")
    func trustedReconnectAcrossRestartAndPortChangeWithoutKeychainWrite() async throws {
        final class WriteCountingTrustBackend: TrustPersistenceBackend, @unchecked Sendable {
            private let lock = NSLock()
            private var stored: Data?
            private(set) var saveCallCount = 0

            func loadRawData() throws -> Data? {
                lock.lock()
                defer { lock.unlock() }
                return stored
            }

            func saveRawData(_ data: Data) throws {
                lock.lock()
                defer { lock.unlock() }
                saveCallCount += 1
                stored = data
            }

            func deleteAllRawData() throws {
                lock.lock()
                defer { lock.unlock() }
                stored = nil
            }
        }

        let ns = "com.droidbridge.test.reconnect.\(UUID().uuidString)"
        let identityStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { identityStore.deleteScopedItems() }
        let identity = try identityStore.loadOrCreateIdentity(displayName: "DroidBridge Reconnect Mac")

        let backend = WriteCountingTrustBackend()
        let trustStore = TrustedDeviceStore(backend: backend)

        // First server session on ephemeral port1: pair phone once
        let server1 = WiFiServerService(
            identity: identity,
            displayName: "DroidBridge Reconnect Mac",
            trustStore: trustStore,
            allowLoopbackClients: true
        )
        let port1 = try await server1.start(advertiseBonjour: false, onApproval: { _ in true })
        let qr = try server1.createPairingQRPayload(preferredHost: "127.0.0.1")
        let phoneUUID = UUID().uuidString.lowercased()
        let pairPayload = try JSONEncoder().encode(PairRequestDTO(v: 1, invite: qr.invite, phoneId: phoneUUID, name: "Infinix Reconnect"))
        let (pairStatus, pairBody) = try await sendPinnedHTTPSRequest(
            port: port1,
            method: .POST,
            path: "/v1/pair",
            bodyData: pairPayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(pairStatus == 201)
        let pairResp = try StrictJSONCodec.decodeValidated(PairResponseDTO.self, from: pairBody)
        #expect(backend.saveCallCount == 1)

        // Stop first server completely (simulating app quit / restart)
        server1.stop()

        // Reload identity & trust store on fresh instances, start server2 on a new ephemeral port
        let reloadedIdentity = try identityStore.loadOrCreateIdentity(displayName: "DroidBridge Reconnect Mac")
        #expect(reloadedIdentity.macId == identity.macId)
        #expect(reloadedIdentity.spkiSHA256Hex == identity.spkiSHA256Hex)

        let reloadedTrustStore = TrustedDeviceStore(backend: backend)
        let server2 = WiFiServerService(
            identity: reloadedIdentity,
            displayName: "DroidBridge Reconnect Mac",
            trustStore: reloadedTrustStore,
            allowLoopbackClients: true
        )
        let port2 = try await server2.start(advertiseBonjour: false, onApproval: { _ in false })
        defer { server2.stop() }
        #expect(port2 != port1)

        // Existing valid bearer credential reconnects on port2 without re-pairing and triggers zero Keychain writes
        let savesBeforeReconnect = backend.saveCallCount
        let (infoStatus, infoBody) = try await sendPinnedHTTPSRequest(
            port: port2,
            method: .GET,
            path: "/v1/info",
            bearerToken: pairResp.token,
            expectedSPKI: reloadedIdentity.spkiSHA256Hex
        )
        #expect(infoStatus == 200)
        let infoResp = try StrictJSONCodec.decodeValidated(AuthenticatedInfoDTO.self, from: infoBody)
        #expect(infoResp.pairId == pairResp.pairId)
        #expect(backend.saveCallCount == savesBeforeReconnect)

        // Revocation rejects reconnect even with previously valid token
        let pairUUID = try #require(UUID(uuidString: pairResp.pairId))
        try reloadedTrustStore.revoke(pairId: pairUUID)
        let (revokedStatus, _) = try await sendPinnedHTTPSRequest(
            port: port2,
            method: .GET,
            path: "/v1/info",
            bearerToken: pairResp.token,
            expectedSPKI: reloadedIdentity.spkiSHA256Hex
        )
        #expect(revokedStatus == 401)
    }

    @Test("TrustedDeviceStore preserves hashed trust records via mirror when Keychain read fails on ad-hoc rebuild")
    func trustedDeviceStoreMirrorFallbackOnKeychainACLError() throws {
        final class FailingReadBackend: TrustPersistenceBackend, @unchecked Sendable {
            let inner: TrustPersistenceBackend
            var failReads = false
            init(inner: TrustPersistenceBackend) { self.inner = inner }
            func loadRawData() throws -> Data? {
                if failReads { throw WiFiCryptoError.keychainFailure(-25293, "simulated ACL denial") }
                return try inner.loadRawData()
            }
            func saveRawData(_ data: Data) throws { try inner.saveRawData(data) }
            func deleteAllRawData() throws { try inner.deleteAllRawData() }
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("db-trust-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let mirrorURL = tmpDir.appendingPathComponent("trusted-devices.json")

        let backend = FailingReadBackend(inner: InMemoryTrustPersistenceBackend())
        let store1 = TrustedDeviceStore(backend: backend, mirrorFileURL: mirrorURL)
        let token = try SecureTokenGenerator.randomToken()
        let summary = try store1.registerPairedDevice(phoneId: UUID(), name: "Infinix GT 20 Pro", rawBearerToken: token)

        backend.failReads = true
        let store2 = TrustedDeviceStore(backend: backend, mirrorFileURL: mirrorURL)
        let authed = store2.authenticate(bearerToken: token)
        #expect(authed?.pairId == summary.pairId)

        try store2.revokeAll()
        #expect(FileManager.default.fileExists(atPath: mirrorURL.path) == false)
    }
}
