import CryptoKit
import Darwin
import Foundation
import Network
import NIOCore
import NIOEmbedded
import NIOHTTP1
import OSLog
import Security

public struct DiscoveredWiFiDevice: Identifiable, Equatable, Sendable {
    public var id: String { "\(serviceID ?? serviceName)@\(endpointDescription)" }
    public let serviceName: String
    public let serviceID: String?
    public let displayName: String
    public let protocolVersion: String?
    public let endpointDescription: String

    public init(
        serviceName: String,
        serviceID: String?,
        displayName: String,
        protocolVersion: String?,
        endpointDescription: String
    ) {
        self.serviceName = serviceName
        self.serviceID = serviceID
        self.displayName = displayName
        self.protocolVersion = protocolVersion
        self.endpointDescription = endpointDescription
    }

    public static func parseTXTDictionary(
        _ txt: [String: String],
        fallbackServiceName: String,
        endpointDescription: String
    ) -> DiscoveredWiFiDevice {
        let id = txt["id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = txt["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = txt["v"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return DiscoveredWiFiDevice(
            serviceName: fallbackServiceName,
            serviceID: (id?.isEmpty == false) ? id : nil,
            displayName: (name?.isEmpty == false) ? name! : fallbackServiceName,
            protocolVersion: (version?.isEmpty == false) ? version : nil,
            endpointDescription: endpointDescription
        )
    }
}

public enum LocalNetworkInspector {
    public static func primaryLocalIPAddresses() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var preferredEnIPv4: [String] = []
        var otherIPv4: [String] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp, isRunning, !isLoopback, let addr = current.pointee.ifa_addr {
                let name = String(cString: current.pointee.ifa_name)
                if addr.pointee.sa_family == UInt8(AF_INET) {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(decoding: hostname.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        if !ip.hasPrefix("169.254.") {
                            if name.hasPrefix("en") {
                                if !preferredEnIPv4.contains(ip) { preferredEnIPv4.append(ip) }
                            } else if !name.hasPrefix("utun") && !name.hasPrefix("awdl") && !name.hasPrefix("llw") {
                                if !otherIPv4.contains(ip) { otherIPv4.append(ip) }
                            }
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return preferredEnIPv4 + otherIPv4
    }

    public static func isDirectLocalIPAddress(_ host: String, allowLoopback: Bool) -> Bool {
        let stripped = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        if stripped == "127.0.0.1" || stripped == "::1" || stripped == "::ffff:127.0.0.1" {
            return allowLoopback
        }
        var addr4 = in_addr()
        if inet_pton(AF_INET, stripped, &addr4) == 1 {
            let hostOrder = UInt32(bigEndian: addr4.s_addr)
            let b0 = (hostOrder >> 24) & 0xFF
            let b1 = (hostOrder >> 16) & 0xFF
            if b0 == 10 { return true } // 10.0.0.0/8
            if b0 == 172 && (16...31).contains(b1) { return true } // 172.16.0.0/12
            if b0 == 192 && b1 == 168 { return true } // 192.168.0.0/16
            if b0 == 169 && b1 == 254 { return true } // 169.254.0.0/16
            if b0 == 100 && (64...127).contains(b1) { return false }
            return false
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, stripped, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: addr6.__u6_addr.__u6_addr8) { Array($0) }
            // Accept IPv4-mapped IPv6 addresses if the embedded IPv4 is local
            if bytes[0...9].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
                let v4Str = "\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])"
                return isDirectLocalIPAddress(v4Str, allowLoopback: allowLoopback)
            }
            // fe80::/10 link-local or fc00::/7 unique local address
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
            if (bytes[0] & 0xFE) == 0xFC { return true }
            return false
        }
        return false
    }
}

/// DNS-SD / mDNS browser for discovering `_droidbridge._tcp.local.` peers on local networks.
public final class WiFiDiscoveryBrowser: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.droidbridge.wifi.discovery", qos: .utility)
    private var browser: NWBrowser?
    private let lock = NSLock()
    private var currentPeers: [DiscoveredWiFiDevice] = []
    private var onUpdate: (@Sendable ([DiscoveredWiFiDevice]) -> Void)?

    public init() {}

    public func start(onUpdate: @escaping @Sendable ([DiscoveredWiFiDevice]) -> Void) {
        stop()
        lock.withLock { self.onUpdate = onUpdate }

        let params = NWParameters()
        params.includePeerToPeer = false
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
            type: WiFiProtocol.serviceType,
            domain: WiFiProtocol.serviceDomain
        )
        let newBrowser = NWBrowser(for: descriptor, using: params)
        newBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let mapped = results.compactMap { result -> DiscoveredWiFiDevice? in
                guard case .service(let name, _, _, _) = result.endpoint else {
                    return nil
                }
                var txtDict: [String: String] = [:]
                if case .bonjour(let txtRecord) = result.metadata {
                    for key in ["v", "id", "name"] {
                        if case .string(let val) = txtRecord.getEntry(for: key) {
                            txtDict[key] = val
                        }
                    }
                }
                return DiscoveredWiFiDevice.parseTXTDictionary(
                    txtDict,
                    fallbackServiceName: name,
                    endpointDescription: "\(result.endpoint)"
                )
            }
            .sorted {
                if $0.displayName != $1.displayName {
                    return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                }
                return ($0.serviceID ?? "") < ($1.serviceID ?? "")
            }

            let cb = self.lock.withLock {
                self.currentPeers = mapped
                return self.onUpdate
            }
            cb?(mapped)
        }
        newBrowser.start(queue: queue)
        lock.withLock { self.browser = newBrowser }
    }

