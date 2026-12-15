import AppKit
import CoreImage
import DroidBridgeWiFi
import Foundation

public enum WiFiPreferencesKeys {
    public static let wifiEnabled = "droidbridge.wifi.enabled"
}

public enum WiFiPairingSheetState: Equatable, Sendable {
    case waiting
    case approval(PendingPairApproval)
    case success(phoneName: String)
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

    private let userDefaults: UserDefaults
    private let identityStore: WiFiIdentityStoring
    private let trustStore: TrustedDeviceStore
    private let allowLoopbackClients: Bool
    private let autoDismissDelayNanoseconds: UInt64
    private var serverService: WiFiServerService?
    private let discoveryBrowser = WiFiDiscoveryBrowser()

    private var approvalContinuation: CheckedContinuation<Bool, Never>?
    private var countdownTask: Task<Void, Never>?
    private var autoDismissTask: Task<Void, Never>?
    private nonisolated(unsafe) var terminationObserver: (any NSObjectProtocol)?
    private var inviteExpiresAt: Date?
    private var approvalDeadline: Date?

    public var hostDisplayName: String {
        Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrFallback("MacBook") ?? "MacBook"
    }

    public init(
        userDefaults: UserDefaults = .standard,
        identityStore: WiFiIdentityStoring = KeychainWiFiIdentityStore(),
        trustStore: TrustedDeviceStore = TrustedDeviceStore(),
        allowLoopbackClients: Bool = false,
        autoStart: Bool = false,
        autoDismissDelayNanoseconds: UInt64 = 1_500_000_000
    ) {
        self.userDefaults = userDefaults
        self.identityStore = identityStore
        self.trustStore = trustStore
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
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
        countdownTask?.cancel()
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

        do {
            if serverService == nil {
                let identity = try identityStore.loadOrCreateIdentity(displayName: hostDisplayName)
                serverService = WiFiServerService(
                    identity: identity,
                    displayName: hostDisplayName,
                    trustStore: trustStore,
                    allowLoopbackClients: allowLoopbackClients
                )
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
                    }
                },
                onStateChanged: { [weak self] newState in
                    Task { @MainActor [weak self] in
                        self?.serverState = newState
                    }
                },
                onPairingEvent: { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handlePairingEvent(event)
                    }
                },
                onAuthenticatedRequest: { [weak self] _, _, pairId in
                    Task { @MainActor [weak self] in
                        self?.lastAuthenticatedPairId = pairId
                        self?.lastAuthenticatedRequestDate = Date()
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
        stopPairingWindow()
        discoveryBrowser.stop()
        serverService?.stop()
        serverState = .stopped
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
        trustedDevices = trustStore.listTrustedDevices()
    }

    public func revokeDevice(_ device: TrustedDeviceSummary) {
        _ = try? trustStore.revoke(pairId: device.pairId)
        refreshTrustedDevices()
    }

    public func revokeAllDevices() {
        try? trustStore.revokeAll()
        refreshTrustedDevices()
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
        case .paired(let phoneName, _):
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
