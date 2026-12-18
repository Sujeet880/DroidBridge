import AppKit
import CoreImage
import DroidBridgeWiFi
import Foundation

public enum WiFiPreferencesKeys {
    public static let wifiEnabled = "droidbridge.wifi.enabled"
}

public enum WiFiPeerConnectionState: Equatable, Sendable {
    case notPaired
    case connected
    case temporarilyUnavailable
    case disconnected
    case unavailable
    case authRejected

    public var isConnected: Bool { self == .connected }
}

public enum WiFiPairingSheetState: Equatable, Sendable {
    case waiting
    case approval(PendingPairApproval)
    case success(phoneName: String)
}

public struct WiFiTransferOutcomeNotice: Identifiable, Equatable, Sendable {
    public var id: UUID { transferId }
    public let transferId: UUID
    public let peerName: String
    public let fileName: String
    public let state: WiFiTransferState
    public let title: String
    public let message: String
    public let isError: Bool
}

public struct WiFiTransferPresentation: Identifiable, Equatable, Sendable {
    public var id: UUID { transferId }
    public let transferId: UUID
    public let pairId: UUID
    public let peerName: String
    public let direction: WiFiTransferDirection
    public let state: WiFiTransferState
    public let currentFileName: String
    public let completedFileCount: Int
    public let totalFileCount: Int
    public let bytesTransferred: Int64
    public let totalBytes: Int64
    public let mebibytesPerSecond: Double
    public let estimatedSecondsRemaining: TimeInterval?

    public var fractionCompleted: Double {
        guard totalBytes > 0 else {
            return state == .completed ? 1.0 : 0.0
        }
        return min(1.0, max(0.0, Double(bytesTransferred) / Double(totalBytes)))
    }
}

@MainActor
public final class WiFiManager: ObservableObject {
    @Published public private(set) var isEnabled: Bool
    @Published public private(set) var serverState: WiFiServerState = .stopped
    @Published public private(set) var trustedDevices: [TrustedDeviceSummary] = []
    @Published public private(set) var discoveredDevices: [DiscoveredWiFiDevice] = []
    @Published public private(set) var activePairingPayload: PairingQRPayload?
    @Published public private(set) var activePairingQRImage: NSImage?
    @Published public private(set) var inviteSecondsRemaining: Int = 0
    @Published public private(set) var pendingApproval: PendingPairApproval?
    @Published public private(set) var approvalSecondsRemaining: Int = 0
    @Published public private(set) var pairingSheetState: WiFiPairingSheetState = .waiting
    @Published public private(set) var shouldDismissPairingSheet: Bool = false
    @Published public private(set) var statusErrorMessage: String?
    @Published public private(set) var lastAuthenticatedPairId: String?
    @Published public private(set) var lastAuthenticatedRequestDate: Date?
    @Published public private(set) var lastAuthenticatedDateByPairId: [UUID: Date] = [:]
    @Published public private(set) var lastOfferPollDateByPairId: [UUID: Date] = [:]
    @Published public private(set) var activeWiFiTransfers: [WiFiTransferPresentation] = []
    @Published public private(set) var recentWiFiOutcome: WiFiTransferOutcomeNotice?
    @Published public var pendingIncomingOffer: IncomingWiFiTransferOffer?
    @Published public private(set) var isPreparingOutgoingOffer: Bool = false
    @Published public private(set) var macGrantsByPairId: [UUID: [LocalFolderGrantRecord]] = [:]
    @Published public private(set) var androidGrantsByPairId: [UUID: [RemoteGrantDTO]] = [:]
    @Published public private(set) var androidGrantsSyncedPairIds: Set<UUID> = []
    @Published public private(set) var isCheckingConnection: Bool = false
    @Published public private(set) var lastConnectionCheckDate: Date?
    public let textBridgeStore = TextBridgeStore()

    public var onTransferTerminal: ((_ entry: TransferHistoryEntry, _ isFailure: Bool, _ summaryMessage: String, _ refreshDirectory: URL?) -> Void)?
    public var onTrustOrReachabilityChanged: (() -> Void)?
    public var onAndroidGrantsUpdated: ((_ pairId: UUID) -> Void)?
    public var onOpenTextBridgeFromNotification: ((_ pairId: UUID, _ messageId: UUID) -> Void)?

    private struct SpeedSample {
        let timestamp: Date
        let bytes: Int64
        var emaBytesPerSecond: Double
    }

    private let userDefaults: UserDefaults
    private let identityStore: WiFiIdentityStoring
    private let trustStore: TrustedDeviceStore
    private let localGrantStore: LocalFolderGrantStore
    private let allowLoopbackClients: Bool
    private let autoDismissDelayNanoseconds: UInt64
    private let notificationCoordinator = WiFiNotificationCoordinator()
    private var serverService: WiFiServerService?
    private let discoveryBrowser = WiFiDiscoveryBrowser()

    private var approvalContinuation: CheckedContinuation<Bool, Never>?
    private var countdownTask: Task<Void, Never>?
    private var autoDismissTask: Task<Void, Never>?
    private var idleExpirationTask: Task<Void, Never>?
    private var reachabilityExpiryTask: Task<Void, Never>?
    private nonisolated(unsafe) var terminationObserver: (any NSObjectProtocol)?
    private nonisolated(unsafe) var wakeObserver: (any NSObjectProtocol)?
    private var inviteExpiresAt: Date?
    private var approvalDeadline: Date?
    private var queuedIncomingOffers: [IncomingWiFiTransferOffer] = []
    private var speedSamplesByTransfer: [UUID: SpeedSample] = [:]
    private var offerCreatedAtByTransfer: [UUID: Date] = [:]
    private var recordedTerminalTransfers: Set<UUID> = []

