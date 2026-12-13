import AppKit
import DroidBridgeTransfer
import Foundation
import SwiftUI

public enum ConnectionStatus: Equatable, Sendable {
    case disconnected
    case searching
    case lockedOrStorageUnavailable(String)
    case connected(DeviceInfo)
    case recoveryRequired(String)
    case error(String)

    public var label: String {
        switch self {
        case .disconnected:
            return "Offline"
        case .searching:
            return "Connecting…"
        case .lockedOrStorageUnavailable:
            return "Unlock Phone"
        case .connected:
            return "Connected"
        case .recoveryRequired:
            return "Recovery Required"
        case .error:
            return "Unavailable"
        }
    }

    public var deviceDisplayName: String {
        switch self {
        case .connected(let info):
            return info.friendlyName.isEmpty ? info.model : info.friendlyName
        case .searching:
            return "Android Phone"
        case .disconnected:
            return "No Phone Connected"
        case .lockedOrStorageUnavailable, .recoveryRequired, .error:
            return "Android Phone"
        }
    }

    public var isReady: Bool {
        if case .connected = self { return true }
        return false
    }
}

public enum AppTransferPhase: Equatable, Sendable {
    case ready
    case transferring
    case cancellationRequested
    case cancelling
    case recoveryRequired
    case cancelled
    case failed(String)
    case disconnected

    public var displayTitle: String {
        switch self {
        case .ready:
            return "Completed"
        case .transferring:
            return "Transferring"
        case .cancellationRequested:
            return "Cancellation Requested"
        case .cancelling:
            return "Cancelling…"
        case .recoveryRequired:
            return "Recovery Required"
        case .cancelled:
            return "Cancelled"
        case .failed:
            return "Transfer Failed"
        case .disconnected:
            return "Disconnected"
        }
    }

    public var isActive: Bool {
        switch self {
        case .transferring, .cancellationRequested, .cancelling:
            return true
        default:
            return false
        }
    }
}

public enum TransferDirection: String, Equatable, Sendable {
    case macToAndroid = "Mac → Phone"
    case androidToMac = "Phone → Mac"
}

public struct ActiveTransferPresentation: Equatable, Sendable {
    public let fileName: String
    public let direction: TransferDirection
    public let peerName: String
    public let bytesTransferred: UInt64
    public let totalBytes: UInt64
    public let fractionCompleted: Double
    public let mebibytesPerSecond: Double
    public let phase: AppTransferPhase
}

@MainActor
public final class AppViewModel: ObservableObject {
    // MARK: - Appearance
    @Published public var appearancePreference: AppearancePreference

    // MARK: - Local Mac Pane
    @Published public var localDirectory: URL
    @Published public var localItems: [LocalFileItem] = []
    @Published public var selectedLocalItemID: URL?
    @Published public var localErrorMessage: String?
    @Published public var isLoadingLocal = false

    // MARK: - Remote Android Pane
    @Published public var connectionStatus: ConnectionStatus = .disconnected
    @Published public var storages: [StorageInfo] = []
    @Published public var selectedStorageID: StorageID?
    @Published public var remoteBreadcrumb: [RemoteItem] = []
    @Published public var remoteItems: [RemoteItem] = []
    @Published public var selectedRemoteItemID: RemoteItemID?
    @Published public var remoteErrorMessage: String?
    @Published public var isLoadingRemote = false

    // MARK: - Transfer & Recovery
    @Published public var transferPresentation: ActiveTransferPresentation?
    @Published public var transferPhase: AppTransferPhase = .ready
    @Published public var lastCompletedNotice: String?

    private let engine: any TransferEngine
    private let userDefaults: UserDefaults
    private var activeSession: (any DeviceSession)?
    private var activeCancellationToken: TransferCancellationToken?
    private var usbMonitor: USBDeviceMonitor?
    private var isConnectingOrRecovering = false

    public init(
        engine: any TransferEngine = USBMTPTransferEngine(),
        initialLocalDirectory: URL = LocalBrowserService.defaultDirectory(),
        startUSBMonitor: Bool = true,
        userDefaults: UserDefaults = .standard
    ) {
        self.engine = engine
        self.userDefaults = userDefaults
        self.localDirectory = initialLocalDirectory.standardizedFileURL.resolvingSymlinksInPath()

        if let storedRaw = userDefaults.string(forKey: AppearancePreference.storageKey),
           let parsed = AppearancePreference(rawValue: storedRaw) {
            self.appearancePreference = parsed
        } else {
            self.appearancePreference = AppearancePreference.defaultValue
        }

        if startUSBMonitor {
            let monitor = USBDeviceMonitor { [weak self] event in
                Task { @MainActor [weak self] in
                    await self?.handleUSBHardwareEvent(event)
                }
            }
            self.usbMonitor = monitor
            monitor.start()
        }
    }

