import AppKit
import DroidBridgeTransfer
import DroidBridgeWiFi
import Foundation
import SwiftUI

public enum ActiveTransferTransport: Equatable, Sendable {
    case usb
    case wifi(UUID?)
}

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
    case awaitingConflictResolution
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
        case .awaitingConflictResolution:
            return "Waiting for your choice"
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
        case .awaitingConflictResolution, .transferring, .cancellationRequested, .cancelling:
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
public final class AppViewModel: ObservableObject, RemoteFinderPromiseDelegate {
    // MARK: - Appearance & Preferences
    @Published public var appearancePreference: AppearancePreference
    @Published public private(set) var defaultLocalDirectoryURL: URL

    // MARK: - Focus & Locations
    @Published public var focusedPane: FocusedPane = .mac
    @Published public private(set) var favoriteLocations: [MacQuickLocation] = []
    @Published public private(set) var mountedVolumeLocations: [MacQuickLocation] = []

    // MARK: - Local Mac Pane
    @Published public private(set) var localHistory: NavigationHistory<URL>
    @Published public var localDirectory: URL
    @Published public var localItems: [LocalFileItem] = []
    @Published public var localSelection = PaneSelectionModel<URL>()
    @Published public var localErrorMessage: String?
    @Published public var isLocalPermissionDenied = false
    @Published public var isLoadingLocal = false

    // MARK: - Remote Android Pane
    @Published public var connectionStatus: ConnectionStatus = .disconnected {
        didSet {
            evaluateAutomaticTransportSelection()
        }
    }
    @Published public var storages: [StorageInfo] = []
    @Published public var selectedStorageID: StorageID?
    @Published public private(set) var remoteHistory: NavigationHistory<RemoteLocation>?
    @Published public var remoteBreadcrumb: [RemoteItem] = []
    @Published public var remoteItems: [RemoteItem] = []
    @Published public var remoteSelection = PaneSelectionModel<RemoteItemID>()
    @Published public var remoteErrorMessage: String?
    @Published public var isLoadingRemote = false

    // MARK: - View Modes, Search, Filter & Sort
    @Published public var localViewMode: PaneViewMode
    @Published public var remoteViewMode: PaneViewMode
    @Published public var gridTileSize: Double
    @Published public var localSearchQuery: String = ""
    @Published public var localFilter: FileTypeFilter = .all
    @Published public var localSort: PaneSortOption = PaneSortOption()
    @Published public var remoteSearchQuery: String = ""
    @Published public var remoteFilter: FileTypeFilter = .all
    @Published public var remoteSort: PaneSortOption = PaneSortOption()

    // MARK: - Transfer & Recovery
    @Published public var selectedTransport: ActiveTransferTransport = .usb
    @Published public var transferPresentation: ActiveTransferPresentation?
    @Published public var transferPhase: AppTransferPhase = .ready
    @Published public var lastCompletedNotice: String?

    // MARK: - File Management Dialogs & Clipboard
    public enum ActiveFileActionDialog: Equatable, Identifiable {
        case newFolder(pane: FocusedPane)
        case renameLocal(item: LocalFileItem)
        case renameRemote(item: RemoteItem)
        case confirmDeleteLocal(items: [LocalFileItem])
        case confirmDeleteRemote(items: [RemoteItem])
        case fileInfo(metadata: PreviewMetadata)

        public var id: String {
            switch self {
            case .newFolder(let pane): return "newFolder:\(pane)"
            case .renameLocal(let item): return "renameLocal:\(item.id.path)"
            case .renameRemote(let item): return "renameRemote:\(item.id.rawValue)"
            case .confirmDeleteLocal(let items): return "delLocal:\(items.count)"
            case .confirmDeleteRemote(let items): return "delRemote:\(items.count)"
            case .fileInfo(let meta): return "info:\(meta.sourceDescription):\(meta.name)"
            }
        }
    }

    @Published public var activeFileDialog: ActiveFileActionDialog?
    @Published public var fileDialogError: String?
    @Published public private(set) var clipboardRevision: Int = 0
    @Published public var pendingConflictPrompt: TransferConflictInfo?

    public let thumbnailService: ThumbnailService
    public let quickLook: QuickLookCoordinator
    public let clipboardManager: AppClipboardManager
    public let transferQueue: TransferQueueCoordinator
    public let wifiManager: WiFiManager
    public lazy var finderPromiseCoordinator: RemoteFinderPromiseCoordinator = RemoteFinderPromiseCoordinator(handler: self)
    public private(set) var activeSessionToken: UUID?
    public var conflictResolutionOverride: (@MainActor (TransferConflictInfo) async -> TransferConflictResolution)?

    private let engine: any TransferEngine
    private let userDefaults: UserDefaults
    private let homeDirectory: URL
    private let dropDeduplicator = DropDeduplicator()
    private var activeSession: (any DeviceSession)?
    private var usbSession: (any DeviceSession)?
    private var wifiRemoteSession: WiFiRemoteDeviceSession?
    private var isSyncingWiFiRemoteSession = false
    private var pendingWiFiRemoteSessionResync = false
    private var activeCancellationToken: TransferCancellationToken?
    private var conflictContinuation: CheckedContinuation<TransferConflictResolution, Never>?
    private var usbMonitor: USBDeviceMonitor?
    private var isConnectingOrRecovering = false
    private var localNavigationGeneration: UInt64 = 0
    private var remoteNavigationGeneration: UInt64 = 0
    private nonisolated(unsafe) var appActivationObserver: (any NSObjectProtocol)?
    @Published public private(set) var userManuallySelectedTransport = false

    public init(
        engine: any TransferEngine = USBMTPTransferEngine(),
        initialLocalDirectory: URL? = nil,
        startUSBMonitor: Bool = true,
        userDefaults: UserDefaults = .standard,
        thumbnailService: ThumbnailService? = nil,
        quickLook: QuickLookCoordinator? = nil,
        clipboardManager: AppClipboardManager? = nil,
        transferQueue: TransferQueueCoordinator? = nil,
        wifiManager: WiFiManager? = nil,
        startWiFiService: Bool? = nil
    ) {
        self.engine = engine
        self.userDefaults = userDefaults
        let homeDir = LocalBrowserService.defaultDirectory()
        self.homeDirectory = homeDir
        self.thumbnailService = thumbnailService ?? ThumbnailService()
        self.quickLook = quickLook ?? QuickLookCoordinator()
        self.clipboardManager = clipboardManager ?? AppClipboardManager()
        self.transferQueue = transferQueue ?? TransferQueueCoordinator()
        self.wifiManager = wifiManager ?? WiFiManager(
            userDefaults: userDefaults,
            autoStart: startWiFiService ?? startUSBMonitor
        )

        let configuredDefault: URL
        if let savedPath = userDefaults.string(forKey: BrowserPreferencesKeys.defaultLocalDirectoryPath) {
            let candidate = URL(fileURLWithPath: savedPath).standardizedFileURL.resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir),
               isDir.boolValue,
               FileManager.default.isReadableFile(atPath: candidate.path) {
                configuredDefault = candidate
            } else {
                configuredDefault = homeDir
            }
        } else {
            configuredDefault = homeDir
        }
        self.defaultLocalDirectoryURL = configuredDefault

        let canonicalInitial = (initialLocalDirectory ?? configuredDefault)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        self.localDirectory = canonicalInitial
        self.localHistory = NavigationHistory(initial: canonicalInitial)
        self.favoriteLocations = LocalBrowserService.favoriteLocations()
        self.mountedVolumeLocations = LocalBrowserService.mountedVolumeLocations()

        if let macModeRaw = userDefaults.string(forKey: BrowserPreferencesKeys.macViewMode),
           let macMode = PaneViewMode(rawValue: macModeRaw) {
            self.localViewMode = macMode
        } else {
            self.localViewMode = .list
        }

        if let androidModeRaw = userDefaults.string(forKey: BrowserPreferencesKeys.androidViewMode),
           let androidMode = PaneViewMode(rawValue: androidModeRaw) {
            self.remoteViewMode = androidMode
        } else {
            self.remoteViewMode = .list
        }

        let storedTile = userDefaults.double(forKey: BrowserPreferencesKeys.gridTileSize)
        self.gridTileSize = (96...160).contains(storedTile) ? storedTile : 118

        if let storedRaw = userDefaults.string(forKey: AppearancePreference.storageKey),
           let parsed = AppearancePreference(rawValue: storedRaw) {
            self.appearancePreference = parsed
        } else {
            self.appearancePreference = AppearancePreference.defaultValue
        }

        self.quickLook.attachArrowNavigationHandler { [weak self] keyCode in
            guard let self, self.focusedPane == .android else { return false }
            if keyCode == 123 || keyCode == 126 {
                Task { @MainActor [weak self] in
                    self?.stepRemotePreview(delta: -1)
                }
                return true
            }
            if keyCode == 124 || keyCode == 125 {
                Task { @MainActor [weak self] in
                    self?.stepRemotePreview(delta: 1)
                }
                return true
            }
            return false
        }

        self.wifiManager.onTransferTerminal = { [weak self] entry, isFailure, summaryMessage, refreshDir in
            guard let self else { return }
            self.transferQueue.recordExternalTransferHistory(entry)
            self.lastCompletedNotice = summaryMessage
            if !self.transferPhase.isActive {
                self.transferPhase = isFailure ? .failed(summaryMessage) : .ready
            }
            if let refreshDir,
               refreshDir.standardizedFileURL.resolvingSymlinksInPath() == self.localDirectory.standardizedFileURL.resolvingSymlinksInPath() {
                Task { @MainActor [weak self] in
                    await self?.refreshLocal()
                }
            }
        }

        self.wifiManager.onTrustOrReachabilityChanged = { [weak self] in
            self?.evaluateAutomaticTransportSelection()
        }

