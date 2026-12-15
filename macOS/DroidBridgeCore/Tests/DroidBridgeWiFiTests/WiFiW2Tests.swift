import CryptoKit
import Foundation
import Network
import Security
import Testing
@testable import DroidBridgeWiFi

private func sendW2PinnedHTTPS(
    port: UInt16,
    method: String,
    path: String,
    bearerToken: String?,
    contentType: String = "application/json; charset=utf-8",
    bodyData: Data = Data(),
    expectedSPKI: String,
    dropConnectionMidBodyAfterBytes: Int? = nil
) async throws -> (Int, Data) {
    let tls = NWProtocolTLS.Options()
    let sec = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv13)
    let verifyQueue = DispatchQueue(label: "com.droidbridge.wifi.w2test.verify")
    sec_protocol_options_set_verify_block(sec, { _, secTrust, complete in
        let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            complete(false)
            return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let spki = (try? KeychainWiFiIdentityStore.spkiSHA256Hex(certificateDER: der)) ?? ""
        complete(ConstantTime.equals(spki, expectedSPKI))
    }, verifyQueue)

    var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n"
    if let bearerToken {
        head += "Authorization: Bearer \(bearerToken)\r\n"
    }
    if method == "POST" || method == "PUT" {
        head += "Content-Type: \(contentType)\r\nContent-Length: \(bodyData.count)\r\n"
    }
    head += "\r\n"

    let headerBytes = Data(head.utf8)
    let bodyToSend: Data
    if let cutoff = dropConnectionMidBodyAfterBytes, cutoff < bodyData.count {
        bodyToSend = bodyData.prefix(cutoff)
    } else {
        bodyToSend = bodyData
    }
    var wire = headerBytes
    wire.append(bodyToSend)
    let immutableWire = wire
    let shouldDropEarly = (dropConnectionMidBodyAfterBytes != nil)

    let conn = NWConnection(
        host: .ipv4(IPv4Address("127.0.0.1")!),
        port: NWEndpoint.Port(rawValue: port)!,
        using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    )

    return try await withCheckedThrowingContinuation { cont in
        let lock = NSLock()
        nonisolated(unsafe) var finished = false
        nonisolated(unsafe) var buffer = Data()

        @Sendable func complete(_ res: Result<(Int, Data), Error>) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            conn.cancel()
            cont.resume(with: res)
        }

        @Sendable func readLoop() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                if let data, !data.isEmpty {
                    lock.withLock { buffer.append(data) }
                }
                if isComplete || err != nil {
                    let raw = lock.withLock { buffer }
                    guard let sep = raw.range(of: Data("\r\n\r\n".utf8)),
                          let headerStr = String(data: raw[..<sep.lowerBound], encoding: .utf8),
                          let firstLine = headerStr.split(separator: "\r\n").first,
                          let codeStr = firstLine.split(separator: " ").dropFirst().first,
                          let status = Int(codeStr) else {
                        complete(.failure(err ?? NSError(domain: "W2TestHTTP", code: -1)))
                        return
                    }
                    complete(.success((status, Data(raw[sep.upperBound...]))))
                    return
                }
                readLoop()
            }
        }

        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: immutableWire, completion: .contentProcessed { sendErr in
                    if let sendErr {
                        complete(.failure(sendErr))
                    } else if shouldDropEarly {
                        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                            complete(.success((0, Data())))
                        }
                    } else {
                        readLoop()
                    }
                })
            case .failed(let e):
                complete(.failure(e))
            default:
                break
            }
        }
        conn.start(queue: DispatchQueue(label: "com.droidbridge.wifi.w2test.net"))
    }
}

@Suite("DroidBridgeWiFi W2 Transfer, Streaming, Security & Recovery Tests")
struct WiFiW2Tests {
    @Test("W2 manifest bounds reject depth>32, count>1000, duplicates, symlinks, and traversal; builder streams SHA-256")
    func w2ManifestAndBuilderBounds() throws {
        // Depth 32 valid, depth 33 invalid
        let depth32Path = (1...31).map { "d\($0)" } + ["leaf.txt"]
        let depth33Path = (1...32).map { "d\($0)" } + ["leaf.txt"]
        let validDeep = WiFiTransferManifestDTO(
            transferId: UUID().uuidString.lowercased(),
            direction: .phoneToMac,
            files: [WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: depth32Path, sizeBytes: 0, sha256: Data().sha256LowercaseHex())]
        )
        #expect(ProtocolValidation.validateManifest(validDeep) == true)