    private static let customDisplayNameKey = "com.droidbridge.wifi.customDisplayName"
    private static let notifyFilesKey = "com.droidbridge.wifi.notifyIncomingFiles"
    private static let notifyTextKey = "com.droidbridge.wifi.notifyIncomingText"

    public var hostDisplayName: String {
        if let custom = UserDefaults.standard.string(forKey: Self.customDisplayNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrFallback("MacBook") ?? "MacBook"
    }

    public var notifyIncomingFiles: Bool {
        get { UserDefaults.standard.object(forKey: Self.notifyFilesKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.notifyFilesKey)
            objectWillChange.send()
        }
    }

    public var notifyIncomingText: Bool {
        get { UserDefaults.standard.object(forKey: Self.notifyTextKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.notifyTextKey)
            objectWillChange.send()
        }
    }

    public func setHostDisplayName(_ newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.customDisplayNameKey)
        } else {
            UserDefaults.standard.set(String(trimmed.prefix(63)), forKey: Self.customDisplayNameKey)
        }
        serverService?.updateAdvertisedName(hostDisplayName)
        objectWillChange.send()
    }

    public func notificationAuthorizationSummary() async -> String {
        await notificationCoordinator.currentAuthorizationSummary()
    }

    public func requestNotificationAuthorization() {
        notificationCoordinator.requestAuthorization()
    }

    public func openSystemNotificationSettings() {
        notificationCoordinator.openSystemNotificationSettings()
    }

    public init(
        userDefaults: UserDefaults = .standard,
        identityStore: WiFiIdentityStoring = KeychainWiFiIdentityStore(),
        trustStore: TrustedDeviceStore = TrustedDeviceStore(),
        localGrantStore: LocalFolderGrantStore = LocalFolderGrantStore(),
        allowLoopbackClients: Bool = false,
        autoStart: Bool = false,
        autoDismissDelayNanoseconds: UInt64 = 1_500_000_000
    ) {
        self.userDefaults = userDefaults
        self.identityStore = identityStore
        self.trustStore = trustStore
        self.localGrantStore = localGrantStore
        self.allowLoopbackClients = allowLoopbackClients
        self.autoDismissDelayNanoseconds = autoDismissDelayNanoseconds
        if userDefaults.object(forKey: WiFiPreferencesKeys.wifiEnabled) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = userDefaults.bool(forKey: WiFiPreferencesKeys.wifiEnabled)
        }
        self.trustedDevices = trustStore.listTrustedDevices()

        if autoStart && self.isEnabled {
            Task { [weak self] in
                await self?.startServicesIfEnabled()
            }
        }

        self.terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopServices()
            }
        }

        self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled else { return }
                await self.checkConnectionNow()
            }
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        countdownTask?.cancel()
        idleExpirationTask?.cancel()
        reachabilityExpiryTask?.cancel()
        discoveryBrowser.stop()
        serverService?.stop()
    }

    public func setEnabled(_ enabled: Bool) async {
        isEnabled = enabled
        userDefaults.set(enabled, forKey: WiFiPreferencesKeys.wifiEnabled)
        if enabled {
            await startServicesIfEnabled()
        } else {
            stopServices()
        }
    }

    public func startServicesIfEnabled() async {
        guard isEnabled else { return }
        statusErrorMessage = nil
        notificationCoordinator.prepareOnLaunch()

        do {
            if serverService == nil {
                let identity = try identityStore.loadOrCreateIdentity(displayName: hostDisplayName)
                let remoteFs = RemoteFsCoordinator(grantStore: localGrantStore)
                let service = WiFiServerService(
                    identity: identity,
                    displayName: hostDisplayName,
                    trustStore: trustStore,
                    remoteFsCoordinator: remoteFs,
                    allowLoopbackClients: allowLoopbackClients
                )
                service.remoteFsCoordinator.onAndroidGrantsChanged = { [weak self] pairId, grants in
                    Task { @MainActor [weak self] in
                        self?.androidGrantsSyncedPairIds.insert(pairId)
                        self?.androidGrantsByPairId[pairId] = grants
                        self?.onAndroidGrantsUpdated?(pairId)
                        self?.onTrustOrReachabilityChanged?()
                    }
                }
                service.backgroundSessionCoordinator.onSessionUpdated = { [weak self] _, _ in
                    Task { @MainActor [weak self] in
                        self?.scheduleReachabilityExpiryCheck()
                        self?.onTrustOrReachabilityChanged?()
                    }
                }
                service.transferCoordinator.onIncomingOffer = { [weak self] offer in
                    Task { @MainActor [weak self] in
                        self?.enqueueIncomingOffer(offer)
                    }
                }
                service.transferCoordinator.onTransferProgress = { [weak self] snapshot in
                    Task { @MainActor [weak self] in
                        self?.handleTransferProgress(snapshot)
                    }
                }
                service.textBridgeCoordinator.onIncomingMessage = { [weak self] pairId, peerName, dto in
                    Task { @MainActor [weak self] in
                        guard let self, let msgID = UUID(uuidString: dto.messageId) else { return }
                        let ts = Date(timeIntervalSince1970: TimeInterval(dto.createdAtEpochMs) / 1000.0)
                        let isNew = self.textBridgeStore.recordIncomingMessage(
                            id: msgID,
                            pairId: pairId,
                            senderName: peerName,
                            text: dto.text,
                            timestamp: ts
                        )
                        if isNew, self.notifyIncomingText {
                            self.notificationCoordinator.notifyIncomingTextIfAppropriate(
                                senderName: peerName,
                                pairId: pairId,
                                messageId: msgID,
                                isTextBridgeVisible: self.textBridgeStore.isWorkspaceVisible
                            )
                        }
                    }
                }
                notificationCoordinator.onOpenTextBridge = { [weak self] pairId, messageId in
                    self?.textBridgeStore.highlightedMessageID = messageId
                    self?.onOpenTextBridgeFromNotification?(pairId, messageId)
                }
                service.textBridgeCoordinator.onOutgoingDelivered = { [weak self] pairId, messageId in
                    Task { @MainActor [weak self] in
                        self?.textBridgeStore.markOutgoingDelivered(pairId: pairId, messageId: messageId)
                    }
                }
                serverService = service
            }
            guard let service = serverService else { return }
            _ = try await service.start(
                advertiseBonjour: true,
                onApproval: { [weak self] pending in
                    guard let self else { return false }
                    return await self.requestUserApproval(pending)
                },
                onTrustChanged: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.refreshTrustedDevices()
                        self?.onTrustOrReachabilityChanged?()
                    }
                },
                onStateChanged: { [weak self] newState in
                    Task { @MainActor [weak self] in
                        self?.serverState = newState
                        self?.onTrustOrReachabilityChanged?()
                    }
                },
                onPairingEvent: { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handlePairingEvent(event)
                        self?.onTrustOrReachabilityChanged?()
                    }
                },
                onAuthenticatedRequest: { [weak self] _, path, pairId in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let now = Date()
                        self.lastAuthenticatedPairId = pairId
                        self.lastAuthenticatedRequestDate = now
                        if let pairUUID = UUID(uuidString: pairId) {
                            self.lastAuthenticatedDateByPairId[pairUUID] = now
                            if path == "/v1/offers" {
                                self.lastOfferPollDateByPairId[pairUUID] = now
                            }
                            self.scheduleReachabilityExpiryCheck()
                        }
                        self.onTrustOrReachabilityChanged?()
                    }
                }
            )
            discoveryBrowser.start { [weak self] peers in
                Task { @MainActor [weak self] in
                    self?.discoveredDevices = peers
                }
            }
            refreshTrustedDevices()
        } catch {
            serverState = .failed(error.localizedDescription)
            statusErrorMessage = "Unable to start local Wi-Fi pairing service."
        }
    }

    public func stopServices() {
        idleExpirationTask?.cancel()
        idleExpirationTask = nil
        reachabilityExpiryTask?.cancel()
        reachabilityExpiryTask = nil
        stopPairingWindow()
        discoveryBrowser.stop()
        serverService?.stop()
        serverState = .stopped
        lastAuthenticatedDateByPairId.removeAll()
        lastOfferPollDateByPairId.removeAll()
        androidGrantsByPairId.removeAll()
        androidGrantsSyncedPairIds.removeAll()
        activeWiFiTransfers.removeAll()
        pendingIncomingOffer = nil
        queuedIncomingOffers.removeAll()
        speedSamplesByTransfer.removeAll()
        onTrustOrReachabilityChanged?()
    }

    public func hasSyncedAndroidGrants(for pairId: UUID) -> Bool {
        androidGrantsSyncedPairIds.contains(pairId)
    }

    public func lastSeenDate(for pairId: UUID) -> Date? {
        lastAuthenticatedDateByPairId[pairId]
    }

    public func peerConnectionState(for pairId: UUID?) -> WiFiPeerConnectionState {
        guard isEnabled, case .listening = serverState else { return .disconnected }
        guard let pairId, trustedDevices.contains(where: { $0.pairId == pairId }) else {
            return .notPaired
        }
        if let leaseState = serverService?.backgroundSessionCoordinator.state(for: pairId),
           leaseState != .legacy {
            switch leaseState {
            case .connected: return .connected
            case .reconnecting: return .temporarilyUnavailable
            case .offline: return .disconnected
            case .unavailable: return .unavailable
            case .legacy: break
            }
        }
        if activeWiFiTransfers.contains(where: { $0.pairId == pairId }) {
            return .connected
        }
        if let lastAuth = lastAuthenticatedDateByPairId[pairId] {
            let elapsed = Date().timeIntervalSince(lastAuth)
            if elapsed <= 60 {
                return .connected
            }
            if elapsed <= 180 {
                return .temporarilyUnavailable
            }
        }
        return .disconnected
    }

    public func isPeerRecentlyReachable(_ pairId: UUID, within window: TimeInterval = 60) -> Bool {
        guard isEnabled, case .listening = serverState else { return false }
        guard trustedDevices.contains(where: { $0.pairId == pairId }) else { return false }
        if let leaseState = serverService?.backgroundSessionCoordinator.state(for: pairId),
           leaseState != .legacy {
            return leaseState == .connected
        }
        if activeWiFiTransfers.contains(where: { $0.pairId == pairId }) {
            return true
        }
        if let lastAuth = lastAuthenticatedDateByPairId[pairId], Date().timeIntervalSince(lastAuth) <= window {
            return true
        }
        return false
    }

    public var isAnyTrustedPeerConnected: Bool {
        preferredReachablePeer() != nil
    }

    public func preferredReachablePeer(within window: TimeInterval = 60) -> TrustedDeviceSummary? {
        guard isEnabled, case .listening = serverState else { return nil }
        return trustedDevices.first { isPeerRecentlyReachable($0.pairId, within: window) }
    }

    public func checkConnectionNow() async {
        guard isEnabled else {
            statusErrorMessage = "Wi-Fi transfers are turned off in Settings."
            return
        }
        guard !isCheckingConnection else { return }
        isCheckingConnection = true
        statusErrorMessage = nil
        defer {
            isCheckingConnection = false
            lastConnectionCheckDate = Date()
        }

        let needsRestart: Bool = {
            if serverService == nil { return true }
            switch serverState {
            case .stopped, .failed:
                return true
            case .starting, .listening:
                return false
            }
        }()

        trustStore.reloadFromBackendIfNeeded()
        if needsRestart {
            await startServicesIfEnabled()
        } else {
            serverService?.ensureAdvertisementActive()
            discoveryBrowser.stop()
            discoveryBrowser.start { [weak self] peers in
                Task { @MainActor [weak self] in
                    self?.discoveredDevices = peers
                }
            }
            refreshTrustedDevices()
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        onTrustOrReachabilityChanged?()
    }

    private func scheduleReachabilityExpiryCheck(window: TimeInterval = 60) {
        reachabilityExpiryTask?.cancel()
        let hasActiveLease = trustedDevices.contains { device in
            guard let state = serverService?.backgroundSessionCoordinator.state(for: device.pairId) else { return false }
            return state == .connected || state == .reconnecting
        }
        guard !lastAuthenticatedDateByPairId.isEmpty || hasActiveLease else {
            reachabilityExpiryTask = nil
            return
        }
        reachabilityExpiryTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let now = Date()
                let active = self.lastAuthenticatedDateByPairId.filter { now.timeIntervalSince($0.value) <= window }
                if active.count != self.lastAuthenticatedDateByPairId.count {
                    self.lastAuthenticatedDateByPairId = active
                }
                self.onTrustOrReachabilityChanged?()

                let leaseActive = self.trustedDevices.contains { device in
                    guard let state = self.serverService?.backgroundSessionCoordinator.state(for: device.pairId) else { return false }
                    return state == .connected || state == .reconnecting
                }

                if let earliest = active.values.min() {
                    let legacyRemaining = max(0.5, window - now.timeIntervalSince(earliest) + 0.5)
                    let sleepSeconds = leaseActive ? min(15.0, legacyRemaining) : legacyRemaining
                    try? await Task.sleep(nanoseconds: UInt64(sleepSeconds * 1_000_000_000))
                } else if leaseActive {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                } else {
                    self.reachabilityExpiryTask = nil
                    return
                }
            }
        }
    }

    public func isWaitingForPhoneToCheckOffers(for item: WiFiTransferPresentation) -> Bool {
        guard item.direction == .macToPhone, item.state == .pending else { return false }
        let createdAt = offerCreatedAtByTransfer[item.transferId] ?? Date()
        if Date().timeIntervalSince(createdAt) < 4 { return false }
        guard let lastPoll = lastOfferPollDateByPairId[item.pairId] else {
            return true
        }
        return lastPoll < createdAt
    }

    public func dismissRecentWiFiOutcome() {
        recentWiFiOutcome = nil
    }

    public func recordOfferPreparationFailure(peerName: String, message: String) {
        recentWiFiOutcome = WiFiTransferOutcomeNotice(
            transferId: UUID(),
            peerName: peerName,
            fileName: "",
            state: .failed,
            title: "Couldn't Start Transfer",
            message: message,
            isError: true
        )
    }

    public func markPeerPairedNow(_ pairUUID: UUID) {
        lastAuthenticatedDateByPairId[pairUUID] = Date()
        scheduleReachabilityExpiryCheck()
    }

    public func sendFilesToPeer(pairId: UUID, urls: [URL]) async -> Result<WiFiTransferManifestDTO, Error> {
        guard !isPreparingOutgoingOffer else {
            return .failure(NSError(domain: "DroidBridgeWiFi", code: 409, userInfo: [NSLocalizedDescriptionKey: "Another wireless transfer is already being prepared."]))
        }
        recentWiFiOutcome = nil
        guard isEnabled else {
            return .failure(NSError(domain: "DroidBridgeWiFi", code: 503, userInfo: [NSLocalizedDescriptionKey: "Enable Wi-Fi pairing in Settings first."]))
        }
        if case .stopped = serverState {
            await startServicesIfEnabled()
        }
        guard let service = serverService else {
            return .failure(NSError(domain: "DroidBridgeWiFi", code: 503, userInfo: [NSLocalizedDescriptionKey: "Wi-Fi transfer service is unavailable."]))
        }
        guard let peer = trustedDevices.first(where: { $0.pairId == pairId }) else {
            return .failure(NSError(domain: "DroidBridgeWiFi", code: 404, userInfo: [NSLocalizedDescriptionKey: "Selected phone is no longer trusted."]))
        }

        isPreparingOutgoingOffer = true
        defer { isPreparingOutgoingOffer = false }

        do {
            let prepared = try await Task.detached(priority: .userInitiated) {
                try WiFiFileManifestBuilder.prepareOfferFiles(from: urls)
            }.value
            let manifest = try service.transferCoordinator.createOutgoingOffer(
                pairId: pairId,
                peerName: peer.name,
                preparedFiles: prepared
            )
            if let tid = UUID(uuidString: manifest.transferId) {
                offerCreatedAtByTransfer[tid] = Date()
            }
            ensureIdleExpirationMonitorRunning()
            return .success(manifest)
        } catch {
            return .failure(error)
        }
    }

    private func ensureIdleExpirationMonitorRunning() {
        guard idleExpirationTask == nil else { return }
        idleExpirationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.serverService?.transferCoordinator.expireIdleBatchesIfNeeded()
                if self.activeWiFiTransfers.isEmpty {
                    self.idleExpirationTask = nil
                    return
                }
            }
        }
    }

    @discardableResult
    public func resolveIncomingOffer(
        offer: IncomingWiFiTransferOffer,
        accept: Bool,
        destinationDirectory: URL?,
        duplicateStrategy: WiFiDuplicateStrategy = .keepBoth
    ) -> Result<WiFiTransferState, NSError> {
        guard let coordinator = serverService?.transferCoordinator else {
            return .failure(NSError(domain: "DroidBridgeWiFi", code: 503, userInfo: [NSLocalizedDescriptionKey: "Wi-Fi service is not running."]))
        }
        let result = coordinator.resolveIncomingOffer(
            transferId: offer.transferId,
            accept: accept,
            destinationDirectory: destinationDirectory,
            duplicateStrategy: duplicateStrategy
        )
        switch result {
        case .success:
            advanceIncomingOfferQueue(removing: offer.transferId)
        case .failure(let err) where !accept || err.code == 404 || err.code == 409:
            advanceIncomingOfferQueue(removing: offer.transferId)
        case .failure:
            break
        }
        return result
    }

    public func cancelWiFiTransfer(transferId: UUID) {
        _ = serverService?.transferCoordinator.handleCancel(pairId: nil, transferId: transferId.uuidString.lowercased())
    }

    private func enqueueIncomingOffer(_ offer: IncomingWiFiTransferOffer) {
        if pendingIncomingOffer?.transferId == offer.transferId ||
            queuedIncomingOffers.contains(where: { $0.transferId == offer.transferId }) {
            return
        }
        if notifyIncomingFiles {
            notificationCoordinator.notifyIncomingOfferIfInactive(
                phoneName: offer.phoneName,
                fileCount: offer.manifest.files.count,
                transferId: offer.transferId
            )
        }
        if pendingIncomingOffer == nil {
            pendingIncomingOffer = offer
        } else {
            queuedIncomingOffers.append(offer)
        }
    }

    private func advanceIncomingOfferQueue(removing handledId: UUID) {
        queuedIncomingOffers.removeAll { $0.transferId == handledId }
        if pendingIncomingOffer?.transferId == handledId {
            pendingIncomingOffer = queuedIncomingOffers.isEmpty ? nil : queuedIncomingOffers.removeFirst()
        }
    }

    private func handleTransferProgress(_ snapshot: WiFiTransferProgressSnapshot) {
        if snapshot.state.isTerminal {
            activeWiFiTransfers.removeAll { $0.transferId == snapshot.transferId }
            speedSamplesByTransfer.removeValue(forKey: snapshot.transferId)
            advanceIncomingOfferQueue(removing: snapshot.transferId)

            if !recordedTerminalTransfers.contains(snapshot.transferId) {
                recordedTerminalTransfers.insert(snapshot.transferId)
                let peerName = trustedDevices.first(where: { $0.pairId == snapshot.pairId })?.name ?? "Phone"
                let dirLabel = snapshot.direction == .macToPhone ? "Mac → Phone (Wi-Fi)" : "Phone → Mac (Wi-Fi)"
                let displayFile = snapshot.totalFileCount > 1 ? "\(snapshot.currentFileName) (+\(snapshot.totalFileCount - 1) more)" : snapshot.currentFileName

                if snapshot.state == .rejected {
                    recentWiFiOutcome = WiFiTransferOutcomeNotice(
                        transferId: snapshot.transferId,
                        peerName: peerName,
                        fileName: displayFile,
                        state: .rejected,
                        title: "Transfer Declined",
                        message: "\(peerName) declined receiving \(displayFile).",
                        isError: false
                    )
                    let entry = TransferHistoryEntry(
                        fileName: displayFile,
                        isDirectory: snapshot.totalFileCount > 1,
                        directionLabel: dirLabel,
                        deviceName: peerName,
                        byteCount: UInt64(max(0, snapshot.totalBytes)),
                        outcome: .failed("Declined by \(peerName)"),
                        localDestinationPath: nil,
                        canRetrySafely: false
                    )
                    onTransferTerminal?(entry, false, "\(peerName) declined the transfer.", nil)
                    return
                }

                let outcome: TransferHistoryOutcome
                let isFailure: Bool
                let notice: String
                switch snapshot.state {
                case .completed:
                    outcome = .completed
                    isFailure = false
                    let countLabel = snapshot.totalFileCount == 1 ? snapshot.currentFileName : "\(snapshot.totalFileCount) items"
                    notice = "Wi-Fi transfer complete: \(countLabel)"
                    recentWiFiOutcome = WiFiTransferOutcomeNotice(
                        transferId: snapshot.transferId,
                        peerName: peerName,
                        fileName: displayFile,
                        state: .completed,
                        title: "Transfer Complete",
                        message: "Sent/received \(countLabel) cleanly.",
                        isError: false
                    )
                case .cancelled:
                    outcome = .cancelled
                    isFailure = false
                    notice = snapshot.publishedFilesCount > 0
                        ? "Wi-Fi transfer cancelled (\(snapshot.publishedFilesCount) verified file(s) kept)"
                        : "Wi-Fi transfer cancelled"
                    recentWiFiOutcome = WiFiTransferOutcomeNotice(
                        transferId: snapshot.transferId,
                        peerName: peerName,
                        fileName: displayFile,
                        state: .cancelled,
                        title: "Transfer Cancelled",
                        message: notice,
                        isError: false
                    )
                case .expired:
                    outcome = .failed("Transfer timed out waiting for response.")
                    isFailure = true
                    notice = "Timed out waiting for \(peerName) to respond."
                    recentWiFiOutcome = WiFiTransferOutcomeNotice(
                        transferId: snapshot.transferId,
                        peerName: peerName,
                        fileName: displayFile,
                        state: .expired,
                        title: "Transfer Timed Out",
                        message: notice,
                        isError: true
                    )
                case .failed:
                    let msg = snapshot.errorMessage ?? "Connection interrupted during transfer."
                    outcome = .failed(msg)
                    isFailure = true
                    notice = msg
                    recentWiFiOutcome = WiFiTransferOutcomeNotice(
                        transferId: snapshot.transferId,
                        peerName: peerName,
                        fileName: displayFile,
                        state: .failed,
                        title: "Phone Disconnected",
                        message: msg,
                        isError: true
                    )
                default:
                    return
                }

                let entry = TransferHistoryEntry(
                    fileName: displayFile,
                    isDirectory: snapshot.totalFileCount > 1,
                    directionLabel: dirLabel,
                    deviceName: peerName,
                    byteCount: UInt64(max(0, snapshot.bytesTransferred > 0 ? snapshot.bytesTransferred : snapshot.totalBytes)),
                    outcome: outcome,
                    localDestinationPath: snapshot.direction == .phoneToMac ? snapshot.lastPublishedFileURL?.path : nil,
                    canRetrySafely: false
                )
                let refreshDir = snapshot.direction == .phoneToMac ? snapshot.lastPublishedFileURL?.deletingLastPathComponent() : nil
                onTransferTerminal?(entry, isFailure, notice, refreshDir)
            }
            return
        }

        let now = Date()
        var mibPerSec = 0.0
        var etaSeconds: TimeInterval?
        if let prev = speedSamplesByTransfer[snapshot.transferId] {
            let dt = now.timeIntervalSince(prev.timestamp)
            if dt >= 0.25 {
                let dBytes = max(0, snapshot.bytesTransferred - prev.bytes)
                let instantBps = Double(dBytes) / dt
                let ema = prev.emaBytesPerSecond > 0 ? (0.3 * instantBps + 0.7 * prev.emaBytesPerSecond) : instantBps
                speedSamplesByTransfer[snapshot.transferId] = SpeedSample(timestamp: now, bytes: snapshot.bytesTransferred, emaBytesPerSecond: ema)
                mibPerSec = ema / (1024.0 * 1024.0)
            } else {
                mibPerSec = prev.emaBytesPerSecond / (1024.0 * 1024.0)
            }
        } else {
            speedSamplesByTransfer[snapshot.transferId] = SpeedSample(timestamp: now, bytes: snapshot.bytesTransferred, emaBytesPerSecond: 0)
        }
        let remaining = snapshot.totalBytes - snapshot.bytesTransferred
        if mibPerSec > 0.01, remaining > 0 {
            etaSeconds = Double(remaining) / (mibPerSec * 1024.0 * 1024.0)
        }

        let peerName = trustedDevices.first(where: { $0.pairId == snapshot.pairId })?.name ?? "Phone"
        let item = WiFiTransferPresentation(
            transferId: snapshot.transferId,
            pairId: snapshot.pairId,
            peerName: peerName,
            direction: snapshot.direction,
            state: snapshot.state,
            currentFileName: snapshot.currentFileName,
            completedFileCount: snapshot.completedFileCount,
            totalFileCount: snapshot.totalFileCount,
            bytesTransferred: snapshot.bytesTransferred,
            totalBytes: snapshot.totalBytes,
            mebibytesPerSecond: mibPerSec,
            estimatedSecondsRemaining: etaSeconds
        )
        if let idx = activeWiFiTransfers.firstIndex(where: { $0.transferId == snapshot.transferId }) {
            activeWiFiTransfers[idx] = item
        } else {
            activeWiFiTransfers.append(item)
        }
    }

    public func beginPairingWindow() async {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        shouldDismissPairingSheet = false
        statusErrorMessage = nil
        pairingSheetState = .waiting
        if isEnabled, case .stopped = serverState {
            await startServicesIfEnabled()
        }
        guard isEnabled, let service = serverService else {
            statusErrorMessage = "Enable Wi-Fi pairing in Settings first."
            return
        }
        do {
            let payload = try service.createPairingQRPayload()
            activePairingPayload = payload
            let json = try payload.encodedJSONString()
            activePairingQRImage = QRCodeRenderer.makeQRCodeImage(from: json, dimension: 520)
            inviteExpiresAt = Date().addingTimeInterval(WiFiProtocol.inviteTTLSeconds)
            inviteSecondsRemaining = Int(WiFiProtocol.inviteTTLSeconds)
            startCountdownLoop()
        } catch {
            activePairingPayload = nil
            activePairingQRImage = nil
            inviteExpiresAt = nil
            inviteSecondsRemaining = 0
            statusErrorMessage = "Connect this Mac to Wi-Fi before generating a pairing code."
        }
    }

    public func stopPairingWindow() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        shouldDismissPairingSheet = false
        countdownTask?.cancel()
        countdownTask = nil
        inviteExpiresAt = nil
        inviteSecondsRemaining = 0
        activePairingPayload = nil
        activePairingQRImage = nil
        pairingSheetState = .waiting
        statusErrorMessage = nil
        serverService?.pairingCoordinator.invalidateActiveInvitation()
        if pendingApproval != nil || approvalContinuation != nil {
            resolveApproval(accept: false)
        }
    }

    public func resolveApproval(accept: Bool) {
        pendingApproval = nil
        approvalDeadline = nil
        approvalSecondsRemaining = 0
        if let cont = approvalContinuation {
            approvalContinuation = nil
            cont.resume(returning: accept)
        }
        if !accept, case .approval = pairingSheetState {
            pairingSheetState = .waiting
            statusErrorMessage = "Pairing request was declined. Generate a new code when ready."
        }
        refreshTrustedDevices()
    }

    public func refreshTrustedDevices() {
        trustStore.reloadFromBackendIfNeeded()
        if trustStore.isTrustLoadBlockedByAuthorization {
            statusErrorMessage = "Allow Keychain access for DroidBridge to load your paired devices."
        }
        trustedDevices = trustStore.listTrustedDevices()
        let validIDs = Set(trustedDevices.map(\.pairId))
        lastAuthenticatedDateByPairId = lastAuthenticatedDateByPairId.filter { validIDs.contains($0.key) }
        lastOfferPollDateByPairId = lastOfferPollDateByPairId.filter { validIDs.contains($0.key) }
        androidGrantsByPairId = androidGrantsByPairId.filter { validIDs.contains($0.key) }
        var nextMacGrants: [UUID: [LocalFolderGrantRecord]] = [:]
        for peer in trustedDevices {
            nextMacGrants[peer.pairId] = localGrantStore.listGrants(for: peer.pairId)
        }
        macGrantsByPairId = nextMacGrants
    }

    public func revokeDevice(_ device: TrustedDeviceSummary) {
        _ = try? trustStore.revoke(pairId: device.pairId)
        serverService?.remoteFsCoordinator.revokePair(device.pairId)
        serverService?.textBridgeCoordinator.revokePair(device.pairId)
        serverService?.backgroundSessionCoordinator.clearPair(pairId: device.pairId)
        try? localGrantStore.revokeAllGrants(for: device.pairId)
        androidGrantsByPairId.removeValue(forKey: device.pairId)
        androidGrantsSyncedPairIds.remove(device.pairId)
        textBridgeStore.clearMessages(for: device.pairId)
        notificationCoordinator.clearTextNotifications(for: device.pairId)
        refreshTrustedDevices()
    }

    public func revokeAllDevices() {
        for peer in trustedDevices {
            serverService?.remoteFsCoordinator.revokePair(peer.pairId)
            serverService?.textBridgeCoordinator.revokePair(peer.pairId)
            serverService?.backgroundSessionCoordinator.clearPair(pairId: peer.pairId)
            try? localGrantStore.revokeAllGrants(for: peer.pairId)
        }
        try? trustStore.revokeAll()
        androidGrantsByPairId.removeAll()
        androidGrantsSyncedPairIds.removeAll()
        textBridgeStore.clearAll()
        notificationCoordinator.clearTextNotifications(for: nil)
        refreshTrustedDevices()
    }

    @discardableResult
    public func sendTextMessage(_ rawText: String, to pairId: UUID) -> Bool {
        guard isEnabled, case .listening = serverState, let service = serverService else {
            textBridgeStore.lastErrorMessage = "Enable and start Wi-Fi Pairing before sending text."
            return false
        }
        guard trustedDevices.contains(where: { $0.pairId == pairId }) else {
            textBridgeStore.lastErrorMessage = "Selected device is no longer paired."
            return false
        }
        switch service.textBridgeCoordinator.enqueueOutgoing(pairId: pairId, text: rawText) {
        case .failure(let err):
            textBridgeStore.lastErrorMessage = err.localizedDescription
            return false
        case .success(let dto):
            guard let msgID = UUID(uuidString: dto.messageId) else { return false }
            textBridgeStore.enqueueOutgoingMessage(id: msgID, pairId: pairId, validText: dto.text)
            return true
        }
    }

    // MARK: - Phase 3 Folder Grants & Android Relay

    public func macGrants(for pairId: UUID) -> [LocalFolderGrantRecord] {
        macGrantsByPairId[pairId] ?? localGrantStore.listGrants(for: pairId)
    }

    @discardableResult
    public func authorizeMacFolder(pairId: UUID, folderURL: URL, access: FolderGrantAccessLevel = .readOnly) throws -> LocalFolderGrantRecord {
        let record = try localGrantStore.addGrant(pairId: pairId, folderURL: folderURL, access: access, allowDelete: false)
        refreshTrustedDevices()
        return record
    }

    public func setMacGrantAccess(grantId: UUID, pairId: UUID, access: FolderGrantAccessLevel) {
        _ = try? localGrantStore.setAccessLevel(grantId: grantId, pairId: pairId, access: access)
        refreshTrustedDevices()
    }

    public func setMacGrantAllowDelete(grantId: UUID, pairId: UUID, allowDelete: Bool) {
        _ = try? localGrantStore.setAllowDelete(grantId: grantId, pairId: pairId, allowDelete: allowDelete)
        refreshTrustedDevices()
    }

    public func revokeMacGrant(grantId: UUID, pairId: UUID) {
        if let service = serverService {
            _ = try? service.remoteFsCoordinator.revokeMacGrant(grantId: grantId, pairId: pairId)
        } else {
            _ = try? localGrantStore.revokeGrant(grantId: grantId, pairId: pairId)
        }
        refreshTrustedDevices()
    }

    public func androidGrants(for pairId: UUID) -> [RemoteGrantDTO] {
        androidGrantsByPairId[pairId] ?? serverService?.remoteFsCoordinator.listAndroidGrants(pairId: pairId) ?? []
    }

    public func dispatchAndroidRelay(
        pairId: UUID,
        op: AndroidRemoteOp,
        grantId: UUID,
        path: [String] = [],
        query: String? = nil,
        cursor: String? = nil,
        limit: Int? = nil,
        maxSize: Int? = nil,
        overwrite: String? = nil,
        newName: String? = nil,
        expectedModifiedAtEpochMs: Int64? = nil,
        idempotencyKey: String? = nil,
        localUploadURL: URL? = nil,
        maxStreamBytes: Int64? = nil
    ) async -> Result<RelayWaitResult, RemoteFsHTTPError> {
        guard let coordinator = serverService?.remoteFsCoordinator else {
            return .failure(RemoteFsHTTPError(code: .unavailable, message: "Wi-Fi service is not running."))
        }
        return await coordinator.dispatchRelayCommand(
            pairId: pairId,
            op: op,
            grantId: grantId,
            path: path,
            query: query,
            cursor: cursor,
            limit: limit,
            maxSize: maxSize,
            overwrite: overwrite,
            newName: newName,
            expectedModifiedAtEpochMs: expectedModifiedAtEpochMs,
            idempotencyKey: idempotencyKey,
            localUploadURL: localUploadURL,
            maxStreamBytes: maxStreamBytes
        )
    }

    public func copyPairingPayloadJSONToPasteboard() -> Bool {
        guard let payload = activePairingPayload,
              let json = try? payload.encodedJSONString() else {
            return false
        }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(json, forType: .string)
    }

    private func requestUserApproval(_ pending: PendingPairApproval) async -> Bool {
        if approvalContinuation != nil {
            resolveApproval(accept: false)
        }
        autoDismissTask?.cancel()
        autoDismissTask = nil
        shouldDismissPairingSheet = false
        // Consumed invitation/QR must never remain visible during approval.
        inviteExpiresAt = nil
        inviteSecondsRemaining = 0
        activePairingPayload = nil
        activePairingQRImage = nil
        statusErrorMessage = nil

        approvalDeadline = pending.expiresAt
        approvalSecondsRemaining = max(1, Int(ceil(pending.expiresAt.timeIntervalSinceNow)))
        pendingApproval = pending
        pairingSheetState = .approval(pending)
        startCountdownLoop()
        let accepted = await withCheckedContinuation { continuation in
            approvalContinuation = continuation
        }
        pendingApproval = nil
        approvalDeadline = nil
        approvalSecondsRemaining = 0
        return accepted
    }

    private func handlePairingEvent(_ event: WiFiPairingEvent) {
        switch event {
        case .paired(let phoneName, let pairId):
            if let pid = UUID(uuidString: pairId) {
                lastAuthenticatedDateByPairId[pid] = Date()
            }
            autoDismissTask?.cancel()
            countdownTask?.cancel()
            countdownTask = nil
            pendingApproval = nil
            approvalDeadline = nil
            approvalSecondsRemaining = 0
            inviteExpiresAt = nil
            inviteSecondsRemaining = 0
            activePairingPayload = nil
            activePairingQRImage = nil
            statusErrorMessage = nil
            pairingSheetState = .success(phoneName: phoneName)
            refreshTrustedDevices()

            let delay = autoDismissDelayNanoseconds
            autoDismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self else { return }
                if case .success = self.pairingSheetState {
                    self.shouldDismissPairingSheet = true
                }
            }

        case .rejected(let code, _):
            pendingApproval = nil
            approvalDeadline = nil
            approvalSecondsRemaining = 0
            if let cont = approvalContinuation {
                approvalContinuation = nil
                cont.resume(returning: false)
            }
            inviteExpiresAt = nil
            inviteSecondsRemaining = 0
            activePairingPayload = nil
            activePairingQRImage = nil
            pairingSheetState = .waiting
            switch code {
            case .denied:
                statusErrorMessage = "Pairing request was declined. Generate a new code when ready."
            case .expired:
                statusErrorMessage = "Pairing confirmation timed out. Generate a new code to try again."
            default:
                statusErrorMessage = "Pairing could not be completed. Generate a new code to try again."
            }
        }
    }

    private func startCountdownLoop() {
        countdownTask?.cancel()
        countdownTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = Date()
                if let exp = self.inviteExpiresAt {
                    let rem = Int(ceil(exp.timeIntervalSince(now)))
                    if rem <= 0 {
                        self.inviteExpiresAt = nil
                        self.inviteSecondsRemaining = 0
                        self.activePairingPayload = nil
                        self.activePairingQRImage = nil
                        if case .waiting = self.pairingSheetState, self.statusErrorMessage == nil {
                            self.statusErrorMessage = "This pairing code expired. Generate a new code when ready."
                        }
                    } else {
                        self.inviteSecondsRemaining = rem
                    }
                }
                if let deadline = self.approvalDeadline, self.pendingApproval != nil {
                    let rem = max(0, Int(ceil(deadline.timeIntervalSince(now))))
                    self.approvalSecondsRemaining = rem
                }
                if self.inviteExpiresAt == nil && self.pendingApproval == nil {
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}

public enum QRCodeRenderer {
    public static func makeQRCodeImage(from text: String, dimension: CGFloat = 220) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let extent = output.extent.integral
        let scale = max(1, floor(dimension / max(1, max(extent.width, extent.height))))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}

private extension String {
    func nonEmptyOrFallback(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }
}
