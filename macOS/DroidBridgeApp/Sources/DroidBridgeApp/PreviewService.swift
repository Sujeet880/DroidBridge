import AppKit
import CryptoKit
import DroidBridgeTransfer
import Foundation
@preconcurrency import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

public struct PreviewMetadata: Equatable, Sendable {
    public let name: String
    public let kindDescription: String
    public let sizeBytes: UInt64
    public let modifiedAt: Date?
    public let sourceDescription: String
    public let reason: String

    public init(
        name: String,
        kindDescription: String,
        sizeBytes: UInt64,
        modifiedAt: Date?,
        sourceDescription: String,
        reason: String
    ) {
        self.name = name
        self.kindDescription = kindDescription
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.sourceDescription = sourceDescription
        self.reason = reason
    }
}

public enum PreviewPreparationState: Equatable, Sendable {
    case idle
    case needsConfirmation(item: RemoteItem)
    case preparing(fileName: String, bytesTransferred: UInt64, totalBytes: UInt64, fraction: Double)
    case unsupported(metadata: PreviewMetadata)
    case failed(message: String)
}

public enum PreviewSupportClassifier {
    private static let supportedExtensions: Set<String> = [
        // Images
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp", "svg", "ico",
        // Documents / Text
        "pdf", "txt", "md", "rtf", "html", "htm", "csv", "json", "xml", "log",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
        // Audio / Video
        "mp4", "mov", "m4v", "mp3", "m4a", "aac", "wav", "aiff", "flac"
    ]

    public static func isSupported(
        fileName: String,
        isDirectory: Bool,
        contentType: UTType? = nil,
        mediaKind: RemoteMediaKind? = nil
    ) -> Bool {
        guard !isDirectory else { return false }

        if let mediaKind {
            switch mediaKind {
            case .image:
                return true
            case .folder:
                return false
            case .video, .audio, .document, .other:
                break
            }
        }

        let ext = (fileName as NSString).pathExtension.lowercased()
        let resolvedType = contentType ?? UTType(filenameExtension: ext)
        if let resolvedType {
            if resolvedType.conforms(to: .image) ||
                resolvedType.conforms(to: .pdf) ||
                resolvedType.conforms(to: .plainText) ||
                resolvedType.conforms(to: .rtf) ||
                resolvedType.conforms(to: .html) ||
                resolvedType.conforms(to: .movie) ||
                resolvedType.conforms(to: .audio) ||
                resolvedType.conforms(to: .sourceCode) ||
                resolvedType.conforms(to: .spreadsheet) ||
                resolvedType.conforms(to: .presentation) {
                return true
            }
        }

        return supportedExtensions.contains(ext)
    }
}

public final class TempPreviewStore: @unchecked Sendable {
    public let rootDirectory: URL
    public let maxBytes: UInt64
    public let maxAgeSeconds: TimeInterval

    private let lock = NSLock()
    private let fileManager: FileManager

    public init(
        rootDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgePreviews", isDirectory: true),
        maxBytes: UInt64 = 128 * 1024 * 1024,
        maxAgeSeconds: TimeInterval = 30 * 60,
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory
        self.maxBytes = maxBytes
        self.maxAgeSeconds = maxAgeSeconds
        self.fileManager = fileManager
        try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
    }