    deinit {
        usbMonitor?.stop()
    }

    public func setAppearancePreference(_ preference: AppearancePreference) {
        appearancePreference = preference
        userDefaults.set(preference.rawValue, forKey: AppearancePreference.storageKey)
        applyAppearanceToWindows()
    }

    public func applyAppearanceToWindows() {
        guard let app = NSApp else { return }
        let target = appearancePreference.nsAppearance
        for window in app.windows {
            window.appearance = target
        }
    }

    public var currentStorage: StorageInfo? {
        storages.first { $0.id == selectedStorageID }
    }

    public var selectedLocalItem: LocalFileItem? {
        guard let id = selectedLocalItemID else { return nil }
        return localItems.first { $0.id == id }
    }

    public var selectedRemoteItem: RemoteItem? {
        guard let id = selectedRemoteItemID else { return nil }
        return remoteItems.first { $0.id == id }
    }

    public var canUpload: Bool {
        connectionStatus.isReady &&
        !transferPhase.isActive &&
        !isLoadingRemote &&
        selectedStorageID != nil &&
        selectedLocalItem?.isDirectory == false
    }

    public var canDownload: Bool {
        connectionStatus.isReady &&
        !transferPhase.isActive &&
        !isLoadingRemote &&
        selectedRemoteItem?.isDirectory == false
    }

    public var canCancel: Bool {
        transferPhase == .transferring
    }

    public var needsRecovery: Bool {
        if case .recoveryRequired = connectionStatus { return true }
        return transferPhase == .recoveryRequired || activeSession?.state == .recoveryRequired
    }

    public func dismissTransferBanner() {
        guard !transferPhase.isActive else { return }
        transferPresentation = nil
        lastCompletedNotice = nil
        if transferPhase == .cancelled || transferPhase == .disconnected {
            transferPhase = .ready
        }
    }

    public func startup() async {
        applyAppearanceToWindows()
        await refreshLocal()
        await connectToDeviceIfAvailable()
    }

    // MARK: - Local Browser Actions

    public func refreshLocal() async {
        isLoadingLocal = true
        localErrorMessage = nil
        let target = localDirectory
        do {
            let items = try await LocalBrowserService.listDirectory(at: target)
            localItems = items
            if let sel = selectedLocalItemID, !items.contains(where: { $0.id == sel }) {
                selectedLocalItemID = nil
            }
        } catch {
            localItems = []
            localErrorMessage = UserFacingErrorMapper.message(for: error)
        }
        isLoadingLocal = false
    }

    public func navigateLocal(to directory: URL) async {
        localDirectory = directory.standardizedFileURL.resolvingSymlinksInPath()
        selectedLocalItemID = nil
        await refreshLocal()
    }

    public func navigateLocalUp() async {
        let parent = localDirectory.deletingLastPathComponent()
        guard parent.path != localDirectory.path else { return }
        await navigateLocal(to: parent)
    }

    public func openLocalItem(_ item: LocalFileItem) async {
        guard item.isDirectory else { return }
        await navigateLocal(to: item.url)
    }

    // MARK: - Device & Remote Browser Actions

    public func handleUSBHardwareEvent(_ event: USBHardwareEvent) async {
        switch event {
        case .attached:
            guard activeSession == nil, !isConnectingOrRecovering else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            await connectToDeviceIfAvailable(maxStorageRetries: 3)
        case .detached:
            guard let session = activeSession else { return }
            // Never probe while a transfer is actively running; the transfer's native I/O handles disconnect.
            guard !transferPhase.isActive else { return }
            do {
                _ = try await session.listStorages()
            } catch {
                await handleSessionFailure(error)
            }
        }
    }