    public func stop() {
        let existing = lock.withLock { () -> NWBrowser? in
            let b = browser
            browser = nil
            currentPeers = []
            onUpdate = nil
            return b
        }
        existing?.cancel()
    }
}

public enum WiFiServerState: Equatable, Sendable {
    case stopped
    case starting
    case listening(port: UInt16)
    case failed(String)
}

public enum WiFiPairingEvent: Equatable, Sendable {
    case paired(phoneName: String, pairId: String)
    case rejected(code: WiFiErrorCode, message: String)
}

/// HTTPS W1 Server over Network.framework TLS (TLS 1.3 + TLS 1.2 ECDHE-ECDSA AES-GCM),
/// NIOHTTP1 parsing/encoding, and DNS-SD `_droidbridge._tcp.local.` advertisement.
public final class WiFiServerService: @unchecked Sendable {
    public let identity: WiFiDeviceIdentity
    public let trustStore: TrustedDeviceStore
    public let pairingCoordinator: PairingCoordinator
    public let allowLoopbackClients: Bool

    private let displayNameLock = NSLock()
    private var _displayName: String
    public var displayName: String {
        get { displayNameLock.withLock { _displayName } }
        set { displayNameLock.withLock { _displayName = newValue } }
    }

    private let listenerQueue = DispatchQueue(label: "com.droidbridge.wifi.server", qos: .userInitiated)
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var pathMonitor: NWPathMonitor?
    private var lastKnownLocalIPs: [String] = []
    private var advertisesBonjour = false
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var activeSessions: [ObjectIdentifier: NIOHTTPConnectionSession] = [:]
    private var listeningPort: UInt16?
    private var approvalHandler: (@Sendable (PendingPairApproval) async -> Bool)?
    private var trustChangedHandler: (@Sendable () -> Void)?
    private var stateHandler: (@Sendable (WiFiServerState) -> Void)?
    private var pairingEventHandler: (@Sendable (WiFiPairingEvent) -> Void)?
    private var authenticatedRequestHandler: (@Sendable (_ method: String, _ path: String, _ pairId: String) -> Void)?
    private let logger = Logger(subsystem: "com.droidbridge.macos", category: "WiFiServer")

    public init(
        identity: WiFiDeviceIdentity,
        displayName: String,
        trustStore: TrustedDeviceStore,
        allowLoopbackClients: Bool = false
    ) {
        self.identity = identity
        self._displayName = displayName
        self.trustStore = trustStore
        self.allowLoopbackClients = allowLoopbackClients
        self.pairingCoordinator = PairingCoordinator(
            macId: identity.macId,
            trustStore: trustStore
        )
    }