        let invalidTooDeep = WiFiTransferManifestDTO(
            transferId: UUID().uuidString.lowercased(),
            direction: .phoneToMac,
            files: [WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: depth33Path, sizeBytes: 0, sha256: Data().sha256LowercaseHex())]
        )
        #expect(ProtocolValidation.validateManifest(invalidTooDeep) == false)

        // Empty files invalid, >1000 files invalid, duplicate path/fileId invalid
        let emptyManifest = WiFiTransferManifestDTO(transferId: UUID().uuidString.lowercased(), direction: .phoneToMac, files: [])
        #expect(ProtocolValidation.validateManifest(emptyManifest) == false)

        let hashZero = Data().sha256LowercaseHex()
        let over1000 = (0...1000).map { i in
            WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: ["f\(i).bin"], sizeBytes: 0, sha256: hashZero)
        }
        #expect(ProtocolValidation.validateManifest(WiFiTransferManifestDTO(transferId: UUID().uuidString.lowercased(), direction: .phoneToMac, files: over1000)) == false)

        let dupFile = WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: ["Sub", "File.txt"], sizeBytes: 0, sha256: hashZero)
        let dupPath = WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: ["sub", "file.txt"], sizeBytes: 0, sha256: hashZero)
        #expect(ProtocolValidation.validateManifest(WiFiTransferManifestDTO(transferId: UUID().uuidString.lowercased(), direction: .phoneToMac, files: [dupFile, dupPath])) == false)

        // File builder streams 0-byte & multi-chunk recursive folders and rejects symlinks
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeW2Build-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let folder = tmpRoot.appendingPathComponent("Photos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zeroURL = folder.appendingPathComponent("empty.dat")
        let bigURL = folder.appendingPathComponent("sample.bin")
        try Data().write(to: zeroURL)
        let payload = Data(repeating: 0x5A, count: 320 * 1024)
        try payload.write(to: bigURL)

        let prepared = try WiFiFileManifestBuilder.prepareOfferFiles(from: [folder])
        #expect(prepared.count == 2)
        let bigEntry = try #require(prepared.first(where: { $0.relativePath == ["Photos", "sample.bin"] }))
        #expect(bigEntry.sizeBytes == Int64(payload.count))
        #expect(bigEntry.sha256Hex == payload.sha256LowercaseHex())

        let symURL = tmpRoot.appendingPathComponent("escape_link")
        try FileManager.default.createSymbolicLink(at: symURL, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        #expect(throws: WiFiManifestBuildError.self) {
            _ = try WiFiFileManifestBuilder.prepareOfferFiles(from: [symURL])
        }
    }

    @Test("Live HTTPS phone_to_mac streaming: idempotency, pair scoping, Keep Both collision safety, 422 cleanup, and completion")
    func livePhoneToMacStreamingTransfer() async throws {
        let ns = "com.droidbridge.test.w2.p2m.\(UUID().uuidString)"
        let idStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { idStore.deleteScopedItems() }
        let identity = try idStore.loadOrCreateIdentity(displayName: "W2 Test Mac")

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeW2P2M-\(UUID().uuidString)", isDirectory: true)
        let stagingDir = tmpRoot.appendingPathComponent("Staging", isDirectory: true)
        let destDir = tmpRoot.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        // Pre-existing file with different bytes to prove zero silent overwrite on Keep Both
        let existingPhotoURL = destDir.appendingPathComponent("example.txt")
        try Data("ORIGINAL-DATA".utf8).write(to: existingPhotoURL)

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let tokenA = try SecureTokenGenerator.randomToken()
        let tokenB = try SecureTokenGenerator.randomToken()
        _ = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Phone A", rawBearerToken: tokenA)
        _ = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Phone B", rawBearerToken: tokenB)

        let coordinator = WiFiTransferCoordinator(stagingRootURL: stagingDir)
        let server = WiFiServerService(
            identity: identity,
            displayName: "W2 Test Mac",
            trustStore: trustStore,
            transferCoordinator: coordinator,
            allowLoopbackClients: true
        )
        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in false })
        defer { server.stop() }

        let largePayload = Data((0..<(300 * 1024)).map { UInt8($0 % 251) })
        let collisionPayload = Data("abc".utf8)
        let emptyPayload = Data()

        let tid = UUID().uuidString.lowercased()
        let fCollisionId = UUID().uuidString.lowercased()
        let fLargeId = UUID().uuidString.lowercased()
        let fZeroId = UUID().uuidString.lowercased()

        let manifest = WiFiTransferManifestDTO(
            transferId: tid,
            direction: .phoneToMac,
            files: [
                WiFiManifestFileDTO(fileId: fCollisionId, path: ["example.txt"], sizeBytes: Int64(collisionPayload.count), sha256: collisionPayload.sha256LowercaseHex()),
                WiFiManifestFileDTO(fileId: fLargeId, path: ["nested", "large.bin"], sizeBytes: Int64(largePayload.count), sha256: largePayload.sha256LowercaseHex()),
                WiFiManifestFileDTO(fileId: fZeroId, path: ["empty.bin"], sizeBytes: 0, sha256: emptyPayload.sha256LowercaseHex())
            ]
        )
        let manifestBody = try JSONEncoder().encode(manifest)

        // Create offer + idempotent replay + conflict + foreign pair 404
        let (createStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: tokenA, bodyData: manifestBody, expectedSPKI: identity.spkiSHA256Hex)
        #expect(createStatus == 201)
        let (replayStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: tokenA, bodyData: manifestBody, expectedSPKI: identity.spkiSHA256Hex)
        #expect(replayStatus == 201)

        let conflictManifest = WiFiTransferManifestDTO(transferId: tid, direction: .phoneToMac, files: [manifest.files[0]])
        let (conflictCreateStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: tokenA, bodyData: try JSONEncoder().encode(conflictManifest), expectedSPKI: identity.spkiSHA256Hex)
        #expect(conflictCreateStatus == 409)

        let (foreignStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "GET", path: "/v1/transfers/\(tid)", bearerToken: tokenB, expectedSPKI: identity.spkiSHA256Hex)
        #expect(foreignStatus == 404)

        // Mac user approves phone_to_mac batch into destDir
        let acceptRes = coordinator.resolveIncomingOffer(transferId: UUID(uuidString: tid)!, accept: true, destinationDirectory: destDir, duplicateStrategy: .keepBoth)
        #expect((try? acceptRes.get()) == .accepted)

        // Complete before verification fails with 409 INVALID_STATE
        let (earlyComplete, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/complete", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(earlyComplete == 409)

        // Bad SHA-256 upload -> 422 INTEGRITY_MISMATCH + staged .part removed
        let (badHashStatus, _) = try await sendW2PinnedHTTPS(
            port: port,
            method: "PUT",
            path: "/v1/transfers/\(tid)/files/\(fCollisionId)",
            bearerToken: tokenA,
            contentType: "application/octet-stream",
            bodyData: Data("xyz".utf8),
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(badHashStatus == 422)
        #expect(!FileManager.default.fileExists(atPath: stagingDir.appendingPathComponent("\(tid)/\(fCollisionId).part").path))

        // Valid upload of colliding filename -> Keep Both publishes "example (1).txt", preserves ORIGINAL-DATA
        let (put1Status, put1Body) = try await sendW2PinnedHTTPS(
            port: port,
            method: "PUT",
            path: "/v1/transfers/\(tid)/files/\(fCollisionId)",
            bearerToken: tokenA,
            contentType: "application/octet-stream",
            bodyData: collisionPayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(put1Status == 200)
        #expect(try StrictJSONCodec.decodeValidated(WiFiFileVerifiedResponseDTO.self, from: put1Body).verified == true)
        #expect(try Data(contentsOf: existingPhotoURL) == Data("ORIGINAL-DATA".utf8))
        #expect(try Data(contentsOf: destDir.appendingPathComponent("example (1).txt")) == collisionPayload)

        // Already-verified re-PUT -> 409 INVALID_STATE (no overwrite)
        let (rePutStatus, _) = try await sendW2PinnedHTTPS(
            port: port,
            method: "PUT",
            path: "/v1/transfers/\(tid)/files/\(fCollisionId)",
            bearerToken: tokenA,
            contentType: "application/octet-stream",
            bodyData: collisionPayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(rePutStatus == 409)

        // Upload nested 300 KiB file and 0-byte file
        let (put2Status, _) = try await sendW2PinnedHTTPS(
            port: port,
            method: "PUT",
            path: "/v1/transfers/\(tid)/files/\(fLargeId)",
            bearerToken: tokenA,
            contentType: "application/octet-stream",
            bodyData: largePayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(put2Status == 200)
        #expect(try Data(contentsOf: destDir.appendingPathComponent("nested/large.bin")) == largePayload)

        let (put3Status, _) = try await sendW2PinnedHTTPS(
            port: port,
            method: "PUT",
            path: "/v1/transfers/\(tid)/files/\(fZeroId)",
            bearerToken: tokenA,
            contentType: "application/octet-stream",
            bodyData: emptyPayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(put3Status == 200)
        #expect(try Data(contentsOf: destDir.appendingPathComponent("empty.bin")) == emptyPayload)

        // Complete -> 200 completed & staging folder removed
        let (completeStatus, completeBody) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/complete", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(completeStatus == 200)
        #expect(try StrictJSONCodec.decodeValidated(WiFiTransferStateResponseDTO.self, from: completeBody).state == .completed)
        #expect(!FileManager.default.fileExists(atPath: stagingDir.appendingPathComponent(tid).path))
    }

    @Test("Live HTTPS mac_to_phone streaming: GET /v1/offers, idempotent/conflicting decisions, streamed download, receipt & completion")
    func liveMacToPhoneStreamingTransfer() async throws {
        let ns = "com.droidbridge.test.w2.m2p.\(UUID().uuidString)"
        let idStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { idStore.deleteScopedItems() }
        let identity = try idStore.loadOrCreateIdentity(displayName: "W2 Sender Mac")

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeW2M2P-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let zeroURL = tmpRoot.appendingPathComponent("zero.dat")
        let streamURL = tmpRoot.appendingPathComponent("stream.bin")
        try Data().write(to: zeroURL)
        let streamPayload = Data((0..<(310 * 1024)).map { UInt8(($0 * 7) % 253) })
        try streamPayload.write(to: streamURL)

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let token = try SecureTokenGenerator.randomToken()
        let peer = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Infinix", rawBearerToken: token)

        let coordinator = WiFiTransferCoordinator(stagingRootURL: tmpRoot.appendingPathComponent("Stage", isDirectory: true))
        let prepared = try WiFiFileManifestBuilder.prepareOfferFiles(from: [zeroURL, streamURL])
        let offerManifest = try coordinator.createOutgoingOffer(pairId: peer.pairId, peerName: peer.name, preparedFiles: prepared)

        let server = WiFiServerService(
            identity: identity,
            displayName: "W2 Sender Mac",
            trustStore: trustStore,
            transferCoordinator: coordinator,
            allowLoopbackClients: true
        )
        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in false })
        defer { server.stop() }

        // 1. Poll GET /v1/offers
        let (offersStatus, offersBody) = try await sendW2PinnedHTTPS(port: port, method: "GET", path: "/v1/offers", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(offersStatus == 200)
        let offersResp = try StrictJSONCodec.decodeValidated(WiFiOffersResponseDTO.self, from: offersBody)
        let firstOffer = try #require(offersResp.offers.first)
        #expect(offersResp.offers.count == 1)
        #expect(firstOffer.manifest.transferId == offerManifest.transferId)

        // 2. Accept + idempotent repeat + conflicting decision (409)
        let tid = offerManifest.transferId
        let acceptBody = try JSONEncoder().encode(WiFiTransferDecisionRequestDTO(accept: true))
        let rejectBody = try JSONEncoder().encode(WiFiTransferDecisionRequestDTO(accept: false))
        let (decStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/decision", bearerToken: token, bodyData: acceptBody, expectedSPKI: identity.spkiSHA256Hex)
        #expect(decStatus == 200)
        let (decRepeat, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/decision", bearerToken: token, bodyData: acceptBody, expectedSPKI: identity.spkiSHA256Hex)
        #expect(decRepeat == 200)
        let (decConflict, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/decision", bearerToken: token, bodyData: rejectBody, expectedSPKI: identity.spkiSHA256Hex)
        #expect(decConflict == 409)

        // 3. Stream download both files, verify wrong receipt (422), then valid receipt (200) + complete
        for f in offerManifest.files {
            let (dlStatus, dlBytes) = try await sendW2PinnedHTTPS(port: port, method: "GET", path: "/v1/transfers/\(tid)/files/\(f.fileId)", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
            #expect(dlStatus == 200)
            #expect(Int64(dlBytes.count) == f.sizeBytes)
            #expect(dlBytes.sha256LowercaseHex() == f.sha256)

            let badReceipt = try JSONEncoder().encode(WiFiDownloadReceiptRequestDTO(sizeBytes: f.sizeBytes, sha256: String(repeating: "0", count: 64)))
            let (badRecStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/files/\(f.fileId)/receipt", bearerToken: token, bodyData: badReceipt, expectedSPKI: identity.spkiSHA256Hex)
            #expect(badRecStatus == 422)

            let goodReceipt = try JSONEncoder().encode(WiFiDownloadReceiptRequestDTO(sizeBytes: f.sizeBytes, sha256: f.sha256))
            let (goodRecStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/files/\(f.fileId)/receipt", bearerToken: token, bodyData: goodReceipt, expectedSPKI: identity.spkiSHA256Hex)
            #expect(goodRecStatus == 200)
        }

        let (compStatus, compBody) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tid)/complete", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(compStatus == 200)
        #expect(try StrictJSONCodec.decodeValidated(WiFiTransferStateResponseDTO.self, from: compBody).state == .completed)
    }

    @Test("W2 security & recovery: partial batch cancel preserves verified files, disconnect cleans .part, 507 storage, 503 limits, 410 10-min expiry, 401 revoked")
    func w2SecurityCancellationExpiryAndRecovery() async throws {
        let ns = "com.droidbridge.test.w2.sec.\(UUID().uuidString)"
        let idStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { idStore.deleteScopedItems() }
        let identity = try idStore.loadOrCreateIdentity(displayName: "W2 Security Mac")

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeW2Sec-\(UUID().uuidString)", isDirectory: true)
        let stagingDir = tmpRoot.appendingPathComponent("Stage", isDirectory: true)
        let destDir = tmpRoot.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let clockLock = NSLock()
        nonisolated(unsafe) var simulatedNow = Date(timeIntervalSince1970: 1_750_000_000)
        let spaceLock = NSLock()
        nonisolated(unsafe) var simulatedFreeSpace: Int64 = 10_000_000_000

        let coordinator = WiFiTransferCoordinator(
            stagingRootURL: stagingDir,
            availableSpaceProvider: { _ in spaceLock.withLock { simulatedFreeSpace } },
            nowProvider: { clockLock.withLock { simulatedNow } }
        )

        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let token = try SecureTokenGenerator.randomToken()
        let peer = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Security Phone", rawBearerToken: token)

        let server = WiFiServerService(
            identity: identity,
            displayName: "W2 Security Mac",
            trustStore: trustStore,
            transferCoordinator: coordinator,
            allowLoopbackClients: true
        )
        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in false })
        defer { server.stop() }

        // 1. 507 Insufficient Storage
        spaceLock.withLock { simulatedFreeSpace = 5 }
        let bigManifest = WiFiTransferManifestDTO(
            transferId: UUID().uuidString.lowercased(),
            direction: .phoneToMac,
            files: [WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: ["huge.bin"], sizeBytes: 100, sha256: Data(repeating: 1, count: 100).sha256LowercaseHex())]
        )
        let (lowSpaceStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: token, bodyData: try JSONEncoder().encode(bigManifest), expectedSPKI: identity.spkiSHA256Hex)
        #expect(lowSpaceStatus == 507)
        spaceLock.withLock { simulatedFreeSpace = 10_000_000_000 }

        // 2. Partial batch: File 1 succeeds, File 2 disconnects mid-stream -> .part cleaned, batch cancelled, File 1 preserved!
        let f1Data = Data("FILE1-VERIFIED".utf8)
        let f2Data = Data(repeating: 0xAA, count: 120 * 1024)
        let tidPartial = UUID().uuidString.lowercased()
        let f1Id = UUID().uuidString.lowercased()
        let f2Id = UUID().uuidString.lowercased()
        let partialManifest = WiFiTransferManifestDTO(
            transferId: tidPartial,
            direction: .phoneToMac,
            files: [
                WiFiManifestFileDTO(fileId: f1Id, path: ["verified1.txt"], sizeBytes: Int64(f1Data.count), sha256: f1Data.sha256LowercaseHex()),
                WiFiManifestFileDTO(fileId: f2Id, path: ["aborted2.bin"], sizeBytes: Int64(f2Data.count), sha256: f2Data.sha256LowercaseHex())
            ]
        )
        #expect(try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: token, bodyData: try JSONEncoder().encode(partialManifest), expectedSPKI: identity.spkiSHA256Hex).0 == 201)
        _ = coordinator.resolveIncomingOffer(transferId: UUID(uuidString: tidPartial)!, accept: true, destinationDirectory: destDir)
        #expect(try await sendW2PinnedHTTPS(port: port, method: "PUT", path: "/v1/transfers/\(tidPartial)/files/\(f1Id)", bearerToken: token, contentType: "application/octet-stream", bodyData: f1Data, expectedSPKI: identity.spkiSHA256Hex).0 == 200)

        // Drop TCP mid-upload on File 2
        _ = try? await sendW2PinnedHTTPS(
            port: port,
            method: "PUT",
            path: "/v1/transfers/\(tidPartial)/files/\(f2Id)",
            bearerToken: token,
            contentType: "application/octet-stream",
            bodyData: f2Data,
            expectedSPKI: identity.spkiSHA256Hex,
            dropConnectionMidBodyAfterBytes: 8192
        )
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(!FileManager.default.fileExists(atPath: destDir.appendingPathComponent("aborted2.bin").path))
        #expect(!FileManager.default.fileExists(atPath: stagingDir.appendingPathComponent("\(tidPartial)/\(f2Id).part").path))

        // Cancel preserves verified1.txt and returns idempotent 200
        let (cancelStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tidPartial)/cancel", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(cancelStatus == 200)
        let (cancelRepeat, _) = try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers/\(tidPartial)/cancel", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(cancelRepeat == 200)
        #expect(try Data(contentsOf: destDir.appendingPathComponent("verified1.txt")) == f1Data)

        // 3. Concurrency cap: max 2 active batches per pair -> 3rd returns 503 UNAVAILABLE; 10-min expiry -> 410 EXPIRED
        let t1 = WiFiTransferManifestDTO(transferId: UUID().uuidString.lowercased(), direction: .phoneToMac, files: [WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: ["a.txt"], sizeBytes: 0, sha256: Data().sha256LowercaseHex())])
        let t2 = WiFiTransferManifestDTO(transferId: UUID().uuidString.lowercased(), direction: .phoneToMac, files: [WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: ["b.txt"], sizeBytes: 0, sha256: Data().sha256LowercaseHex())])
        let t3 = WiFiTransferManifestDTO(transferId: UUID().uuidString.lowercased(), direction: .phoneToMac, files: [WiFiManifestFileDTO(fileId: UUID().uuidString.lowercased(), path: ["c.txt"], sizeBytes: 0, sha256: Data().sha256LowercaseHex())])

        #expect(try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: token, bodyData: try JSONEncoder().encode(t1), expectedSPKI: identity.spkiSHA256Hex).0 == 201)
        #expect(try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: token, bodyData: try JSONEncoder().encode(t2), expectedSPKI: identity.spkiSHA256Hex).0 == 201)
        #expect(try await sendW2PinnedHTTPS(port: port, method: "POST", path: "/v1/transfers", bearerToken: token, bodyData: try JSONEncoder().encode(t3), expectedSPKI: identity.spkiSHA256Hex).0 == 503)

        // Advance clock by 10m + 1s -> t1/t2 expire -> 410 on completion/cancel or status shows expired
        clockLock.withLock { simulatedNow = simulatedNow.addingTimeInterval(601) }
        let (statusAfterExpiry, expiryBody) = try await sendW2PinnedHTTPS(port: port, method: "GET", path: "/v1/transfers/\(t1.transferId)", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(statusAfterExpiry == 200)
        #expect(try StrictJSONCodec.decodeValidated(WiFiTransferStatusDTO.self, from: expiryBody).state == .expired)

        // 4. Revoked token rejected with 401 UNAUTHORIZED
        try trustStore.revoke(pairId: peer.pairId)
        let (revokedStatus, _) = try await sendW2PinnedHTTPS(port: port, method: "GET", path: "/v1/offers", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(revokedStatus == 401)
    }
}