        self.wifiManager.onAndroidGrantsUpdated = { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.syncWiFiRemoteSessionIfNeeded()
            }
        }

        self.appActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clipboardRevision &+= 1
            }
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
        evaluateAutomaticTransportSelection()
    }

    deinit {
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
        }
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

    public func setLocalViewMode(_ mode: PaneViewMode) {
        localViewMode = mode
        userDefaults.set(mode.rawValue, forKey: BrowserPreferencesKeys.macViewMode)
    }

    public func setRemoteViewMode(_ mode: PaneViewMode) {
        remoteViewMode = mode
        userDefaults.set(mode.rawValue, forKey: BrowserPreferencesKeys.androidViewMode)
    }

    public func setGridTileSize(_ size: Double) {
        let clamped = min(160, max(96, size))
        gridTileSize = clamped
        userDefaults.set(clamped, forKey: BrowserPreferencesKeys.gridTileSize)
    }

    public func setDefaultLocalDirectory(_ url: URL) {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDir),
              isDir.boolValue else {
            return
        }
        defaultLocalDirectoryURL = canonical
        userDefaults.set(canonical.path, forKey: BrowserPreferencesKeys.defaultLocalDirectoryPath)
    }

    public func resetDefaultLocalDirectoryToHome() {
        defaultLocalDirectoryURL = homeDirectory
        userDefaults.removeObject(forKey: BrowserPreferencesKeys.defaultLocalDirectoryPath)
    }

    public func cacheUsageBytes() -> UInt64 {
        thumbnailService.cache.currentDiskUsageBytes() + quickLook.tempStore.currentDiskUsageBytes()
    }

    public func cacheUsageSummary() -> String {
        let thumbBytes = thumbnailService.cache.currentDiskUsageBytes()
        let previewBytes = quickLook.tempStore.currentDiskUsageBytes()
        let total = thumbBytes + previewBytes
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: total), countStyle: .file)
    }

    public func clearThumbnailAndPreviewCaches() {
        thumbnailService.cache.clearAll()
        thumbnailService.invalidateLocal()
        thumbnailService.invalidateRemote()
        quickLook.tempStore.cleanupAll()
        lastCompletedNotice = "Cleared thumbnail and preview caches"
    }

    public var applicationVersionSummary: String {
        let shortVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
        let buildNumber = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        return "\(shortVersion) (\(buildNumber))"
    }

    public var displayedLocalItems: [LocalFileItem] {
        BrowserFiltering.applyLocal(
            items: localItems,
            searchQuery: localSearchQuery,
            filter: localFilter,
            sort: localSort
        )
    }

    public var displayedRemoteItems: [RemoteItem] {
        BrowserFiltering.applyRemote(
            items: remoteItems,
            searchQuery: remoteSearchQuery,
            filter: remoteFilter,
            sort: remoteSort
        )
    }

    public var canPreviewFocusedSelection: Bool {
        switch focusedPane {
        case .mac:
            return selectedLocalItem != nil
        case .android:
            return isRemoteBrowserReady && selectedRemoteItem != nil
        }
    }

    // MARK: - Computed Navigation & Selection Properties

    public var currentStorage: StorageInfo? {
        storages.first { $0.id == selectedStorageID }
    }

    public var activeDeviceID: DeviceID? {
        activeSession?.deviceInfo.id
    }

    public var selectedLocalItemID: URL? {
        get {
            if let anchor = localSelection.anchorID, localSelection.selectedIDs.contains(anchor) {
                return anchor
            }
            return localItems.first(where: { localSelection.selectedIDs.contains($0.id) })?.id
        }
        set {
            if let id = newValue {
                localSelection.selectSingle(id.standardizedFileURL.resolvingSymlinksInPath())
            } else {
                localSelection.clear()
            }
        }
    }

    public var selectedRemoteItemID: RemoteItemID? {
        get {
            if let anchor = remoteSelection.anchorID, remoteSelection.selectedIDs.contains(anchor) {
                return anchor
            }
            return remoteItems.first(where: { remoteSelection.selectedIDs.contains($0.id) })?.id
        }
        set {
            if let id = newValue {
                remoteSelection.selectSingle(id)
            } else {
                remoteSelection.clear()
            }
        }
    }

    public var selectedLocalItems: [LocalFileItem] {
        localItems.filter { localSelection.selectedIDs.contains($0.id) }
    }

    public var selectedRemoteItems: [RemoteItem] {
        remoteItems.filter { remoteSelection.selectedIDs.contains($0.id) }
    }

    public var selectedLocalItem: LocalFileItem? {
        selectedLocalItems.first
    }

    public var selectedRemoteItem: RemoteItem? {
        selectedRemoteItems.first
    }

    public var canGoLocalBack: Bool {
        localHistory.canGoBack
    }

    public var canGoLocalForward: Bool {
        localHistory.canGoForward
    }

    public var canGoLocalUp: Bool {
        localDirectory.path != "/"
    }

    public var localBreadcrumbs: [LocalBreadcrumbSegment] {
        LocalBrowserService.breadcrumbSegments(for: localDirectory, homeDirectory: homeDirectory)
    }

    public var canGoRemoteBack: Bool {
        (remoteHistory?.canGoBack ?? false) && isRemoteBrowserReady && !transferPhase.isActive
    }

    public var canGoRemoteForward: Bool {
        (remoteHistory?.canGoForward ?? false) && isRemoteBrowserReady && !transferPhase.isActive
    }

    public var canGoRemoteUp: Bool {
        (remoteHistory?.current.canGoUp ?? false) && isRemoteBrowserReady && !transferPhase.isActive
    }

    public var canGoRemoteHome: Bool {
        isRemoteBrowserReady && selectedStorageID != nil && !transferPhase.isActive
    }

    public var remoteBreadcrumbs: [RemoteBreadcrumbSegment] {
        guard let storage = currentStorage else { return [] }
        var segments = [RemoteBreadcrumbSegment(index: -1, title: storage.name)]
        for (idx, item) in remoteBreadcrumb.enumerated() {
            segments.append(RemoteBreadcrumbSegment(index: idx, title: item.name))
        }
        return segments
    }

    public var isUsingWiFiTransport: Bool {
        if case .wifi = selectedTransport { return true }
        return false
    }

    public var isWiFiBrowsingActive: Bool {
        isUsingWiFiTransport && wifiRemoteSession != nil
    }

    public var isRemoteBrowserReady: Bool {
        isUsingWiFiTransport ? (wifiRemoteSession != nil) : connectionStatus.isReady
    }

    public var isUSBConnected: Bool {
        connectionStatus.isReady
    }

    public var isWiFiConnected: Bool {
        wifiManager.isAnyTrustedPeerConnected
    }

    public var activeWiFiTargetPairID: UUID? {
        if case .wifi(let explicitId) = selectedTransport,
           let explicitId,
           wifiManager.trustedDevices.contains(where: { $0.pairId == explicitId }) {
            return explicitId
        }
        return wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId
    }

    public var resolvedWiFiTargetPairID: UUID? {
        guard case .wifi(let explicitId) = selectedTransport else { return nil }
        if let explicitId, wifiManager.trustedDevices.contains(where: { $0.pairId == explicitId }) {
            return explicitId
        }
        return wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId
    }

    public var canAcceptWiFiDropOrPaste: Bool {
        wifiManager.isEnabled &&
        !wifiManager.isPreparingOutgoingOffer &&
        resolvedWiFiTargetPairID != nil
    }

    public var canSendLocalToActiveTarget: Bool {
        if case .wifi = selectedTransport {
            return canAcceptWiFiDropOrPaste
        }
        return connectionStatus.isReady &&
            !needsRecovery &&
            transferPhase != .cancelling &&
            transferPhase != .cancellationRequested &&
            !isLoadingRemote &&
            selectedStorageID != nil
    }

    public var isAnyTransferActive: Bool {
        transferPhase.isActive ||
        transferQueue.isTransferringOrQueued ||
        !wifiManager.activeWiFiTransfers.isEmpty
    }

    public func selectTransport(_ transport: ActiveTransferTransport, byUser: Bool = true) {
        if byUser {
            userManuallySelectedTransport = true
        }
        switch transport {
        case .usb:
            selectedTransport = .usb
            activeSession = usbSession
            if let usbSession {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let list = try? await usbSession.listStorages() {
                        self.applyConnectedSession(usbSession, storages: list, updateUSBStatus: false)
                        await self.refreshRemote()
                    }
                }
            } else {
                storages = []
                selectedStorageID = nil
                remoteHistory = nil
                remoteBreadcrumb = []
                remoteItems = []
                remoteSelection.clear()
            }
        case .wifi(let explicitId):
            let resolved = explicitId ?? wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId
            selectedTransport = .wifi(resolved)
            Task { @MainActor [weak self] in
                await self?.syncWiFiRemoteSessionIfNeeded()
            }
        }
    }

    public func evaluateAutomaticTransportSelection() {
        // Never disrupt an ongoing USB or Wi-Fi transfer.
        guard !isAnyTransferActive else { return }

        let previousTransport = selectedTransport

        // If a selected Wi-Fi peer was revoked (or nil before pairing), resolve safely.
        if case .wifi(let explicitId) = selectedTransport {
            if let explicitId {
                if !wifiManager.trustedDevices.contains(where: { $0.pairId == explicitId }) {
                    let fallback = wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId
                    selectedTransport = .wifi(fallback)
                }
            } else if let fallback = wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId {
                selectedTransport = .wifi(fallback)
            }
        }

        if !userManuallySelectedTransport {
            if connectionStatus.isReady {
                if selectedTransport != .usb {
                    selectedTransport = .usb
                }
            } else if let reachable = wifiManager.preferredReachablePeer() {
                if selectedTransport != .wifi(reachable.pairId) {
                    selectedTransport = .wifi(reachable.pairId)
                }
            } else if selectedTransport != .usb {
                selectedTransport = .usb
            }
        }

        if selectedTransport != previousTransport {
            if case .wifi = selectedTransport {
                Task { @MainActor [weak self] in
                    await self?.syncWiFiRemoteSessionIfNeeded()
                }
            } else if let usbSession {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let list = try? await usbSession.listStorages() {
                        self.applyConnectedSession(usbSession, storages: list, updateUSBStatus: false)
                        await self.refreshRemote()
                    }
                }
            }
        }
    }

    public var canUpload: Bool {
        canSendLocalToActiveTarget && !selectedLocalItems.isEmpty
    }

    public var canDownload: Bool {
        isRemoteBrowserReady &&
        !needsRecovery &&
        transferPhase != .cancelling &&
        transferPhase != .cancellationRequested &&
        !isLoadingRemote &&
        !selectedRemoteItems.isEmpty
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
        } else if case .failed = transferPhase {
            transferPhase = .ready
        }
    }

    public func startup() async {
        applyAppearanceToWindows()
        refreshLocations()
        await refreshLocal()
        await connectToDeviceIfAvailable()
    }

    // MARK: - Selection & Focus

    public func refreshLocations() {
        favoriteLocations = LocalBrowserService.favoriteLocations()
        mountedVolumeLocations = LocalBrowserService.mountedVolumeLocations()
    }

    public func handleLocalRowClick(_ item: LocalFileItem, commandPressed: Bool, shiftPressed: Bool) {
        if let win = NSApp?.keyWindow, win.firstResponder is NSText {
            win.makeFirstResponder(nil)
        }
        focusedPane = .mac
        localSelection.handleClick(
            on: item.id,
            in: displayedLocalItems.map(\.id),
            commandPressed: commandPressed,
            shiftPressed: shiftPressed
        )
    }

    public func handleRemoteRowClick(_ item: RemoteItem, commandPressed: Bool, shiftPressed: Bool) {
        focusedPane = .android
        remoteSelection.handleClick(
            on: item.id,
            in: displayedRemoteItems.map(\.id),
            commandPressed: commandPressed,
            shiftPressed: shiftPressed
        )
    }

    public func selectAllInFocusedPane() {
        switch focusedPane {
        case .mac:
            localSelection.selectAll(in: displayedLocalItems.map(\.id))
        case .android:
            remoteSelection.selectAll(in: displayedRemoteItems.map(\.id))
        }
    }

    // MARK: - Thumbnails & Quick Look

    private var thumbnailPixelDimension: Int {
        Int(gridTileSize * 2)
    }

    public func localThumbnailImage(for item: LocalFileItem) -> NSImage? {
        guard !item.isDirectory else { return nil }
        let key = thumbnailService.localKey(for: item, pixelDimension: thumbnailPixelDimension)
        return thumbnailService.cachedThumbnail(for: key)
    }

    public func requestLocalThumbnail(for item: LocalFileItem) {
        thumbnailService.requestLocalThumbnail(for: item, pixelDimension: thumbnailPixelDimension)
    }

    public func remoteThumbnailImage(for item: RemoteItem) -> NSImage? {
        guard !item.isDirectory, let deviceID = activeDeviceID, let token = activeSessionToken else { return nil }
        let key = thumbnailService.remoteKey(
            for: item,
            deviceID: deviceID,
            sessionToken: token,
            pixelDimension: thumbnailPixelDimension
        )
        return thumbnailService.cachedThumbnail(for: key)
    }

    public func requestRemoteThumbnail(for item: RemoteItem, atVisibleIndex visibleIndex: Int? = nil) {
        guard connectionStatus.isReady,
              !transferPhase.isActive,
              let session = activeSession,
              let token = activeSessionToken else { return }

        if let visibleIndex {
            thumbnailService.prefetchWindowRemote(
                around: visibleIndex,
                in: displayedRemoteItems,
                pixelDimension: thumbnailPixelDimension,
                session: session,
                sessionToken: token,
                currentSessionTokenProvider: { [weak self] in self?.activeSessionToken }
            )
        } else {
            thumbnailService.requestRemoteThumbnail(
                for: item,
                session: session,
                sessionToken: token,
                currentSessionTokenProvider: { [weak self] in self?.activeSessionToken },
                pixelDimension: thumbnailPixelDimension
            )
        }
    }

    public func requestVisibleRemoteThumbnails() {
        guard isRemoteBrowserReady,
              !transferPhase.isActive,
              let session = activeSession,
              let token = activeSessionToken else { return }
        for item in displayedRemoteItems.prefix(24) where !item.isDirectory {
            thumbnailService.requestRemoteThumbnail(
                for: item,
                session: session,
                sessionToken: token,
                currentSessionTokenProvider: { [weak self] in self?.activeSessionToken },
                pixelDimension: thumbnailPixelDimension
            )
        }
    }

    public func previewFocusedSelection() {
        if quickLook.isPanelVisible {
            quickLook.closePreview()
            return
        }
        switch focusedPane {
        case .mac:
            guard let item = selectedLocalItem else { return }
            previewLocalItem(item)
        case .android:
            guard let item = selectedRemoteItem else { return }
            previewRemoteItem(item, allowLargeDownload: false)
        }
    }

    public func previewLocalItem(_ item: LocalFileItem) {
        focusedPane = .mac
        quickLook.previewLocalItem(item, among: displayedLocalItems, originPane: .mac)
    }

    public func previewRemoteItem(_ item: RemoteItem, allowLargeDownload: Bool = false) {
        focusedPane = .android
        if isUsingWiFiTransport && !item.isDirectory && item.size > UInt64(RemoteFsProtocol.previewMaxStagedBytes) {
            quickLook.dismissNotice()
            let ext = (item.name as NSString).pathExtension.uppercased()
            let meta = PreviewMetadata(
                name: item.name,
                kindDescription: ext.isEmpty ? "File" : "\(ext) File",
                sizeBytes: item.size,
                modifiedAt: item.modifiedAt,
                sourceDescription: "Phone (Wi-Fi)",
                reason: "Files larger than 128 MB must be downloaded to preview."
            )
            activeFileDialog = .fileInfo(metadata: meta)
            return
        }
        quickLook.previewRemoteItem(
            item,
            session: activeSession,
            sessionToken: activeSessionToken,
            allowLargeDownload: allowLargeDownload,
            originPane: .android,
            onTransferStateChange: { [weak self] active in
                self?.thumbnailService.setRemotePausedForTransfer(active)
            }
        )
    }

    public func stepRemotePreview(delta: Int) {
        let previewables = displayedRemoteItems.filter {
            !$0.isDirectory && PreviewSupportClassifier.isSupported(
                fileName: $0.name,
                isDirectory: false,
                mediaKind: $0.mediaKind
            )
        }
        guard !previewables.isEmpty else { return }
        let currentIndex = selectedRemoteItem.flatMap { cur in previewables.firstIndex(where: { $0.id == cur.id }) } ?? 0
        let nextIndex = (currentIndex + delta + previewables.count) % previewables.count
        let target = previewables[nextIndex]
        remoteSelection.selectSingle(target.id)
        if quickLook.isPanelVisible {
            quickLook.closePreview()
        }
        previewRemoteItem(target, allowLargeDownload: false)
    }

    public func navigateBackInFocusedPane() async {
        switch focusedPane {
        case .mac:
            await navigateLocalBack()
        case .android:
            await navigateRemoteBack()
        }
    }

    public func navigateForwardInFocusedPane() async {
        switch focusedPane {
        case .mac:
            await navigateLocalForward()
        case .android:
            await navigateRemoteForward()
        }
    }

    public func navigateUpInFocusedPane() async {
        switch focusedPane {
        case .mac:
            await navigateLocalUp()
        case .android:
            await navigateRemoteUp()
        }
    }

    public func refreshFocusedPane() async {
        switch focusedPane {
        case .mac:
            await refreshLocal()
        case .android:
            await refreshRemote()
        }
    }

    public func localDragURLs(startingFrom item: LocalFileItem) -> [URL] {
        if localSelection.selectedIDs.contains(item.id) {
            let selected = selectedLocalItems.map(\.url)
            if !selected.isEmpty {
                return selected
            }
        }
        return [item.url]
    }

    public func remoteDragItems(startingFrom item: RemoteItem) -> [RemoteItem] {
        if remoteSelection.selectedIDs.contains(item.id) {
            let selected = selectedRemoteItems
            if !selected.isEmpty {
                return selected
            }
        }
        return [item]
    }

    public func remoteDragPayload(startingFrom item: RemoteItem) -> RemoteDragBatchPayload? {
        guard connectionStatus.isReady,
              let token = activeSessionToken,
              let deviceID = activeDeviceID,
              let storageID = selectedStorageID else {
            return nil
        }

        let itemIDs: [RemoteItemID]
        if remoteSelection.selectedIDs.contains(item.id) {
            let selected = selectedRemoteItems.map(\.id)
            itemIDs = selected.isEmpty ? [item.id] : selected
        } else {
            itemIDs = [item.id]
        }

        return RemoteDragBatchPayload(
            sessionToken: token,
            deviceID: deviceID,
            storageID: storageID,
            itemIDs: itemIDs
        )
    }

    // MARK: - Local Browser Actions

    public func refreshLocal() async {
        refreshLocations()
        thumbnailService.invalidateLocal()
        localNavigationGeneration &+= 1
        let generation = localNavigationGeneration
        let target = localDirectory
        isLoadingLocal = true
        localErrorMessage = nil
        isLocalPermissionDenied = false

        do {
            let items = try await LocalBrowserService.listDirectory(at: target)
            guard generation == localNavigationGeneration else { return }
            localItems = items
            localSelection.reconcile(with: items.map(\.id))
            isLoadingLocal = false
        } catch {
            guard generation == localNavigationGeneration else { return }
            localItems = []
            localSelection.clear()
            isLocalPermissionDenied = LocalBrowserService.isPermissionError(error)
            localErrorMessage = UserFacingErrorMapper.message(for: error)
            isLoadingLocal = false
        }
    }

    public func navigateLocal(to directory: URL) async {
        focusedPane = .mac
        let canonical = directory.standardizedFileURL.resolvingSymlinksInPath()
        guard canonical != localDirectory else {
            await refreshLocal()
            return
        }
        localHistory.navigate(to: canonical)
        localDirectory = canonical
        localSelection.clear()
        await refreshLocal()
    }

    public func navigateLocalBack() async {
        focusedPane = .mac
        guard let previous = localHistory.goBack() else { return }
        localDirectory = previous
        localSelection.clear()
        await refreshLocal()
    }

    public func navigateLocalForward() async {
        focusedPane = .mac
        guard let next = localHistory.goForward() else { return }
        localDirectory = next
        localSelection.clear()
        await refreshLocal()
    }

    public func navigateLocalUp() async {
        let parent = localDirectory.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        guard parent.path != localDirectory.path else { return }
        await navigateLocal(to: parent)
    }

    public func navigateLocalHome() async {
        await navigateLocal(to: homeDirectory)
    }

    public func openLocalItem(_ item: LocalFileItem) async {
        guard item.isDirectory else { return }
        await navigateLocal(to: item.url)
    }

    // MARK: - File Management & Clipboard (M2-C)

    public var canCreateFolderInFocusedPane: Bool {
        canCreateFolder(in: focusedPane)
    }

    public func canCreateFolder(in pane: FocusedPane) -> Bool {
        switch pane {
        case .mac:
            return localErrorMessage == nil
        case .android:
            return isRemoteBrowserReady && !transferPhase.isActive && selectedStorageID != nil
        }
    }

    public var canRenameFocusedSelection: Bool {
        switch focusedPane {
        case .mac:
            return selectedLocalItems.count == 1
        case .android:
            return isRemoteBrowserReady && !transferPhase.isActive && selectedRemoteItems.count == 1
        }
    }

    public var canDeleteFocusedSelection: Bool {
        switch focusedPane {
        case .mac:
            return !selectedLocalItems.isEmpty
        case .android:
            return isRemoteBrowserReady && !transferPhase.isActive && !selectedRemoteItems.isEmpty
        }
    }

    public var canCopyFocusedSelection: Bool {
        switch focusedPane {
        case .mac:
            return !selectedLocalItems.isEmpty
        case .android:
            return isRemoteBrowserReady && !selectedRemoteItems.isEmpty
        }
    }

    public var canGetInfoFocusedSelection: Bool {
        switch focusedPane {
        case .mac:
            return selectedLocalItems.count == 1
        case .android:
            return isRemoteBrowserReady && selectedRemoteItems.count == 1
        }
    }

    public func canPaste(into pane: FocusedPane) -> Bool {
        _ = clipboardRevision
        let content = clipboardManager.currentContent(
            activeSessionToken: activeSessionToken,
            activeDeviceID: activeDeviceID,
            isSessionReady: isRemoteBrowserReady
        )
        switch pane {
        case .mac:
            switch content {
            case .local:
                return localErrorMessage == nil
            case .remote:
                return isRemoteBrowserReady && !transferPhase.isActive && localErrorMessage == nil
            case .empty, .staleRemote:
                return false
            }
        case .android:
            if isUsingWiFiTransport && !isWiFiBrowsingActive {
                switch content {
                case .local:
                    return canAcceptWiFiDropOrPaste
                case .remote, .empty, .staleRemote:
                    return false
                }
            }
            guard isRemoteBrowserReady && !transferPhase.isActive && selectedStorageID != nil else {
                return false
            }
            switch content {
            case .local:
                return true
            case .remote:
                return activeSession?.deviceInfo.capabilities.supportsCopyObject == true
            case .empty, .staleRemote:
                return false
            }
        }
    }

    public func promptNewFolder(in pane: FocusedPane? = nil) {
        let target = pane ?? focusedPane
        focusedPane = target
        guard canCreateFolder(in: target) else { return }
        fileDialogError = nil
        activeFileDialog = .newFolder(pane: target)
    }

    public func promptRenameSelected() {
        fileDialogError = nil
        switch focusedPane {
        case .mac:
            guard selectedLocalItems.count == 1, let item = selectedLocalItems.first else { return }
            activeFileDialog = .renameLocal(item: item)
        case .android:
            guard isRemoteBrowserReady, !transferPhase.isActive,
                  selectedRemoteItems.count == 1, let item = selectedRemoteItems.first else { return }
            activeFileDialog = .renameRemote(item: item)
        }
    }

    public func promptRename(localItem: LocalFileItem) {
        focusedPane = .mac
        fileDialogError = nil
        activeFileDialog = .renameLocal(item: localItem)
    }

    public func promptRename(remoteItem: RemoteItem) {
        focusedPane = .android
        guard isRemoteBrowserReady, !transferPhase.isActive else { return }
        fileDialogError = nil
        activeFileDialog = .renameRemote(item: remoteItem)
    }

    public func promptDeleteSelected() {
        fileDialogError = nil
        switch focusedPane {
        case .mac:
            let items = selectedLocalItems
            guard !items.isEmpty else { return }
            activeFileDialog = .confirmDeleteLocal(items: items)
        case .android:
            guard isRemoteBrowserReady, !transferPhase.isActive else { return }
            let items = selectedRemoteItems
            guard !items.isEmpty else { return }
            activeFileDialog = .confirmDeleteRemote(items: items)
        }
    }

    public func promptDelete(localItems: [LocalFileItem]) {
        focusedPane = .mac
        guard !localItems.isEmpty else { return }
        fileDialogError = nil
        activeFileDialog = .confirmDeleteLocal(items: localItems)
    }

    public func promptDelete(remoteItems: [RemoteItem]) {
        focusedPane = .android
        guard isRemoteBrowserReady, !transferPhase.isActive, !remoteItems.isEmpty else { return }
        fileDialogError = nil
        activeFileDialog = .confirmDeleteRemote(items: remoteItems)
    }

    public func showInfoForFocusedSelection() {
        switch focusedPane {
        case .mac:
            guard selectedLocalItems.count == 1, let item = selectedLocalItems.first else { return }
            showInfo(forLocal: item)
        case .android:
            guard isRemoteBrowserReady, selectedRemoteItems.count == 1, let item = selectedRemoteItems.first else { return }
            showInfo(forRemote: item)
        }
    }

    public func showInfo(forLocal item: LocalFileItem) {
        focusedPane = .mac
        activeFileDialog = .fileInfo(
            metadata: PreviewMetadata(
                name: item.name,
                kindDescription: FileTypeClassifier.kindDescription(for: item),
                sizeBytes: item.size,
                modifiedAt: item.modifiedAt,
                sourceDescription: "Mac • \(item.url.deletingLastPathComponent().path)",
                reason: "File Information"
            )
        )
    }

    public func showInfo(forRemote item: RemoteItem) {
        focusedPane = .android
        let storageLabel = currentStorage?.name ?? "Phone Storage"
        let folderPath = remoteBreadcrumb.isEmpty
            ? storageLabel
            : "\(storageLabel) › " + remoteBreadcrumb.map(\.name).joined(separator: " › ")
        activeFileDialog = .fileInfo(
            metadata: PreviewMetadata(
                name: item.name,
                kindDescription: FileTypeClassifier.kindDescription(for: item),
                sizeBytes: item.size,
                modifiedAt: item.modifiedAt,
                sourceDescription: folderPath,
                reason: "File Information"
            )
        )
    }

    @discardableResult
    public func createFolder(named rawName: String, in pane: FocusedPane) async -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try CollisionResolver.validateItemName(name)
        } catch {
            fileDialogError = UserFacingErrorMapper.message(for: error)
            return false
        }

        switch pane {
        case .mac:
            do {
                let createdURL = try LocalBrowserService.createFolder(named: name, in: localDirectory)
                activeFileDialog = nil
                fileDialogError = nil
                await refreshLocal()
                localSelection.selectSingle(createdURL)
                lastCompletedNotice = "Created folder \"\(name)\""
                return true
            } catch {
                fileDialogError = UserFacingErrorMapper.message(for: error)
                return false
            }
        case .android:
            guard isRemoteBrowserReady, !transferPhase.isActive,
                  let session = activeSession, let storageID = selectedStorageID else {
                fileDialogError = "Connect your phone to create a folder."
                return false
            }
            do {
                let created = try await session.createFolder(
                    named: name,
                    in: storageID,
                    parent: remoteBreadcrumb.last?.id
                )
                activeFileDialog = nil
                fileDialogError = nil
                await refreshRemote()
                remoteSelection.selectSingle(created.id)
                lastCompletedNotice = "Created folder \"\(created.name)\" on phone"
                return true
            } catch {
                fileDialogError = UserFacingErrorMapper.message(for: error)
                return false
            }
        }
    }

    @discardableResult
    public func renameLocalItem(_ item: LocalFileItem, to rawName: String) async -> Bool {
        let newName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let renamedURL = try LocalBrowserService.renameItem(at: item.url, to: newName)
            activeFileDialog = nil
            fileDialogError = nil
            await refreshLocal()
            localSelection.selectSingle(renamedURL)
            lastCompletedNotice = "Renamed to \"\(newName)\""
            return true
        } catch {
            fileDialogError = UserFacingErrorMapper.message(for: error)
            return false
        }
    }

    @discardableResult
    public func renameRemoteItem(_ item: RemoteItem, to rawName: String) async -> Bool {
        let newName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRemoteBrowserReady, !transferPhase.isActive, let session = activeSession else {
            fileDialogError = "Connect your phone to rename this item."
            return false
        }
        do {
            let updated = try await session.rename(itemID: item.id, to: newName)
            activeFileDialog = nil
            fileDialogError = nil
            await refreshRemote()
            remoteSelection.selectSingle(updated.id)
            lastCompletedNotice = "Renamed to \"\(updated.name)\""
            return true
        } catch {
            fileDialogError = UserFacingErrorMapper.message(for: error)
            return false
        }
    }

    @discardableResult
    public func deleteLocalItems(_ items: [LocalFileItem]) async -> Bool {
        guard !items.isEmpty else { return false }
        do {
            try LocalBrowserService.trashItems(items.map(\.url))
            activeFileDialog = nil
            localSelection.clear()
            await refreshLocal()
            lastCompletedNotice = items.count == 1
                ? "Moved \"\(items[0].name)\" to Trash"
                : "Moved \(items.count) items to Trash"
            return true
        } catch {
            let friendly = UserFacingErrorMapper.message(for: error)
            lastCompletedNotice = friendly
            transferPhase = .failed(friendly)
            return false
        }
    }

    @discardableResult
    public func deleteRemoteItems(_ items: [RemoteItem]) async -> Bool {
        guard isRemoteBrowserReady, !transferPhase.isActive,
              let session = activeSession, !items.isEmpty else {
            return false
        }
        thumbnailService.setRemotePausedForTransfer(true)
        defer { thumbnailService.setRemotePausedForTransfer(false) }

        var deleted = 0
        for item in items {
            do {
                if item.isDirectory && !(session is WiFiRemoteDeviceSession) {
                    try await session.deleteRecursively(itemID: item.id)
                } else {
                    try await session.delete(itemID: item.id)
                }
                deleted += 1
            } catch {
                activeFileDialog = nil
                let friendly = UserFacingErrorMapper.message(for: error)
                lastCompletedNotice = friendly
                transferPhase = .failed(friendly)
                if deleted > 0 {
                    await refreshRemote()
                }
                return false
            }
        }

        activeFileDialog = nil
        remoteSelection.clear()
        await refreshRemote()
        lastCompletedNotice = deleted == 1
            ? "Deleted \"\(items[0].name)\" from phone"
            : "Deleted \(deleted) items from phone"
        return true
    }

    public func copySelectedItemsInFocusedPane() {
        switch focusedPane {
        case .mac:
            copyLocalItems(selectedLocalItems)
        case .android:
            copyRemoteItems(selectedRemoteItems)
        }
    }

    public func copyLocalItems(_ items: [LocalFileItem]) {
        guard !items.isEmpty else { return }
        clipboardManager.copyLocalURLs(items.map(\.url))
        clipboardRevision &+= 1
        lastCompletedNotice = items.count == 1
            ? "Copied \"\(items[0].name)\" to clipboard"
            : "Copied \(items.count) Mac items to clipboard"
    }

    public func copyRemoteItems(_ items: [RemoteItem]) {
        guard isRemoteBrowserReady,
              let token = activeSessionToken,
              let deviceID = activeDeviceID,
              let storageID = selectedStorageID,
              !items.isEmpty else {
            return
        }
        let payload = RemoteDragBatchPayload(
            sessionToken: token,
            deviceID: deviceID,
            storageID: storageID,
            itemIDs: items.map(\.id)
        )
        clipboardManager.copyRemotePayload(payload)
        clipboardRevision &+= 1
        lastCompletedNotice = items.count == 1
            ? "Copied \"\(items[0].name)\" from phone"
            : "Copied \(items.count) phone items to clipboard"
    }

    @discardableResult
    public func pasteInFocusedPane() async -> Bool {
        await paste(into: focusedPane)
    }

    @discardableResult
    public func paste(
        into pane: FocusedPane,
        targetLocalDir: URL? = nil,
        targetRemoteFolder: RemoteItem? = nil
    ) async -> Bool {
        focusedPane = pane
        let content = clipboardManager.currentContent(
            activeSessionToken: activeSessionToken,
            activeDeviceID: activeDeviceID,
            isSessionReady: isRemoteBrowserReady
        )

        switch (pane, content) {
        case (.mac, .local(let urls)):
            let destinationDir = (targetLocalDir ?? localDirectory).standardizedFileURL.resolvingSymlinksInPath()
            return await pasteLocalItemsWithConflictResolution(urls, toDirectory: destinationDir)

        case (.mac, .remote(let payload)):
            return await handleRemoteDropToLocal(
                payload: payload,
                targetFolderURL: targetLocalDir ?? localDirectory,
                deduplicate: false
            )

        case (.android, .local(let urls)):
            return await handleLocalDropToRemote(
                rawURLs: urls,
                targetFolder: targetRemoteFolder,
                deduplicate: false
            )

        case (.android, .remote):
            let friendly = "Copying directly between folders on your phone isn't supported over USB."
            transferPhase = .failed(friendly)
            lastCompletedNotice = friendly
            return false

        case (_, .staleRemote):
            clipboardManager.invalidateRemoteClipboardIfPresent()
            clipboardRevision &+= 1
            let friendly = "Phone clipboard expired after disconnecting. Copy the items again."
            lastCompletedNotice = friendly
            return false

        case (_, .empty):
            return false
        }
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
                resetRemoteStateForDisconnect()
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

            applyConnectedSession(session, storages: loadedStorages)
            if transferPhase == .disconnected || transferPhase == .recoveryRequired {
                transferPhase = .ready
            }
            await refreshRemote()
        } catch {
            await handleSessionFailure(error)
        }
    }

    public func selectStorage(_ id: StorageID) async {
        focusedPane = .android
        guard selectedStorageID != id, !transferPhase.isActive else { return }
        guard let storage = storages.first(where: { $0.id == id }) else { return }
        selectedStorageID = id
        let root = RemoteLocation(storageID: storage.id, storageName: storage.name, breadcrumb: [])
        if var history = remoteHistory {
            history.navigate(to: root)
            remoteHistory = history
        } else {
            remoteHistory = NavigationHistory(initial: root)
        }
        syncRemoteBreadcrumbFromHistory()
        remoteSelection.clear()
        await refreshRemote()
    }

    public func checkConnectionNow() async {
        if isUsingWiFiTransport {
            await wifiManager.checkConnectionNow()
            await syncWiFiRemoteSessionIfNeeded()
            if activeSession != nil {
                await refreshRemote()
            }
        } else {
            await connectToDeviceIfAvailable()
            if wifiManager.isEnabled {
                switch wifiManager.serverState {
                case .stopped, .failed:
                    await wifiManager.checkConnectionNow()
                case .starting, .listening:
                    break
                }
            }
        }
    }

    public func refreshRemote(allowDuringQueueTransition: Bool = false) async {
        guard allowDuringQueueTransition || !transferPhase.isActive else { return }
        guard let session = activeSession else {
            if isUsingWiFiTransport {
                await wifiManager.checkConnectionNow()
                await syncWiFiRemoteSessionIfNeeded()
            } else {
                await connectToDeviceIfAvailable()
            }
            return
        }
        guard let currentLocation = remoteHistory?.current ?? makeFallbackRemoteLocation() else { return }

        remoteNavigationGeneration &+= 1
        thumbnailService.invalidateRemote()
        quickLook.cancelPreparation()
        let generation = remoteNavigationGeneration
        isLoadingRemote = true
        remoteErrorMessage = nil

        do {
            let fetched = try await session.listItems(in: currentLocation.storageID, parent: currentLocation.parentID)
            guard generation == remoteNavigationGeneration else { return }
            remoteItems = fetched.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            remoteSelection.reconcile(with: remoteItems.map(\.id))
            if !isUsingWiFiTransport {
                if case .connected = connectionStatus {
                    // Keep connected status.
                } else {
                    connectionStatus = .connected(session.deviceInfo)
                }
            }
            isLoadingRemote = false
        } catch {
            guard generation == remoteNavigationGeneration else { return }
            isLoadingRemote = false
            await handleSessionFailure(error)
        }
    }

    public func openRemoteItem(_ item: RemoteItem) async {
        focusedPane = .android
        guard item.isDirectory, !transferPhase.isActive else { return }
        guard var history = remoteHistory ?? makeFallbackRemoteHistory() else { return }
        let destination = history.current.childLocation(for: item)
        await applyRemoteNavigation(destination, updating: &history)
    }

    public func navigateRemoteBack() async {
        focusedPane = .android
        guard !transferPhase.isActive, var history = remoteHistory, let previous = history.goBack() else { return }
        remoteHistory = history
        selectedStorageID = previous.storageID
        syncRemoteBreadcrumbFromHistory()
        remoteSelection.clear()
        await refreshRemote()
    }

    public func navigateRemoteForward() async {
        focusedPane = .android
        guard !transferPhase.isActive, var history = remoteHistory, let next = history.goForward() else { return }
        remoteHistory = history
        selectedStorageID = next.storageID
        syncRemoteBreadcrumbFromHistory()
        remoteSelection.clear()
        await refreshRemote()
    }

    public func navigateRemoteUp() async {
        focusedPane = .android
        guard !transferPhase.isActive, var history = remoteHistory, let parent = history.current.parentLocation else { return }
        await applyRemoteNavigation(parent, updating: &history)
    }

    public func navigateRemoteToRoot() async {
        focusedPane = .android
        guard !transferPhase.isActive, var history = remoteHistory ?? makeFallbackRemoteHistory() else { return }
        let root = history.current.rootLocation
        guard root != history.current else {
            await refreshRemote()
            return
        }
        await applyRemoteNavigation(root, updating: &history)
    }

    public func navigateRemote(toBreadcrumbIndex index: Int) async {
        focusedPane = .android
        guard !transferPhase.isActive, var history = remoteHistory ?? makeFallbackRemoteHistory() else { return }
        let target = history.current.location(atBreadcrumbIndex: index)
        guard target != history.current else {
            await refreshRemote()
            return
        }
        await applyRemoteNavigation(target, updating: &history)
    }

    // MARK: - Transfers & Drag-and-Drop

    public func uploadSelectedLocalFile() async {
        await uploadSelectedLocalItems()
    }

    public func uploadSelectedLocalItems() async {
        guard canUpload else { return }
        let urls = selectedLocalItems.map(\.url)
        if case .wifi = selectedTransport, let pairId = resolvedWiFiTargetPairID {
            if isWiFiBrowsingActive, let storageID = selectedStorageID {
                await uploadLocalURLs(
                    urls,
                    toStorageID: storageID,
                    parentID: remoteBreadcrumb.last?.id,
                    destinationLabel: remoteBreadcrumb.last?.name ?? currentStorage?.name ?? "Phone"
                )
            } else {
                await sendSelectedLocalItemsOverWiFi(urls: urls, to: pairId)
            }
            return
        }
        await uploadLocalURLs(
            urls,
            toStorageID: selectedStorageID,
            parentID: remoteBreadcrumb.last?.id,
            destinationLabel: remoteBreadcrumb.last?.name ?? connectionStatus.deviceDisplayName
        )
    }

    @discardableResult
    public func sendSelectedLocalItemsOverWiFi(urls: [URL], to pairId: UUID) async -> Bool {
        let result = await wifiManager.sendFilesToPeer(pairId: pairId, urls: urls)
        let phoneName = wifiManager.trustedDevices.first(where: { $0.pairId == pairId })?.name ?? "phone"
        switch result {
        case .success(let manifest):
            let countLabel = manifest.files.count == 1 ? (manifest.files.first?.path.last ?? "file") : "\(manifest.files.count) files"
            lastCompletedNotice = "Wi-Fi offer ready for \(phoneName): \(countLabel)"
            return true
        case .failure(let error):
            let msg = error.localizedDescription
            lastCompletedNotice = msg
            wifiManager.recordOfferPreparationFailure(peerName: phoneName, message: msg)
            return false
        }
    }

    public func downloadSelectedRemoteFile() async {
        await downloadSelectedRemoteItems()
    }

    public func downloadSelectedRemoteItems() async {
        guard canDownload else { return }
        let items = selectedRemoteItems
        await downloadRemoteItems(items, toLocalDirectory: localDirectory)
    }

    @discardableResult
    public func handleLocalDropToRemote(
        rawURLs: [URL],
        targetFolder: RemoteItem? = nil,
        deduplicate: Bool = true
    ) async -> Bool {
        if deduplicate {
            let shouldProceed = await dropDeduplicator.shouldAccept()
            guard shouldProceed else { return false }
        }

        let accessible = DragDropValidator.extractAccessibleLocalURLs(from: rawURLs)
        guard !accessible.isEmpty else {
            let friendly = "The dropped files or folders could not be read."
            if isUsingWiFiTransport {
                wifiManager.recordOfferPreparationFailure(peerName: "Phone", message: friendly)
            } else {
                transferPhase = .failed(friendly)
            }
            lastCompletedNotice = friendly
            return false
        }

        if case .wifi = selectedTransport {
            if isWiFiBrowsingActive, let storageID = targetFolder?.storageID ?? selectedStorageID {
                let destinationParentID = targetFolder?.id ?? remoteBreadcrumb.last?.id
                let destinationLabel = targetFolder?.name ?? remoteBreadcrumb.last?.name ?? currentStorage?.name ?? "Phone"
                return await uploadLocalURLs(
                    accessible,
                    toStorageID: storageID,
                    parentID: destinationParentID,
                    destinationLabel: destinationLabel
                )
            }
            guard targetFolder == nil,
                  canAcceptWiFiDropOrPaste,
                  let pairId = resolvedWiFiTargetPairID else {
                return false
            }
            return await sendSelectedLocalItemsOverWiFi(urls: accessible, to: pairId)
        }

        guard isRemoteBrowserReady,
              !needsRecovery,
              transferPhase != .cancelling,
              transferPhase != .cancellationRequested,
              let storageID = targetFolder?.storageID ?? selectedStorageID else {
            return false
        }

        if let targetFolder, !targetFolder.isDirectory {
            return false
        }

        let destinationParentID = targetFolder?.id ?? remoteBreadcrumb.last?.id
        let destinationLabel = targetFolder?.name ?? remoteBreadcrumb.last?.name ?? activeSession?.deviceInfo.friendlyName ?? connectionStatus.deviceDisplayName
        return await uploadLocalURLs(
            accessible,
            toStorageID: storageID,
            parentID: destinationParentID,
            destinationLabel: destinationLabel
        )
    }

    @discardableResult
    public func handleRemoteDropToLocal(
        payload: RemoteDragBatchPayload,
        targetFolderURL: URL? = nil,
        deduplicate: Bool = true
    ) async -> Bool {
        if deduplicate {
            let shouldProceed = await dropDeduplicator.shouldAccept()
            guard shouldProceed else { return false }
        }

        guard DragDropValidator.validateRemotePayload(
            payload,
            activeSessionToken: activeSessionToken,
            activeDeviceID: activeDeviceID,
            isSessionReady: isRemoteBrowserReady
        ), !needsRecovery, transferPhase != .cancelling, transferPhase != .cancellationRequested, let session = activeSession else {
            return false
        }

        let destinationDir = (targetFolderURL ?? localDirectory).standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destinationDir.path, isDirectory: &isDir),
              isDir.boolValue,
              FileManager.default.isWritableFile(atPath: destinationDir.path) else {
            let msg = "macOS denied permission to save into that destination folder."
            transferPhase = .failed(msg)
            lastCompletedNotice = msg
            return false
        }

        var resolvedItems: [RemoteItem] = []
        for itemID in payload.itemIDs {
            if let visible = remoteItems.first(where: { $0.id == itemID }) {
                resolvedItems.append(visible)
            } else if let fetched = try? await session.metadata(for: itemID) {
                resolvedItems.append(fetched)
            }
        }
        guard !resolvedItems.isEmpty else { return false }

        return await downloadRemoteItems(resolvedItems, toLocalDirectory: destinationDir)
    }

    @discardableResult
    private func uploadLocalURLs(
        _ urls: [URL],
        toStorageID storageID: StorageID?,
        parentID: RemoteItemID?,
        destinationLabel: String
    ) async -> Bool {
        guard isRemoteBrowserReady,
              !needsRecovery,
              transferPhase != .cancelling,
              transferPhase != .cancellationRequested,
              let session = activeSession,
              let storageID,
              !urls.isEmpty else {
            return false
        }

        let peerName = session.deviceInfo.friendlyName
        let deviceID = session.deviceInfo.id
        transferPhase = .transferring
        thumbnailService.setRemotePausedForTransfer(true)
        quickLook.cancelPreparation()
        lastCompletedNotice = nil
        remoteErrorMessage = nil

        if let first = urls.first {
            let size = (try? first.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64(max(0, $0)) } ?? 0
            transferPresentation = ActiveTransferPresentation(
                fileName: urls.count > 1 ? "\(first.lastPathComponent) (1/\(urls.count))" : first.lastPathComponent,
                direction: .macToAndroid,
                peerName: peerName,
                bytesTransferred: 0,
                totalBytes: size,
                fractionCompleted: 0,
                mebibytesPerSecond: 0,
                phase: .transferring
            )
        }

        return await transferQueue.enqueueUploads(
            urls: urls,
            storageID: storageID,
            parentID: parentID,
            destinationLabel: destinationLabel,
            deviceID: deviceID,
            deviceName: peerName,
            sessionProvider: { [weak self] in self?.activeSession },
            onItemProgress: { [weak self] progress, label, direction, peer in
                self?.applyProgress(progress, fileName: label, direction: direction, peerName: peer)
            },
            onItemCompleted: { [weak self] _ in
                await self?.refreshRemote(allowDuringQueueTransition: true)
            },
            onTransferFailure: { [weak self] err, name, direction, peer in
                await self?.handleTransferFailure(err, fileName: name, direction: direction, peerName: peer)
            },
            onQueueIdle: { [weak self] finalNotice in
                guard let self else { return }
                self.thumbnailService.setRemotePausedForTransfer(false)
                if let finalNotice {
                    self.transferPhase = .ready
                    self.transferPresentation = nil
                    self.lastCompletedNotice = finalNotice
                } else if self.transferPhase == .transferring || self.transferPhase == .awaitingConflictResolution {
                    self.transferPhase = .ready
                    self.transferPresentation = nil
                }
            },
            onResolveConflict: { [weak self] conflict in
                guard let self else { return TransferConflictResolution(action: .cancel) }
                return await self.promptConflictResolution(conflict)
            }
        )
    }

    @discardableResult
    private func downloadRemoteItems(
        _ items: [RemoteItem],
        toLocalDirectory destinationDir: URL
    ) async -> Bool {
        guard isRemoteBrowserReady,
              !needsRecovery,
              transferPhase != .cancelling,
              transferPhase != .cancellationRequested,
              let session = activeSession,
              !items.isEmpty else {
            return false
        }

        let peerName = session.deviceInfo.friendlyName
        let deviceID = session.deviceInfo.id
        transferPhase = .transferring
        thumbnailService.setRemotePausedForTransfer(true)
        quickLook.cancelPreparation()
        lastCompletedNotice = nil
        remoteErrorMessage = nil

        if let first = items.first {
            transferPresentation = ActiveTransferPresentation(
                fileName: items.count > 1 ? "\(first.name) (1/\(items.count))" : first.name,
                direction: .androidToMac,
                peerName: peerName,
                bytesTransferred: 0,
                totalBytes: first.size,
                fractionCompleted: 0,
                mebibytesPerSecond: 0,
                phase: .transferring
            )
        }

        return await transferQueue.enqueueDownloads(
            items: items,
            localDestinationDir: destinationDir,
            deviceID: deviceID,
            deviceName: peerName,
            sessionProvider: { [weak self] in self?.activeSession },
            onItemProgress: { [weak self] progress, label, direction, peer in
                self?.applyProgress(progress, fileName: label, direction: direction, peerName: peer)
            },
            onItemCompleted: { [weak self] _ in
                await self?.refreshLocal()
            },
            onTransferFailure: { [weak self] err, name, direction, peer in
                await self?.handleTransferFailure(err, fileName: name, direction: direction, peerName: peer)
            },
            onQueueIdle: { [weak self] finalNotice in
                guard let self else { return }
                self.thumbnailService.setRemotePausedForTransfer(false)
                if let finalNotice {
                    self.transferPhase = .ready
                    self.transferPresentation = nil
                    self.lastCompletedNotice = finalNotice
                } else if self.transferPhase == .transferring || self.transferPhase == .awaitingConflictResolution {
                    self.transferPhase = .ready
                    self.transferPresentation = nil
                }
            },
            onResolveConflict: { [weak self] conflict in
                guard let self else { return TransferConflictResolution(action: .cancel) }
                return await self.promptConflictResolution(conflict)
            }
        )
    }

    public func cancelActiveTransfer() {
        if pendingConflictPrompt != nil {
            resolveActiveConflict(action: .cancel, applyToAll: false)
            return
        }
        guard transferPhase == .transferring else { return }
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
        activeCancellationToken?.cancel()
        transferQueue.cancelActive()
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

    public func cancelAllTransfers() {
        if pendingConflictPrompt != nil {
            resolveActiveConflict(action: .cancel, applyToAll: false)
        }
        if transferPhase == .transferring {
            transferPhase = .cancellationRequested
        }
        activeCancellationToken?.cancel()
        transferQueue.cancelAll()
        if transferQueue.isCancellingActive {
            transferPhase = .cancelling
        }
    }

    @discardableResult
    public func retryHistoryEntry(_ entry: TransferHistoryEntry) async -> Bool {
        guard isRemoteBrowserReady,
              !needsRecovery,
              let deviceID = activeDeviceID else {
            return false
        }
        let peerName = activeSession?.deviceInfo.friendlyName ?? connectionStatus.deviceDisplayName
        transferPhase = .transferring
        thumbnailService.setRemotePausedForTransfer(true)
        lastCompletedNotice = nil

        return await transferQueue.retry(
            historyEntryID: entry.id,
            activeDeviceID: deviceID,
            deviceName: peerName,
            isSessionReady: isRemoteBrowserReady,
            sessionProvider: { [weak self] in self?.activeSession },
            onItemProgress: { [weak self] progress, label, direction, peer in
                self?.applyProgress(progress, fileName: label, direction: direction, peerName: peer)
            },
            onItemCompleted: { [weak self] dir in
                if dir == .macToAndroid {
                    await self?.refreshRemote(allowDuringQueueTransition: true)
                } else {
                    await self?.refreshLocal()
                }
            },
            onTransferFailure: { [weak self] err, name, direction, peer in
                await self?.handleTransferFailure(err, fileName: name, direction: direction, peerName: peer)
            },
            onQueueIdle: { [weak self] finalNotice in
                guard let self else { return }
                self.thumbnailService.setRemotePausedForTransfer(false)
                if let finalNotice {
                    self.transferPhase = .ready
                    self.transferPresentation = nil
                    self.lastCompletedNotice = finalNotice
                } else if self.transferPhase == .transferring || self.transferPhase == .awaitingConflictResolution {
                    self.transferPhase = .ready
                    self.transferPresentation = nil
                }
            },
            onResolveConflict: { [weak self] conflict in
                guard let self else { return TransferConflictResolution(action: .cancel) }
                return await self.promptConflictResolution(conflict)
            }
        )
    }

    public func performFinderPromiseDownload(item: RemoteItem, to destinationURL: URL) async throws -> URL {
        guard !item.isDirectory else {
            throw TransferError.unsupportedOperation("Folder drag to external Finder isn't supported yet.")
        }
        guard connectionStatus.isReady, !needsRecovery, let session = activeSession else {
            throw TransferError.deviceDisconnected("Connect your phone before dragging files to Finder.")
        }
        let targetURL = destinationURL.standardizedFileURL.resolvingSymlinksInPath()
        if FileManager.default.fileExists(atPath: targetURL.path) {
            throw TransferError.destinationAlreadyExists(targetURL.lastPathComponent)
        }

        let peerName = connectionStatus.deviceDisplayName
        let token = TransferCancellationToken()
        activeCancellationToken = token
        transferPhase = .transferring
        thumbnailService.setRemotePausedForTransfer(true)
        defer {
            activeCancellationToken = nil
            thumbnailService.setRemotePausedForTransfer(false)
        }

        transferPresentation = ActiveTransferPresentation(
            fileName: item.name,
            direction: .androidToMac,
            peerName: peerName,
            bytesTransferred: 0,
            totalBytes: item.size,
            fractionCompleted: 0,
            mebibytesPerSecond: 0,
            phase: .transferring
        )

        do {
            let finalURL = try await session.downloadFile(
                itemID: item.id,
                to: targetURL,
                collisionPolicy: .fail,
                cancellation: token
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.applyProgress(progress, fileName: item.name, direction: .androidToMac, peerName: peerName)
                }
            }
            let finalBytes = item.size

            transferPhase = .ready
            transferPresentation = nil
            lastCompletedNotice = "Saved \(finalURL.lastPathComponent) to Finder"
            transferQueue.recordExternalTransferHistory(
                TransferHistoryEntry(
                    fileName: item.name,
                    isDirectory: item.isDirectory,
                    directionLabel: "Phone → Finder",
                    deviceName: peerName,
                    byteCount: finalBytes,
                    outcome: .completed,
                    localDestinationPath: finalURL.path,
                    canRetrySafely: false
                )
            )
            return finalURL
        } catch {
            try? FileManager.default.removeItem(at: targetURL)
            let isCancel: Bool
            if let tErr = error as? TransferError, case .cancelled = tErr {
                isCancel = true
            } else {
                isCancel = false
            }
            let friendly = UserFacingErrorMapper.message(for: error)
            transferQueue.recordExternalTransferHistory(
                TransferHistoryEntry(
                    fileName: item.name,
                    isDirectory: item.isDirectory,
                    directionLabel: "Phone → Finder",
                    deviceName: peerName,
                    byteCount: item.size,
                    outcome: isCancel ? .cancelled : .failed(friendly),
                    canRetrySafely: false
                )
            )
            await handleTransferFailure(error, fileName: item.name, direction: .androidToMac, peerName: peerName)
            throw error
        }
    }

    public func recoverSession() async {
        guard !isConnectingOrRecovering, !transferPhase.isActive else { return }
        isConnectingOrRecovering = true
        connectionStatus = .searching
        remoteErrorMessage = nil

        let previous = activeSession
        let oldToken = activeSessionToken
        activeSession = nil
        activeSessionToken = nil
        clipboardManager.invalidateRemoteClipboardIfPresent()
        transferQueue.invalidateRetriesOnDisconnect()
        clipboardRevision &+= 1
        thumbnailService.invalidateRemote()
        quickLook.closePreview()
        if let oldToken {
            quickLook.tempStore.cleanupSession(oldToken)
        }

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
            applyConnectedSession(recovered, storages: list)
            transferPhase = .ready
            transferPresentation = nil
            isConnectingOrRecovering = false
            await refreshRemote()
        } catch {
            isConnectingOrRecovering = false
            await handleSessionFailure(error)
        }
    }

    public func resolveActiveConflict(action: TransferConflictAction, applyToAll: Bool = false) {
        pendingConflictPrompt = nil
        if let continuation = conflictContinuation {
            conflictContinuation = nil
            continuation.resume(returning: TransferConflictResolution(action: action, applyToRemainingInBatch: applyToAll))
        }
    }

    private func promptConflictResolution(_ conflict: TransferConflictInfo) async -> TransferConflictResolution {
        if let override = conflictResolutionOverride {
            return await override(conflict)
        }
        let previousPhase = transferPhase
        let previousPresentation = transferPresentation
        transferPhase = .awaitingConflictResolution
        if let cur = previousPresentation {
            transferPresentation = ActiveTransferPresentation(
                fileName: conflict.incomingName,
                direction: cur.direction,
                peerName: cur.peerName,
                bytesTransferred: cur.bytesTransferred,
                totalBytes: cur.totalBytes,
                fractionCompleted: cur.fractionCompleted,
                mebibytesPerSecond: 0,
                phase: .awaitingConflictResolution
            )
        }
        let result = await withCheckedContinuation { continuation in
            pendingConflictPrompt = conflict
            conflictContinuation = continuation
        }
        pendingConflictPrompt = nil
        if result.action == .cancel {
            if transferPhase == .awaitingConflictResolution {
                transferPhase = .cancelled
            }
            if transferPresentation?.phase == .awaitingConflictResolution, let prev = previousPresentation {
                transferPresentation = ActiveTransferPresentation(
                    fileName: conflict.incomingName,
                    direction: prev.direction,
                    peerName: prev.peerName,
                    bytesTransferred: prev.bytesTransferred,
                    totalBytes: prev.totalBytes,
                    fractionCompleted: prev.fractionCompleted,
                    mebibytesPerSecond: 0,
                    phase: .cancelled
                )
            }
        } else if transferPhase == .awaitingConflictResolution {
            transferPhase = previousPhase == .awaitingConflictResolution ? .transferring : previousPhase
            if transferPresentation?.phase == .awaitingConflictResolution, let prev = previousPresentation {
                transferPresentation = ActiveTransferPresentation(
                    fileName: conflict.incomingName,
                    direction: prev.direction,
                    peerName: prev.peerName,
                    bytesTransferred: prev.bytesTransferred,
                    totalBytes: prev.totalBytes,
                    fractionCompleted: prev.fractionCompleted,
                    mebibytesPerSecond: prev.mebibytesPerSecond,
                    phase: transferPhase
                )
            }
        }
        return result
    }

    private func pasteLocalItemsWithConflictResolution(_ urls: [URL], toDirectory destinationDir: URL) async -> Bool {
        let fm = FileManager.default
        var copied: [URL] = []
        var skippedCount = 0
        var applyAllAction: TransferConflictAction?

        do {
            for (idx, rawURL) in urls.enumerated() {
                let source = rawURL.standardizedFileURL.resolvingSymlinksInPath()
                guard fm.fileExists(atPath: source.path) else {
                    throw TransferError.invalidLocalFile("Source item no longer exists: \(source.lastPathComponent)")
                }
                let srcAttrs = try? source.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
                let srcIsDir = srcAttrs?.isDirectory == true
                var targetName = source.lastPathComponent
                let existingNames = (try? fm.contentsOfDirectory(atPath: destinationDir.path)) ?? []
                if let matchedExisting = existingNames.first(where: { CollisionResolver.namesEqual($0, targetName) }) {
                    let existingURL = destinationDir.appendingPathComponent(matchedExisting)
                    let exAttrs = try? existingURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
                    let exIsDir = exAttrs?.isDirectory == true
                    let action: TransferConflictAction
                    if let saved = applyAllAction {
                        action = saved
                    } else {
                        let itemIsDir = srcIsDir || exIsDir
                        let proposedName = CollisionResolver.uniqueName(
                            baseName: targetName,
                            existingNames: Set(existingNames),
                            isDirectory: itemIsDir
                        )
                        let conflict = TransferConflictInfo(
                            existingName: matchedExisting,
                            incomingName: targetName,
                            proposedKeepBothName: proposedName,
                            isDirectory: itemIsDir,
                            directionLabel: "Mac → Mac",
                            destinationFolderName: destinationDir.lastPathComponent,
                            existingSize: exIsDir ? nil : UInt64(max(0, exAttrs?.fileSize ?? 0)),
                            incomingSize: srcIsDir ? nil : UInt64(max(0, srcAttrs?.fileSize ?? 0)),
                            existingModifiedAt: exAttrs?.contentModificationDate,
                            incomingModifiedAt: srcAttrs?.contentModificationDate,
                            remainingQueuedCount: max(0, urls.count - idx - 1)
                        )
                        let resolution = await promptConflictResolution(conflict)
                        if resolution.applyToRemainingInBatch && (resolution.action == .keepBoth || resolution.action == .skip) {
                            applyAllAction = resolution.action
                        }
                        action = resolution.action
                    }

                    switch action {
                    case .skip:
                        skippedCount += 1
                        continue
                    case .cancel:
                        await refreshLocal()
                        transferPhase = .cancelled
                        lastCompletedNotice = "Paste cancelled"
                        return false
                    case .keepBoth:
                        let freshNames = (try? fm.contentsOfDirectory(atPath: destinationDir.path)) ?? []
                        targetName = CollisionResolver.uniqueName(
                            baseName: targetName,
                            existingNames: Set(freshNames),
                            isDirectory: srcIsDir
                        )
                    }
                }

                let destURL = destinationDir.appendingPathComponent(targetName)
                guard !fm.fileExists(atPath: destURL.path) else {
                    throw TransferError.destinationAlreadyExists(targetName)
                }
                try fm.copyItem(at: source, to: destURL)
                copied.append(destURL.standardizedFileURL.resolvingSymlinksInPath())
            }

            await refreshLocal()
            if let first = copied.first, destinationDir == localDirectory {
                localSelection.selectSingle(first)
            }
            transferPhase = .ready
            if copied.isEmpty && skippedCount > 0 {
                lastCompletedNotice = "Skipped \(skippedCount) existing item(s)"
            } else if skippedCount > 0 {
                lastCompletedNotice = "Pasted \(copied.count) item(s), skipped \(skippedCount)"
            } else {
                lastCompletedNotice = copied.count == 1
                    ? "Pasted \"\(copied[0].lastPathComponent)\" into \(destinationDir.lastPathComponent)"
                    : "Pasted \(copied.count) items into \(destinationDir.lastPathComponent)"
            }
            return true
        } catch {
            await refreshLocal()
            let friendly = UserFacingErrorMapper.message(for: error)
            transferPhase = .failed(friendly)
            lastCompletedNotice = friendly
            return false
        }
    }

    // MARK: - Helpers

    private func syncWiFiRemoteSessionIfNeeded() async {
        if isSyncingWiFiRemoteSession {
            pendingWiFiRemoteSessionResync = true
            return
        }
        isSyncingWiFiRemoteSession = true
        defer { isSyncingWiFiRemoteSession = false }

        repeat {
            pendingWiFiRemoteSessionResync = false
            await performSyncWiFiRemoteSession()
        } while pendingWiFiRemoteSessionResync
    }

    private func performSyncWiFiRemoteSession() async {
        guard isUsingWiFiTransport, let pairId = resolvedWiFiTargetPairID else { return }
        let grants = wifiManager.androidGrants(for: pairId)
        guard !grants.isEmpty else {
            wifiRemoteSession = nil
            if isUsingWiFiTransport {
                activeSession = nil
                storages = []
                selectedStorageID = nil
                remoteHistory = nil
                remoteBreadcrumb = []
                remoteItems = []
                remoteSelection.clear()
            }
            return
        }
        let peerName = wifiManager.trustedDevices.first(where: { $0.pairId == pairId })?.name ?? "Phone"
        let sameSession = (wifiRemoteSession?.pairId == pairId)
        if !sameSession {
            wifiRemoteSession = WiFiRemoteDeviceSession(pairId: pairId, peerName: peerName, wifiManager: wifiManager)
        }
        guard let wifiSess = wifiRemoteSession else { return }
        let list = (try? await wifiSess.listStorages()) ?? []
        if sameSession,
           let currentStorageID = selectedStorageID,
           list.contains(where: { $0.id == currentStorageID }) {
            storages = list
            activeSession = wifiSess
            await refreshRemote()
        } else {
            applyConnectedSession(wifiSess, storages: list, updateUSBStatus: false)
            await refreshRemote()
        }
    }

    public func openWiFiRemoteGrant(grantId: String, pairId: UUID) async {
        let targetStorage = StorageID(grantId)
        if case .wifi(let activePair) = selectedTransport, activePair == pairId {
            await syncWiFiRemoteSessionIfNeeded()
        } else {
            userManuallySelectedTransport = true
            selectedTransport = .wifi(pairId)
            await syncWiFiRemoteSessionIfNeeded()
        }
        if storages.contains(where: { $0.id == targetStorage }) {
            await selectStorage(targetStorage)
        }
    }

    @discardableResult
    public func shareMacFolderWithPhone(_ item: LocalFileItem) -> Bool {
        guard item.isDirectory,
              let pairId = activeWiFiTargetPairID ?? wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId else {
            return false
        }
        do {
            _ = try wifiManager.authorizeMacFolder(pairId: pairId, folderURL: item.url, access: .readOnly)
            let peerName = wifiManager.trustedDevices.first(where: { $0.pairId == pairId })?.name ?? "Phone"
            lastCompletedNotice = "Shared \"\(item.name)\" (Read-Only) with \(peerName)."
            return true
        } catch {
            lastCompletedNotice = UserFacingErrorMapper.message(for: error)
            return false
        }
    }

    private func applyConnectedSession(_ session: any DeviceSession, storages list: [StorageInfo], updateUSBStatus: Bool = true) {
        if session is WiFiRemoteDeviceSession {
            wifiRemoteSession = session as? WiFiRemoteDeviceSession
        } else {
            usbSession = session
        }
        activeSession = session
        activeSessionToken = UUID()
        storages = list
        selectedStorageID = list.first?.id
        if let first = list.first {
            remoteHistory = NavigationHistory(initial: RemoteLocation(storageID: first.id, storageName: first.name, breadcrumb: []))
        } else {
            remoteHistory = nil
        }
        syncRemoteBreadcrumbFromHistory()
        remoteSelection.clear()
        if updateUSBStatus {
            connectionStatus = .connected(session.deviceInfo)
        }
    }

    private func resetRemoteStateForDisconnect() {
        if pendingConflictPrompt != nil {
            resolveActiveConflict(action: .cancel, applyToAll: false)
        }
        remoteNavigationGeneration &+= 1
        let oldToken = activeSessionToken
        if !isUsingWiFiTransport {
            usbSession = nil
        } else {
            wifiRemoteSession = nil
        }
        activeSession = nil
        activeSessionToken = nil
        clipboardManager.invalidateRemoteClipboardIfPresent()
        transferQueue.invalidateRetriesOnDisconnect()
        clipboardRevision &+= 1
        thumbnailService.invalidateRemote()
        quickLook.closePreview()
        if let oldToken {
            quickLook.tempStore.cleanupSession(oldToken)
        }
        if !isUsingWiFiTransport {
            connectionStatus = .disconnected
        }
        storages = []
        selectedStorageID = nil
        remoteHistory = nil
        remoteBreadcrumb = []
        remoteItems = []
        remoteSelection.clear()
        isLoadingRemote = false
    }

    private func makeFallbackRemoteLocation() -> RemoteLocation? {
        guard let storage = currentStorage else { return nil }
        return RemoteLocation(storageID: storage.id, storageName: storage.name, breadcrumb: remoteBreadcrumb)
    }

    private func makeFallbackRemoteHistory() -> NavigationHistory<RemoteLocation>? {
        guard let location = makeFallbackRemoteLocation() else { return nil }
        let history = NavigationHistory(initial: location)
        remoteHistory = history
        return history
    }

    private func applyRemoteNavigation(_ destination: RemoteLocation, updating history: inout NavigationHistory<RemoteLocation>) async {
        history.navigate(to: destination)
        remoteHistory = history
        selectedStorageID = destination.storageID
        syncRemoteBreadcrumbFromHistory()
        remoteSelection.clear()
        await refreshRemote()
    }

    private func syncRemoteBreadcrumbFromHistory() {
        remoteBreadcrumb = remoteHistory?.current.breadcrumb ?? []
    }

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
                    connectionStatus = .recoveryRequired("Connection reset needed after cancelling transfer.")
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
        transferPresentation = nil
        lastCompletedNotice = friendly
    }

    private func handleSessionFailure(_ error: Error) async {
        let friendly = UserFacingErrorMapper.message(for: error)
        if let err = error as? TransferError {
            switch err {
            case .deviceDisconnected, .deviceUnavailable:
                if let session = activeSession {
                    await session.close()
                }
                resetRemoteStateForDisconnect()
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