    public func currentPort() -> UInt16? {
        stateLock.withLock { listeningPort }
    }

    public func start(
        advertiseBonjour: Bool = true,
        onApproval: @escaping @Sendable (PendingPairApproval) async -> Bool,
        onTrustChanged: (@Sendable () -> Void)? = nil,
        onStateChanged: (@Sendable (WiFiServerState) -> Void)? = nil,
        onPairingEvent: (@Sendable (WiFiPairingEvent) -> Void)? = nil,
        onAuthenticatedRequest: (@Sendable (_ method: String, _ path: String, _ pairId: String) -> Void)? = nil
    ) async throws -> UInt16 {
        stop()

        let tlsOptions = Self.makeApprovedTLSOptions(secIdentity: identity.secIdentity)
        let params = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        params.allowLocalEndpointReuse = false
        params.includePeerToPeer = false

        let newListener = try NWListener(using: params, on: .any)
        if advertiseBonjour {
            let txt = NWTXTRecord([
                "v": "\(WiFiProtocol.version)",
                "id": identity.macId.uuidString.lowercased(),
                "name": String(displayName.prefix(63))
            ])
            newListener.service = NWListener.Service(
                name: displayName,
                type: WiFiProtocol.serviceType,
                domain: WiFiProtocol.serviceDomain,
                txtRecord: txt
            )
        }

        stateLock.withLock {
            self.approvalHandler = onApproval
            self.trustChangedHandler = onTrustChanged
            self.stateHandler = onStateChanged
            self.pairingEventHandler = onPairingEvent
            self.authenticatedRequestHandler = onAuthenticatedRequest
            self.advertisesBonjour = advertiseBonjour
            self.lastKnownLocalIPs = LocalNetworkInspector.primaryLocalIPAddresses()
            self.listener = newListener
        }
        onStateChanged?(.starting)

        if advertiseBonjour {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self, path.status == .satisfied else { return }
                let ips = LocalNetworkInspector.primaryLocalIPAddresses()
                let changed = self.stateLock.withLock { () -> Bool in
                    guard self.advertisesBonjour, self.listener != nil else { return false }
                    if ips != self.lastKnownLocalIPs {
                        self.lastKnownLocalIPs = ips
                        return true
                    }
                    return false
                }
                if changed {
                    self.refreshBonjourAdvertisement()
                }
            }
            monitor.start(queue: listenerQueue)
            stateLock.withLock {
                self.pathMonitor = monitor
            }
        }

        let startedPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumedLock = NSLock()
            nonisolated(unsafe) var didResume = false