    public func connectToDeviceIfAvailable(maxStorageRetries: Int = 2) async {
        guard !isConnectingOrRecovering, !transferPhase.isActive else { return }
        if activeSession != nil {
            await refreshRemote()
            return
        }

        isConnectingOrRecovering = true
        connectionStatus = .searching
        remoteErrorMessage = nil
        defer { isConnectingOrRecovering = false }

        do {
            let devices = try await engine.discoverDevices()
            guard let target = devices.first else {
                connectionStatus = .disconnected
                storages = []
                selectedStorageID = nil
                remoteBreadcrumb = []
                remoteItems = []
                selectedRemoteItemID = nil
                if transferPhase == .recoveryRequired {
                    transferPhase = .disconnected
                }
                return
            }

            var openedSession: (any DeviceSession)?
            var loadedStorages: [StorageInfo] = []

            for attempt in 1...max(1, maxStorageRetries) {
                let candidate = try await engine.openSession(for: target.id)
                do {
                    let list = try await candidate.listStorages()
                    if !list.isEmpty {
                        openedSession = candidate
                        loadedStorages = list
                        break
                    }
                    await candidate.close()
                } catch {
                    await candidate.close()
                    if attempt == maxStorageRetries {
                        let friendly = "Unlock your phone and select File Transfer to browse storage."
                        connectionStatus = .lockedOrStorageUnavailable(friendly)
                        remoteErrorMessage = friendly
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }

            guard let session = openedSession else {
                let friendly = "Unlock your phone and select File Transfer to browse storage."
                connectionStatus = .lockedOrStorageUnavailable(friendly)
                remoteErrorMessage = friendly
                return
            }

            activeSession = session
            storages = loadedStorages
            selectedStorageID = loadedStorages.first?.id
            remoteBreadcrumb = []
            selectedRemoteItemID = nil
            connectionStatus = .connected(session.deviceInfo)
            if transferPhase == .disconnected || transferPhase == .recoveryRequired {
                transferPhase = .ready
            }
            await refreshRemote()
        } catch {
            await handleSessionFailure(error)
        }
    }

    public func selectStorage(_ id: StorageID) async {
        guard selectedStorageID != id else { return }
        selectedStorageID = id
        remoteBreadcrumb = []
        selectedRemoteItemID = nil
        await refreshRemote()
    }

    public func refreshRemote() async {
        guard !transferPhase.isActive else { return }
        guard let session = activeSession else {
            await connectToDeviceIfAvailable()
            return
        }
        guard let storageID = selectedStorageID else { return }

        isLoadingRemote = true
        remoteErrorMessage = nil
        defer { isLoadingRemote = false }

        do {
            let parentID = remoteBreadcrumb.last?.id
            let fetched = try await session.listItems(in: storageID, parent: parentID)
            remoteItems = fetched.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            if let sel = selectedRemoteItemID, !remoteItems.contains(where: { $0.id == sel }) {
                selectedRemoteItemID = nil
            }
            if case .connected = connectionStatus {
                // Keep connected status.
            } else {
                connectionStatus = .connected(session.deviceInfo)
            }
        } catch {
            await handleSessionFailure(error)
        }
    }

    public func openRemoteItem(_ item: RemoteItem) async {
        guard item.isDirectory, !transferPhase.isActive else { return }
        remoteBreadcrumb.append(item)
        selectedRemoteItemID = nil
        await refreshRemote()
    }

    public func navigateRemoteUp() async {
        guard !remoteBreadcrumb.isEmpty, !transferPhase.isActive else { return }
        remoteBreadcrumb.removeLast()
        selectedRemoteItemID = nil
        await refreshRemote()
    }

    public func navigateRemoteToRoot() async {
        guard !transferPhase.isActive else { return }
        remoteBreadcrumb.removeAll()
        selectedRemoteItemID = nil
        await refreshRemote()
    }

    // MARK: - Transfers & Cancellation

    public func uploadSelectedLocalFile() async {
        guard canUpload,
              let localItem = selectedLocalItem,
              let session = activeSession,
              let storageID = selectedStorageID else { return }

        let peerName = connectionStatus.deviceDisplayName
        let token = TransferCancellationToken()
        activeCancellationToken = token
        transferPhase = .transferring
        lastCompletedNotice = nil
        remoteErrorMessage = nil
        transferPresentation = ActiveTransferPresentation(
            fileName: localItem.name,
            direction: .macToAndroid,
            peerName: peerName,
            bytesTransferred: 0,
            totalBytes: localItem.size,
            fractionCompleted: 0,
            mebibytesPerSecond: 0,
            phase: .transferring
        )

        let parentID = remoteBreadcrumb.last?.id
        do {
            let uploaded = try await session.uploadFile(
                from: localItem.url,
                toStorage: storageID,
                parent: parentID,
                remoteName: localItem.name,
                collisionPolicy: .fail,
                cancellation: token
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.applyProgress(progress, fileName: localItem.name, direction: .macToAndroid, peerName: peerName)
                }
            }
            activeCancellationToken = nil
            transferPhase = .ready
            transferPresentation = nil
            lastCompletedNotice = "Sent \(uploaded.name) to \(peerName)"
            await refreshRemote()
        } catch {
            activeCancellationToken = nil
            await handleTransferFailure(error, fileName: localItem.name, direction: .macToAndroid, peerName: peerName)
        }
    }

    public func downloadSelectedRemoteFile() async {
        guard canDownload,
              let remoteItem = selectedRemoteItem,
              let session = activeSession else { return }

        let peerName = connectionStatus.deviceDisplayName
        let token = TransferCancellationToken()
        activeCancellationToken = token
        transferPhase = .transferring
        lastCompletedNotice = nil
        remoteErrorMessage = nil
        transferPresentation = ActiveTransferPresentation(
            fileName: remoteItem.name,
            direction: .androidToMac,
            peerName: peerName,
            bytesTransferred: 0,
            totalBytes: remoteItem.size,
            fractionCompleted: 0,
            mebibytesPerSecond: 0,
            phase: .transferring
        )

        let destinationURL = localDirectory.appendingPathComponent(remoteItem.name)
        do {
            let savedURL = try await session.downloadFile(
                itemID: remoteItem.id,
                to: destinationURL,
                collisionPolicy: .fail,
                cancellation: token
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.applyProgress(progress, fileName: remoteItem.name, direction: .androidToMac, peerName: peerName)
                }
            }
            activeCancellationToken = nil
            transferPhase = .ready
            transferPresentation = nil
            lastCompletedNotice = "Saved \(savedURL.lastPathComponent) to Mac"
            await refreshLocal()
        } catch {
            activeCancellationToken = nil
            await handleTransferFailure(error, fileName: remoteItem.name, direction: .androidToMac, peerName: peerName)
        }
    }

