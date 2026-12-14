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
    @Published public var connectionStatus: ConnectionStatus = .disconnected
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
    @Published public var transferPresentation: ActiveTransferPresentation?
    @Published public var transferPhase: AppTransferPhase = .ready
    @Published public var lastCompletedNotice: String?

    public let thumbnailService: ThumbnailService
    public let quickLook: QuickLookCoordinator
    public private(set) var activeSessionToken: UUID?

    private let engine: any TransferEngine
    private let userDefaults: UserDefaults
    private let homeDirectory: URL
    private let dropDeduplicator = DropDeduplicator()
    private var activeSession: (any DeviceSession)?
    private var activeCancellationToken: TransferCancellationToken?
    private var usbMonitor: USBDeviceMonitor?
    private var isConnectingOrRecovering = false
    private var localNavigationGeneration: UInt64 = 0
    private var remoteNavigationGeneration: UInt64 = 0

    public init(
        engine: any TransferEngine = USBMTPTransferEngine(),
        initialLocalDirectory: URL = LocalBrowserService.defaultDirectory(),
        startUSBMonitor: Bool = true,
        userDefaults: UserDefaults = .standard,
        thumbnailService: ThumbnailService? = nil,
        quickLook: QuickLookCoordinator? = nil
    ) {
        self.engine = engine
        self.userDefaults = userDefaults
        self.homeDirectory = LocalBrowserService.defaultDirectory()
        self.thumbnailService = thumbnailService ?? ThumbnailService()
        self.quickLook = quickLook ?? QuickLookCoordinator()
        let canonicalInitial = initialLocalDirectory.standardizedFileURL.resolvingSymlinksInPath()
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
            return connectionStatus.isReady && selectedRemoteItem != nil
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
        (remoteHistory?.canGoBack ?? false) && connectionStatus.isReady && !transferPhase.isActive
    }

    public var canGoRemoteForward: Bool {
        (remoteHistory?.canGoForward ?? false) && connectionStatus.isReady && !transferPhase.isActive
    }

    public var canGoRemoteUp: Bool {
        (remoteHistory?.current.canGoUp ?? false) && connectionStatus.isReady && !transferPhase.isActive
    }

    public var canGoRemoteHome: Bool {
        connectionStatus.isReady && selectedStorageID != nil && !transferPhase.isActive
    }

    public var remoteBreadcrumbs: [RemoteBreadcrumbSegment] {
        guard let storage = currentStorage else { return [] }
        var segments = [RemoteBreadcrumbSegment(index: -1, title: storage.name)]
        for (idx, item) in remoteBreadcrumb.enumerated() {
            segments.append(RemoteBreadcrumbSegment(index: idx, title: item.name))
        }
        return segments
    }

    public var canUpload: Bool {
        connectionStatus.isReady &&
        !transferPhase.isActive &&
        !isLoadingRemote &&
        selectedStorageID != nil &&
        !selectedLocalItems.isEmpty
    }

    public var canDownload: Bool {
        connectionStatus.isReady &&
        !transferPhase.isActive &&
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

    public func refreshRemote() async {
        guard !transferPhase.isActive else { return }
        guard let session = activeSession else {
            await connectToDeviceIfAvailable()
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
            if case .connected = connectionStatus {
                // Keep connected status.
            } else {
                connectionStatus = .connected(session.deviceInfo)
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
        await uploadLocalURLs(
            urls,
            toStorageID: selectedStorageID,
            parentID: remoteBreadcrumb.last?.id,
            destinationLabel: remoteBreadcrumb.last?.name ?? connectionStatus.deviceDisplayName
        )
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
            transferPhase = .failed("The dropped files or folders could not be read.")
            lastCompletedNotice = "The dropped files or folders could not be read."
            return false
        }

        guard connectionStatus.isReady,
              !transferPhase.isActive,
              let storageID = targetFolder?.storageID ?? selectedStorageID else {
            return false
        }

        if let targetFolder, !targetFolder.isDirectory {
            return false
        }

        let destinationParentID = targetFolder?.id ?? remoteBreadcrumb.last?.id
        let destinationLabel = targetFolder?.name ?? remoteBreadcrumb.last?.name ?? connectionStatus.deviceDisplayName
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
            isSessionReady: connectionStatus.isReady
        ), !transferPhase.isActive, let session = activeSession else {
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
        guard connectionStatus.isReady,
              !transferPhase.isActive,
              let session = activeSession,
              let storageID,
              !urls.isEmpty else {
            return false
        }

        let peerName = connectionStatus.deviceDisplayName
        let token = TransferCancellationToken()
        activeCancellationToken = token
        transferPhase = .transferring
        thumbnailService.setRemotePausedForTransfer(true)
        defer { thumbnailService.setRemotePausedForTransfer(false) }
        quickLook.cancelPreparation()
        lastCompletedNotice = nil
        remoteErrorMessage = nil

        let totalCount = urls.count
        var transferredCount = 0
        var lastUploadedName = urls[0].lastPathComponent

        for (index, url) in urls.enumerated() {
            if token.isCancelled {
                activeCancellationToken = nil
                await handleTransferFailure(
                    TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil),
                    fileName: urls[index].lastPathComponent,
                    direction: .macToAndroid,
                    peerName: peerName
                )
                return false
            }

            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDir = values?.isDirectory == true
            let itemSize = UInt64(max(0, values?.fileSize ?? 0))
            let displayName = totalCount > 1
                ? "\(url.lastPathComponent) (\(index + 1)/\(totalCount))"
                : url.lastPathComponent

            transferPresentation = ActiveTransferPresentation(
                fileName: displayName,
                direction: .macToAndroid,
                peerName: peerName,
                bytesTransferred: 0,
                totalBytes: itemSize,
                fractionCompleted: 0,
                mebibytesPerSecond: 0,
                phase: .transferring
            )

            do {
                if isDir {
                    let result = try await session.uploadDirectory(
                        from: url,
                        toStorage: storageID,
                        parent: parentID,
                        remoteFolderName: url.lastPathComponent,
                        collisionPolicy: .fail,
                        cancellation: token
                    ) { [weak self] progress in
                        Task { @MainActor [weak self] in
                            self?.applyProgress(progress, fileName: displayName, direction: .macToAndroid, peerName: peerName)
                        }
                    }
                    lastUploadedName = result.rootFolder.name
                } else {
                    let uploaded = try await session.uploadFile(
                        from: url,
                        toStorage: storageID,
                        parent: parentID,
                        remoteName: url.lastPathComponent,
                        collisionPolicy: .fail,
                        cancellation: token
                    ) { [weak self] progress in
                        Task { @MainActor [weak self] in
                            self?.applyProgress(progress, fileName: displayName, direction: .macToAndroid, peerName: peerName)
                        }
                    }
                    lastUploadedName = uploaded.name
                }
                transferredCount += 1
            } catch {
                activeCancellationToken = nil
                await handleTransferFailure(error, fileName: displayName, direction: .macToAndroid, peerName: peerName)
                if transferredCount > 0 {
                    await refreshRemote()
                }
                return false
            }
        }

        activeCancellationToken = nil
        transferPhase = .ready
        transferPresentation = nil
        if totalCount == 1 {
            lastCompletedNotice = "Sent \(lastUploadedName) to \(destinationLabel)"
        } else {
            lastCompletedNotice = "Sent \(transferredCount) items to \(destinationLabel)"
        }
        await refreshRemote()
        return true
    }

    @discardableResult
    private func downloadRemoteItems(
        _ items: [RemoteItem],
        toLocalDirectory destinationDir: URL
    ) async -> Bool {
        guard connectionStatus.isReady,
              !transferPhase.isActive,
              let session = activeSession,
              !items.isEmpty else {
            return false
        }

        let peerName = connectionStatus.deviceDisplayName
        let token = TransferCancellationToken()
        activeCancellationToken = token
        transferPhase = .transferring
        thumbnailService.setRemotePausedForTransfer(true)
        defer { thumbnailService.setRemotePausedForTransfer(false) }
        quickLook.cancelPreparation()
        lastCompletedNotice = nil
        remoteErrorMessage = nil

        let totalCount = items.count
        var downloadedCount = 0
        var lastSavedName = items[0].name

        for (index, item) in items.enumerated() {
            if token.isCancelled {
                activeCancellationToken = nil
                await handleTransferFailure(
                    TransferError.cancelled(partialRemoteItem: nil, localPartialURL: nil),
                    fileName: item.name,
                    direction: .androidToMac,
                    peerName: peerName
                )
                return false
            }

            let displayName = totalCount > 1
                ? "\(item.name) (\(index + 1)/\(totalCount))"
                : item.name

            transferPresentation = ActiveTransferPresentation(
                fileName: displayName,
                direction: .androidToMac,
                peerName: peerName,
                bytesTransferred: 0,
                totalBytes: item.size,
                fractionCompleted: 0,
                mebibytesPerSecond: 0,
                phase: .transferring
            )

            do {
                if item.isDirectory {
                    let result = try await session.downloadDirectory(
                        itemID: item.id,
                        to: destinationDir,
                        collisionPolicy: .fail,
                        cancellation: token
                    ) { [weak self] progress in
                        Task { @MainActor [weak self] in
                            self?.applyProgress(progress, fileName: displayName, direction: .androidToMac, peerName: peerName)
                        }
                    }
                    lastSavedName = result.localRoot.lastPathComponent
                } else {
                    let destinationURL = destinationDir.appendingPathComponent(item.name)
                    let savedURL = try await session.downloadFile(
                        itemID: item.id,
                        to: destinationURL,
                        collisionPolicy: .fail,
                        cancellation: token
                    ) { [weak self] progress in
                        Task { @MainActor [weak self] in
                            self?.applyProgress(progress, fileName: displayName, direction: .androidToMac, peerName: peerName)
                        }
                    }
                    lastSavedName = savedURL.lastPathComponent
                }
                downloadedCount += 1
            } catch {
                activeCancellationToken = nil
                await handleTransferFailure(error, fileName: displayName, direction: .androidToMac, peerName: peerName)
                if downloadedCount > 0 {
                    await refreshLocal()
                }
                return false
            }
        }

        activeCancellationToken = nil
        transferPhase = .ready
        transferPresentation = nil
        if totalCount == 1 {
            lastCompletedNotice = "Saved \(lastSavedName) to \(destinationDir.lastPathComponent)"
        } else {
            lastCompletedNotice = "Saved \(downloadedCount) items to \(destinationDir.lastPathComponent)"
        }
        await refreshLocal()
        return true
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
        let oldToken = activeSessionToken
        activeSession = nil
        activeSessionToken = nil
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

    // MARK: - Helpers

    private func applyConnectedSession(_ session: any DeviceSession, storages list: [StorageInfo]) {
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
        connectionStatus = .connected(session.deviceInfo)
    }

    private func resetRemoteStateForDisconnect() {
        remoteNavigationGeneration &+= 1
        let oldToken = activeSessionToken
        activeSession = nil
        activeSessionToken = nil
        thumbnailService.invalidateRemote()
        quickLook.closePreview()
        if let oldToken {
            quickLook.tempStore.cleanupSession(oldToken)
        }
        connectionStatus = .disconnected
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