            newListener.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                switch newState {
                case .ready:
                    let port = newListener.port?.rawValue ?? 0
                    self.stateLock.withLock {
                        self.listeningPort = port
                    }
                    self.logger.notice("Wi-Fi TLS server listening on ephemeral port \(port, privacy: .public) (bonjour=\(advertiseBonjour, privacy: .public))")
                    self.stateLock.withLock { self.stateHandler }?(.listening(port: port))
                    resumedLock.withLock {
                        if !didResume {
                            didResume = true
                            continuation.resume(returning: port)
                        }
                    }
                case .failed(let err):
                    self.stateLock.withLock {
                        self.listeningPort = nil
                    }
                    self.stateLock.withLock { self.stateHandler }?(.failed(err.localizedDescription))
                    resumedLock.withLock {
                        if !didResume {
                            didResume = true
                            continuation.resume(throwing: err)
                        }
                    }
                case .cancelled:
                    self.stateLock.withLock {
                        self.listeningPort = nil
                    }
                    self.stateLock.withLock { self.stateHandler }?(.stopped)
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.acceptConnection(connection)
            }
            newListener.start(queue: self.listenerQueue)
        }

        return startedPort
    }

    public func stop() {
        pairingCoordinator.invalidateActiveInvitation()
        let (oldListener, oldMonitor, conns, sessions) = stateLock.withLock { () -> (NWListener?, NWPathMonitor?, [NWConnection], [NIOHTTPConnectionSession]) in
            let l = listener
            let m = pathMonitor
            let c = Array(activeConnections.values)
            let s = Array(activeSessions.values)
            listener = nil
            pathMonitor = nil
            advertisesBonjour = false
            listeningPort = nil
            activeConnections.removeAll()
            activeSessions.removeAll()
            return (l, m, c, s)
        }
        oldMonitor?.cancel()
        for s in sessions { _ = s }
        for c in conns { c.cancel() }
        oldListener?.cancel()
    }

    public func refreshBonjourAdvertisement() {
        let currentListener = stateLock.withLock { listener }
        if let currentListener, currentListener.service != nil {
            let txt = NWTXTRecord([
                "v": "\(WiFiProtocol.version)",
                "id": identity.macId.uuidString.lowercased(),
                "name": String(displayName.prefix(63))
            ])
            currentListener.service = NWListener.Service(
                name: displayName,
                type: WiFiProtocol.serviceType,
                domain: WiFiProtocol.serviceDomain,
                txtRecord: txt
            )
        }
    }

    public func updateAdvertisedName(_ newName: String) {
        displayName = newName
        refreshBonjourAdvertisement()
    }

    public func createPairingQRPayload(preferredHost: String? = nil) throws -> PairingQRPayload {
        guard let port = currentPort(), port > 0 else {
            throw WiFiCryptoError.certificateGenerationFailed("Wi-Fi server is not listening.")
        }
        let host: String
        if let preferredHost, !preferredHost.isEmpty {
            host = preferredHost
        } else if let local = LocalNetworkInspector.primaryLocalIPAddresses().first {
            host = local
        } else {
            host = allowLoopbackClients ? "127.0.0.1" : ""
        }
        guard !host.isEmpty else {
            throw WiFiCryptoError.certificateGenerationFailed("No active local Wi-Fi IP address available.")
        }
        let resolvedDER = try KeychainWiFiIdentityStore.resolvedCertificateDER(for: identity.secIdentity)
        let resolvedSPKI = try KeychainWiFiIdentityStore.spkiSHA256Hex(certificateDER: resolvedDER)
        guard ConstantTime.equals(resolvedSPKI, identity.spkiSHA256Hex) else {
            throw WiFiCryptoError.certificateGenerationFailed("Resolved TLS certificate SPKI mismatch.")
        }
        let invite = try pairingCoordinator.generateInvitation()
        return PairingQRPayload(
            macId: identity.macId.uuidString.lowercased(),
            name: displayName,
            host: host,
            port: Int(port),
            spki: resolvedSPKI,
            invite: invite.token
        )
    }

    public static func makeApprovedTLSOptions(secIdentity: SecIdentity) -> NWProtocolTLS.Options {
        let tlsOptions = NWProtocolTLS.Options()
        let sec = tlsOptions.securityProtocolOptions
        sec_protocol_options_set_local_identity(sec, sec_identity_create(secIdentity)!)
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv13)
        sec_protocol_options_set_tls_tickets_enabled(sec, false)
        // TLS 1.3 cipher suites
        for rawSuite: UInt16 in [0x1301, 0x1302, 0x1303] {
            if let suite = tls_ciphersuite_t(rawValue: rawSuite) {
                sec_protocol_options_append_tls_ciphersuite(sec, suite)
            }
        }
        // TLS 1.2 approved cipher suites (ECDHE-ECDSA + AES-GCM only)
        for rawSuite in [TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256, TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384] {
            if let suite = tls_ciphersuite_t(rawValue: UInt16(rawSuite)) {
                sec_protocol_options_append_tls_ciphersuite(sec, suite)
            }
        }
        return tlsOptions
    }

    private func acceptConnection(_ connection: NWConnection) {
        let remoteHost = extractRemoteHost(from: connection.endpoint)
        guard LocalNetworkInspector.isDirectLocalIPAddress(remoteHost, allowLoopback: allowLoopbackClients) else {
            connection.cancel()
            return
        }

        let key = ObjectIdentifier(connection)
        let session = NIOHTTPConnectionSession(
            connection: connection,
            queue: listenerQueue,
            peerAddress: remoteHost,
            server: self
        ) { [weak self] in
            self?.stateLock.withLock {
                _ = self?.activeConnections.removeValue(forKey: key)
                _ = self?.activeSessions.removeValue(forKey: key)
            }
        }
        stateLock.withLock {
            activeConnections[key] = connection
            activeSessions[key] = session
        }
        session.start()
    }

    private func extractRemoteHost(from endpoint: NWEndpoint) -> String {
        guard case .hostPort(let host, _) = endpoint else { return "" }
        switch host {
        case .ipv4(let v4):
            return v4.debugDescription
        case .ipv6(let v6):
            return v6.debugDescription
        case .name(let hostname, _):
            return hostname
        @unknown default:
            return "\(host)"
        }
    }

    fileprivate func routeHTTPRequest(
        method: HTTPMethod,
        uri: String,
        headers: HTTPHeaders,
        body: Data,
        peerAddress: String
    ) async -> (HTTPResponseStatus, Data) {
        let pathOnly = uri.split(separator: "?", maxSplits: 1).first.map(String.init) ?? uri

        if method == .POST && pathOnly == "/v1/pair" {
            let solicitedLock = NSLock()
            nonisolated(unsafe) var solicitedPhoneName: String?
            let defaultDecline: @Sendable (PendingPairApproval) async -> Bool = { _ in false }
            let handler: @Sendable (PendingPairApproval) async -> Bool = stateLock.withLock { approvalHandler } ?? defaultDecline
            let trackingHandler: @Sendable (PendingPairApproval) async -> Bool = { pending in
                solicitedLock.withLock {
                    solicitedPhoneName = pending.phoneName
                }
                return await handler(pending)
            }
            let result = await pairingCoordinator.handlePairRequest(
                bodyData: body,
                peerAddress: peerAddress,
                requestApproval: trackingHandler
            )
            let capturedPhoneName = solicitedLock.withLock { solicitedPhoneName }
            switch result {
            case .paired(let dto):
                logger.notice("Pairing completed successfully (pairId=\(dto.pairId, privacy: .public))")
                stateLock.withLock { trustChangedHandler }?()
                stateLock.withLock { pairingEventHandler }?(.paired(phoneName: capturedPhoneName ?? "Phone", pairId: dto.pairId))
                return (.created, encodeJSON(dto))
            case .rejected(let status, let code, let message):
                if capturedPhoneName != nil {
                    logger.notice("Pairing did not complete (status=\(status, privacy: .public), code=\(code.rawValue, privacy: .public))")
                    stateLock.withLock { pairingEventHandler }?(.rejected(code: code, message: message))
                }
                return (HTTPResponseStatus(statusCode: status), encodeError(code: code, message: message))
            }
        }

        // All non-pairing endpoints strictly require a valid Bearer credential.
        guard let token = extractBearerToken(from: headers),
              let peer = trustStore.authenticate(bearerToken: token) else {
            return (.unauthorized, encodeError(code: .unauthorized, message: "Bearer credential is missing, invalid, or revoked."))
        }

        if method == .GET && pathOnly == "/v1/info" {
            let currentPort = currentPort() ?? 0
            let pairIdStr = peer.pairId.uuidString.lowercased()
            logger.notice("Authenticated GET /v1/info 200 OK on port \(currentPort, privacy: .public) (pairId=\(pairIdStr, privacy: .public))")
            stateLock.withLock { authenticatedRequestHandler }?("GET", "/v1/info", pairIdStr)
            let info = AuthenticatedInfoDTO(
                macId: identity.macId.uuidString.lowercased(),
                name: displayName,
                pairId: pairIdStr
            )
            return (.ok, encodeJSON(info))
        }

        if method == .DELETE && pathOnly == "/v1/pairing" {
            _ = try? trustStore.revoke(pairId: peer.pairId)
            stateLock.withLock { trustChangedHandler }?()
            let resp = RevokePairingResponseDTO(pairId: peer.pairId.uuidString.lowercased(), revoked: true)
            return (.ok, encodeJSON(resp))
        }

        return (.notFound, encodeError(code: .notFound, message: "Endpoint is unavailable."))
    }

    private func extractBearerToken(from headers: HTTPHeaders) -> String? {
        guard let authHeader = headers.first(name: "Authorization") else { return nil }
        let parts = authHeader.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        return String(parts[1])
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data("{\"v\":1}".utf8)
    }

    fileprivate func encodeError(code: WiFiErrorCode, message: String) -> Data {
        encodeJSON(WiFiErrorResponseDTO(code: code, message: message))
    }
}