    public func cancelActiveTransfer() {
        guard let token = activeCancellationToken, transferPhase == .transferring else { return }
        transferPhase = .cancellationRequested
        if let current = transferPresentation {
            transferPresentation = ActiveTransferPresentation(
                fileName: current.fileName,
                direction: current.direction,
                peerName: current.peerName,
                bytesTransferred: current.bytesTransferred,
                totalBytes: current.totalBytes,
                fractionCompleted: current.fractionCompleted,
                mebibytesPerSecond: current.mebibytesPerSecond,
                phase: .cancellationRequested
            )
        }
        token.cancel()
        transferPhase = .cancelling
        if let current = transferPresentation {
            transferPresentation = ActiveTransferPresentation(
                fileName: current.fileName,
                direction: current.direction,
                peerName: current.peerName,
                bytesTransferred: current.bytesTransferred,
                totalBytes: current.totalBytes,
                fractionCompleted: current.fractionCompleted,
                mebibytesPerSecond: current.mebibytesPerSecond,
                phase: .cancelling
            )
        }
    }

    public func recoverSession() async {
        guard !isConnectingOrRecovering, !transferPhase.isActive else { return }
        isConnectingOrRecovering = true
        connectionStatus = .searching
        remoteErrorMessage = nil

        let previous = activeSession
        activeSession = nil

        do {
            let recovered: any DeviceSession
            if let usbEngine = engine as? USBMTPTransferEngine, let previous {
                recovered = try await usbEngine.recoverSession(closing: previous, settlementDelaySeconds: 1.0)
            } else {
                if let previous {
                    await previous.close()
                }
                let devs = try await engine.discoverDevices()
                guard let first = devs.first else {
                    throw TransferError.deviceUnavailable("No device")
                }
                recovered = try await engine.openSession(for: first.id)
            }

            let list = try await recovered.listStorages()
            activeSession = recovered
            storages = list
            selectedStorageID = list.first?.id
            remoteBreadcrumb = []
            selectedRemoteItemID = nil
            connectionStatus = .connected(recovered.deviceInfo)
            transferPhase = .ready
            transferPresentation = nil
            isConnectingOrRecovering = false
            await refreshRemote()
        } catch {
            isConnectingOrRecovering = false
            await handleSessionFailure(error)
        }
    }

    // MARK: - Helpers