    public func destinationURL(for item: RemoteItem, sessionToken: UUID) -> URL {
        let keyRaw = "\(sessionToken.uuidString)|\(item.storageID.rawValue)|\(item.id.rawValue)"
        let digest = SHA256.hash(data: Data(keyRaw.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let safeFolder = rootDirectory
            .appendingPathComponent(sessionToken.uuidString, isDirectory: true)
            .appendingPathComponent(digest, isDirectory: true)
        lock.withLock {
            try? fileManager.createDirectory(at: safeFolder, withIntermediateDirectories: true)
        }
        return safeFolder.appendingPathComponent(item.name)
    }

    public func existingPreparedFile(for item: RemoteItem, sessionToken: UUID) -> URL? {
        let url = destinationURL(for: item, sessionToken: sessionToken)
        return lock.withLock {
            guard fileManager.fileExists(atPath: url.path),
                  fileManager.isReadableFile(atPath: url.path) else {
                return nil
            }
            let attrs = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            if let mdate = attrs?.contentModificationDate,
               Date().timeIntervalSince(mdate) > maxAgeSeconds {
                try? fileManager.removeItem(at: url)
                return nil
            }
            let size = UInt64(max(0, attrs?.fileSize ?? 0))
            guard size == item.size || (item.size == 0 && size == 0) else { return nil }
            return url
        }
    }

    public func enforceLimits() {
        lock.withLock {
            purgeAndTrimLocked()
        }
    }

    public func cleanupSession(_ sessionToken: UUID) {
        let sessionDir = rootDirectory.appendingPathComponent(sessionToken.uuidString, isDirectory: true)
        lock.withLock {
            try? fileManager.removeItem(at: sessionDir)
        }
    }

    public func cleanupAll() {
        lock.withLock {
            try? fileManager.removeItem(at: rootDirectory)
            try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        }
    }

    public func currentDiskUsageBytes() -> UInt64 {
        lock.withLock {
            collectFilesLocked().reduce(0) { $0 + $1.size }
        }
    }

    private func collectFilesLocked() -> [(url: URL, size: UInt64, date: Date)] {
        guard let enumerator = fileManager.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let now = Date()
        var results: [(url: URL, size: UInt64, date: Date)] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }
            let date = values?.contentModificationDate ?? Date.distantPast
            if now.timeIntervalSince(date) > maxAgeSeconds {
                try? fileManager.removeItem(at: url)
                continue
            }
            let size = UInt64(max(0, values?.fileSize ?? 0))
            results.append((url, size, date))
        }
        return results
    }

    private func purgeAndTrimLocked() {
        var files = collectFilesLocked()
        var total = files.reduce(0 as UInt64) { $0 + $1.size }
        guard total > maxBytes else { return }

        files.sort { $0.date < $1.date }
        for entry in files {
            guard total > maxBytes else { break }
            try? fileManager.removeItem(at: entry.url)
            total = total >= entry.size ? total - entry.size : 0
        }
    }
}

@MainActor
private final class PreviewPanelBridge: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    var previewURLs: [URL] = []
    var onPanelClosed: (@MainActor () -> Void)?
    var onArrowKey: (@MainActor (UInt16) -> Bool)?

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURLs.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard previewURLs.indices.contains(index) else { return nil }
            return previewURLs[index] as NSURL
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        let eventType = event.type
        let keyCode = event.keyCode
        return MainActor.assumeIsolated {
            if eventType == .keyDown {
                // Spacebar (49) or Escape (53) closes panel
                if keyCode == 49 || keyCode == 53 {
                    QLPreviewPanel.shared()?.close()
                    onPanelClosed?()
                    return true
                }
                if keyCode == 123 || keyCode == 124 || keyCode == 125 || keyCode == 126 {
                    if onArrowKey?(keyCode) == true {
                        return true
                    }
                }
            }
            return false
        }
    }
}

@MainActor
public final class QuickLookCoordinator: ObservableObject {
    public static let automaticRemotePreviewLimitBytes: UInt64 = 25 * 1024 * 1024

    @Published public private(set) var preparationState: PreviewPreparationState = .idle
    @Published public private(set) var isQuickLookVisible = false

    public let tempStore: TempPreviewStore

    private let bridge = PreviewPanelBridge()
    private var activeTask: Task<Void, Never>?
    private var activeCancellation: TransferCancellationToken?
    private var previewOriginPane: FocusedPane?
    private nonisolated(unsafe) var keyMonitor: Any?
    private nonisolated(unsafe) var panelCloseObserver: NSObjectProtocol?

    public var isPanelVisible: Bool {
        let app: NSApplication? = NSApp
        guard app != nil, QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared() else {
            return false
        }
        return panel.isVisible
    }