/// Parses HTTP/1.1 requests with `NIOHTTP1.HTTPRequestDecoder` and encodes responses with `HTTPResponseEncoder`.
private final class NIOHTTPConnectionSession: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let peerAddress: String
    private weak var server: WiFiServerService?
    private let onClosed: @Sendable () -> Void

    private var channel: EmbeddedChannel?
    private var currentHead: HTTPRequestHead?
    private var bodyBuffer = Data()
    private var rejectedTooLarge = false
    private var closed = false

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        peerAddress: String,
        server: WiFiServerService,
        onClosed: @escaping @Sendable () -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.peerAddress = peerAddress
        self.server = server
        self.onClosed = onClosed
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receiveNext()
            case .failed, .cancelled:
                self?.finish()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty {
                NIOFramingThread.shared.perform {
                    self.feedHTTPBytes(data)
                }
            }
            if isComplete || error != nil {
                self.finish()
            } else {
                self.receiveNext()
            }
        }
    }

    private func feedHTTPBytes(_ data: Data) {
        guard !closed else { return }
        if channel == nil {
            let ch = EmbeddedChannel()
            try? ch.pipeline.syncOperations.configureHTTPServerPipeline(
                withPipeliningAssistance: false,
                withErrorHandling: false
            )
            self.channel = ch
        }
        guard let ch = channel else { return }
        var buf = ch.allocator.buffer(capacity: data.count)
        buf.writeBytes(data)
        do {
            try ch.writeInbound(buf)
            while let part = try ch.readInbound(as: HTTPServerRequestPart.self) {
                switch part {
                case .head(let head):
                    currentHead = head
                    bodyBuffer.removeAll(keepingCapacity: true)
                    rejectedTooLarge = false
                    if let contentLenStr = head.headers.first(name: "Content-Length"),
                       let contentLen = Int(contentLenStr),
                       contentLen > WiFiProtocol.maxJSONBodyBytes {
                        rejectedTooLarge = true
                    }
                case .body(let slice):
                    guard !rejectedTooLarge else { continue }
                    if bodyBuffer.count + slice.readableBytes > WiFiProtocol.maxJSONBodyBytes {
                        rejectedTooLarge = true
                        bodyBuffer.removeAll()
                    } else if let bytes = slice.getBytes(at: slice.readerIndex, length: slice.readableBytes) {
                        bodyBuffer.append(contentsOf: bytes)
                    }
                case .end:
                    guard let head = currentHead else { continue }
                    let body = bodyBuffer
                    let tooLarge = rejectedTooLarge
                    currentHead = nil
                    bodyBuffer.removeAll(keepingCapacity: false)
                    rejectedTooLarge = false
                    handleCompleteRequest(head: head, body: body, tooLarge: tooLarge)
                }
            }
        } catch {
            sendErrorAndClose(status: .badRequest, code: .invalidRequest, message: "Malformed HTTP request.")
        }
    }

    private func handleCompleteRequest(head: HTTPRequestHead, body: Data, tooLarge: Bool) {
        guard let server else {
            finish()
            return
        }
        guard head.version.major == 1 && head.version.minor >= 1 else {
            sendErrorAndClose(status: .upgradeRequired, code: .versionUnsupported, message: "HTTP/1.1 is required.")
            return
        }
        guard !tooLarge else {
            sendResponse(status: .payloadTooLarge, body: server.encodeError(code: .limitExceeded, message: "Request body exceeds 256 KiB limit."), closeAfter: true)
            return
        }
        let shouldClose = head.headers["Connection"].contains { $0.lowercased() == "close" }
        Task { [weak self] in
            guard let self else { return }
            let (status, respBody) = await server.routeHTTPRequest(
                method: head.method,
                uri: head.uri,
                headers: head.headers,
                body: body,
                peerAddress: peerAddress
            )
            NIOFramingThread.shared.perform {
                self.sendResponse(status: status, body: respBody, closeAfter: shouldClose)
            }
        }
    }

    private func sendErrorAndClose(status: HTTPResponseStatus, code: WiFiErrorCode, message: String) {
        let payload = server?.encodeError(code: code, message: message) ?? Data("{\"v\":1}".utf8)
        sendResponse(status: status, body: payload, closeAfter: true)
    }

    private func sendResponse(status: HTTPResponseStatus, body: Data, closeAfter: Bool) {
        guard !closed else { return }
        if channel == nil {
            let ch = EmbeddedChannel()
            try? ch.pipeline.syncOperations.configureHTTPServerPipeline(
                withPipeliningAssistance: false,
                withErrorHandling: false
            )
            self.channel = ch
        }
        guard let ch = channel else { return }
        var headers = HTTPHeaders()
        headers.add(name: "Content-Type", value: "application/json; charset=utf-8")
        headers.add(name: "Content-Length", value: "\(body.count)")
        headers.add(name: "Cache-Control", value: "no-store")
        if closeAfter {
            headers.add(name: "Connection", value: "close")
        }
        let respHead = HTTPResponseHead(version: .http1_1, status: status, headers: headers)
        var outBuf = ch.allocator.buffer(capacity: body.count)
        outBuf.writeBytes(body)
        do {
            try ch.writeOutbound(HTTPServerResponsePart.head(respHead))
            try ch.writeOutbound(HTTPServerResponsePart.body(.byteBuffer(outBuf)))
            try ch.writeOutbound(HTTPServerResponsePart.end(nil))

            var rawBytes = Data()
            while let io = try ch.readOutbound(as: IOData.self) {
                if case .byteBuffer(let chunk) = io,
                   let slice = chunk.getBytes(at: chunk.readerIndex, length: chunk.readableBytes) {
                    rawBytes.append(contentsOf: slice)
                }
            }
            connection.send(
                content: rawBytes,
                contentContext: closeAfter ? .finalMessage : .defaultMessage,
                isComplete: closeAfter,
                completion: .contentProcessed { [weak self] _ in
                    if closeAfter {
                        self?.finish()
                    }
                }
            )
        } catch {
            finish()
        }
    }

    private func finish() {
        NIOFramingThread.shared.perform {
            guard !self.closed else { return }
            self.closed = true
            _ = try? self.channel?.finish(acceptAlreadyClosed: true)
            self.channel = nil
            self.connection.cancel()
            self.onClosed()
        }
    }
}

/// Dedicated single-thread executor so NIO `EmbeddedChannel` / `EmbeddedEventLoop`
/// stays strictly pinned to its creator pthread without GCD worker-thread hops.
private final class NIOFramingThread: @unchecked Sendable {
    static let shared = NIOFramingThread()

    private let condition = NSCondition()
    private var queue: [@Sendable () -> Void] = []
    private var thread: Thread?

    private init() {
        let worker = Thread { [weak self] in
            self?.runLoop()
        }
        worker.name = "com.droidbridge.wifi.nio-framing"
        worker.qualityOfService = .userInitiated
        worker.start()
        self.thread = worker
    }

    func perform(_ work: @escaping @Sendable () -> Void) {
        condition.lock()
        queue.append(work)
        condition.signal()
        condition.unlock()
    }

    private func runLoop() {
        while true {
            condition.lock()
            while queue.isEmpty {
                condition.wait()
            }
            let batch = queue
            queue.removeAll(keepingCapacity: true)
            condition.unlock()
            for item in batch {
                item()
            }
        }
    }
}