    private func applyProgress(
        _ progress: TransferProgress,
        fileName: String,
        direction: TransferDirection,
        peerName: String
    ) {
        let mappedPhase: AppTransferPhase
        switch progress.state {
        case .pending, .inProgress:
            mappedPhase = (transferPhase == .cancellationRequested || transferPhase == .cancelling)
                ? .cancelling
                : .transferring
        case .cancellationRequested:
            mappedPhase = .cancellationRequested
        case .cancelling:
            mappedPhase = .cancelling
        case .recoveryRequired:
            mappedPhase = .recoveryRequired
        case .completed:
            mappedPhase = .ready
        case .cancelled:
            mappedPhase = .cancelled
        case .failed:
            mappedPhase = .failed("Transfer failed")
        }

        if mappedPhase != .ready || progress.state == .completed {
            transferPhase = mappedPhase
        }
        transferPresentation = ActiveTransferPresentation(
            fileName: fileName,
            direction: direction,
            peerName: peerName,
            bytesTransferred: progress.bytesTransferred,
            totalBytes: progress.totalBytes,
            fractionCompleted: progress.fractionCompleted,
            mebibytesPerSecond: progress.mebibytesPerSecond,
            phase: mappedPhase
        )
    }

    private func handleTransferFailure(
        _ error: Error,
        fileName: String,
        direction: TransferDirection,
        peerName: String
    ) async {
        if let transferErr = error as? TransferError {
            switch transferErr {
            case .cancelled:
                let sessionNeedsRecovery = activeSession?.state == .recoveryRequired
                if sessionNeedsRecovery {
                    transferPhase = .recoveryRequired
                    connectionStatus = .recoveryRequired("Connection reset needed after cancelling download.")
                } else {
                    transferPhase = .cancelled
                }
                if let cur = transferPresentation {
                    transferPresentation = ActiveTransferPresentation(
                        fileName: fileName,
                        direction: direction,
                        peerName: peerName,
                        bytesTransferred: cur.bytesTransferred,
                        totalBytes: cur.totalBytes,
                        fractionCompleted: cur.fractionCompleted,
                        mebibytesPerSecond: cur.mebibytesPerSecond,
                        phase: transferPhase
                    )
                }
                if !sessionNeedsRecovery {
                    await refreshRemote()
                }
                return
            case .deviceDisconnected, .deviceUnavailable:
                transferPhase = .disconnected
                if let cur = transferPresentation {
                    transferPresentation = ActiveTransferPresentation(
                        fileName: fileName,
                        direction: direction,
                        peerName: peerName,
                        bytesTransferred: cur.bytesTransferred,
                        totalBytes: cur.totalBytes,
                        fractionCompleted: cur.fractionCompleted,
                        mebibytesPerSecond: cur.mebibytesPerSecond,
                        phase: .disconnected
                    )
                }
                await handleSessionFailure(transferErr)
                return
            case .sessionRecoveryRequired:
                let friendly = UserFacingErrorMapper.message(for: transferErr)
                transferPhase = .recoveryRequired
                connectionStatus = .recoveryRequired(friendly)
                return
            default:
                break
            }
        }

        let friendly = UserFacingErrorMapper.message(for: error)
        transferPhase = .failed(friendly)
        remoteErrorMessage = friendly
        if let cur = transferPresentation {
            transferPresentation = ActiveTransferPresentation(
                fileName: fileName,
                direction: direction,
                peerName: peerName,
                bytesTransferred: cur.bytesTransferred,
                totalBytes: cur.totalBytes,
                fractionCompleted: cur.fractionCompleted,
                mebibytesPerSecond: cur.mebibytesPerSecond,
                phase: .failed(friendly)
            )
        }
    }

    private func handleSessionFailure(_ error: Error) async {
        let friendly = UserFacingErrorMapper.message(for: error)
        if let err = error as? TransferError {
            switch err {
            case .deviceDisconnected, .deviceUnavailable:
                if let session = activeSession {
                    await session.close()
                }
                activeSession = nil
                storages = []
                selectedStorageID = nil
                remoteBreadcrumb = []
                remoteItems = []
                selectedRemoteItemID = nil
                connectionStatus = .disconnected
                remoteErrorMessage = friendly
                return
            case .sessionRecoveryRequired:
                connectionStatus = .recoveryRequired(friendly)
                remoteErrorMessage = friendly
                return
            default:
                break
            }
        }
        connectionStatus = .error(friendly)
        remoteErrorMessage = friendly
    }
}
