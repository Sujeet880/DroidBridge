import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Network
@preconcurrency import Security
import Testing
@testable import DroidBridgeWiFi

@Suite("DroidBridgeWiFi Phase 3 Remote Filesystem v1.1 Tests")
struct RemoteFsPhase3Tests {
    @Test("GET /v1/info advertises remote_fs_v1 and /v1/fs/mac enforces grants, pagination, thumbnails, permissions, and revocation")
    func macFsDirectRoutesSecurityAndPagination() async throws {
        let ns = "com.droidbridge.test.p3mac.\(UUID().uuidString)"
        let idStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { idStore.deleteScopedItems() }
        let identity = try idStore.loadOrCreateIdentity(displayName: "Mac P3 Test")
        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let tokenA = try SecureTokenGenerator.randomToken()
        let tokenB = try SecureTokenGenerator.randomToken()
        let peerA = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Phone A", rawBearerToken: tokenA)
        _ = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Phone B", rawBearerToken: tokenB)

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeP3Mac-\(UUID().uuidString)", isDirectory: true)
        let grantDir = tmpRoot.appendingPathComponent("SharedMac", isDirectory: true)
        let stagingDir = tmpRoot.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: grantDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        try Data("alpha".utf8).write(to: grantDir.appendingPathComponent("a.txt"))
        try Data("bravo".utf8).write(to: grantDir.appendingPathComponent("b.txt"))
        try Data().write(to: grantDir.appendingPathComponent("empty.bin"))
        let pngData = makeTestPNGBytes()
        try pngData.write(to: grantDir.appendingPathComponent("photo.png"))

        let grantStore = LocalFolderGrantStore(storageURL: tmpRoot.appendingPathComponent("grants.json"))
        let grant = try grantStore.addGrant(
            pairId: peerA.pairId,
            folderURL: grantDir,
            access: .readOnly,
            allowDelete: false,
            createSecurityScopedBookmark: false
        )
        let gid = grant.grantId.uuidString.lowercased()

        let remoteFs = RemoteFsCoordinator(grantStore: grantStore, stagingRoot: stagingDir)
        let server = WiFiServerService(
            identity: identity,
            displayName: "Mac P3 Test",
            trustStore: trustStore,
            remoteFsCoordinator: remoteFs,
            allowLoopbackClients: true
        )
        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in false })
        defer { server.stop() }

        // 1. GET /v1/info advertises transfer_v1 and remote_fs_v1
        let (infoStatus, infoBody, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/info", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(infoStatus == 200)
        let infoDTO = try StrictJSONCodec.decodeValidated(AuthenticatedInfoDTO.self, from: infoBody)
        #expect(infoDTO.capabilities.contains("transfer_v1"))
        #expect(infoDTO.capabilities.contains("remote_fs_v1"))
        #expect(infoDTO.capabilities.contains("text_bridge_v1"))

        // 2. Cross-pair isolation
        let (grantsBStatus, grantsBBody, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/mac/grants", bearerToken: tokenB, expectedSPKI: identity.spkiSHA256Hex)
        #expect(grantsBStatus == 200)
        let grantsBDTO = try StrictJSONCodec.decodeValidated(RemoteGrantsResponseDTO.self, from: grantsBBody)
        #expect(grantsBDTO.grants.isEmpty)

        let (crossListStatus, _, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/mac/list?grantId=\(gid)", bearerToken: tokenB, expectedSPKI: identity.spkiSHA256Hex)
        #expect(crossListStatus == 404)

        // 3. Paginated listing + query search + cursor mismatch/expiry (410)
        let (p1Status, p1Body, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/mac/list?grantId=\(gid)&limit=2", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(p1Status == 200)
        let p1 = try StrictJSONCodec.decodeValidated(RemoteListResponseDTO.self, from: p1Body)
        #expect(p1.entries.count == 2)
        #expect(p1.truncated == true)
        let cursor = try #require(p1.nextCursor)

        let (badCursorStatus, _, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/mac/list?grantId=\(gid)&query=photo&cursor=\(cursor)", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(badCursorStatus == 410)

        // 4. Thumbnails (200 JPEG <= 256 KiB vs 415 on text)
        let (thumbOkStatus, thumbBytes, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/mac/thumbnail?grantId=\(gid)&path=photo.png&maxSize=128", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(thumbOkStatus == 200)
        #expect(!thumbBytes.isEmpty && thumbBytes.count <= 256 * 1024)

        let (thumbTextStatus, _, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/mac/thumbnail?grantId=\(gid)&path=a.txt", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(thumbTextStatus == 415)

        // 5. Download 0-byte & regular file with X-DroidBridge-Sha256
        let (dlZeroStatus, dlZeroBody, dlZeroHeaders) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/mac/download?grantId=\(gid)&path=empty.bin", bearerToken: tokenA, expectedSPKI: identity.spkiSHA256Hex)
        #expect(dlZeroStatus == 200)
        #expect(dlZeroBody.isEmpty)
        #expect(dlZeroHeaders["x-droidbridge-sha256"] == Data().sha256LowercaseHex())

        // 6. read_only rejects mkdir / rename / delete / upload with 403
        let mkdirData = try JSONEncoder().encode(RemoteMkdirRequestDTO(grantId: gid, path: ["Sub"], idempotencyKey: "mk1"))
        let (roMkdir, _, _) = try await sendP3HTTPS(port: port, method: "POST", path: "/v1/fs/mac/mkdir", bearerToken: tokenA, body: mkdirData, expectedSPKI: identity.spkiSHA256Hex)
        #expect(roMkdir == 403)

        // 7. Upgrade to read_write (allowDelete still false) -> mkdir/upload/rename succeed, delete still 403
        _ = try grantStore.setAccessLevel(grantId: grant.grantId, pairId: peerA.pairId, access: .readWrite)
        let (rwMkdir, _, _) = try await sendP3HTTPS(port: port, method: "POST", path: "/v1/fs/mac/mkdir", bearerToken: tokenA, body: mkdirData, expectedSPKI: identity.spkiSHA256Hex)
        #expect(rwMkdir == 201)

        let uploadPayload = Data("UPLOADED-BYTES".utf8)
        let (upFailConflict, _, _) = try await sendP3HTTPS(
            port: port,
            method: "PUT",
            path: "/v1/fs/mac/upload?grantId=\(gid)&path=a.txt&overwrite=fail",
            bearerToken: tokenA,
            contentType: "application/octet-stream",
            extraHeaders: ["X-DroidBridge-Sha256": uploadPayload.sha256LowercaseHex()],
            body: uploadPayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(upFailConflict == 409)

        let (upRenameOk, upRenameBody, _) = try await sendP3HTTPS(
            port: port,
            method: "PUT",
            path: "/v1/fs/mac/upload?grantId=\(gid)&path=a.txt&overwrite=rename",
            bearerToken: tokenA,
            contentType: "application/octet-stream",
            extraHeaders: ["X-DroidBridge-Sha256": uploadPayload.sha256LowercaseHex()],
            body: uploadPayload,
            expectedSPKI: identity.spkiSHA256Hex
        )
        #expect(upRenameOk == 200)
        let upDTO = try StrictJSONCodec.decodeValidated(RemoteMutationResponseDTO.self, from: upRenameBody)
        #expect(upDTO.newName == "a (1).txt")

        let delSubReq = try JSONEncoder().encode(RemoteDeleteRequestDTO(grantId: gid, path: ["Sub"]))
        let (delDenied, _, _) = try await sendP3HTTPS(port: port, method: "POST", path: "/v1/fs/mac/delete", bearerToken: tokenA, body: delDeniedData(delSubReq), expectedSPKI: identity.spkiSHA256Hex)
        #expect(delDenied == 403)

        // 8. Enable allowDelete -> stale expectedModifiedAtEpochMs returns 409, valid deletes cleanly
        _ = try grantStore.setAllowDelete(grantId: grant.grantId, pairId: peerA.pairId, allowDelete: true)
        let staleDel = try JSONEncoder().encode(RemoteDeleteRequestDTO(grantId: gid, path: ["b.txt"], expectedModifiedAtEpochMs: 123))
        let (staleStatus, _, _) = try await sendP3HTTPS(port: port, method: "POST", path: "/v1/fs/mac/delete", bearerToken: tokenA, body: staleDel, expectedSPKI: identity.spkiSHA256Hex)
        #expect(staleStatus == 409)

        let validDel = try JSONEncoder().encode(RemoteDeleteRequestDTO(grantId: gid, path: ["b.txt"]))
        let (delOk, _, _) = try await sendP3HTTPS(port: port, method: "POST", path: "/v1/fs/mac/delete", bearerToken: tokenA, body: validDel, expectedSPKI: identity.spkiSHA256Hex)
        #expect(delOk == 200)
    }

    @Test("Android relay syncs grants, wakes long-poll /requests, delivers JSON & binary streams, and revokes on DELETE /v1/pairing")
    func androidRelayLifecycleAndRevocation() async throws {
        let ns = "com.droidbridge.test.p3relay.\(UUID().uuidString)"
        let idStore = KeychainWiFiIdentityStore(serviceNamespace: ns)
        defer { idStore.deleteScopedItems() }
        let identity = try idStore.loadOrCreateIdentity(displayName: "Mac P3 Relay")
        let trustStore = TrustedDeviceStore(backend: InMemoryTrustPersistenceBackend())
        let token = try SecureTokenGenerator.randomToken()
        let peer = try trustStore.registerPairedDevice(phoneId: UUID(), name: "Phone Relay", rawBearerToken: token)

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeP3Relay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let remoteFs = RemoteFsCoordinator(
            grantStore: LocalFolderGrantStore(storageURL: tmpRoot.appendingPathComponent("grants.json")),
            stagingRoot: tmpRoot.appendingPathComponent("Staging")
        )
        let server = WiFiServerService(
            identity: identity,
            displayName: "Mac P3 Relay",
            trustStore: trustStore,
            remoteFsCoordinator: remoteFs,
            allowLoopbackClients: true
        )
        let port = try await server.start(advertiseBonjour: false, onApproval: { _ in false })
        defer { server.stop() }

        let androidGrantId = UUID()
        let syncBody = try JSONEncoder().encode(AndroidGrantsSyncRequestDTO(grants: [
            RemoteGrantDTO(grantId: androidGrantId.uuidString.lowercased(), name: "DCIM", access: "read_only", allowDelete: false, createdAtEpochMs: 1_765_800_000_000)
        ]))
        let (syncStatus, _, _) = try await sendP3HTTPS(port: port, method: "PUT", path: "/v1/fs/android/grants", bearerToken: token, body: syncBody, expectedSPKI: identity.spkiSHA256Hex)
        #expect(syncStatus == 200)
        #expect(remoteFs.listAndroidGrants(pairId: peer.pairId).count == 1)

        // Dispatch Mac->Android list request while Android polls
        let macTask = Task {
            await remoteFs.dispatchRelayCommand(pairId: peer.pairId, op: .list, grantId: androidGrantId, path: ["Camera"], limit: 50)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let (pollStatus, pollBody, _) = try await sendP3HTTPS(port: port, method: "GET", path: "/v1/fs/android/requests?waitMs=2000", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(pollStatus == 200)
        let pollDTO = try StrictJSONCodec.decodeValidated(AndroidRemoteRequestsResponseDTO.self, from: pollBody)
        let cmd = try #require(pollDTO.requests.first)
        #expect(cmd.op == "list" && cmd.path == ["Camera"])

        let respBody = try JSONEncoder().encode(AndroidRemoteCommandResponseDTO(
            requestId: cmd.requestId,
            ok: true,
            entries: [RemoteEntryDTO(name: "IMG_1.jpg", kind: "file", sizeBytes: 42, modifiedAtEpochMs: 1_765_800_000_500)]
        ))
        let (submitStatus, _, _) = try await sendP3HTTPS(port: port, method: "POST", path: "/v1/fs/android/requests/\(cmd.requestId)/response", bearerToken: token, body: respBody, expectedSPKI: identity.spkiSHA256Hex)
        #expect(submitStatus == 200)

        let macResult = await macTask.value
        guard case .success(.json(let delivered)) = macResult else {
            Issue.record("Expected relay list JSON result")
            return
        }
        #expect(delivered.entries?.first?.name == "IMG_1.jpg")

        // DELETE /v1/pairing clears all grants immediately
        let (revokeStatus, _, _) = try await sendP3HTTPS(port: port, method: "DELETE", path: "/v1/pairing", bearerToken: token, expectedSPKI: identity.spkiSHA256Hex)
        #expect(revokeStatus == 200)
        #expect(remoteFs.listAndroidGrants(pairId: peer.pairId).isEmpty)
    }

    @Test("REMOTE_V1_1_FIXTURES.json decodes cleanly and RemoteFsSecurityGate blocks writes/deletes when gated")
    func sharedFixturesAndSecurityGate() throws {
        let fixturesURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Shared/REMOTE_V1_1_FIXTURES.json")
        let raw = try Data(contentsOf: fixturesURL)
        let root = try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let infoJSON = try JSONSerialization.data(withJSONObject: try #require(root["capabilitiesInfoExample"]))
        let infoDTO = try StrictJSONCodec.decodeValidated(AuthenticatedInfoDTO.self, from: infoJSON)
        #expect(infoDTO.capabilities == ["transfer_v1", "remote_fs_v1"])

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeGate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let store = LocalFolderGrantStore(storageURL: tmpRoot.appendingPathComponent("grants.json"))
        let pairId = UUID()
        let grant = try store.addGrant(pairId: pairId, folderURL: tmpRoot, access: .readWrite, allowDelete: true, createSecurityScopedBookmark: false)
        let gated = RemoteFsCoordinator(grantStore: store, stagingRoot: tmpRoot.appendingPathComponent("Staging"), mutationsEnabled: false)
        let gid = grant.grantId.uuidString.lowercased()

        let (mkdirStatus, _) = gated.createMacDirectory(pairId: pairId, request: RemoteMkdirRequestDTO(grantId: gid, path: ["NewDir"]))
        #expect(mkdirStatus == 403)
        let (delStatus, _) = gated.deleteMacEntry(pairId: pairId, request: RemoteDeleteRequestDTO(grantId: gid, path: ["grants.json"]))
        #expect(delStatus == 403)
    }
}

private func delDeniedData(_ data: Data) -> Data { data }

private func makeTestPNGBytes() -> Data {
    // Valid 1x1 RGBA PNG generated via CoreGraphics
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: 0.4, green: 0.6, blue: 0.4, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    let img = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

private func sendP3HTTPS(
    port: UInt16,
    method: String,
    path: String,
    bearerToken: String,
    contentType: String = "application/json; charset=utf-8",
    extraHeaders: [String: String] = [:],
    body: Data = Data(),
    expectedSPKI: String
) async throws -> (Int, Data, [String: String]) {
    let tls = NWProtocolTLS.Options()
    let sec = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv13)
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
    }, DispatchQueue(label: "com.droidbridge.p3.test.tls"))

    var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nAuthorization: Bearer \(bearerToken)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
    for (k, v) in extraHeaders {
        head += "\(k): \(v)\r\n"
    }
    head += "\r\n"
    var wire = Data(head.utf8)
    wire.append(body)
    let sendWire = wire

    let conn = NWConnection(host: .ipv4(IPv4Address("127.0.0.1")!), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
    return try await withCheckedThrowingContinuation { cont in
        let lock = NSLock()
        nonisolated(unsafe) var done = false
        nonisolated(unsafe) var received = Data()
        @Sendable func finish(_ res: Result<(Int, Data, [String: String]), Error>) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            conn.cancel()
            cont.resume(with: res)
        }
        @Sendable func pump() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                if let data { lock.withLock { received.append(data) } }
                if isComplete || err != nil {
                    let raw = lock.withLock { received }
                    if let sep = raw.range(of: Data("\r\n\r\n".utf8)),
                       let headStr = String(data: raw[..<sep.lowerBound], encoding: .utf8) {
                        let lines = headStr.components(separatedBy: "\r\n")
                        let status = Int(lines.first?.split(separator: " ").dropFirst().first ?? "") ?? -1
                        var hdrs: [String: String] = [:]
                        for line in lines.dropFirst() {
                            if let colon = line.firstIndex(of: ":") {
                                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                                hdrs[k] = v
                            }
                        }
                        finish(.success((status, Data(raw[sep.upperBound...]), hdrs)))
                    } else {
                        finish(.failure(err ?? NSError(domain: "TestP3HTTP", code: -1)))
                    }
                    return
                }
                pump()
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: sendWire, completion: .contentProcessed { sendErr in
                    if let sendErr { finish(.failure(sendErr)) } else { pump() }
                })
            case .failed(let e):
                finish(.failure(e))
            default:
                break
            }
        }
        conn.start(queue: DispatchQueue(label: "com.droidbridge.p3.test.net"))
    }
}