    public init(tempStore: TempPreviewStore = TempPreviewStore()) {
        self.tempStore = tempStore
        tempStore.enforceLimits()
        bridge.onPanelClosed = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handlePanelClosed()
            }
        }
        panelCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let closedWindow = notification.object as? NSWindow else { return }
            Task { @MainActor [weak self] in
                guard let self,
                      QLPreviewPanel.sharedPreviewPanelExists(),
                      closedWindow === QLPreviewPanel.shared() else { return }
                self.isQuickLookVisible = false
            }
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let panelCloseObserver {
            NotificationCenter.default.removeObserver(panelCloseObserver)
        }
        activeTask?.cancel()
        activeCancellation?.cancel()
    }

    public func installKeyboardMonitor(
        onSpacePressed: @escaping @MainActor () -> Void,
        onReturnPressed: (@MainActor () -> Void)? = nil
    ) {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let app: NSApplication? = NSApp
            // Ignore while typing inside a Search text field or modal dialog
            if app?.keyWindow?.firstResponder is NSText {
                return event
            }
            if event.keyCode == 49, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                Task { @MainActor in
                    onSpacePressed()
                }
                return nil
            }
            if (event.keyCode == 36 || event.keyCode == 76),
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
               let onReturnPressed {
                Task { @MainActor in
                    onReturnPressed()
                }
                return nil
            }
            if event.keyCode == 53, self.isPanelVisible || self.preparationState != .idle {
                Task { @MainActor in
                    self.closePreview()
                }
                return nil
            }
            return event
        }
    }

    public func closePreview() {
        cancelPreparation()
        let app: NSApplication? = NSApp
        if app != nil, QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        }
        handlePanelClosed()
    }

    public func cancelPreparation() {
        activeTask?.cancel()
        activeTask = nil
        activeCancellation?.cancel()
        activeCancellation = nil
        if case .preparing = preparationState {
            preparationState = .idle
        } else if case .needsConfirmation = preparationState {
            preparationState = .idle
        }
    }

    public func dismissNotice() {
        preparationState = .idle
    }

    public func previewLocalItem(_ selected: LocalFileItem, among items: [LocalFileItem], originPane: FocusedPane) {
        previewOriginPane = originPane
        if isPanelVisible {
            closePreview()
            return
        }

        if selected.isDirectory || !PreviewSupportClassifier.isSupported(
            fileName: selected.name,
            isDirectory: selected.isDirectory,
            contentType: selected.contentType
        ) {
            preparationState = .unsupported(
                metadata: PreviewMetadata(
                    name: selected.name,
                    kindDescription: FileTypeClassifier.kindDescription(for: selected),
                    sizeBytes: selected.size,
                    modifiedAt: selected.modifiedAt,
                    sourceDescription: "Mac • \(selected.url.deletingLastPathComponent().lastPathComponent)",
                    reason: selected.isDirectory
                        ? "Double-click a folder to open it."
                        : "Quick Look preview isn't available for this file format."
                )
            )
            return
        }

        let previewable = items.filter {
            !$0.isDirectory && PreviewSupportClassifier.isSupported(
                fileName: $0.name,
                isDirectory: false,
                contentType: $0.contentType
            )
        }
        let urls = previewable.isEmpty ? [selected.url] : previewable.map(\.url)
        let startIndex = urls.firstIndex(of: selected.url) ?? 0
        presentQuickLookPanel(with: urls, initialIndex: startIndex)
    }

    public func previewRemoteItem(
        _ item: RemoteItem,
        session: (any DeviceSession)?,
        sessionToken: UUID?,
        allowLargeDownload: Bool = false,
        originPane: FocusedPane,
        onTransferStateChange: (@MainActor (Bool) -> Void)? = nil
    ) {
        previewOriginPane = originPane
        if isPanelVisible {
            closePreview()
            return
        }

        guard PreviewSupportClassifier.isSupported(
            fileName: item.name,
            isDirectory: item.isDirectory,
            mediaKind: item.mediaKind
        ) else {
            preparationState = .unsupported(
                metadata: PreviewMetadata(
                    name: item.name,
                    kindDescription: FileTypeClassifier.kindDescription(for: item),
                    sizeBytes: item.size,
                    modifiedAt: item.modifiedAt,
                    sourceDescription: "Android Phone",
                    reason: item.isDirectory
                        ? "Double-click a folder to open it."
                        : "Quick Look preview isn't available for this file format."
                )
            )
            return
        }

        guard let session, let sessionToken, session.state == .connected else {
            preparationState = .failed(message: "Connect your phone in File Transfer mode to preview this file.")
            return
        }

        if let cachedURL = tempStore.existingPreparedFile(for: item, sessionToken: sessionToken) {
            preparationState = .idle
            presentQuickLookPanel(with: [cachedURL], initialIndex: 0)
            return
        }

        if !allowLargeDownload && item.size > Self.automaticRemotePreviewLimitBytes {
            preparationState = .needsConfirmation(item: item)
            return
        }

        cancelPreparation()
        let destination = tempStore.destinationURL(for: item, sessionToken: sessionToken)
        let token = TransferCancellationToken()
        activeCancellation = token
        preparationState = .preparing(fileName: item.name, bytesTransferred: 0, totalBytes: item.size, fraction: 0)
        onTransferStateChange?(true)

        activeTask = Task { [weak self] in
            defer {
                onTransferStateChange?(false)
                self?.activeCancellation = nil
                self?.activeTask = nil
            }
            guard let self else { return }

            do {
                let savedURL = try await session.downloadFile(
                    itemID: item.id,
                    to: destination,
                    collisionPolicy: .overwrite,
                    cancellation: token
                ) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self, case .preparing = self.preparationState else { return }
                        self.preparationState = .preparing(
                            fileName: item.name,
                            bytesTransferred: progress.bytesTransferred,
                            totalBytes: progress.totalBytes,
                            fraction: progress.fractionCompleted
                        )
                    }
                }
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: destination)
                    return
                }
                self.tempStore.enforceLimits()
                self.preparationState = .idle
                self.presentQuickLookPanel(with: [savedURL], initialIndex: 0)
            } catch {
                try? FileManager.default.removeItem(at: destination)
                if Task.isCancelled {
                    self.preparationState = .idle
                } else if let tErr = error as? TransferError, case .cancelled = tErr {
                    self.preparationState = .idle
                } else {
                    self.preparationState = .failed(message: UserFacingErrorMapper.message(for: error))
                }
            }
        }
    }

    public func presentQuickLookPanel(with urls: [URL], initialIndex: Int) {
        let app: NSApplication? = NSApp
        guard app != nil, !urls.isEmpty else { return }
        bridge.previewURLs = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = bridge
        panel.delegate = bridge
        panel.reloadData()
        panel.currentPreviewItemIndex = min(max(0, initialIndex), urls.count - 1)
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
        isQuickLookVisible = true
    }

    private func handlePanelClosed() {
        isQuickLookVisible = false
        let app: NSApplication? = NSApp
        app?.mainWindow?.makeKeyAndOrderFront(nil)
    }

    public func attachArrowNavigationHandler(_ handler: @escaping @MainActor (UInt16) -> Bool) {
        bridge.onArrowKey = handler
    }

    public func panelAcceptsControl(_ panel: QLPreviewPanel?) -> Bool {
        true
    }

    public func beginPanelControl(_ panel: QLPreviewPanel?) {
        panel?.dataSource = bridge
        panel?.delegate = bridge
    }

    public func endPanelControl(_ panel: QLPreviewPanel?) {
        handlePanelClosed()
    }
}

public struct QuickLookResponderAnchor: NSViewRepresentable {
    let coordinator: QuickLookCoordinator

    public func makeNSView(context: Context) -> AnchorNSView {
        let view = AnchorNSView()
        view.coordinator = coordinator
        return view
    }

    public func updateNSView(_ nsView: AnchorNSView, context: Context) {
        nsView.coordinator = coordinator
    }

    public final class AnchorNSView: NSView {
        weak var coordinator: QuickLookCoordinator?

        public override var acceptsFirstResponder: Bool { false }

        public nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
            true
        }

        public nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
            MainActor.assumeIsolated {
                coordinator?.beginPanelControl(QLPreviewPanel.shared())
            }
        }

        public nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
            MainActor.assumeIsolated {
                coordinator?.endPanelControl(QLPreviewPanel.shared())
            }
        }
    }
}
